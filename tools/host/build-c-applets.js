#!/usr/bin/env node
"use strict";

// Single-boot on-target builder for lib/syscall.a65, lib/syscallfar.a65 and
// the C applets. syscallfar.a65 is the same four modules preprocessed with
// -D__FAR_CALLS (farcalls.inc: rtl returns, .farcalls tag, +1 stack-argument
// offsets) so far-call images can link the C library; near archives remain
// for -n-pinned test pipelines.
//
// D218: cc816's default call ABI is far (JSL/RTL), so applets use the far
// convention, far crt0 (-D__FAR_CALLS) and /lib/syscallfar.a65 by default.
// D232: the cc816c WIP compiler binary itself uses -n and the near crt0 /
// /lib/syscall.a65 to fit the $C000 gate. Its input programs still default
// to far JSL/RTL unless their own command line selects -n.
//
// Replaces the per-applet emulator boots of build-c-applet.js plus the
// separate build-syscall.js boot: all stale artifacts are produced in ONE
// emulator session (syscall library first, then crt0, then each applet),
// because every on-target compile previously paid a full kernel boot.
//
// Every artifact is content-hash cached via build-cache.js (keyed on the
// sources, headers, crt0, the syscall key and the toolchain .x65 bytes).
// A fully warm cache needs no emulator boot at all.
//
// Usage: node tools/host/build-c-applets.js name=src.c [name=src.c ...]
// Requires the host stage first: build/kernel.bin, build/sh.x65,
// build/cc816.x65, build/asm816.x65, build/cpp.x65, build/ld816.x65 and
// build/ar.x65 (ar only when the syscall library is stale).
// Env: APPLET_BUILD_MAX_STEPS (default 3000000000), KEEP=1 keeps the work
// directory for debugging.

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "../..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require("./hd6fs-read.js");
const cache = require("./build-cache.js");

const BUILD_VERSION = "on-target-2";
const maxSteps = Number(process.env.APPLET_BUILD_MAX_STEPS || 3000000000);

function fail(msg) {
  console.error(`build-c-applets: ${msg}`);
  process.exit(1);
}

const applets = [];
for (const arg of process.argv.slice(2)) {
  const m = arg.match(/^([a-z0-9]+)=(.+)$/);
  if (!m) fail(`bad argument '${arg}' (want name=src.c)`);
  applets.push({ name: m[1], src: m[2], near: m[1] === "cc816c" });
}
if (!applets.length) fail("no applets given");

const toolchain = ["build/sh.x65", "build/cc816.x65", "build/asm816.x65",
  "build/cpp.x65", "build/ld816.x65", "build/kernel.bin"];
for (const f of toolchain) {
  if (!fs.existsSync(path.join(root, f))) fail(`missing ${f}; run the host stage first`);
}

// ---- syscall number guard (ported from build-syscall.js) ----------------
const syscallInclude = fs.readFileSync(path.join(root, "src/include/syscalls.inc"), "latin1");
const syscallNumbers = new Map();
for (const match of syscallInclude.matchAll(/^([A-Z][A-Z0-9_]*)\s*=\s*(\d+)$/gm)) {
  syscallNumbers.set(match[1], Number(match[2]));
}
const requiredSyscalls = [
  ["PROC_NEW", 0], ["PROC_WAIT", 2], ["PROC_EXIT", 4], ["PROC_YIELD", 6],
  ["PROC_SLEEP", 8], ["PROC_RFORK", 10], ["PROC_GETPID", 12],
  ["IPC_RENDZ", 20], ["IPC_NOTE", 22],
  ["MEM_SBRK", 40], ["MEM_SHRINK", 42], ["MEM_INFO", 44],
  ["PROC_STAT", 48], ["MEM_SBRKB", 50], ["MEM_SHRINKB", 52],
  ["MEM_FREAD", 54], ["MEM_FWRITE", 56],
  ["IO_OPEN", 60], ["IO_CLOSE", 62], ["IO_READ", 64], ["IO_WRITE", 66],
  ["IO_SEEK", 68], ["IO_CTL", 70], ["IO_DUP", 72], ["IO_PIPE", 74],
  ["IO_CHDIR", 76], ["IO_GETWD", 78],
];
for (const [name, number] of requiredSyscalls) {
  if (syscallNumbers.get(name) !== number) {
    fail(`syscall include mismatch: ${name} != ${number}`);
  }
}

