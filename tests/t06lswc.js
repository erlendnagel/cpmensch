#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { statFile } = require(path.join(root, "tools/host/hd6fs-read.js"));
const work = fs.mkdtempSync(path.join(root, "build/test-lswc-"));

try {
  const big = path.join(work, "big");
  const small = path.join(work, "small");
  const cmd = path.join(work, "test.cmd");
  const image = path.join(work, "test.img");
  fs.writeFileSync(big, "x ".repeat(35000) + "\n");
  fs.writeFileSync(small, "red green\r\nlast");
  fs.writeFileSync(cmd, [
    "mkdir /tmp/sub", "ls -l /tmp", "echo LS$?",
    "ls /tmp | wc -l", "echo PIPE$?",
    "touch /tmp/big", "ls -l /tmp/big", "echo STAT$?",
    "ls /tmp/small", "echo FILE$?",
    "ls /missing", "echo MISSING$?",
    "wc /tmp/big", "echo BIG$?",
    "wc -L /tmp/big", "echo LONG$?",
    "wc -Lwc /tmp/small", "echo SMALL$?",
    "wc -l /tmp/big /tmp/small", "echo TOTAL$?",
    "wc /missing", "echo ERROR$?",
    "echo LSWCEND", "",
  ].join("\n"));
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/ls.x65=build/ls.x65", "bin/wc.x65=build/wc.x65",
    "bin/touch.x65=build/touch.x65", "bin/mkdir.x65=build/mkdir.x65",
    `tmp/big=${big}`, `tmp/small=${small}`, `tmp/test.cmd=${cmd}`], { cwd: root, stdio: "pipe" });

  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)),
    { rtcSeconds: 0xf2345678 });
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/test.cmd\n"));
  m.reset();
  let steps = 0;
  while (steps < 500000000 && !m.halted &&
         !Buffer.from(m.uart.console).includes(Buffer.from("LSWCEND\r\n"))) {
    steps += m.run(5000000, 5000000);
  }
  const output = Buffer.from(m.uart.console).toString("latin1");
  const mtime = statFile(m.ch.sd, "/tmp/big").mtime;
  assert(mtime >= 0xf2345678, `unexpected mtime ${mtime}`);
  for (const expected of [
    "rw 70001 0 big\r\n", "rw 15 0 small\r\n", "sub/\r\n", "LS0\r\n",
    "4\r\nPIPE0\r\n",
    `rw 70001 ${mtime} /tmp/big\r\n`, "STAT0\r\n",
    "/tmp/small\r\nFILE0\r\n", "ls: open err\r\nMISSING1\r\n",
    "1 35000 70001 /tmp/big\r\nBIG0\r\n",
    "70000 /tmp/big\r\nLONG0\r\n",
    "3 15 9 /tmp/small\r\nSMALL0\r\n",
    "1 /tmp/big\r\n1 /tmp/small\r\n2 total\r\nTOTAL0\r\n",
    "wc: cannot open /missing\r\nERROR1\r\n", "LSWCEND\r\n",
  ]) {
    assert(output.includes(expected), `missing ${JSON.stringify(expected)}: ${JSON.stringify(output.slice(0, 3000))}`);
  }
  assert(!m.halted, "machine halted");
  console.log(`t06lswc: PASS (${steps} steps)`);
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
