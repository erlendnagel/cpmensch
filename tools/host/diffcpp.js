#!/usr/bin/env node
/* diffcpp.js — D224 differential harness: src/applets/cpp.c (C port, built
 * on-target as build/cppc.x65) vs the src/applets/cpp.asm oracle
 * (build/cpp.x65), byte-comparing outputs, exit codes and stderr on a
 * shared corpus generated in a temp dir.
 *
 * NOT auto-run by CI (lives in tools/host, not tests/): a full pass takes
 * ~15-20 minutes of emulated time because the cc816-compiled port is slow.
 * Run manually:  node tools/host/diffcpp.js
 * Options:       --build-only   build build/cppc.x65 and exit
 *                --diff-only    skip the build, use existing build/cppc.x65
 *                CASES=a-b      run only cases a..b (default all)
 *
 * The on-target build mirrors tools/host/build-c-applet.js but links three
 * modules (crt0 + cpp.c + cpp_far.asm) against /lib/syscallfar.a65.
 * Corpus constraints (oracle quirks the port intentionally shares):
 *   - no RTC macro names (the oracle defines them at startup and expands
 *     them everywhere, the port defers them — milestone-1 gap)
 *   - no -m (line markers deferred)
 * Shell command lines are limited to 61 chars (sh.asm expbuf cap).
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "../..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));
const { readFile } = require(path.join(root, "tools/host/hd6fs-read.js"));

const args = process.argv.slice(2);
const buildOnly = args.includes("--build-only");
const diffOnly = args.includes("--diff-only");

function boot(pack, scriptLines, doneMark, maxSteps) {
  const work = fs.mkdtempSync(path.join(root, "build/diffcpp-"));
  try {
    for (const l of scriptLines) {
      if (l.length > 61) throw new Error("shell line too long (" + l.length + "): " + l);
    }
    const cmdPath = path.join(work, "run.cmd");
    fs.writeFileSync(cmdPath, scriptLines.join("\n") + "\n");
    const img = path.join(work, "d.img");
    execFileSync("python3", ["tools/host/mksd.py", img, "8192"]
      .concat(pack).concat(["tmp/run.cmd=" + cmdPath]), { cwd: root, stdio: "pipe" });
    const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(img)));
    m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
    m.uart.inject(Buffer.from("/tmp/run.cmd\n"));
    m.reset();
    let steps = 0;
    while (steps < maxSteps && !m.halted &&
           !Buffer.from(m.uart.console).includes(Buffer.from(doneMark + "\r\n"))) {
      steps += m.run(10000000, 10000000);
    }
    return { m, console: Buffer.from(m.uart.console).toString("latin1"), steps, work };
  } catch (e) {
    fs.rmSync(work, { recursive: true, force: true });
    throw e;
  }
}

/* ---------------- phase 1: build build/cppc.x65 on-target ---------------- */
function buildCppc() {
  const script = [
    "cd /tmp",
    "cpp -x c -o cppc.i /src/cpp.c", "echo P$?",
    "cc816 < cppc.i > cppc.s", "echo C$?",
    "asm816 < cppc.s > cppc.o65", "echo A$?",
    "cpp -x asm -D__FAR_CALLS -I /include -o cppf.s /cf.asm", "echo F$?",
    "asm816 < cppf.s > cppf.o65", "echo G$?",
    "cpp -x asm -D__FAR_CALLS -I /include -o crt0.s /src/crt0.asm", "echo R$?",
    "asm816 < crt0.s > crt0.o65", "echo S$?",
    "ld816 crt0.o65 cppc.o65 cppf.o65 /lib/syscallfar.a65 > /o", "echo L$?",
    "echo CBUILDEND", "",
  ];
  const pack = [
    "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
    "bin/cpp.x65=build/cpp.x65", "bin/cc816.x65=build/cc816.x65",
    "bin/asm816.x65=build/asm816.x65", "bin/ld816.x65=build/ld816.x65",
    "src/cpp.c=src/applets/cpp.c",
    "/cf.asm=src/applets/cpp_far.asm",
    "src/crt0.asm=src/libc/crt0.asm",
    "lib/syscallfar.a65=build/syscallfar.a65",
    "include/syscalls.inc=src/include/syscalls.inc",
    "include/farcalls.inc=src/include/farcalls.inc",
  ];
  const r = boot(pack, script, "CBUILDEND", Number(process.env.MAX_STEPS || 3000000000));
  try {
    const ok = ["P0", "C0", "A0", "F0", "G0", "R0", "S0", "L0"]
      .every(t => r.console.includes("\r\n" + t + "\r\n")) && !r.m.halted;
    if (!ok) {
      console.error(r.console.slice(-1200));
      throw new Error("cppc build failed");
    }
    const out = readFile(r.m.ch.sd, "/o");
    fs.writeFileSync(path.join(root, "build/cppc.x65"), out);
    const t = out.readUInt16LE(10), d = out.readUInt16LE(14), b = out.readUInt16LE(18);
    console.log("built build/cppc.x65: tlen=" + t + " dlen=" + d + " blen=" + b +
      " total=" + (t + d + b) + " free@C000=" + (49152 - t - d - b));
  } finally {
    fs.rmSync(r.work, { recursive: true, force: true });
  }
}

