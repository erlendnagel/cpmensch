#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require(path.join(root, "tools/host/hd6fs-read.js"));
const work = fs.mkdtempSync(path.join(root, "build/test-ed-"));

try {
  const files = {
    "first": ["a", "alpha", "bravo", "charlie", ".", "2", "s/av/ZZ/", "n",
      "w /tmp/out", "q", ""].join("\n"),
    "second": ["2", "n", "d", "1", "i", "zero", ".", "w", "q", ""].join("\n"),
    "failure": ["a", "kept", ".", "w /missing/out", "q", "p", "q", "Q", ""].join("\n"),
    "full": ["a", ...Array(512).fill("x"), "extra", ".", "1", "s/x/y/",
      "w /tmp/full", "q", ""].join("\n"),
    "long": ["a", "z".repeat(128), "v".repeat(127), "ok", ".", "w /tmp/long", "q", ""].join("\n"),
    "longfile": "first\n" + "v".repeat(127) + "\n" + "z".repeat(128) + "\nlast\n" + "y".repeat(128),
    "loadlong": ["=", "$", "=", "-", "p", "f", "q", "Q", ""].join("\n"),
    "nav": ["=", "$", "+", "-", "f", "a", "one", "two", "three", ".",
      "=", "$", "+", "-", "=", "-", "-", "=", "+", "=", "f", "d", "f", "Q", ""].join("\n"),
    "save": ["f", "a", "changed", ".", "w /missing/out", "f", "w",
      "w /tmp/newname", "f", "w /missing/" + "x".repeat(118), "f",
      "w " + "x".repeat(128), "f",
      "x".repeat(140), "f", "q", ""].join("\n"),
    "big": "x\n".repeat(513),
    "overflow": "q\nQ\n",
    "new": ["a", "new line", ".", "w", "q", ""].join("\n"),
    "reopen": "f\np\nq\n",
    "empty": "q\n",
    "bigedit": ["1", "500", "a", ...Array(12).fill("x"), "extra", ".", "d",
      "a", "y", ".", "p", "Q", ""].join("\n"),
    "pool": ["a", ...Array(80).fill("p".repeat(127)), "p".repeat(80), "x",
      ".", "p", "Q", ""].join("\n"),
  };
  const inputs = [];
  for (const [name, content] of Object.entries(files)) {
    const file = path.join(work, name);
    fs.writeFileSync(file, content);
    inputs.push(`tmp/in-${name}=${file}`);
  }
  const cmd = path.join(work, "test.cmd");
  fs.writeFileSync(cmd, [
    "echo FIRST", "ed < /tmp/in-first", "echo F$?",
    "echo SECOND", "ed /tmp/out < /tmp/in-second", "echo S$?",
    "echo FAILURE", "ed < /tmp/in-failure", "echo E$?",
    "echo FULL", "ed < /tmp/in-full", "echo M$?",
    "echo LONG", "ed < /tmp/in-long", "echo T$?",
    "echo LOADLONG", "ed /tmp/in-longfile < /tmp/in-loadlong", "echo L$?",
    "echo NAV", "ed < /tmp/in-nav", "echo V$?",
    "echo SAVE", "ed /tmp/savefile < /tmp/in-save", "echo W$?",
    "echo OVERFLOW", "ed /tmp/in-big < /tmp/in-overflow", "echo O$?",
    "echo NEW", "ed /new.txt < /tmp/in-new", "echo N$?",
    "echo REOPEN", "ed /new.txt < /tmp/in-reopen", "echo R$?",
    "echo EMPTY", "ed /empty.txt < /tmp/in-empty", "echo Z$?",
    "echo BIGEDIT", "ed /edbig.txt < /tmp/in-bigedit", "echo G$?",
    "echo POOL", "ed < /tmp/in-pool", "echo P$?",
    "echo EDEND", "",
  ].join("\n"));
  const image = path.join(work, "test.img");
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/ed.x65=build/ed.x65", "/edbig.txt=tests/input/edbig.txt", `tmp/test.cmd=${cmd}`, ...inputs],
  { cwd: root, stdio: "pipe" });

  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/test.cmd\n"));
  m.reset();
  let steps = 0;
  const marker = Buffer.from("EDEND\r\n");
  while (steps < 120000000 && !m.halted &&
         !Buffer.from(m.uart.console).includes(marker)) {
    steps += m.run(1000000, 1000000);
  }
  const transcript = Buffer.from(m.uart.console).toString("latin1");
  const status = (name, lines, current, modified, pool) =>
    [`file: ${name}`, `lines: ${lines}`, `current: ${current}`,
      `status: ${modified ? "modified" : "unmodified"}`, `pool: ${pool} bytes`];
  const expected = [
    "FIRST", "bravo", "brZZo", "2\tbrZZo", "20", "F0",
    "SECOND", "20", "brZZo", "2\tbrZZo", "alpha", "19", "S0",
    "FAILURE", "?write", "?unsaved", "kept", "?unsaved", "E0",
    "FULL", "?mem", "x", "y", "1024", "M0",
    "LONG", "?line too long", "131", "T0",
    "LOADLONG", "396", "?line too long", "3", "last", "3", "v".repeat(127),
    "v".repeat(127), ...status("/tmp/in-longfile", 3, 2, true, 136), "?unsaved", "L0",
    "NAV", "0", "?range", "?range", "?range", ...status("(none)", 0, 0, false, 0),
    "3", "three", "?range", "two", "2", "one", "?range", "1", "two", "2",
    ...status("(none)", 3, 2, true, 11), ...status("(none)", 2, 2, true, 11), "V0",
    "SAVE", ...status("/tmp/savefile", 0, 0, false, 0), "?write",
    ...status("/tmp/savefile", 1, 1, true, 7), "8", "8",
    ...status("/tmp/newname", 1, 1, false, 7), "?write",
    ...status("/tmp/newname", 1, 1, false, 7), "?filename too long",
    ...status("/tmp/newname", 1, 1, false, 7), "?line too long",
    ...status("/tmp/newname", 1, 1, false, 7), "W0",
    "OVERFLOW", "?mem", "?unsaved", "O0",
    "NEW", "9", "N0", "REOPEN", "9", ...status("/new.txt", 1, 1, false, 8),
    "new line", "R0", "EMPTY", "Z0",
    "BIGEDIT", "9750", "001 Dawn is calm.", "500 Stars appear.", "?mem", "y", "G0",
    "POOL", "?mem", "p".repeat(80), "P0", "EDEND", "",
  ].join("\r\n");
  assert(!m.halted && transcript.includes(expected), `editor output: ${JSON.stringify(transcript)}`);
  assert.strictEqual(readFile(m.ch.sd, "/tmp/out").toString(), "zero\nalpha\ncharlie\n");
  assert.strictEqual(readFile(m.ch.sd, "/tmp/full").toString(), "y\n" + "x\n".repeat(511));
  assert.strictEqual(readFile(m.ch.sd, "/tmp/long").toString(), "v".repeat(127) + "\nok\n");
  assert.strictEqual(readFile(m.ch.sd, "/tmp/savefile").toString(), "changed\n");
  assert.strictEqual(readFile(m.ch.sd, "/tmp/newname").toString(), "changed\n");
  assert.strictEqual(readFile(m.ch.sd, "/tmp/in-longfile").toString(), files.longfile);
  assert.strictEqual(readFile(m.ch.sd, "/tmp/in-big").toString(), "x\n".repeat(513));
  assert.strictEqual(readFile(m.ch.sd, "/new.txt").toString(), "new line\n");
  assert.throws(() => readFile(m.ch.sd, "/empty.txt"), /missing empty\.txt/);

  const interactive = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  interactive.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  interactive.reset();
  interactive.uart.inject(Buffer.from("ed\n"));
  interactive.run(2000000, 2000000);
  interactive.uart.inject(Buffer.from("a"));
  interactive.run(2000000, 2000000);
  interactive.uart.inject(Buffer.from("\rhelx\x7flo\r"));
  interactive.run(2000000, 2000000);
  interactive.uart.inject(Buffer.from(".\r\np\rQ\recho INTERACTIVEEND\n"));
  interactive.run(5000000, 5000000);
  const session = Buffer.from(interactive.uart.console).toString("latin1");
  assert(!interactive.halted && !session.includes("?") &&
    session.includes("a\r\nhelx\b \blo\r\n.\r\np\r\nhello\r\nQ\r\n") &&
    session.includes("INTERACTIVEEND\r\n"),
  `interactive editor output: ${JSON.stringify(session)}`);
  console.log(`t06ed: PASS (native editor, stack I/O, persistence and limits, ${steps} steps)`);
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
