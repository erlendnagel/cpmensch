#!/usr/bin/env node
/* t02fs32.js - copy a file across the 64 KB boundary and into double-indirect
 * blocks, then verify the bytes and filesystem metadata on the SD image.
 */
"use strict";
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const temp = fs.mkdtempSync(path.join(os.tmpdir(), "mensch-fs32-"));
const sourcePath = path.join(temp, "source.bin");
const imagePath = path.join(temp, "sd.img");
const source = Buffer.alloc(70_000);
for (let i = 0; i < source.length; i++) source[i] = (i * 29 + (i >>> 8)) & 0xFF;

function runMksd(args, input) {
  return spawnSync("python3", [path.join(root, "tools", "host", "mksd.py"), ...args],
    { input, maxBuffer: 16 * 1024 * 1024 });
}

function inodeAt(image, inodeStart, ino) {
  const off = inodeStart * 512 + ino * 64;
  return image.subarray(off, off + 64);
}

function fileBlock(image, inode, index) {
  if (index < 3) return inode.readUInt32LE(8 + index * 4);
  if (index < 131) {
    const table = inode.readUInt32LE(20);
    return table ? image.readUInt32LE((table - 1) * 512 + (index - 3) * 4) : 0;
  }
  const table = inode.readUInt32LE(24);
  if (!table) return 0;
  const doubleIndex = index - 131;
  const leaf = image.readUInt32LE((table - 1) * 512 + (doubleIndex >>> 7) * 4);
  return leaf ? image.readUInt32LE((leaf - 1) * 512 + (doubleIndex & 127) * 4) : 0;
}

function readFile(image, inodeStart, ino) {
  const inode = inodeAt(image, inodeStart, ino);
  const size = inode.readUInt32LE(4);
  const out = Buffer.alloc(size);
  for (let offset = 0, index = 0; offset < size; index++) {
    const ptr = fileBlock(image, inode, index);
    const count = Math.min(512, size - offset);
    if (ptr) image.copy(out, offset, (ptr - 1) * 512, (ptr - 1) * 512 + count);
    offset += count;
  }
  return out;
}

try {
  fs.writeFileSync(sourcePath, source);
  const build = runMksd([
    imagePath, "4096", "sh=build/sh.x65", "cp=build/cp.x65", "rm=build/rm.x65",
    `tmp/source=${sourcePath}`,
  ]);
  if (build.status !== 0) throw new Error(`mksd build failed:\n${build.stderr}`);
  const before = runMksd(["--fsck", imagePath]);
  if (before.status !== 0) throw new Error(`initial fsck failed:\n${before.stdout}`);

  const machine = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(imagePath)));
  machine.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
  machine.uart.inject(Buffer.from("cp /tmp/source /tmp/copied\necho FS32 DONE\n"));
  machine.reset();
  const steps = machine.run(30000000, 30000000);
  const consoleText = Buffer.from(machine.uart.console).toString("latin1");
  if (machine.halted || !consoleText.includes("FS32 DONE")) {
    throw new Error(`copy command did not complete (${steps} steps):\n${consoleText}`);
  }

  const image = Buffer.from(machine.sdImage);
  const after = runMksd(["--fsck", "-"], image);
  if (after.status !== 0) throw new Error(`fsck after copy failed:\n${after.stdout}`);
  const superblock = image.subarray(512, 1024);
  const inodeStart = superblock.readUInt32LE(20);
  const rootData = readFile(image, inodeStart, 1);
  let tmpIno = 0;
  for (let off = 0; off + 32 <= rootData.length; off += 32) {
    if (rootData[off] === 3 && rootData.subarray(off + 4, off + 7).toString() === "tmp") {
      tmpIno = rootData.readUInt16LE(off + 2);
      break;
    }
  }
  if (!tmpIno) throw new Error("tmp directory is missing");
  const dirData = readFile(image, inodeStart, tmpIno);
  let copiedIno = 0;
  for (let off = 0; off + 32 <= dirData.length; off += 32) {
    if (dirData[off] === 6 && dirData.subarray(off + 4, off + 10).toString() === "copied") {
      copiedIno = dirData.readUInt16LE(off + 2);
      break;
    }
  }
  if (!copiedIno) throw new Error(`destination file missing from /tmp inode ${tmpIno}`);
  const copied = readFile(image, inodeStart, copiedIno);
  if (!copied.equals(source)) {
    throw new Error(`copied file differs (got ${copied.length} bytes, expected ${source.length})`);
  }
  if (!inodeAt(image, inodeStart, copiedIno).readUInt32LE(24)) {
    throw new Error("destination did not allocate a double-indirect table");
  }

  machine.uart.inject(Buffer.from("rm /tmp/copied\necho FS32 FREE\n"));
  const freeSteps = machine.run(5000000, 5000000);
  const freedConsole = Buffer.from(machine.uart.console).toString("latin1");
  if (machine.halted || !freedConsole.includes("FS32 FREE")) {
    throw new Error(`double-indirect unlink did not complete (${freeSteps} steps):\n${freedConsole}`);
  }
  const freedImage = Buffer.from(machine.sdImage);
  const freedFsck = runMksd(["--fsck", "-"], freedImage);
  if (freedFsck.status !== 0) throw new Error(`fsck after unlink failed:\n${freedFsck.stdout}`);
  const finalTmp = readFile(freedImage, inodeStart, tmpIno);
  for (let off = 0; off + 32 <= finalTmp.length; off += 32) {
    if (finalTmp[off] === 6 && finalTmp.subarray(off + 4, off + 10).toString() === "copied") {
      throw new Error("unlinked destination remains in /tmp");
    }
  }
  console.log(`t02fs32: PASS (${source.length} bytes copied through double-indirect blocks and freed; fsck clean, ${steps + freeSteps} steps)`);
} catch (error) {
  console.error(`t02fs32: FAIL (${error.message})`);
  process.exitCode = 1;
} finally {
  fs.rmSync(temp, { recursive: true, force: true });
}
