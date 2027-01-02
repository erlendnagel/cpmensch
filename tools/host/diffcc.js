#!/usr/bin/env node
/* diffcc.js — D228-D232 behavioral differential harness: src/applets/cc816.c
 * (C port vertical slice, built on-target as build/cc816c.x65) vs the
 * src/applets/cc816.asm oracle (build/cc816.x65).
 *
 * Parity notion is BEHAVIORAL, not byte-parity of the .s text (the asm
 * oracle's codegen is hand-optimized; see doc/selfhost-c-port.MD section
 * 11): each matrix program is compiled by BOTH compilers, then each
 * output is assembled (asm816), linked (ld816 + far or near crt0) and
 * run; the harness compares the compile exit codes and the run exit
 * codes. Syntax-error cases compare the compile exit codes only.
 *
 * Matrix: Slice A constants/errors, Slice B expressions/control flow/
 * calls, Slice C globals/char/arrays/pointers, and Slice D literals,
 * string pooling, and initializers. Most
 * cases compare both compilers. `sliceOnly` cases cover near `*p = v`,
 * which the oracle intentionally rejects; `cpp: true` routes both sides
 * through the real preprocessor first (including c-probeC-pipeline).
 * Structs and 32-bit long remain deferred. Pool dedup is intentional
 * and therefore uses sliceOnly cases rather than changing oracle goldens.
 *
 * NOT auto-run by CI (lives in tools/host, not tests/). Run manually:
 *   node tools/host/diffcc.js              (build + diff)
 *   node tools/host/diffcc.js --build-only (just build build/cc816c.x65)
 *   node tools/host/diffcc.js --diff-only  (use existing build/cc816c.x65)
 * Cases are chunked across emulator boots (GROUP per boot): the shell
 * loads a whole script into a 4096-byte filebuf, so one boot's script
 * must stay well under 4 KB (D229: 24 cases in one boot truncated
 * mid-script with "sh: not found").
 * Shell command lines are limited to 61 chars (sh.asm expbuf cap); the
 * harness validates every line before packing.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "../..");
const { Machine, loadIncludes } = require(path.join(root, "emu/mensch.js"));

const args = process.argv.slice(2);
const buildOnly = args.includes("--build-only");
const diffOnly = args.includes("--diff-only");

const CASES = [
  { name: "ret42-far", src: "int main(void) { return 42; }\n", flag: "" },
  { name: "multi-far", src: "int aux(void) { return 100; }\nint main(void) { return 7; }\n", flag: "" },
  { name: "fall-far", src: "int main(void) { }\n", flag: "" },
  { name: "ret255-near", src: "int main(void) { return 255; }\n", flag: "-n" },
  { name: "ret1000-far", src: "int main(void) { return 1000; }\n", flag: "" },
  { name: "retmax-far", src: "int main(void) { return 32767; }\n", flag: "" },
  { name: "bad-missing-brace", src: "int main(void) { return 42;\n", flag: "", expectFail: true },
  { name: "bad-missing-semi", src: "int main(void) { return 42 }\n", flag: "", expectFail: true },
  /* Slice B (D229): expressions, control flow, calls */
  { name: "b-precedence", src: "int main(void) { return 2 + 3 * 4; }\n", flag: "" },
  { name: "b-parens", src: "int main(void) { return (2 + 3) * 4; }\n", flag: "" },
  { name: "b-locals-while", src: "int main(void) { int r; int i; r = 0; i = 0; while (i < 4) { r = r + i; i = i + 1; } return r; }\n", flag: "" },
  { name: "b-ifelse", src: "int main(void) { int r; r = 5; if (r > 3) { r = r + 10; } else { r = r - 10; } return r; }\n", flag: "" },
  { name: "b-calls", src: "int add(int a, int b) { return a + b; }\nint main(void) { return add(3, 4) + add(1, 1); }\n", flag: "" },
  { name: "b-calls-near", src: "int add(int a, int b) { return a + b; }\nint main(void) { return add(3, 4) + add(1, 1); }\n", flag: "-n" },
  { name: "b-recur", src: "int fact(int n) { if (n <= 1) return 1; return n * fact(n - 1); }\nint main(void) { return fact(5); }\n", flag: "" },
  { name: "b-for", src: "int main(void) { int r; int i; r = 0; for (i = 0; i < 5; i = i + 1) { r = r + 2; } return r; }\n", flag: "" },
  { name: "b-divmod", src: "int main(void) { return 100 / 7 + 100 % 7; }\n", flag: "" },
  { name: "b-shifts", src: "int main(void) { return (1 << 4) + (64 >> 2); }\n", flag: "" },
  { name: "b-logic", src: "int main(void) { int r; r = 0; if (1 && 2) r = r + 1; if (0 || 3) r = r + 1; if (0 && 1) r = r + 100; return r; }\n", flag: "" },
  { name: "b-bitops", src: "int main(void) { return (7 & 3) + (4 | 1) + (7 ^ 2); }\n", flag: "" },
  { name: "b-unary", src: "int main(void) { int r; r = 10; r = r + -5; if (!0) r = r + 1; return r; }\n", flag: "" },
  { name: "b-while-near", src: "int main(void) { int r; int i; r = 0; i = 0; while (i < 4) { r = r + i; i = i + 1; } return r; }\n", flag: "-n" },
  { name: "b-bad-undecl", src: "int main(void) { return x; }\n", flag: "", expectFail: true },
  { name: "b-bad-expr", src: "int main(void) { return 1 +; }\n", flag: "", expectFail: true },
  { name: "b-comments", src: "int main(void) { /* block */ int r; // line\n r = 3; /* multi\nline */ return r; }\n", flag: "" },
  { name: "b-nested-calls", src: "int f(int a) { return a + 1; }\nint g(int b) { return b * 2; }\nint main(void) { return f(g(3)) + g(f(1)); }\n", flag: "" },
  /* Slice C (D231): globals, char, arrays, and pointers. */
  { name: "c-globals", src: "int g; char c; int a[2]; int main(void) { g = 3; c = 4; a[1] = 5; return g + c + a[1]; }\n", flag: "" },
  { name: "c-global-init", src: "int g = 2; char c = 300; int a[2]; int main(void) { return g + c + a[1]; }\n", flag: "" },
  { name: "c-char-scalar", src: "int main(void) { char c; c = 300; return c; }\n", flag: "" },
  { name: "c-char-param", src: "int f(char c) { return c; } int main(void) { return f(200); }\n", flag: "" },
  { name: "c-char-array", src: "int main(void) { char a[3]; a[1] = 300; return a[1]; }\n", flag: "" },
  { name: "c-nested-subscript", src: "int main(void) { int a[2]; int b[2]; int i; i = 1; a[0] = 5; a[1] = 6; b[1] = 1; return a[b[i]]; }\n", flag: "" },
  { name: "c-pointer-local", src: "int main(void) { int x; int *p; x = 4; p = &x; p[0] = *p + 3; return *p; }\n", flag: "" },
  { name: "c-pointer-global-char", src: "char c; int main(void) { char *p; c = 200; p = &c; p[0] = *p + 1; return *p; }\n", flag: "" },
  { name: "c-pointer-arith", src: "int main(void) { int a[3]; int *p; a[0] = 2; a[1] = 5; a[2] = 7; p = a; p = p + 1; return *p; }\n", flag: "" },
  { name: "c-array-param", src: "int f(int a[]) { return a[1]; } int main(void) { int x[2]; x[1] = 9; return f(x); }\n", flag: "" },
  { name: "c-char-return", src: "char f(void) { return 300; } int main(void) { return f(); }\n", flag: "" },
  { name: "c-near-pointer", src: "int main(void) { int x; int *p; x = 4; p = &x; p[0] = *p + 3; return *p; }\n", flag: "-n" },
  { name: "c-probeC-pipeline", src: "/* pipeline comment */ int g; char c; int main(void) { int x; int *p; g = 2; c = 3; x = 4; p = &x; p[0] = *p + g; return *p + c; }\n", flag: "", cpp: true },
  { name: "c-star-assign-far", src: "int main(void) { int x; int *p; x = 4; p = &x; *p = *p + 3; return *p; }\n", flag: "", cpp: true, sliceOnly: 7 },
  { name: "c-star-assign-near", src: "int main(void) { int x; int *p; x = 4; p = &x; *p = *p + 3; return *p; }\n", flag: "-n", sliceOnly: 7 },
  /* Slice D (D232): literals, pooling, and initializers. */
  { name: "d-string-escapes", src: "int main(void) { char *p; char *q; char *r; p = \"A\\n\"; q = \"\\t\\\"\\\\\"; r = \"\"; return p[0] + p[1] + q[0] + q[1] + q[2] + r[0] + 'A'; }\n", flag: "" },
  { name: "d-string-arrays", src: "char *m = \"A\\nB\"; char a[5] = \"Hi\"; char exact[3] = \"xyz\"; int main(void) { char text[3] = \"a\\t\"; return m[1] + a[1] + a[2] + exact[2] + text[1]; }\n", flag: "" },
  { name: "d-global-array-init", src: "int g = (2 * 3) - 9; int a[3] = {2 * 2, 1 + 4,}; char r[3] = {65, 66, 67}; int main(void) { return g + a[0] + a[1] + a[2] + r[2]; }\n", flag: "" },
  { name: "d-local-array-init", src: "int g = 2; int main(void) { int a[3] = {g + 4, 5,}; char b[3] = {1, 2, 3}; return a[0] + a[1] + a[2] + b[2]; }\n", flag: "" },
  { name: "d-global-address", src: "int x = 42; int *p = &x; int main(void) { return *p; }\n", flag: "" },
  { name: "d-pool-dedup", src: "int main(void) { char *p; char *q; p = \"same\"; q = \"same\"; if (p == q) return 7; return 9; }\n", flag: "", sliceOnly: 7 },
  { name: "d-pool-dedup-near", src: "int main(void) { char *p; char *q; p = \"same\"; q = \"same\"; if (p == q) return 7; return 9; }\n", flag: "-n", sliceOnly: 7 },
  { name: "d-pool-nul-distinct", src: "int main(void) { char *p; char *q; p = \"a\\0b\"; q = \"a\\0c\"; if (p == q) return 9; return 7; }\n", flag: "" },
  { name: "d-bad-string128", src: "int main(void) { char *p; p = \"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\"; return 0; }\n", flag: "", expectFail: true },
  { name: "d-bad-array-string", src: "char a[2] = \"abc\"; int main(void) { return 0; }\n", flag: "", expectFail: true },
  { name: "d-bad-array-excess", src: "int a[2] = {1, 2, 3}; int main(void) { return 0; }\n", flag: "", expectFail: true },
  { name: "d-bad-int-string", src: "int a[2] = \"x\"; int main(void) { return 0; }\n", flag: "", expectFail: true },
  { name: "d-probeD-pipeline", src: "/* pipeline comment */ char *m = \"P\\n\"; int g = (2 * 3) - 9; int a[2] = {4, 5,}; int main(void) { char text[3] = \"o\\t\"; return m[0] + m[1] + g + a[0] + a[1] + text[0] + text[1]; }\n", flag: "", cpp: true },
];

