#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require(path.join(root, "tools/host/hd6fs-read.js"));
const work = fs.mkdtempSync(path.join(root, "build/test-asm-self-"));
try {
  const image = path.join(work, "test.img");
  const command = path.join(work, "test.cmd");
  const source = path.join(work, "large.s");
  const object = path.join(work, "object.s");
  const overflow = path.join(work, "overflow.s");
  fs.writeFileSync(source, [
    '.segment "DATA"', ".byte 17", '.segment "CODE"', ".byte 34",
    '.segment "DATA"', ".res 20000", ".byte 51",
    '.segment "CODE"', ".byte 68", "",
  ].join("\n"));
  fs.writeFileSync(object, [
    '.segment "DATA"', "data:", ".byte 0", ".word start", ".res 20000",
    '.segment "CODE"', ".global start", "start:", ".byte 0", ".word data", "",
  ].join("\n"));
  fs.writeFileSync(overflow, ".res 65535\n.byte 1\n");
  fs.writeFileSync(command, [
    "asm816 < /src/large.s > /tmp/large.o65", "echo L$?",
    "asm816 < /src/large.s | cat > /tmp/pipe.o65", "echo P$?",
    "asm816 < /src/object.s > /tmp/obj.o65", "echo O$?",
    "asm816 < /src/overflow.s > /tmp/overflow.o65", "echo E$?",
    "cpp -x asm -I /include -o /tmp/self.i /src/self.s",
    "echo F$?", "asm816 < /tmp/self.i > /tmp/self.o65", "echo S$?",
    "echo SELFEND", "",
  ].join("\n"));
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/asm816.x65=build/asm816.x65", "bin/cat.x65=build/cat.x65",
    "bin/cpp.x65=build/cpp.x65", "include/syscalls.inc=src/include/syscalls.inc",
    `src/large.s=${source}`, `src/object.s=${object}`, `src/overflow.s=${overflow}`,
    "src/self.s=src/applets/asm816.asm", `tmp/test.cmd=${command}`,
  ], { cwd: root, stdio: "pipe" });
  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/test.cmd\n"));
  m.reset();
  let steps = 0;
  while (steps < 10000000000 && !m.halted &&
         !Buffer.from(m.uart.console).includes(Buffer.from("SELFEND\r\n"))) {
    steps += m.run(5000000, 5000000);
  }
  const transcript = Buffer.from(m.uart.console).toString("latin1");
  if (m.halted || !transcript.includes("\r\nL0\r\nP0\r\nO0\r\nasm816: capacity overflow\r\nE2\r\nF0\r\nS0\r\nSELFEND\r\n")) {
    let diagnostic = "";
    try { diagnostic = readFile(m.ch.sd, "/tmp/obj.o65").toString("latin1").slice(-500); }
    catch (e) { diagnostic = e.message; }
    throw new Error(`self assembly failed (${steps} steps): ${transcript.slice(-400)} ${diagnostic}`);
  }
  const out = readFile(m.ch.sd, "/tmp/large.o65").subarray(33);
  const expected = Buffer.concat([Buffer.from([34, 68, 17]), Buffer.alloc(20000), Buffer.from([51])]);
  if (!out.equals(expected)) throw new Error("large interleaved output differs");
  const piped = readFile(m.ch.sd, "/tmp/pipe.o65").subarray(33);
  if (!piped.equals(expected)) {
    let i = 0;
    while (i < piped.length && i < expected.length && piped[i] === expected[i]) i++;
    throw new Error(`piped output differs at ${i} (got ${piped.length}, want ${expected.length}): ${piped.subarray(i, i + 16).toString("hex")}`);
  }
  const obj = readFile(m.ch.sd, "/tmp/obj.o65");
  const trailer = Buffer.from("0000018300000004820000000100055354415254020000", "hex");
  if (obj.readUInt16LE(10) !== 3 || obj.readUInt16LE(14) !== 20003 ||
      !obj.subarray(27, 20033).equals(Buffer.alloc(20006)) ||
      !obj.subarray(20033).equals(trailer)) {
    throw new Error(`large relocatable output differs: ${obj.subarray(20033).toString("hex")}`);
  }
  if (!transcript.includes("asm816: capacity overflow")) {
    throw new Error("oversized image did not report capacity overflow on fd 2");
  }
  const self = readFile(m.ch.sd, "/tmp/self.o65").subarray(33);
  const reference = fs.readFileSync(path.join(root, "build/asm816.bin"));
  if (!self.equals(reference)) {
    let i = 0;
    while (i < self.length && i < reference.length && self[i] === reference[i]) i++;
    throw new Error(`self output differs at ${i.toString(16)} (got ${self.length}, want ${reference.length}): ${self.subarray(i, i + 16).toString("hex")} != ${reference.subarray(i, i + 16).toString("hex")}`);
  }
  console.log(`t05asm-self: PASS (${self.length} self-assembled bytes, ${steps} steps)`);
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