/* ---------------- phase 2: differential vs the oracle ---------------- */
const CORPUS = {
  "c1.c": "#define N 4\n#define GREET hello\n#ifdef N\nint x = N;\n#else\nint x = 0;\n#endif\n" +
    "#ifndef GREET\nint y = 1;\n#else\nint y = 2;\n#endif\n        LDA #$0N\nGREET world\n" +
    "/* comment with N inside */\n#define EMPTY\n#ifdef EMPTY\ne\n#endif\n",
  "c2.c": "start\n#include \"h1.h\"\n#include <h2.h>\nend\n",
  "h1.h": "h1 line\n",
  "h2.h": "h2 line\n",
  "c3.c": "start\n#include \"h3.h\"\nend\n",
  "h3.h": "h3 top\n#include \"h4.h\"\nh3 bottom\n",
  "h4.h": "h4 body\n",
  "c4.c": "top\n#include \"nope.h\"\n",
  "c5.c": "l1\n#include \"d1.h\"\n",
  "d1.h": "d1\n#include \"d2.h\"\n",
  "d2.h": "d2\n#include \"d3.h\"\n",
  "d3.h": "d3\n#include \"d4.h\"\n",
  "d4.h": "d4\n#include \"d5.h\"\n",
  "c6.c": "short\n" + "a".repeat(600) + "\n",
  "c7.c": "#define FOO 1\n#define FOO 2\nFOO\n#undef FOO\nFOO\n#ifdef FOO\nbad\n#else\ngood\n#endif\n" +
    "#define BAR\nBAR\n#pragma something\nxFOOx FOO2 _FOO\n",
  "c8.asm": ".define VALUE 7\n        LDA #VALUE\n.ifdef VALUE\n        LDA #1\n%ifdef VALUE\n" +
    "        LDA #2\n%else\n        LDA #3\n%endif\n.include \"h1.h\"\n        NOP\n",
  "c9.txt": "%define G 8\nG\n%ifdef G\ng yes\n%endif\nplain G\n",
  "c10.c": "#define Q 5\r\nQ\r\nplain\r\n",
  "c11.c": "line one\n#error boom\nline two\n",
  "c12.c": "#Define N 4\n",
  "c13.c": "#ifdef FOO\nfoo is FOO\n#else\nno foo\n#endif\n#ifdef BAZ\nbaz is BAZ\n#endif\n",
  "c14.c": "#define M 9\nM\n",
  "c15.c": "#define M 9\nM\n",
  "c16.c": "clobber test\n",
};

