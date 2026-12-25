#!/usr/bin/env node
"use strict";
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile, statFile } = require(path.join(root, "tools/host/hd6fs-read.js"));
const { instrumentStackAudit } = require(path.join(root, "tools/host/stack-audit.js"));

const work = fs.mkdtempSync(path.join(root, "build/t07make-"));
const image = path.join(work, "sd.img");
const files = {
  "tmp/MAKEFILE": "WORD = world\nall: out.txt pipe.txt\nshared.txt: input.txt\n\tcat input.txt > shared.txt\nout.txt: shared.txt\n\tcat shared.txt > out.txt\n\techo $(WORD) >> out.txt\npipe.txt: shared.txt\n\tcat shared.txt | wc > pipe.txt\n",
  "tmp/input.txt": "alpha\n",
  "tmp/clean.cmd": "cd /tmp\nmake\necho C$?\necho CLEANEND\n",
  "tmp/increment.cmd": "cd /tmp\nmake\necho I$?\necho INCEND\n",
  "tmp/touch.cmd": "cd /tmp\ntouch input.txt\nmake\necho T$?\necho TOUCHEND\n",
  "tmp/post.cmd": "cd /tmp\nmake\necho P$?\necho POSTEND\n",
  "tmp/pattern.mk": "%.o65: %.s\n\tasm816 < x.s > x.o65\n",
  "tmp/comment.mk": "# comment\nall:\n",
  "tmp/blank.mk": "\nall:\n",
  "tmp/function.mk": "all:\n\techo $(shell echo wrong)\n",
  "tmp/conditional.mk": "ifeq (1,1)\nall:\n",
  "tmp/auto.mk": "all:\n\techo $@\n",
  "tmp/multi.mk": "one two:\n",
  "tmp/cap.mk": Array.from({ length: 17 }, (_, i) => `t${i}:`).join("\n") + "\n",
  "tmp/fail.mk": "all: fail.txt\nfail.txt:\n\tfalse\n",
  "tmp/grammar.cmd": [
    "cd /tmp",
    "make -f pattern.mk > pattern.out", "echo PAT$?",
    "make -f comment.mk > comment.out", "echo COM$?",
    "make -f blank.mk > blank.out", "echo BL$?",
    "make -f function.mk > function.out", "echo FUN$?",
    "make -f conditional.mk > conditional.out", "echo CON$?",
    "make -f auto.mk > auto.out", "echo AU$?",
    "make -f multi.mk > multi.out", "echo MUL$?",
    "make -f cap.mk > cap.out", "echo CAP$?",
    "make -f absent.mk > io.out", "echo IO$?",
    "make -f fail.mk > fail.out", "echo FAIL$?",
    "echo GRAMMAREND", "",
  ].join("\n"),
};