// ---- cache keys ----------------------------------------------------------
const syscallInputs = ["src/libc/sysio.asm", "src/libc/syspath.asm",
  "src/libc/sysdir.asm", "src/libc/sysproc.asm", "src/include/syscalls.inc",
  "src/include/farcalls.inc",
  "build/asm816.x65", "build/cpp.x65", "build/ar.x65"];
for (const f of syscallInputs) {
  if (!fs.existsSync(path.join(root, f))) fail(`missing ${f}; run the host stage first`);
}
const syscallKey = cache.hashInputs(syscallInputs, [BUILD_VERSION, "syscall"]);

const appletCommon = ["src/libc/crt0.asm", "src/include/errno.h",
  "src/include/fcntl.h", "src/include/heap.h", "src/include/heap.c",
  "src/include/buf.h", "src/include/buf.c", "src/include/syscalls.h",
  "src/include/syscalls.inc", "build/cc816.x65", "build/asm816.x65",
  "build/cpp.x65", "build/ld816.x65"];

// ---- cache lookup --------------------------------------------------------
let syscallData = cache.load(syscallKey, ["syscall.a65", "syscallfar.a65"]);
const syscallBuilt = !syscallData;
if (syscallData) {
  fs.writeFileSync(path.join(root, "build/syscall.a65"), syscallData["syscall.a65"]);
  fs.writeFileSync(path.join(root, "build/syscallfar.a65"), syscallData["syscallfar.a65"]);
}
const todo = [];
for (const a of applets) {
  a.key = cache.hashInputs([a.src, ...appletCommon],
    [BUILD_VERSION, a.near ? "near" : "far", syscallKey]);
  const hit = cache.load(a.key, [`${a.name}.x65`]);
  if (hit) {
    fs.writeFileSync(path.join(root, `build/${a.name}.x65`), hit[`${a.name}.x65`]);
    a.cached = true;
  } else {
    todo.push(a);
  }
}

const summary = applets.map(a => `${a.name}:${a.cached ? "cache" : "build"}`).join(" ");
if (syscallData && !todo.length) {
  console.log(`build: on-target cache warm (syscall.a65 + ${summary}); no emulator boot`);
  process.exit(0);
}