// [num, oracleArgs, cppcArgs, outA, outB]  (null outputs = no file compare)
const CASES = [
  [1,  "-x c -o /oa01 /tmp/c1.c",          "-x c -o /ob01 /tmp/c1.c",          "/oa01", "/ob01"],
  [2,  "-x c -I /include -o /oa02 /tmp/c2.c", "-x c -I /include -o /ob02 /tmp/c2.c", "/oa02", "/ob02"],
  [3,  "-x c -o /oa03 /tmp/c3.c",          "-x c -o /ob03 /tmp/c3.c",          "/oa03", "/ob03"],
  [4,  "-x c -o /oa04 /tmp/c4.c",          "-x c -o /ob04 /tmp/c4.c",          "/oa04", "/ob04"],
  [5,  "-x c -o /oa05 /tmp/c5.c",          "-x c -o /ob05 /tmp/c5.c",          "/oa05", "/ob05"],
  [6,  "-x c -o /oa06 /tmp/c6.c",          "-x c -o /ob06 /tmp/c6.c",          "/oa06", "/ob06"],
  [7,  "-x c -o /oa07 /tmp/c7.c",          "-x c -o /ob07 /tmp/c7.c",          "/oa07", "/ob07"],
  [8,  "-x asm -o /oa08 /tmp/c8.asm",      "-x asm -o /ob08 /tmp/c8.asm",      "/oa08", "/ob08"],
  [9,  "-o /oa09 /tmp/c9.txt",             "-o /ob09 /tmp/c9.txt",             "/oa09", "/ob09"],
  [10, "-x c -o /oa10 /tmp/c10.c",         "-x c -o /ob10 /tmp/c10.c",         "/oa10", "/ob10"],
  [11, "-x c -o /oa11 /tmp/cpp.c",         "-x c -o /ob11 /tmp/cpp.c",         "/oa11", "/ob11"],
  [12, "-x asm -D__FAR_CALLS -I /include -o /oa12 /tmp/cf.asm",
      "-x asm -D__FAR_CALLS -I /include -o /ob12 /tmp/cf.asm", "/oa12", "/ob12"],
  [13, "-x c -o /oa13 /tmp/c11.c",         "-x c -o /ob13 /tmp/c11.c",         "/oa13", "/ob13"],
  [14, "-x c -o /oa14 /tmp/c12.c",         "-x c -o /ob14 /tmp/c12.c",         "/oa14", "/ob14"],
  [15, "-x c -DFOO=bar -DBAZ -o /oa15 /tmp/c13.c", "-x c -DFOO=bar -DBAZ -o /ob15 /tmp/c13.c", "/oa15", "/ob15"],
  [16, "-x c -D FOO=bar -U FOO -o /oa16 /tmp/c13.c", "-x c -D FOO=bar -U FOO -o /ob16 /tmp/c13.c", "/oa16", "/ob16"],
  [17, "/tmp/c14.c",                       "/tmp/c15.c",                       "/tmp/c14.i", "/tmp/c15.i"],
  [18, "-x c -o /tmp/c16.c /tmp/c16.c",    "-x c -o /tmp/c16.c /tmp/c16.c",    null, null],
  [19, "-x c -o /oa19 /tmp/nope.c",        "-x c -o /ob19 /tmp/nope.c",        "/oa19", "/ob19"],
  [20, "",                                 "",                                 null, null],
  [21, "-x asm -o /oa21 /tmp/tc",          "-x asm -o /ob21 /tmp/tc",          "/oa21", "/ob21"],
  // D225 additive -o coverage: stdout mode, attached -o<path>, and stdout
  // mode with a mid-stream error (proves diagnostics stay on fd 2 while
  // partial output went to fd 1 — both land on the console, compared
  // byte-exact between oracle and port).
  [22, "-x c -o - /tmp/c1.c",            "-x c -o - /tmp/c1.c",            null, null],
  [23, "-x c -o/tmp/oa23 /tmp/c1.c",     "-x c -o/tmp/ob23 /tmp/c1.c",     "/oa23", "/ob23"],
  [24, "-x c -o - /tmp/c11.c",           "-x c -o - /tmp/c11.c",           null, null],
];

