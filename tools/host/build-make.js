#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "../..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile, statFile } = require("./hd6fs-read.js");

const work = fs.mkdtempSync(path.join(root, "build/make-"));
let completed = false;
let machine;
let image;
try {
  const bootstrap = path.join(work, "make.bootstrap.x65");
  execFileSync(process.execPath, [
    "tools/host/build-c-applet.js", "src/applets/make.c", bootstrap,
  ], { cwd: root, stdio: "pipe" });
  const scripts = {
    "build.cmd": ["cd /tmp", "make", "echo M$?", "echo FIRSTEND", ""],
    "increment.cmd": ["cd /tmp", "make", "echo I$?", "echo INCEND", ""],
    "touch.cmd": ["cd /tmp", "touch /include/errno.h", "make", "echo T$?", "echo TOUCHEND", ""],
    "post.cmd": ["cd /tmp", "make", "echo P$?", "echo POSTEND", ""],
  };
  for (const [name, lines] of Object.entries(scripts)) fs.writeFileSync(path.join(work, name), lines.join("\n"));
  image = path.join(work, "build.img");
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    `bin/make.x65=${bootstrap}`,
    "bin/cpp.x65=build/cpp.x65", "bin/cc816.x65=build/cc816.x65",
    "bin/asm816.x65=build/asm816.x65", "bin/ld816.x65=build/ld816.x65",
    "bin/touch.x65=build/touch.x65",
    "lib/syscall.a65=build/syscall.a65",
    "lib/syscallfar.a65=build/syscallfar.a65",
    "include/errno.h=src/include/errno.h", "include/fcntl.h=src/include/fcntl.h",
    "include/syscalls.h=src/include/syscalls.h", "include/syscalls.inc=src/include/syscalls.inc",
    "src/make.c=src/applets/make.c", "src/grep.c=src/applets/grep.c",
    "src/crt0.asm=src/libc/crt0.asm", "tmp/MAKEFILE=src/MAKEFILE",
    `tmp/build.cmd=${path.join(work, "build.cmd")}`,
    `tmp/increment.cmd=${path.join(work, "increment.cmd")}`,
    `tmp/touch.cmd=${path.join(work, "touch.cmd")}`,
    `tmp/post.cmd=${path.join(work, "post.cmd")}`,
  ], { cwd: root, stdio: "pipe" });
  machine = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  machine.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  let totalSteps = 0;
  function runUntil(marker) {
    const target = Buffer.from(marker);
    let steps = 0;
    while (steps < 3000000000 && !machine.halted && !Buffer.from(machine.uart.console).includes(target)) {
      steps += machine.run(5000000, 5000000);
    }
    totalSteps += steps;
    if (machine.halted || !Buffer.from(machine.uart.console).includes(target)) {
      throw new Error(`native make stopped before ${JSON.stringify(marker)} after ${totalSteps} total steps`);
    }
  }
  function transcript() {
    return Buffer.from(machine.uart.console).toString("latin1");
  }
  function status(name) {
    if (!transcript().includes(`${name}\r\n`)) throw new Error(`missing ${name}: ${transcript().slice(-1500)}`);
  }
  function advanceClock() {
    const clock = 0x0D00;
    const now = (machine.read16(clock) + machine.read16(clock + 2) * 65536) >>> 0;
    const later = (now + 60) >>> 0;
    machine.write16(clock, later & 0xFFFF);
    machine.write16(clock + 2, later >>> 16);
  }
  function stamps() {
    return [statFile(machine.ch.sd, "/tmp/make.x65").mtime, statFile(machine.ch.sd, "/tmp/grep.x65").mtime];
  }
  function runScript(name, marker, expected) {
    machine.uart.inject(Buffer.from(`/tmp/${name}.cmd\n`));
    runUntil(`${marker}\r\n`);
    status(expected);
  }
  machine.reset();
  runScript("build", "FIRSTEND", "M0");
  const clean = stamps();
  const cleanGrep = readFile(machine.ch.sd, "/tmp/grep.x65");
  advanceClock();
  runScript("increment", "INCEND", "I0");
  const incremental = stamps();
  if (incremental[0] !== clean[0] || incremental[1] !== clean[1]) {
    throw new Error(`incremental make rebuilt clean outputs: ${clean} -> ${incremental}`);
  }
  advanceClock();
  runScript("touch", "TOUCHEND", "T0");
  const touched = stamps();
  if (touched[0] <= clean[0] || touched[1] <= clean[1]) {
    throw new Error(`shared-header touch did not rebuild both outputs: ${clean} -> ${touched}`);
  }
  advanceClock();
  runScript("post", "POSTEND", "P0");
  const post = stamps();
  if (post[0] !== touched[0] || post[1] !== touched[1]) {
    throw new Error(`post-touch make rebuilt clean outputs: ${touched} -> ${post}`);
  }
  const make = readFile(machine.ch.sd, "/tmp/make.x65");
  const grep = readFile(machine.ch.sd, "/tmp/grep.x65");
  if (!make.equals(fs.readFileSync(bootstrap))) throw new Error("self-hosted make differs from its bootstrap artifact");
  if (!grep.equals(cleanGrep)) throw new Error("touch rebuilt grep with different bytes");
  fs.writeFileSync(path.join(root, "build/make.x65"), make);
  fs.writeFileSync(path.join(root, "build/grep.x65"), grep);
  completed = true;
  console.log(`build: make self-hosted make (${make.length} bytes) and grep (${grep.length} bytes); clean ${clean}, incremental ${incremental}, touched ${touched}, post-touch ${post}`);
} finally {
  if (machine && image && (!completed || process.env.KEEP === "1")) {
    fs.writeFileSync(image, machine.ch.sd);
    fs.writeFileSync(path.join(work, "console.txt"), Buffer.from(machine.uart.console).toString("latin1"));
  }
  if (!completed || process.env.KEEP === "1") console.error(`build: retained ${work}`);
  if (completed && process.env.KEEP !== "1") fs.rmSync(work, { recursive: true, force: true });
}
