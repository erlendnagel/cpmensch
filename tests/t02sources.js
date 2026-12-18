#!/usr/bin/env node
/* Verify sources previously excluded by the size cutoff are packed byte-exact. */
"use strict";
const fs = require("fs");
const path = require("path");

const root = path.join(__dirname, "..");
const image = fs.readFileSync(path.join(root, "build", "sd.img"));
const inodeStart = image.readUInt32LE(512 + 20) * 512;

function inode(ino) {
  return image.subarray(inodeStart + ino * 64, inodeStart + (ino + 1) * 64);
}

function readFile(ino) {
  const entry = inode(ino);
  const size = entry.readUInt32LE(4);
  const data = Buffer.alloc(size);
  for (let block = 0; block * 512 < size; block++) {
    let ptr;
    if (block < 3) {
      ptr = entry.readUInt32LE(8 + block * 4);
    } else if (block < 131) {
      const table = entry.readUInt32LE(20);
      ptr = table && image.readUInt32LE((table - 1) * 512 + (block - 3) * 4);
    } else {
      const index = block - 131;
      const table = entry.readUInt32LE(24);
      const leaf = table && image.readUInt32LE((table - 1) * 512 + (index >>> 7) * 4);
      ptr = leaf && image.readUInt32LE((leaf - 1) * 512 + (index & 127) * 4);
    }
    if (ptr) image.copy(data, block * 512, (ptr - 1) * 512, ptr * 512);
  }
  return data;
}

function find(dir, name) {
  const entries = readFile(dir);
  for (let off = 0; off + 32 <= entries.length; off += 32) {
    if (entries[off] === name.length && entries.subarray(off + 4, off + 4 + name.length).toString() === name) {
      return entries.readUInt16LE(off + 2);
    }
  }
  throw new Error(`missing ${name}`);
}

try {
  const src = find(1, "src");
  for (const [dir, name] of [
    ["applets", "asm816"], ["applets", "cc816"],
    ["applets", "pas816"], ["shell", "sh"],
  ]) {
    const source = fs.readFileSync(path.join(root, "src", dir, `${name}.asm`));
    if (source.length <= 67072) throw new Error(`${name}.asm no longer exercises the old cutoff`);
    if (!readFile(find(src, `${name}.asm`)).equals(source)) throw new Error(`${name}.asm differs from source`);
  }
  console.log("t02sources: PASS (large source files packed byte-exact)");
} catch (error) {
  console.error(`t02sources: FAIL (${error.message})`);
  process.exitCode = 1;
}
