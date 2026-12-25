#!/usr/bin/env node
"use strict";
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile, statFile } = require(path.join(root, "tools/host/hd6fs-read.js"));
const { instrumentStackAudit } = require(path.join(root, "tools/host/stack-audit.js"));

const work = fs.mkdtempSync(path.join(root, "build/t07touch-"));
const image = path.join(work, "sd.img");
const files = {
  "existing.txt": "abc\n",
  "empty.txt": "",
  "first.cmd": "cd /tmp\ntouch existing.txt\necho A$?\ntouch empty.txt\necho B$?\ntouch new.txt\necho C$?\ntouch\necho U$?\ntouch missing-dir/file\necho E$?\necho FIRSTEND\n",
  "second.cmd": "cd /tmp\ntouch existing.txt\necho D$?\necho SECONDEND\n",
};
let machine;
let completed = false;
try {
  for (const [name, data] of Object.entries(files)) fs.writeFileSync(path.join(work, name), data);
  const args = ["tools/host/mksd.py", image, "4096",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65", "bin/touch.x65=build/touch.x65"];
  for (const name of Object.keys(files)) args.push(`tmp/${name}=${path.join(work, name)}`);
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
    while (steps < 50000000 && !machine.halted && !Buffer.from(machine.uart.console).includes(target)) {
      steps += machine.run(5000000, 5000000);
    }
    totalSteps += steps;
    if (machine.halted || !Buffer.from(machine.uart.console).includes(target)) {
      throw new Error(`${name} did not reach ${marker}: ${transcript().slice(-1000)}`);
    }
  }
  function status(name) {
    if (!transcript().includes(`${name}\r\n`)) throw new Error(`missing status ${name}: ${transcript().slice(-1000)}`);
  }
  runStage("first", "FIRSTEND");
  for (const expected of ["A0", "B0", "C0", "U1", "E3"]) status(expected);
  if (readFile(machine.ch.sd, "/tmp/existing.txt").toString("latin1") !== "abc\n") throw new Error("touch changed existing content");
  if (statFile(machine.ch.sd, "/tmp/empty.txt").size !== 0) throw new Error("touch changed empty file size");
  if (statFile(machine.ch.sd, "/tmp/new.txt").size !== 0) throw new Error("touch did not create an empty file");
  const first = statFile(machine.ch.sd, "/tmp/existing.txt").mtime;
  if (first === 0 || statFile(machine.ch.sd, "/tmp/empty.txt").mtime === 0 || statFile(machine.ch.sd, "/tmp/new.txt").mtime === 0) {
    throw new Error("touch did not stamp every file");
  }
  const clock = 0x0D00;
  const now = (machine.read16(clock) + machine.read16(clock + 2) * 65536) >>> 0;
  const later = (now + 60) >>> 0;
  machine.write16(clock, later & 0xFFFF);
  machine.write16(clock + 2, later >>> 16);
  runStage("second", "SECONDEND");
  status("D0");
  if (statFile(machine.ch.sd, "/tmp/existing.txt").mtime <= first) throw new Error("second touch did not advance mtime");
  if (readFile(machine.ch.sd, "/tmp/existing.txt").toString("latin1") !== "abc\n") throw new Error("second touch changed content");
  for (const diagnostic of ["usage: touch file", "touch: I/O error"]) {
    if (!transcript().includes(diagnostic)) throw new Error(`missing diagnostic ${diagnostic}`);
  }
  const stacks = stackReport().filter(entry => entry.sp !== 0xFFFF);
  for (const entry of stacks) {
    if (entry.margin < 0) throw new Error(`stack slot ${entry.slot} overflowed by ${-entry.margin} bytes`);
  }
  const worst = stacks.reduce((a, b) => a.margin < b.margin ? a : b);
  const got = Buffer.from(machine.uart.console);
  if (process.env.T07_TOUCH_CAPTURE === "1") {
    fs.writeFileSync("/tmp/t07touch.console.txt", got);
  } else {
    const want = fs.readFileSync(path.join(__dirname, "golden/t07touch.console.txt"));
    if (!got.equals(want)) throw new Error(`console differs from golden: got ${got.length} bytes, want ${want.length}`);
  }
  completed = true;
  console.log(`t07touch: PASS (content preserved, empty/new files, RTC advance, exits 1/3, fd 2, worst stack margin ${worst.margin} bytes in slot ${worst.slot}, ${totalSteps} steps)`);
} finally {
  if (machine && !completed) {
    fs.writeFileSync(image, machine.ch.sd);
    fs.writeFileSync(path.join(work, "console.txt"), Buffer.from(machine.uart.console).toString("latin1"));
    console.error(`t07touch: retained ${work}`);
  }
  if (completed || !machine) fs.rmSync(work, { recursive: true, force: true });
}
