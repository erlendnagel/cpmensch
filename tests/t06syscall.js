#!/usr/bin/env node
"use strict";
const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));

const archive = fs.readFileSync(path.join(root, "build/syscall.a65"));
if (archive.subarray(0, 4).toString("hex") !== "61363502") throw new Error("invalid syscall archive header");
const symbols = new Map();
let pos = archive.readUInt32LE(6);
while (archive[pos]) {
  const len = archive[pos++];
  const name = archive.subarray(pos, pos + len).toString("ascii");
  pos += len;
  const member = archive.readUInt32LE(pos);
  pos += 8;
  if (symbols.has(name)) throw new Error(`duplicate syscall symbol ${name}`);
  symbols.set(name, member);
}
const groups = [
  ["__sclose", "__sread", "__swrite", "__sseek", "__sdup", "__spipe", "__serrno", "__snonblock"],
  ["__sopen", "__sopenf", "__schdir", "__sunlink", "__smkdir", "__srmdir", "__sspawn", "__sspawnv"],
  ["__sctl", "__sreaddir", "__sstat", "__sgetwd"],
  ["__sexit", "__syield", "__ssleep", "__sgetpid", "__swait"],
];
const members = new Set();
for (const group of groups) {
  const member = symbols.get(group[0].toUpperCase());
  if (member === undefined || group.some(name => symbols.get(name.toUpperCase()) !== member)) {
    throw new Error(`missing or misplaced syscall exports: ${group.join(", ")}`);
  }
  members.add(member);
}
if (members.size !== groups.length) throw new Error("syscalls were not split into archive members");

const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build/sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
m.uart.inject(Buffer.from("/tmp/sc.cmd\n"));
m.reset();
let steps = 0;
while (steps < 1000000000 && !m.halted &&
       !Buffer.from(m.uart.console).includes(Buffer.from("SYSCALLEND\r\n"))) {
  steps += m.run(5000000, 5000000);
}
const output = Buffer.from(m.uart.console).toString("latin1");
let resultPos = 0;
for (const expected of ["C0", "A0", "R0", "L0", "K0", "E0",
  "B0", "F0", "G0", "H0", "J0", "M0", "N0", "O0", "P0", "Q0",
  "T0", "U0", "V0", "W0", "X0", "Y0", "Z0", "D0", "S0",
  "B0", "F0", "G0", "H0", "J0", "SYSCALLEND"]) {
  resultPos = output.indexOf(`\r\n${expected}\r\n`, resultPos);
  if (resultPos < 0) throw new Error(`missing ${JSON.stringify(expected)}: ${output.slice(-800)}`);
  resultPos += expected.length + 2;
}
if (m.halted) throw new Error("machine halted while testing syscall library");
console.log(`t06syscall: PASS (${archive.length} archive bytes, ${steps} steps)`);
