#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "../..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));

const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build/syscall-build.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
m.uart.inject(Buffer.from("/tmp/build.cmd\n"));
m.reset();
let steps = 0;
while (steps < 600000000 && !m.halted &&
       !Buffer.from(m.uart.console).includes(Buffer.from("SYSBUILDEND\r\n"))) {
  steps += m.run(5000000, 5000000);
}
const output = Buffer.from(m.uart.console).toString("latin1");
let resultPos = 0;
for (const result of ["I0", "P0", "D0", "R0", "C0", "A0", "SYSBUILDEND"]) {
  resultPos = output.indexOf(`\r\n${result}\r\n`, resultPos);
  if (resultPos < 0) throw new Error(`syscall library build failed: ${output.slice(-1000)}`);
  resultPos += result.length + 2;
}

const img = m.ch.sd, bs = 512;
const u32 = o => (img[o] | img[o + 1] << 8 | img[o + 2] << 16 | img[o + 3] << 24) >>> 0;
const inodeStart = u32(bs + 20) * bs;
function readInode(number) {
  const base = inodeStart + number * 64;
  const size = u32(base + 4), result = Buffer.alloc(size);
  for (let block = 0, off = 0; off < size; block++, off += bs) {
    let ptr;
    if (block < 3) ptr = u32(base + 8 + block * 4);
    else if (block < 131) {
      const ind = u32(base + 20);
      ptr = ind && u32((ind - 1) * bs + (block - 3) * 4);
    } else {
      throw new Error("syscall library exceeds bootstrap reader limit");
    }
    if (!ptr) throw new Error("missing block in syscall library image");
    result.set(img.subarray((ptr - 1) * bs, (ptr - 1) * bs + Math.min(bs, size - off)), off);
  }
  return result;
}
let ino = 1;
for (const name of ["lib", "syscall.a65"]) {
  const dir = readInode(ino);
  ino = 0;
  for (let i = 0; i + 32 <= dir.length; i += 32) {
    if (dir.subarray(i + 4, i + 4 + dir[i]).toString("ascii") === name) {
      ino = dir[i + 2] | dir[i + 3] << 8;
      break;
    }
  }
  if (!ino) throw new Error(`missing ${name} in syscall library image`);
}
fs.writeFileSync(path.join(root, "build/syscall.a65"), readInode(ino));
