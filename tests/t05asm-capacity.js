#!/usr/bin/env node
"use strict";
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const { Machine, loadIncludes } = require("../emu/mensch.js");
const { readFile } = require("../tools/host/hd6fs-read.js");
const root = path.join(__dirname, "..");
const work = fs.mkdtempSync(path.join(root, "build/test-asm-capacity-"));
try {
  const labels = Array.from({ length: 600 }, (_, i) => `L${String(i).padStart(4, "0")}:\n`).join("");
  const refs = n => Array.from({ length: n }, (_, i) => ` .word L${String(i % 600).padStart(4, "0")}\n`).join("");
  const head = " .global _t\n .byte 0\n_t:\n" + labels;
  const files = {
    small: head + refs(1024),
    past: head + refs(1100),
    limit: head + refs(8192),
    over: head + refs(8193),
    symbols: Array.from({ length: 1100 }, (_, i) => `L${String(i).padStart(4, "0")}:\n`).join(""),
    symat: " .byte 0\n" +
      Array.from({ length: 2048 }, (_, i) => `L${String(i).padStart(4, "0")}:\n`).join("") +
      Array.from({ length: 2048 }, (_, i) => ` .word L${String(i).padStart(4, "0")}\n`).join(""),
    symover: Array.from({ length: 2049 }, (_, i) => `L${String(i).padStart(4, "0")}:\n`).join(""),
    data: " .global _t\n_t:\n .byte 0\n .segment \"DATA\"\n" + " .word _t\n".repeat(257),
  };
  for (const [name, text] of Object.entries(files)) fs.writeFileSync(path.join(work, name), text);
  const cmd = path.join(work, "test.cmd");
  fs.writeFileSync(cmd, [
    "asm816 < /tmp/small > /small", "echo A$?",
    "asm816 < /tmp/past > /past", "echo B$?",
    "asm816 < /tmp/limit > /limit", "echo C$?",
    "echo TEXT", "asm816 < /tmp/over", "echo D$?",
    "asm816 < /tmp/symbols > /symbols", "echo E$?",
    "asm816 < /tmp/symat > /symat", "echo G$?",
    "echo SYMBOLS", "asm816 < /tmp/symover", "echo H$?",
    "echo DATA", "asm816 < /tmp/data", "echo F$?", "echo CAPEND", "",
  ].join("\n"));
  const image = path.join(work, "test.img");
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/asm816.x65=build/asm816.x65", `tmp/test.cmd=${cmd}`,
    ...Object.keys(files).map(n => `tmp/${n}=${path.join(work, n)}`)], { cwd: root });
  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/test.cmd\n"));
  m.reset();
  let steps = 0;
  while (steps < 6000000000 && !m.halted && !Buffer.from(m.uart.console).includes(Buffer.from("CAPEND\r\n"))) {
    steps += m.run(5000000, 5000000);
  }
  const consoleText = Buffer.from(m.uart.console).toString("latin1");
  const [sym, reloc, data] = fs.readFileSync(path.join(__dirname, "golden/t05asm-capacity.txt"), "utf8").trimEnd().split("\n");
  const expected = `A0\r\nB0\r\nC0\r\nTEXT\r\n${reloc}\r\nD2\r\nE0\r\nG0\r\nSYMBOLS\r\n${sym}\r\nH2\r\nDATA\r\n${data}\r\nF2\r\nCAPEND\r\n`;
  assert(!m.halted && consoleText.includes(expected), `unexpected output: ${JSON.stringify(consoleText)}`);
  for (const [file, count] of [["/small", 1024], ["/past", 1100], ["/limit", 8192]]) {
    const obj = readFile(m.ch.sd, file);
    let p = 27 + obj.readUInt16LE(10) + obj.readUInt16LE(14);
    assert.strictEqual(obj.readUInt16LE(p), 0);
    p += 2;
    for (let i = 0; i < count; i++, p += 4) {
      assert.deepStrictEqual([...obj.subarray(p, p + 4)], [i ? 2 : 1, 0x82, 1, 0]);
    }
    const payload = Buffer.alloc(4097);
    for (let i = 0; i < 2048; i++) payload.writeUInt16LE(1, 1 + 2 * i);
    assert(readFile(m.ch.sd, "/symat").subarray(33).equals(payload), "high symbol indices assembled incorrectly");
    assert.strictEqual(obj[p], 0);
  }
  console.log(`t05asm-capacity: PASS (${steps} steps)`);
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