function boot(pack, scriptLines, doneMark, maxSteps) {
  const work = fs.mkdtempSync(path.join(root, "build/diffcc-"));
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

function mark(transcript, letter, k) {
  const re = new RegExp(letter + k + "=(-?\\d+)\\r");
  const m = transcript.match(re);
  return m ? Number(m[1]) : null;
}

function main() {
  if (!diffOnly) {
    execFileSync("node", ["tools/host/build-c-applets.js", "cc816c=src/applets/cc816.c"],
      { cwd: root, stdio: "inherit" });
  }
  if (buildOnly) return;

  /* The shell loads a whole script into a 4096-byte filebuf, so cases are
   * chunked: each boot's script (crt0 setup + GROUP cases) must stay well
   * under 4 KB. D229 hit this at 24 cases in one boot (~10 KB script,
   * truncated mid-case-14 with "sh: not found"). */
  const GROUP = 5;
  let fails = 0;
  let done = 0;
  for (let g0 = 0; g0 < CASES.length; g0 += GROUP) {
    const group = [];
    for (let k = g0; k < Math.min(g0 + GROUP, CASES.length); k++) group.push(k);
    const work = fs.mkdtempSync(path.join(root, "build/diffcc-src-"));
    const pack = [
      "bin/main.x65=build/sh.x65", "bin/sh.x65=build/sh.x65",
      "bin/cc816.x65=build/cc816.x65", "bin/cc816c.x65=build/cc816c.x65",
      "bin/asm816.x65=build/asm816.x65", "bin/ld816.x65=build/ld816.x65",
      "bin/cpp.x65=build/cpp.x65",
      "/crt0.asm=src/libc/crt0.asm",
      "include/syscalls.inc=src/include/syscalls.inc",
      "include/farcalls.inc=src/include/farcalls.inc",
    ];
    const lines = [
      "cpp -x asm -D__FAR_CALLS -I /include -o /tmp/cf.s /crt0.asm",
      "asm816 < /tmp/cf.s > /tmp/cf.o", "echo Y=$?",
      "cpp -x asm -I /include -o /tmp/cn.s /crt0.asm",
      "asm816 < /tmp/cn.s > /tmp/cn.o", "echo Z=$?",
    ];
    for (const k of group) {
      const c = CASES[k];
      const srcPath = path.join(work, "c" + k + ".c");
      fs.writeFileSync(srcPath, c.src);
      pack.push("tmp/c" + k + ".c=" + srcPath);
      const flag = c.flag ? " " + c.flag : "";
      const crt = c.flag === "-n" ? "cn" : "cf";
      const input = c.cpp ? "/tmp/i" + k + ".i" : "/tmp/c" + k + ".c";
      if (c.cpp) {
        lines.push("cpp -x c -I /include -o /tmp/i" + k + ".i /tmp/c" + k + ".c",
          "echo J" + k + "=$?");
      }
      if (c.sliceOnly !== undefined) {
        lines.push(
          "cc816c" + flag + " < " + input + " > /tmp/s" + k + ".s", "echo U" + k + "=$?",
          "asm816 < /tmp/s" + k + ".s > /tmp/s" + k + ".o", "echo V" + k + "=$?",
          "ld816 /tmp/" + crt + ".o /tmp/s" + k + ".o > /bin/w" + k + ".x65", "echo M" + k + "=$?",
          "w" + k, "echo S" + k + "=$?");
        continue;
      }
      if (c.expectFail) {
        lines.push("cc816" + flag + " < " + input + " > /tmp/o" + k + ".s",
          "echo E" + k + "=$?",
          "cc816c" + flag + " < " + input + " > /tmp/s" + k + ".s",
          "echo F" + k + "=$?");
        continue;
      }
      lines.push(
        "cc816" + flag + " < " + input + " > /tmp/o" + k + ".s", "echo P" + k + "=$?",
        "asm816 < /tmp/o" + k + ".s > /tmp/o" + k + ".o", "echo Q" + k + "=$?",
        "ld816 /tmp/" + crt + ".o /tmp/o" + k + ".o > /bin/r" + k + ".x65", "echo L" + k + "=$?",
        "r" + k, "echo R" + k + "=$?",
        "cc816c" + flag + " < " + input + " > /tmp/s" + k + ".s", "echo U" + k + "=$?",
        "asm816 < /tmp/s" + k + ".s > /tmp/s" + k + ".o", "echo V" + k + "=$?",
        "ld816 /tmp/" + crt + ".o /tmp/s" + k + ".o > /bin/w" + k + ".x65", "echo M" + k + "=$?",
        "w" + k, "echo S" + k + "=$?");
    }
    lines.push("echo CEND", "");
    const scriptBytes = lines.join("\n").length + 1;
    if (scriptBytes > 3800) throw new Error("script too big for shell filebuf: " + scriptBytes);

    const r = boot(pack, lines, "CEND", Number(process.env.MAX_STEPS || 3000000000));
    try {
      const t = r.console;
      if (r.m.halted) throw new Error("machine halted; tail: " + t.slice(-800));
      const chk = (cond, msg) => {
        if (!cond) { fails = fails + 1; console.error("  FAIL " + msg); }
      };
      chk(mark(t, "Y", "") === 0, "far crt0 build (Y=" + mark(t, "Y", "") + ")");
      chk(mark(t, "Z", "") === 0, "near crt0 build (Z=" + mark(t, "Z", "") + ")");
      for (const k of group) {
        const c = CASES[k];
        done = done + 1;
        if (c.sliceOnly !== undefined) {
          const marks = ["J", "U", "V", "M"].map(letter => mark(t, letter, k));
          const rs = mark(t, "S", k);
          const ok = (c.cpp ? marks[0] === 0 : true) && marks[1] === 0 && marks[2] === 0 &&
            marks[3] === 0 && rs === c.sliceOnly;
          chk(ok, c.name + ": slice-only compile/run marks " + marks.join(",") + " run=" + rs);
          console.log((ok ? "PASS " : "FAIL ") + c.name + " (slice run exit " + rs +
            ", expected " + c.sliceOnly + ")");
          continue;
        }
        if (c.expectFail) {
          const e = mark(t, "E", k), f = mark(t, "F", k);
          chk(e !== null && f !== null && e === f && e !== 0,
            c.name + ": compile exit codes oracle=" + e + " slice=" + f + " (want equal, nonzero)");
          console.log((e === f && e !== 0 && e !== null ? "PASS " : "FAIL ") + c.name +
            " (oracle exit " + e + ", slice exit " + f + ")");
          continue;
        }
        const steps = [["P", "oracle compile"], ["Q", "oracle asm"], ["L", "oracle link"],
          ["U", "slice compile"], ["V", "slice asm"], ["M", "slice link"]];
        if (c.cpp) steps.unshift(["J", "cpp preprocessing"]);
        for (const [letter, what] of steps) {
          chk(mark(t, letter, k) === 0, c.name + ": " + what + " exit " + mark(t, letter, k));
        }
        const ro = mark(t, "R", k), rs = mark(t, "S", k);
        chk(ro !== null && rs !== null && ro === rs,
          c.name + ": run exit oracle=" + ro + " slice=" + rs);
        console.log((ro === rs && ro !== null ? "PASS " : "FAIL ") + c.name +
          " (run exit oracle=" + ro + ", slice=" + rs + ")");
      }
    } finally {
      fs.rmSync(r.work, { recursive: true, force: true });
      fs.rmSync(work, { recursive: true, force: true });
    }
  }
  console.log("diffcc: " + (fails === 0 ? "ALL PASS" : fails + " FAILURES") +
    " (" + done + " cases)");
  if (fails !== 0) process.exit(1);
}

main();