function runDiff() {
  const range = (process.env.CASES || "").split("-").map(Number);
  const selected = range.length === 2 && range[0]
    ? CASES.filter(c => c[0] >= range[0] && c[0] <= range[1]) : CASES;
  const work = fs.mkdtempSync(path.join(root, "build/diffcpp-corpus-"));
  try {
    for (const [name, content] of Object.entries(CORPUS)) {
      fs.writeFileSync(path.join(work, name), content, "latin1");
    }
    const script = ["cd /tmp"];
    for (const [n, oa, ob] of selected) {
      const p = String(n).padStart(2, "0");
      script.push("echo X" + p);
      script.push(("cpp " + oa).trim());
      script.push("echo A" + p + "=$?");
      script.push("echo Y" + p);
      script.push(("cppc " + ob).trim());
      script.push("echo B" + p + "=$?");
      script.push("echo Z" + p);
    }
    script.push("echo ALLDONE", "");
    const pack = [
      "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
      "bin/cpp.x65=build/cpp.x65", "bin/cppc.x65=build/cppc.x65",
      "include/h2.h=" + path.join(work, "h2.h"),
      "include/syscalls.inc=src/include/syscalls.inc",
      "include/farcalls.inc=src/include/farcalls.inc",
      "tmp/cpp.c=src/applets/cpp.c",
      "tmp/cf.asm=src/applets/cpp_far.asm",
      "tmp/tc=tests/input/t05cpp.c",
      "tmp/h=tests/input/t05cpp.h",
    ];
    for (const name of Object.keys(CORPUS)) {
      if (name !== "h2.h") pack.push("tmp/" + name + "=" + path.join(work, name));
    }
    const r = boot(pack, script, "ALLDONE", Number(process.env.MAX_STEPS || 30000000000));
    try {
      const cons = r.console;
      if (r.m.halted) console.log("WARNING: machine halted");
      if (!cons.includes("ALLDONE")) console.log("WARNING: ALLDONE not reached, steps=" + r.steps);
      const seg = (a, b) => {
        const i = cons.indexOf(a);
        if (i < 0) return null;
        const j = cons.indexOf(b, i + a.length);
        return j < 0 ? null : cons.slice(i + a.length, j);
      };
      const code = (mark) => {
        const i = cons.indexOf(mark);
        if (i < 0) return null;
        const mm = /^(\d+)/.exec(cons.slice(i + mark.length));
        return mm ? parseInt(mm[1], 10) : null;
      };
      const readSD = (p) => { try { return readFile(r.m.ch.sd, p); } catch (e) { return null; } };
      let pass = 0, fail = 0;
      for (const [n, , , outA, outB] of selected) {
        const p = String(n).padStart(2, "0");
        const segA = seg("X" + p + "\r\n", "A" + p + "=");
        const segB = seg("Y" + p + "\r\n", "B" + p + "=");
        const ea = code("A" + p + "="), eb = code("B" + p + "=");
        const problems = [];
        if (segA === null || segB === null) problems.push("markers missing");
        else if (segA !== segB) problems.push("stderr differs: A=" + JSON.stringify(segA) + " B=" + JSON.stringify(segB));
        if (ea !== eb) problems.push("exit differs: A=" + ea + " B=" + eb);
        if (outA) {
          const fa = readSD(outA), fb = readSD(outB);
          if (fa === null || fb === null) {
            if (fa !== fb) problems.push("output presence differs");
          } else if (!fa.equals(fb)) {
            let d = 0;
            while (d < Math.min(fa.length, fb.length) && fa[d] === fb[d]) d++;
            problems.push("output differs at byte " + d + " (lenA=" + fa.length + " lenB=" + fb.length + ")");
          }
        }
        if (problems.length === 0) { pass++; console.log("case " + p + " PASS (exit=" + ea + ")"); }
        else { fail++; console.log("case " + p + " FAIL: " + problems.join(" | ")); }
      }
      console.log("TOTAL: " + pass + " pass, " + fail + " fail");
      if (fail > 0) process.exitCode = 1;
    } finally {
      fs.rmSync(r.work, { recursive: true, force: true });
    }
  } finally {
    fs.rmSync(work, { recursive: true, force: true });
  }
}

if (!diffOnly) buildCppc();
if (!buildOnly) runDiff();
