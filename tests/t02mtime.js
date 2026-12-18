#!/usr/bin/env node
"use strict";
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const temp = fs.mkdtempSync(path.join(os.tmpdir(), "mensch-mtime-"));
const imagePath = path.join(temp, "sd.img");
const flash = fs.readFileSync(path.join(root, "build", "kernel.bin"));
const includes = loadIncludes(root);
const clock = 0x0D00;
const initial = 0x1234FFF0;

function getClock(machine) {
  return (machine.read16(clock) + machine.read16(clock + 2) * 65536) >>> 0;
}

function setClock(machine, value) {
  machine.write16(clock, value & 0xFFFF);
  machine.write16(clock + 2, value >>> 16);
}

function inodeData(image) {
  const inodeStart = image.readUInt32LE(512 + 20) * 512;
  const rootInode = inodeStart + 64;
  const block = image.readUInt32LE(rootInode + 8);
  if (!block) throw new Error("root directory has no data");
  const dir = image.subarray((block - 1) * 512, block * 512);
  for (let off = 0; off < dir.length; off += 32) {
    if (dir[off] === 5 && dir.subarray(off + 4, off + 9).toString() === "mtime") {
      const ino = dir.readUInt16LE(off + 2);
      return image.subarray(inodeStart + ino * 64, inodeStart + (ino + 1) * 64);
    }
  }
  throw new Error("test file missing");
}

try {
  const hostBefore = Math.floor((Date.now() - Date.UTC(2000, 0, 1)) / 1000);
  const host = new Machine(includes);
  host.loadFlashPage0(flash);
  host.reset();
  const seeded = host.read16(0x0D08) + host.read16(0x0D0A) * 65536;
  const hostAfter = Math.floor((Date.now() - Date.UTC(2000, 0, 1)) / 1000);
  if (seeded < hostBefore || seeded > hostAfter) throw new Error("host UTC clock was not seeded");

  const rollover = new Machine(includes, null, { rtcSeconds: 0x1234FFFF });
  rollover.loadFlashPage0(flash);
  rollover.reset();
  rollover.run(3000000, 3000000);
  if (getClock(rollover) < 0x12350000 || getClock(rollover) > 0x12351000) {
    throw new Error(`RTC rollover incorrect: ${getClock(rollover).toString(16)}`);
  }

  const build = spawnSync("python3", [
    path.join(root, "tools", "host", "mksd.py"), imagePath, "4096", "sh=build/t02mtime.x65",
  ], { cwd: root, encoding: "utf8" });
  if (build.status !== 0) throw new Error(`mksd failed: ${build.stderr}`);
  const machine = new Machine(includes, new Uint8Array(fs.readFileSync(imagePath)), { rtcSeconds: initial });
  machine.loadFlashPage0(flash);
  machine.reset();
  const stages = [
    ["MT CREATE\r\n", initial, 0, 0x12350020],
    ["MT GROW\r\n", 0x12350020, 4, 0x12350040],
    ["MT OVERWRITE\r\n", 0x12350040, 4, 0x12350060],
    ["MT ZERO\r\n", 0x12350040, 4, 0x12350080],
    ["MT TRUNCATE\r\n", 0x12350080, 0, 0x123500A0],
    ["MT PARTIAL\r\n", 0x123500A0, 8455680, null],
  ];
  for (const [marker, expected, size, next] of stages) {
    const target = Buffer.from(marker);
    let found = false;
    for (let i = 0; i < 5000000 && !machine.halted; i++) {
      machine.step();
      const out = machine.uart.console;
      if (out.length >= target.length && target.every((b, j) => out[out.length - target.length + j] === b)) {
        found = true;
        break;
      }
    }
    if (!found) throw new Error(`${marker.trim()} not reached: ${Buffer.from(machine.uart.console)}`);
    const image = Buffer.from(machine.sdImage);
    const entry = inodeData(image);
    const actual = entry.readUInt32LE(32);
    if (actual < expected || actual > expected + 5 || entry.readUInt32LE(4) !== size) {
      throw new Error(`${marker.trim()}: mtime ${actual.toString(16)}, size ${entry.readUInt32LE(4)}`);
    }
    if (marker === "MT OVERWRITE\r\n") {
      const ptr = entry.readUInt32LE(8);
      if (!ptr || image[(ptr - 1) * 512] !== 9) throw new Error("overwrite data was not persisted");
    }
    if (next !== null) setClock(machine, next);
  }
  console.log("t02mtime: PASS (host RTC, rollover, create, growth, overwrite, zero write, truncate, partial write)");
} catch (error) {
  console.error(`t02mtime: FAIL (${error.message})`);
  process.exitCode = 1;
} finally {
  fs.rmSync(temp, { recursive: true, force: true });
}
