#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "../..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require("./hd6fs-read.js");

const syscallInclude = fs.readFileSync(path.join(root, "src/include/syscalls.inc"), "latin1");
const syscallNumbers = new Map();
for (const match of syscallInclude.matchAll(/^([A-Z][A-Z0-9_]*)\s*=\s*(\d+)$/gm)) {
  syscallNumbers.set(match[1], Number(match[2]));
}
const requiredSyscalls = [
  ["PROC_NEW", 0], ["PROC_WAIT", 2], ["PROC_EXIT", 4], ["PROC_YIELD", 6],
  ["PROC_SLEEP", 8], ["PROC_RFORK", 10], ["PROC_GETPID", 12],
  ["IPC_RENDZ", 20], ["IPC_NOTE", 22],
  ["MEM_SBRK", 40], ["MEM_SHRINK", 42], ["MEM_INFO", 44],
  ["PROC_STAT", 48], ["MEM_SBRKB", 50], ["MEM_SHRINKB", 52],
  ["MEM_FREAD", 54], ["MEM_FWRITE", 56],
  ["IO_OPEN", 60], ["IO_CLOSE", 62], ["IO_READ", 64], ["IO_WRITE", 66],
  ["IO_SEEK", 68], ["IO_CTL", 70], ["IO_DUP", 72], ["IO_PIPE", 74],
  ["IO_CHDIR", 76], ["IO_GETWD", 78],
];
for (const [name, number] of requiredSyscalls) {
  if (syscallNumbers.get(name) !== number) {
    throw new Error(`syscall include mismatch: ${name} != ${number}`);
  }
}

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

fs.writeFileSync(path.join(root, "build/syscall.a65"), readFile(m.ch.sd, "/lib/syscall.a65"));