// ---- one emulator boot for everything stale ------------------------------
const work = fs.mkdtempSync(path.join(root, "build/c-applets-"));
try {
  const lines = [];
  const expect = [];
  const pack = [
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/cc816.x65=build/cc816.x65", "bin/asm816.x65=build/asm816.x65",
    "bin/cpp.x65=build/cpp.x65", "bin/ld816.x65=build/ld816.x65",
    "src/crt0.asm=src/libc/crt0.asm",
    "include/errno.h=src/include/errno.h", "include/fcntl.h=src/include/fcntl.h",
    "include/heap.h=src/include/heap.h", "include/heap.c=src/include/heap.c",
    "include/buf.h=src/include/buf.h", "include/buf.c=src/include/buf.c",
    "include/syscalls.h=src/include/syscalls.h",
    "include/syscalls.inc=src/include/syscalls.inc",
    "include/farcalls.inc=src/include/farcalls.inc",
  ];

  if (!syscallData) {
    pack.push("bin/ar.x65=build/ar.x65",
      "tmp/i.asm=src/libc/sysio.asm", "tmp/p.asm=src/libc/syspath.asm",
      "tmp/d.asm=src/libc/sysdir.asm", "tmp/r.asm=src/libc/sysproc.asm");
    lines.push("cd /tmp",
      "if cpp -x asm -I /include -o i.i i.asm {asm816 < i.i > i.o;}", "echo I$?",
      "if cpp -x asm -I /include -o p.i p.asm {asm816 < p.i > p.o;}", "echo P$?",
      "if cpp -x asm -I /include -o d.i d.asm {asm816 < d.i > d.o;}", "echo D$?",
      "if cpp -x asm -I /include -o r.i r.asm {asm816 < r.i > r.o;}", "echo R$?",
      "cpp -x asm -D__FAR_CALLS -I /include -o i.f i.asm", "echo IF$?",
      "asm816 < i.f > i.far", "echo IG$?",
      "cpp -x asm -D__FAR_CALLS -I /include -o p.f p.asm", "echo PF$?",
      "asm816 < p.f > p.far", "echo PG$?",
      "cpp -x asm -D__FAR_CALLS -I /include -o d.f d.asm", "echo DF$?",
      "asm816 < d.f > d.far", "echo DG$?",
      "cpp -x asm -D__FAR_CALLS -I /include -o r.f r.asm", "echo RF$?",
      "asm816 < r.f > r.far", "echo RG$?",
      "cd /tmp", "echo C$?",
      "ar c /lib/syscall.a65 i.o p.o d.o r.o", "echo A$?",
      "ar c /lib/syscallfar.a65 i.far p.far d.far r.far", "echo AF$?");
    expect.push("I0", "P0", "D0", "R0",
      "IF0", "IG0", "PF0", "PG0", "DF0", "DG0", "RF0", "RG0", "C0", "A0", "AF0");
  } else {
    pack.push("lib/syscall.a65=build/syscall.a65",
      "lib/syscallfar.a65=build/syscallfar.a65");
  }

  // Assemble both crt0 variants once per boot for the per-applet call mode.
  lines.push("cd /tmp",
    "cpp -x asm -D__FAR_CALLS -I /include -o c.s /src/crt0.asm",
    "asm816 < c.s > c.o", "echo Y$?",
    "cpp -x asm -I /include -o n.s /src/crt0.asm",
    "asm816 < n.s > n.o", "echo N$?");
  expect.push("Y0", "N0");

  for (const a of todo) {
    const compile = a.near ? "cc816 -n < /tmp/i.i > /tmp/i.s"
      : "cc816 < /tmp/i.i > /tmp/i.s";
    const crt0 = a.near ? "/tmp/n.o" : "/tmp/c.o";
    const library = a.near ? "/lib/syscall.a65" : "/lib/syscallfar.a65";
    pack.push(`src/${a.name}.c=${a.src}`);
    lines.push(`cpp -x c -I /include -o /tmp/i.i /src/${a.name}.c`, `echo P${a.name}$?`,
      compile, `echo C${a.name}$?`,
      "asm816 < /tmp/i.s > /tmp/i.o", `echo A${a.name}$?`,
      `ld816 ${crt0} /tmp/i.o ${library} > /tmp/${a.name}.x65`, `echo L${a.name}$?`);
    expect.push(`P${a.name}0`, `C${a.name}0`, `A${a.name}0`, `L${a.name}0`);
  }
  lines.push("echo CBUILDEND", "");

  const cmd = path.join(work, "build.cmd");
  const image = path.join(work, "build.img");
  for (const l of lines) {
    if (l.length > 61) {
      fail(`command line exceeds the shell's 61-byte direct-page limit: '${l}'`);
    }
  }
  fs.writeFileSync(cmd, lines.join("\n"));
  pack.push(`tmp/build.cmd=${cmd}`);
  execFileSync("python3", ["tools/host/mksd.py", image, "8192", ...pack],
    { cwd: root, stdio: "pipe" });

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
  for (const result of [...expect, "CBUILDEND"]) {
    pos = transcript.indexOf(`\r\n${result}\r\n`, pos);
    if (pos < 0 || m.halted) {
      throw new Error(`on-target build failed at '${result}': ${transcript.slice(-1500)}`);
    }
    pos += result.length + 2;
  }

  if (!syscallData) {
    syscallData = { "syscall.a65": readFile(m.ch.sd, "/lib/syscall.a65"),
      "syscallfar.a65": readFile(m.ch.sd, "/lib/syscallfar.a65") };
    cache.store(syscallKey, syscallData);
    fs.writeFileSync(path.join(root, "build/syscall.a65"), syscallData["syscall.a65"]);
    fs.writeFileSync(path.join(root, "build/syscallfar.a65"), syscallData["syscallfar.a65"]);
  }
  for (const a of todo) {
    const data = readFile(m.ch.sd, `/tmp/${a.name}.x65`);
    cache.store(a.key, { [`${a.name}.x65`]: data });
    fs.writeFileSync(path.join(root, `build/${a.name}.x65`), data);
  }
  console.log(`build: on-target single boot (${steps} steps): ${summary}` +
    ` syscall.a65:${syscallBuilt ? "build" : "cache"}`);
} finally {
  if (process.env.KEEP !== "1") fs.rmSync(work, { recursive: true, force: true });
}
