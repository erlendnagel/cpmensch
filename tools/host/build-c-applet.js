#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "../..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require("./hd6fs-read.js");

if (process.argv.length < 4 || process.argv.length > 5 ||
    (process.argv.length === 5 && process.argv[4] !== "--far")) {
  throw new Error("usage: build-c-applet.js <source.c> <output.x65> [--far]");
}
const source = path.resolve(process.argv[2]);
const output = path.resolve(process.argv[3]);
const far = process.argv.length === 5;
const maxSteps = Number(process.env.APPLET_BUILD_MAX_STEPS || 3000000000);
const work = fs.mkdtempSync(path.join(root, "build/c-applet-"));
try {
  const cmd = path.join(work, "build.cmd");
  const image = path.join(work, "build.img");
  fs.writeFileSync(cmd, [
    "cpp -x c -I /include -o /tmp/input.i /src/input.c",
    "echo P$?",
    far ? "cc816 -f < /tmp/input.i > /tmp/input.s" : "cc816 < /tmp/input.i > /tmp/input.s",
    "echo C$?",
    "asm816 < /tmp/input.s > /tmp/input.o65",
    "echo A$?",
    "cpp -x asm -I /include -o /tmp/crt0.s /src/crt0.asm",
    "asm816 < /tmp/crt0.s > /tmp/crt0.o65",
    "echo R$?",
    "ld816 /tmp/crt0.o65 /tmp/input.o65 /lib/syscall.a65 > /o",
    "echo L$?",
    "echo CBUILDEND",
    "",
  ].join("\n"));
  execFileSync("python3", ["tools/host/mksd.py", image, "8192",
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/cc816.x65=build/cc816.x65", "bin/asm816.x65=build/asm816.x65",
    "bin/cpp.x65=build/cpp.x65", "bin/ld816.x65=build/ld816.x65", `src/input.c=${source}`,
    "src/crt0.asm=src/libc/crt0.asm", "lib/syscall.a65=build/syscall.a65",
    "include/errno.h=src/include/errno.h", "include/fcntl.h=src/include/fcntl.h",
    "include/heap.h=src/include/heap.h", "include/heap.c=src/include/heap.c",
    "include/buf.h=src/include/buf.h", "include/buf.c=src/include/buf.c",
    "include/syscalls.h=src/include/syscalls.h", "include/syscalls.inc=src/include/syscalls.inc",
    `tmp/build.cmd=${cmd}`], { cwd: root, stdio: "pipe" });

  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(image)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
  m.uart.inject(Buffer.from("/tmp/build.cmd\n"));
  m.reset();
  let steps = 0;
  while (steps < maxSteps && !m.halted &&
         !Buffer.from(m.uart.console).includes(Buffer.from("CBUILDEND\r\n"))) {
    steps += m.run(5000000, 5000000);
  }
  if (process.env.KEEP === "1") fs.writeFileSync(image, m.ch.sd);
  const transcript = Buffer.from(m.uart.console).toString("latin1");
  let pos = 0;
  for (const result of ["P0", "C0", "A0", "R0", "L0", "CBUILDEND"]) {
    pos = transcript.indexOf(`\r\n${result}\r\n`, pos);
    if (pos < 0 || m.halted) {
      // Compiler and assembler diagnostics go to stdout, i.e. into the redirected file.
      let diag = "";
      const cppDiag = transcript.search(/cpp: /);
      if (cppDiag >= 0) diag += transcript.slice(cppDiag, cppDiag + 300);
      for (const f of ["/tmp/input.i", "/tmp/input.s", "/tmp/input.o65"]) {
        try {
          const t = readFile(m.ch.sd, f).toString("latin1");
          const i = t.search(/cpp: |cc816: |asm816: |syntax or table/);
          if (i >= 0) diag += t.slice(i, i + 300);
        } catch (e) { /* stage never ran */ }
      }
      throw new Error(`target build failed for ${source}: ${transcript.slice(-1500)}\n${diag}`);
    }
    pos += result.length + 2;
  }
  fs.writeFileSync(output, readFile(m.ch.sd, "/o"));
} finally {
  if (process.env.KEEP !== "1") fs.rmSync(work, { recursive: true, force: true });
}
