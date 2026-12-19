#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require(path.join(root, "tools/host/hd6fs-read.js"));

const work = fs.mkdtempSync(path.join(root, "build/test-asm-stream-"));
try {
  const prefix = ".setcpu \"65816\"\n.segment \"CODE\"\nstart:\n lda #target\n";
  const suffix = " bra target\n.byte 1,2,3\ntarget:\n rts";
  const paddingLine = "; padding for source streaming across buffer boundaries\n";
  const padding = paddingLine.repeat(2000);
  const short = path.join(work, "short.s");
  const large = path.join(work, "large.s");
  const invalid = path.join(work, "invalid.s");
  const invalidPass2 = path.join(work, "invalid-pass2.s");
  const overlong = path.join(work, "overlong.s");
  const maxline = path.join(work, "maxline.s");
  const sentinel = path.join(work, "sentinel");
  const cmd = path.join(work, "test.cmd");
  const image = path.join(work, "test.img");
  fs.writeFileSync(short, prefix + suffix);
  fs.writeFileSync(large, prefix + padding + suffix);
  fs.writeFileSync(invalid, padding + "not_an_opcode\n");
  fs.writeFileSync(invalidPass2, "bra far\n" + padding + ".res 200\nfar:\n rts\n");
  fs.writeFileSync(overlong, ";" + "x".repeat(20480) + "\n");
  fs.writeFileSync(maxline, prefix + ";" + "x".repeat(20478) + "\n" + suffix);
  fs.writeFileSync(sentinel, "keep existing temporary path");
  const reserved = Array.from({ length: 16 }, (_, n) =>
    `a000${n.toString(16).toUpperCase()}0`);
  fs.writeFileSync(cmd, [
    "asm816 < /src/short.s > /tmp/short.o65", "echo S$?",
    "asm816 < /src/large.s > /tmp/large.o65", "echo L$?",
    "cat /src/large.s | asm816 > /tmp/pipe.o65", "echo P$?",
    "asm816 < /src/maxline.s > /tmp/maxline.o65", "echo M$?",
    "asm816 < /src/invalid.s > /tmp/invalid.o65", "echo I$?",
    "asm816 < /src/invalid2.s > /tmp/invalid2.o65", "echo J$?",
    "asm816 < /src/overlong.s > /tmp/overlong.o65", "echo O$?",
    "echo OLDERERR", "asm816 < /src/t05err.asm", "asm816 < /src/t05dup.asm",
    "echo OLDERRNG", "asm816 < /src/t05rng.asm", "asm816 < /src/t05rng2.asm",
    "echo STREAMEND", "",
  ].join("\n"));
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/asm816.x65=build/asm816.x65",
    "bin/cat.x65=build/cat.x65", `src/short.s=${short}`, `src/large.s=${large}`,
    `src/invalid.s=${invalid}`, `src/invalid2.s=${invalidPass2}`,
    `src/overlong.s=${overlong}`, `src/maxline.s=${maxline}`, `tmp/test.cmd=${cmd}`,
    "src/t05err.asm=tests/input/t05err.asm", "src/t05dup.asm=tests/input/t05dup.asm",
    "src/t05rng.asm=tests/input/t05rng.asm", "src/t05rng2.asm=tests/input/t05rng2.asm",
    ...reserved.map(name => `tmp/${name}=${sentinel}`),
  ], { cwd: root, stdio: "pipe" });
  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/test.cmd\n"));
  m.reset();
  let steps = 0;
  while (steps < 2000000000 && !m.halted &&
         !Buffer.from(m.uart.console).includes(Buffer.from("STREAMEND\r\n"))) {
    steps += m.run(5000000, 5000000);
  }
  const transcript = Buffer.from(m.uart.console).toString("latin1");
  for (const result of ["S0", "L0", "P0", "M0", "I1", "J1", "O1", "STREAMEND"]) {
    if (m.halted || !transcript.includes(`\r\n${result}\r\n`)) {
      let detail = "";
      try { detail = readFile(m.ch.sd, "/tmp/short.o65").toString("latin1"); } catch (e) { detail = e.message; }
      throw new Error(`missing ${result} (halted=${m.halted}, steps=${steps}): ${transcript.slice(-2000)} ${detail}`);
    }
  }
  const expected = readFile(m.ch.sd, "/tmp/short.o65");
  if (!expected.subarray(33).equals(Buffer.from([0xa9, 8, 0, 0x80, 3, 1, 2, 3, 0x60]))) {
    throw new Error(`incorrect forward-reference output: ${expected.toString("hex")}; ${["large", "pipe", "maxline"].map(n => readFile(m.ch.sd, `/tmp/${n}.o65`).toString("hex")).join(" ")}`);
  }
  for (const name of ["large", "pipe", "maxline"]) {
    if (!readFile(m.ch.sd, `/tmp/${name}.o65`).equals(expected)) {
      throw new Error(`${name} output differs from short source`);
    }
  }
  const error = readFile(m.ch.sd, "/tmp/invalid.o65").toString("latin1");
  if (!error.includes("line 07D0") || !error.includes("not_an_opcode") || !error.includes("pass=1")) {
    throw new Error(`missing late source diagnostic: ${error}`);
  }
  const error2 = readFile(m.ch.sd, "/tmp/invalid2.o65").toString("latin1");
  if (!error2.includes("bra far") || !error2.includes("pass=2")) {
    throw new Error(`missing pass-two diagnostic: ${error2}`);
  }
  for (const diagnostic of [
    "line 0000\r\nBRA $1000\r\n pass=1 tok=\n srclen=000A",
    "line 0002\r\nA:\r\n pass=1 tok=A:\n srclen=0003",
    "line 0004\r\n        BRA FAR\r\n pass=1 tok=\n srclen=0010",
    "line 0001\r\n        BRA FAR\r\n pass=2 tok=\n srclen=0010",
  ]) {
    if (!transcript.includes(diagnostic)) throw new Error(`missing diagnostic: ${diagnostic}`);
  }
  if (!readFile(m.ch.sd, "/tmp/overlong.o65").toString("latin1").includes("source line exceeds")) {
    throw new Error("overlong line did not report its limit");
  }
  const dir = readFile(m.ch.sd, "/tmp");
  for (let i = 0; i + 32 <= dir.length; i += 32) {
    const name = dir.subarray(i + 4, i + 4 + dir[i]).toString("latin1");
    if (/^a[0-9A-F]{5}$/.test(name) && !reserved.includes(name)) {
      throw new Error(`spool directory left behind: ${name}`);
    }
  }
  for (const name of reserved) {
    if (readFile(m.ch.sd, `/tmp/${name}`).toString() !== "keep existing temporary path") {
      throw new Error(`pre-existing path changed: ${name}`);
    }
  }
  console.log(`t05asm-stream: PASS (${fs.statSync(large).size} source bytes, ${steps} steps)`);
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