let machine;
let completed = false;
try {
  for (const [name, data] of Object.entries(files)) fs.writeFileSync(path.join(work, path.basename(name)), data);
  const args = ["tools/host/mksd.py", image, "4096",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/make.x65=build/make.x65", "bin/cat.x65=build/cat.x65", "bin/wc.x65=build/wc.x65",
    "bin/touch.x65=build/touch.x65"];
  for (const name of Object.keys(files)) args.push(`${name}=${path.join(work, path.basename(name))}`);
  execFileSync("python3", args, { cwd: root, stdio: "pipe" });
  machine = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)), { rtcSeconds: 0x12345000 });
  machine.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  const stackReport = instrumentStackAudit(machine);
  machine.reset();
  let totalSteps = 0;
  function transcript() {
    return Buffer.from(machine.uart.console).toString("latin1");
  }
  function runStage(name, marker) {
    const target = Buffer.from(`${marker}\r\n`);
    let steps = 0;
    machine.uart.inject(Buffer.from(`/tmp/${name}.cmd\n`));
    while (steps < 100000000 && !machine.halted && !Buffer.from(machine.uart.console).includes(target)) {
      steps += machine.run(5000000, 5000000);
    }
    totalSteps += steps;
    if (machine.halted || !Buffer.from(machine.uart.console).includes(target)) {
      throw new Error(`${name} did not reach ${marker}: ${transcript().slice(-1200)}`);
    }
  }
  function status(name) {
    if (!transcript().includes(`${name}\r\n`)) throw new Error(`missing status ${name}: ${transcript().slice(-1200)}`);
  }
  function advanceClock() {
    const clock = 0x0D00;
    const now = (machine.read16(clock) + machine.read16(clock + 2) * 65536) >>> 0;
    const later = (now + 60) >>> 0;
    machine.write16(clock, later & 0xFFFF);
    machine.write16(clock + 2, later >>> 16);
  }
  function stamps() {
    return [statFile(machine.ch.sd, "/tmp/out.txt").mtime, statFile(machine.ch.sd, "/tmp/pipe.txt").mtime];
  }
  runStage("clean", "CLEANEND");
  status("C0");
  const clean = stamps();
  const cleanOut = readFile(machine.ch.sd, "/tmp/out.txt").toString("latin1");
  if (!cleanOut.includes("alpha") || !cleanOut.includes("world")) throw new Error("clean output content is wrong");
  if (statFile(machine.ch.sd, "/tmp/pipe.txt").size === 0) throw new Error("pipe recipe produced no output");
  advanceClock();
  runStage("increment", "INCEND");
  status("I0");
  const incremental = stamps();
  if (incremental[0] !== clean[0] || incremental[1] !== clean[1]) throw new Error("clean incremental pass rebuilt an output");
  advanceClock();
  runStage("touch", "TOUCHEND");
  status("T0");
  const touched = stamps();
  if (touched[0] <= clean[0] || touched[1] <= clean[1]) throw new Error("touched prerequisite did not rebuild both outputs");
  if (readFile(machine.ch.sd, "/tmp/input.txt").toString("latin1") !== "alpha\n") throw new Error("touch changed prerequisite content");
  const touchedOut = readFile(machine.ch.sd, "/tmp/out.txt").toString("latin1");
  if (!touchedOut.includes("alpha") || !touchedOut.includes("world")) throw new Error("rebuild did not refresh output content");
  advanceClock();
  runStage("post", "POSTEND");
  status("P0");
  const post = stamps();
  if (post[0] !== touched[0] || post[1] !== touched[1]) throw new Error("post-touch incremental pass rebuilt an output");
  runStage("grammar", "GRAMMAREND");
  for (const expected of ["PAT1", "COM1", "BL1", "FUN1", "CON1", "AU1", "MUL1", "CAP2", "IO3", "FAIL1"]) status(expected);
  for (const name of ["pattern", "comment", "blank", "function", "conditional", "auto", "multi", "cap", "io", "fail"]) {
    if (statFile(machine.ch.sd, `/tmp/${name}.out`).size !== 0) throw new Error(`${name} diagnostic leaked to stdout`);
  }
  for (const diagnostic of ["make: patterns unsupported", "make: variable syntax error", "make: rule capacity exceeded", "make: makefile open I/O error", "make: fail.txt: recipe exit 1"]) {
    if (!transcript().includes(diagnostic)) throw new Error(`missing diagnostic ${diagnostic}`);
  }
  const got = Buffer.from(machine.uart.console);
  if (process.env.T07_CAPTURE === "1") {
    fs.writeFileSync("/tmp/t07make.console.txt", got);
  } else {
    const want = fs.readFileSync(path.join(__dirname, "golden/t07make.console.txt"));
    if (!got.equals(want)) throw new Error(`console differs from golden: got ${got.length} bytes, want ${want.length}`);
  }
  const stacks = stackReport().filter(entry => entry.sp !== 0xFFFF);
  for (const entry of stacks) {
    if (entry.margin < 0) throw new Error(`stack slot ${entry.slot} overflowed by ${-entry.margin} bytes`);
  }
  const worst = stacks.reduce((a, b) => a.margin < b.margin ? a : b);
  completed = true;
  console.log(`t07make: PASS (clean/incremental/touch/post-touch, pipes, grammar, exits 1/2/3, fd 2, worst stack margin ${worst.margin} bytes in slot ${worst.slot}, ${totalSteps} steps)`);
} finally {
  if (machine && !completed) {
    fs.writeFileSync(image, machine.ch.sd);
    fs.writeFileSync(path.join(work, "console.txt"), Buffer.from(machine.uart.console).toString("latin1"));
    console.error(`t07make: retained ${work}`);
  }
  if (completed || !machine) fs.rmSync(work, { recursive: true, force: true });
}
