#!/usr/bin/env node
"use strict";
const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require("../emu/mensch.js");
const { readFile } = require("../tools/host/hd6fs-read.js");

const work = fs.mkdtempSync(path.join(os.tmpdir(), "t05asm-large-"));
try {
  const files = {
    "refs.asm": '.import _ext\n.global _refs\n_refs:\n .byte 0\n .word _ext\n' + ' .word _refs\n'.repeat(519),
    "symbols.asm": '.import _ext\n.global _probe\n' +
      Array.from({ length: 260 }, (_, i) => `Label${i}:\n`).join("") +
      '_probe:\n .byte 0\n .word _ext\n',
    "provide.asm": '.global _ext\n_ext:\n .word 123\n',
    "test.cmd": [
      "asm816 < /src/provide.asm > /tmp/provide.o65", "echo D$?",
      "asm816 < /src/refs.asm > /tmp/refs.o65", "echo A$?",
      "ld816 /tmp/refs.o65 /tmp/provide.o65 > /r", "echo B$?",
      "asm816 < /src/symbols.asm > /tmp/symbols.o65", "echo C$?",
      "ld816 /tmp/symbols.o65 /tmp/provide.o65 > /o", "echo E$?", "echo LARGEEND", "",
    ].join("\n"),
  };
  for (const [name, content] of Object.entries(files)) fs.writeFileSync(path.join(work, name), content);
  const image = path.join(work, "test.img");
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/asm816.x65=build/asm816.x65", "bin/ld816.x65=build/ld816.x65",
    ...["refs.asm", "symbols.asm", "provide.asm"].map(n => `src/${n}=${path.join(work, n)}`),
    `tmp/test.cmd=${path.join(work, "test.cmd")}`], { cwd: root });
  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/test.cmd\n"));
  m.reset();
  m.run(500000000, 500000000);
  const consoleText = Buffer.from(m.uart.console).toString("latin1");
  for (const marker of ["A0", "B0", "C0", "D0", "E0", "LARGEEND"]) {
    if (!consoleText.includes(`\r\n${marker}\r\n`) || m.halted) {
      throw new Error(`${consoleText}\n${readFile(m.ch.sd, "/tmp/refs.o65").toString("latin1").slice(0, 300)}`);
    }
  }
  function trailer(file) {
    const b = readFile(m.ch.sd, file);
    let p = 27 + b.readUInt16LE(10) + b.readUInt16LE(14);
    const raw = b.subarray(p);
    const count = b.readUInt16LE(p); p += 2;
    const names = [];
    for (let i = 0; i < count; i++) {
      const length = b[p++];
      names.push(b.subarray(p, p + length).toString("ascii"));
      p += length;
    }
    const relocs = [];
    for (let i = 0; i < 2; i++) {
      let n = 0;
      while (b[p] !== 0) { p += 4; n++; }
      p++;
      relocs.push(n);
    }
    return { names, relocs, raw };
  }
  const refs = trailer("/tmp/refs.o65");
  const symbols = trailer("/tmp/symbols.o65");
  if (refs.relocs[0] !== 520 || refs.relocs[1] !== 0) throw new Error(`bad relocation counts: ${refs.relocs}`);
  if (JSON.stringify(symbols.names) !== JSON.stringify(["_EXT"])) throw new Error(`bad undefined names: ${symbols.names}`);
  const undef = Buffer.from([1, 0, 4, 95, 69, 88, 84]);
  const refsTrailer = Buffer.concat([
    undef, Buffer.from([1, 0x80, 0, 0]),
    ...Array.from({ length: 519 }, () => Buffer.from([2, 0x82, 0, 0])),
    Buffer.from([0, 0, 1, 0, 5]), Buffer.from("_REFS"), Buffer.from([2, 0, 0]),
  ]);
  const symbolsTrailer = Buffer.concat([
    undef, Buffer.from([1, 0x80, 0, 0, 0, 0, 1, 0, 6]),
    Buffer.from("_PROBE"), Buffer.from([2, 0, 0]),
  ]);
  if (!refs.raw.equals(refsTrailer) || !symbols.raw.equals(symbolsTrailer)) throw new Error("object trailer differs from expected bytes");
  console.log("t05asm-large: PASS");
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
