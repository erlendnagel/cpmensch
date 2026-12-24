"use strict";

const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require("../emu/mensch.js");

const root = path.join(__dirname, "..");
const image = fs.readFileSync(path.join(root, "build", "sd.img"));
const m = new Machine(loadIncludes(root), new Uint8Array(image));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.reset();

let steps = 0;
while (steps < 1000000 && !m.halted) {
  steps += m.run(10000, 10000);
}

for (let i = 126; i < 128; i++) {
  if (m.mem[0x1000 + i] !== 0xff) {
    throw new Error(`MEMBIT tail byte ${i} is not permanently occupied`);
  }
}

let freeBlocks = 0;
for (let i = 0; i < 1008; i++) {
  const bit = i & 7;
  if ((m.mem[0x1000 + (i >> 3)] & (1 << bit)) === 0) freeBlocks++;
}
if (freeBlocks < 928 || freeBlocks > 944) {
  throw new Error(`unexpected boot-region free-block count ${freeBlocks}`);
}

console.log(`t06heap: PASS (tail 1008-1023 occupied, ${freeBlocks} free blocks)`);
