#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "../..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require("./hd6fs-read.js");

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
