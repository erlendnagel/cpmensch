#!/usr/bin/env node
"use strict";
const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu", "mensch.js"));

const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "t05bigar.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(Buffer.from("/tmp/bigar.cmd\n"));
m.reset();
let steps = 0;
while (steps < 1200000000 && !m.halted &&
       !Buffer.from(m.uart.console).includes(Buffer.from("BIGARCHIVEEND\r\n"))) {
  steps += m.run(5000000, 5000000);
}

function readFile(name) {
  const img = m.ch.sd, bs = 512;
  const u32 = o => (img[o] | img[o + 1] << 8 | img[o + 2] << 16 | img[o + 3] << 24) >>> 0;
  const inodeStart = u32(bs + 20) * bs;
  const inode = n => inodeStart + n * 64;
  function data(base) {
    const size = u32(base + 4), result = Buffer.alloc(size);
    for (let block = 0, off = 0; off < size; block++, off += bs) {
      let ptr;
      if (block < 3) ptr = u32(base + 8 + block * 4);
      else if (block < 131) {
        const ind = u32(base + 20);
        ptr = ind && u32((ind - 1) * bs + (block - 3) * 4);
      } else {
        const idx = block - 131, dbl = u32(base + 24);
        const ind = dbl && u32((dbl - 1) * bs + Math.floor(idx / 128) * 4);
        ptr = ind && u32((ind - 1) * bs + (idx % 128) * 4);
      }
      if (!ptr) throw new Error(`missing block ${block} of ${name}`);
      result.set(img.subarray((ptr - 1) * bs, (ptr - 1) * bs + Math.min(bs, size - off)), off);
    }
    return result;
  }
  let number = 1;
  for (const component of name.split("/").filter(Boolean)) {
    const dir = data(inode(number));
    number = 0;
    for (let off = 0; off + 32 <= dir.length; off += 32) {
      if (dir.subarray(off + 4, off + 4 + dir[off]).toString("ascii") === component) {
        number = dir[off + 2] | dir[off + 3] << 8;
        break;
      }
    }
    if (!number) throw new Error(`missing ${name}`);
  }
  return data(inode(number));
}

const consoleText = Buffer.from(m.uart.console).toString("latin1");
for (const expected of ["C0\r\n", "pad\r\nbig.o65\r\n", "T0\r\n", "M0\r\n", "X0\r\n", "L0\r\n", "D0\r\n",
  "W0\r\n", "Z0\r\n", "old\r\nO0\r\n", "B2\r\n", "P2\r\n", "I2\r\n", "U2\r\n", "BIGARCHIVEEND\r\n"]) {
  if (!consoleText.includes(expected)) throw new Error(`missing ${JSON.stringify(expected)} after ${steps} steps${m.halted ? " (halted)" : ""}: ${consoleText.slice(-500)}`);
}
for (const [actual, expected] of [
  ["tmp/ex/pad", "build/t05pad.bin"],
  ["tmp/ex/big.o65", "build/t05big.o65"],
  ["h", "build/t05ld.ref.x65"],
  ["r", "build/t05libdep.ref.x65"],
  ["w", "build/t05large.ref.x65"],
  ["z", "build/t05large.ref.x65"],
]) {
  const got = readFile(actual), want = fs.readFileSync(path.join(root, expected));
  if (!got.equals(want)) {
    const first = got.findIndex((byte, i) => byte !== want[i]);
    const differences = [];
    for (let i = first; i < got.length && differences.length < 12; i++) {
      if (got[i] !== want[i]) differences.push(`${i}:${got[i].toString(16)}/${want[i].toString(16)}`);
    }
    throw new Error(`contents of /${actual} differ from ${expected} (${got.length}/${want.length}, ${differences.join(", ")})`);
  }
}
const archive = readFile("tmp/h.a65");
const index = archive.readUInt32LE(6);
if (index <= 65535) throw new Error("archive index did not cross the 64 KiB boundary");
console.log(`t05bigarchive: PASS (${archive.length} archive bytes, ${steps} steps)`);
