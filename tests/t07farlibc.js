#!/usr/bin/env node
"use strict";
/* t07farlibc.js — Phase 4.4b/4.5 (D213/D214): opt-in far-call libc end-to-end.
 *
 * Boot A builds a 2-bank far-call C image entirely on target with
 * cc816 -F (JSL/RTL + .farcalls tag; the D213 default-flip was DEFERRED and
 * the D214 Phase 4.5 prototype now patches same-bank JSL bank bytes at load
 * time for relocatable single-bank images — see boot C):
 *   cpp -D__FAR_CALLS on crt0 + the four syscall modules + string.asm,
 *   cc816 -F on t07farlibc.c, ar wrapper archive, ld816 @2/@3 link
 * (archive members inherit the @3 bank), then runs the image from the shell
 * and checks console output + exit status.
 * Boot B boots the produced image directly and checks exit_sweep: MEMBIT
 * blocks must be seen allocated during the run and must return to the
 * post-reset baseline afterwards (zero leaked banks).
 *
 * The image exercises, across a cross-bank JSL: _swrite image-buffer and
 * tagged-stack-buffer paths, _sgetpid, _strlen (farcalls.inc FPBASE),
 * _sopen/_sread/_sclose (path_copy 128-byte stack alloc) and _sgetwd
 * (post-alloc argument read).
 *
 * NOTE: the shell truncates external command lines at 61 chars (sh.asm
 * expbuf cap) and ld816 accepts at most MAX_MOD=8 arguments, so the build
 * uses cd /tmp + short relative names and an ar archive for the wrappers.
 * Run directly (node tests/t07farlibc.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const { Machine, loadIncludes } = require(path.join(root, "emu", "mensch.js"));
const { readFile } = require(path.join(root, "tools", "host", "hd6fs-read.js"));

let failures = 0;
function check(ok, msg) {
  console.log(`  ${ok ? "ok" : "FAIL"}: ${msg}`);
  if (!ok) failures++;
}
function mksd(imagePath, files) {
  const spec = ["tools/host/mksd.py", imagePath, "8192"];
  for (const [dest, src] of Object.entries(files)) spec.push(`${dest}=${src}`);
  execFileSync("python3", spec, { cwd: root, stdio: "pipe" });
}
function membit(m) {
  return Buffer.from(m.mem.subarray(0x1000, 0x1020));
}
function bitsClear(m, first, n) {
  for (let b = first; b < first + n; b++) {
    if ((m.mem[0x1000 + (b >> 3)] & (1 << (b & 7))) !== 0) return false;
  }
  return true;
}
function boot(imagePath, inject, pollFn, maxSteps, chunk) {
  const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(imagePath)));
  m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
  if (inject) m.uart.inject(Buffer.from(inject));
  m.reset();
  const baseline = membit(m);
  let steps = 0;
  const seen = { set: false, baseline };
  while (steps < maxSteps && !m.halted) {
    steps += m.run(chunk || 2000000, chunk || 2000000);
    const cur = membit(m);
    for (let i = 0; i < cur.length; i++) {
      if (cur[i] !== baseline[i]) seen.set = true;
    }
    if (pollFn && pollFn(m, seen)) break;
  }
  return { m, steps, seen, baseline, cons: Buffer.from(m.uart.console).toString("latin1") };
}

const work = fs.mkdtempSync(path.join(root, "build", "test-farlibc-"));
try {
  // ---------- Boot A: on-target far pipeline + run under the shell ----------
  const cmd = [
    "cd /tmp",
    "cpp -x asm -D__FAR_CALLS -I /include -o c.s /src/crt0.asm", "echo C1=$?",
    "asm816 < c.s > c.o", "echo C2=$?",
    "cc816 -F < /m.c > m.s", "echo C3=$?",
    "asm816 < m.s > m.o", "echo C4=$?",
    "cpp -x asm -D__FAR_CALLS -I /include -o i.s i.asm",
    "asm816 < i.s > i.o", "echo C5=$?",
    "cpp -x asm -D__FAR_CALLS -I /include -o p.s p.asm",
    "asm816 < p.s > p.o", "echo C6=$?",
    "cpp -x asm -D__FAR_CALLS -I /include -o d.s d.asm",
    "asm816 < d.s > d.o", "echo C7=$?",
    "cpp -x asm -D__FAR_CALLS -I /include -o r.s r.asm",
    "asm816 < r.s > r.o", "echo C8=$?",
    "cpp -x asm -D__FAR_CALLS -I /include -o t.s t.asm",
    "asm816 < t.s > t.o", "echo C9=$?",
    "ar c far.a65 i.o p.o d.o r.o", "echo D1=$?",
    "ld816 @2 c.o m.o t.o @3 far.a65 > /bin/fart.x65", "echo D2=$?",
    "fart", "echo R=$?",
    "echo DONE", "",
  ].join("\n");
  for (const l of cmd.split("\n")) {
    if (l.length > 61) throw new Error(`cmd line exceeds 61-char shell cap: '${l}'`);
  }
  const cmdFile = path.join(work, "run.cmd");
  fs.writeFileSync(cmdFile, cmd);
  const imgA = path.join(work, "a.img");
  mksd(imgA, {
    "bin/main.x65": path.join(root, "build/sh.x65"),
    "bin/sh.x65": path.join(root, "build/sh.x65"),
    "bin/cpp.x65": path.join(root, "build/cpp.x65"),
    "bin/cc816.x65": path.join(root, "build/cc816.x65"),
    "bin/asm816.x65": path.join(root, "build/asm816.x65"),
    "bin/ld816.x65": path.join(root, "build/ld816.x65"),
    "bin/ar.x65": path.join(root, "build/ar.x65"),
    "include/syscalls.inc": path.join(root, "src/include/syscalls.inc"),
    "include/farcalls.inc": path.join(root, "src/include/farcalls.inc"),
    "src/crt0.asm": path.join(root, "src/libc/crt0.asm"),
    "tmp/i.asm": path.join(root, "src/libc/sysio.asm"),
    "tmp/p.asm": path.join(root, "src/libc/syspath.asm"),
    "tmp/d.asm": path.join(root, "src/libc/sysdir.asm"),
    "tmp/r.asm": path.join(root, "src/libc/sysproc.asm"),
    "tmp/t.asm": path.join(root, "src/libc/string.asm"),
    "/m.c": path.join(root, "tests/input/t07farlibc.c"),
    "/f.txt": path.join(root, "tests/input/t07farlibc.txt"),
    "tmp/run.cmd": cmdFile,
  });
  console.log("t07farlibc boot A: far (-F) pipeline + run under shell:");
  const A = boot(imgA, "/tmp/run.cmd\n",
    (m) => Buffer.from(m.uart.console).includes(Buffer.from("DONE")), 600000000);
  check(!A.m.halted, "A session completed without halt");
  for (const n of ["C1", "C2", "C3", "C4", "C5", "C6", "C7", "C8", "C9", "D1", "D2"]) {
    const mm = A.cons.match(new RegExp(`${n}=(\\d+)`));
    check(mm && mm[1] === "0", `A ${n} exit 0 (got ${mm ? mm[1] : "?"})`);
  }
  const rm = A.cons.match(/R=(\d+)/);
  check(rm && rm[1] === "0", `A fart exit status 0 (got ${rm ? rm[1] : "?"})`);
  check(A.cons.includes("FAR1"), "A console shows FAR1 (image-buffer _swrite via cross-bank JSL)");
  check(A.cons.includes("XY"), "A console shows XY (tagged stack-buffer _swrite)");
  check(A.cons.includes("FAR2"), "A console shows FAR2 (getpid/strlen/open/read/close/getwd passed)");
  let fart = null;
  try {
    fart = readFile(A.m.ch.sd, "/bin/fart.x65");
    check(fart[26] === 13 && fart[27] === 2, "A fart.x65 emits TLV type-2 bank map first");
    check(fart[7] === 0x8e, "A fart.x65 advertises the far-call ABI (mode bit 10)");
    fs.writeFileSync(path.join(work, "fart.x65"), fart);
  } catch (e) {
    check(false, `A /bin/fart.x65 readable (${e.message})`);
  }

  // ---------- Boot B: direct boot + exit_sweep leak check ----------
  if (fart) {
    console.log("t07farlibc boot B: direct boot + exit_sweep:");
    const imgB = path.join(work, "b.img");
    mksd(imgB, {
      "bin/sh.x65": path.join(work, "fart.x65"),
      "/f.txt": path.join(root, "tests/input/t07farlibc.txt"),
    });
    const B = boot(imgB, null,
      (m, seen) => Buffer.from(m.uart.console).includes(Buffer.from("FAR2")) &&
        seen.set && membit(m).equals(seen.baseline), 300000000, 100000);
    check(!B.m.halted, "B image did not halt the machine");
    check(B.cons.includes("FAR1") && B.cons.includes("XY") && B.cons.includes("FAR2"),
      "B console shows FAR1/XY/FAR2");
    check(B.seen.set, "B image banks were allocated during the run");
    check(bitsClear(B.m, 128, 128), "B banks 2-3 (blocks 128-255) free after exit");
    check(membit(B.m).equals(B.baseline), "B MEMBIT equals post-reset baseline (zero leaked banks)");
    console.log(`  (A steps=${A.steps}, B steps=${B.steps})`);
  }
  // ---------- Boot C: far-tagged SINGLE-bank link + load-time patching ----------
  // D214 (Phase 4.5 prototype): JSL encodes absolute target banks, but a
  // legacy single-bank image is loaded into a runtime-allocated bank.
  // ld816 now emits a TLV type-3 marker + a patch list of same-bank LONG
  // relocation bank-byte offsets (appended after the primary blob), and the
  // kernel rebases each site byte to the allocated bank at load time.
  // This boot proves it end-to-end: the single-bank far image links, boots
  // and runs correctly (nested JSL/RTL calls through the patched sites).
  {
    console.log("t07farlibc boot C: far single-bank link + load-time patching:");
    const cmdC = [
      "cd /tmp",
      "cpp -x asm -D__FAR_CALLS -I /include -o c.s /src/crt0.asm",
      "asm816 < c.s > c.o",
      "cc816 -F < /m.c > m.s",
      "asm816 < m.s > m.o",
      "ld816 c.o m.o > /bin/f.x65",
      "echo L=$?",
      "f",
      "echo R=$?",
      "f x",
      "echo R2=$?",
      "echo DONE", "",
    ].join("\n");
    for (const l of cmdC.split("\n")) {
      if (l.length > 61) throw new Error(`cmd line exceeds 61-char shell cap: '${l}'`);
    }
    const cmdFileC = path.join(work, "runC.cmd");
    fs.writeFileSync(cmdFileC, cmdC);
    const imgC = path.join(work, "c.img");
    mksd(imgC, {
      "bin/main.x65": path.join(root, "build/sh.x65"),
      "bin/sh.x65": path.join(root, "build/sh.x65"),
      "bin/cpp.x65": path.join(root, "build/cpp.x65"),
      "bin/cc816.x65": path.join(root, "build/cc816.x65"),
      "bin/asm816.x65": path.join(root, "build/asm816.x65"),
      "bin/ld816.x65": path.join(root, "build/ld816.x65"),
      "include/syscalls.inc": path.join(root, "src/include/syscalls.inc"),
      "include/farcalls.inc": path.join(root, "src/include/farcalls.inc"),
      "src/crt0.asm": path.join(root, "src/libc/crt0.asm"),
      "/m.c": path.join(root, "tests/input/t07farsingle.c"),
      "tmp/run.cmd": cmdFileC,
    });
    const C = boot(imgC, "/tmp/run.cmd\n",
      (m) => Buffer.from(m.uart.console).includes(Buffer.from("DONE")), 300000000);
    check(!C.m.halted, "C session completed without halt");
    const lm = C.cons.match(/L=(\d+)/);
    check(lm && lm[1] === "0", `C ld816 single-bank far link exit 0 (got ${lm ? lm[1] : "?"})`);
    const rm = C.cons.match(/R=(\d+)/);
    check(rm && rm[1] === "42", `C patched single-bank far image runs (R=42, got ${rm ? rm[1] : "?"})`);
    const r2 = C.cons.match(/R2=(\d+)/);
    check(r2 && r2[1] === "42", `C far image receives argc/argv (f x -> R2=42, got ${r2 ? r2[1] : "?"})`);
    try {
      const f = readFile(C.m.ch.sd, "/bin/f.x65");
      check(f[26] === 1 && f[27] === 3, "C f.x65 carries the TLV type-3 patch marker");
      check(f[29] === 4 && f[30] === 1, "C f.x65 type-1 record follows the type-3 marker");
      // walk TLVs to find the terminator, then verify the appended patch list
      let off = 26;
      while (f[off] !== 0) off += 2 + f[off];
      const textoff = off + 1;
      const tlen = f[10] | (f[11] << 8);
      const listAt = textoff + tlen;
      const count = f[listAt] | (f[listAt + 1] << 8);
      check(count >= 3, `C patch list has >= 3 sites (crt0->main + 2 helper JSLs; got ${count})`);
      check(f.length === listAt + 2 + 2 * count,
        `C patch list sits immediately after the primary blob (file ${f.length} = ${listAt}+2+2*${count})`);
    } catch (e) {
      check(false, `C /bin/f.x65 readable (${e.message})`);
    }
  }
  // ---------- Boot D: DATA-segment LONG site collection (D215) ----------
  // Synthetic far-tagged object (mkldobj.py fixture, mode word patched to set
  // bit 10) whose DATA holds a 24-bit pointer cell [offset u16][bank u8] with
  // a LONG text-local reloc; text is `bra self` so the loaded image spins and
  // memory can be inspected. ld816 must collect the DATA site into the patch
  // list (bank-relative bank-byte offset 4 = bT+mb_d+patch_off+2) and the
  // kernel must rebase that bank byte to the load bank (li_patch treats text
  // and data sites identically -- no kernel change was needed for D215).
  {
    console.log("t07farlibc boot D: data-segment patch site:");
    const objPath = path.join(work, "datasite.o65");
    execFileSync("python3", ["tools/host/mkldobj.py", objPath, "2", "3",
      "80fe", "000000", "", "", "0:86:0", ""], { cwd: root, stdio: "pipe" });
    const ob = fs.readFileSync(objPath);
    ob[7] = 0x9e;               // mode $9A00 -> $9E00 (far-call tag, bit 10)
    fs.writeFileSync(objPath, ob);
    const cmdD = ["ld816 /t.o65 > /bin/t.x65", "echo L=$?", "t", ""].join("\n");
    for (const l of cmdD.split("\n")) {
      if (l.length > 61) throw new Error(`cmd line exceeds 61-char shell cap: '${l}'`);
    }
    const cmdFileD = path.join(work, "runD.cmd");
    fs.writeFileSync(cmdFileD, cmdD);
    const imgD = path.join(work, "d.img");
    mksd(imgD, {
      "bin/main.x65": path.join(root, "build/sh.x65"),
      "bin/sh.x65": path.join(root, "build/sh.x65"),
      "bin/ld816.x65": path.join(root, "build/ld816.x65"),
      "/t.o65": objPath,
      "tmp/run.cmd": cmdFileD,
    });
    const D = boot(imgD, "/tmp/run.cmd\n",
      (m) => Buffer.from(m.uart.console).includes(Buffer.from("L=")), 120000000);
    for (let i = 0; i < 6; i++) D.m.run(2000000, 2000000); // let exec+load finish
    check(!D.m.halted, "D session completed without halt");
    const lm = D.cons.match(/L=(\d+)/);
    check(lm && lm[1] === "0", `D ld816 data-site link exit 0 (got ${lm ? lm[1] : "?"})`);
    try {
      const f = readFile(D.m.ch.sd, "/bin/t.x65");
      const tlen = f[10] | (f[11] << 8);
      let off = 26;
      while (f[off] !== 0) off += 2 + f[off];
      const listAt = off + 1 + tlen;
      const count = f[listAt] | (f[listAt + 1] << 8);
      const entry = f[listAt + 2] | (f[listAt + 3] << 8);
      check(f[26] === 1 && f[27] === 3 && (f[6] | (f[7] << 8)) === 0x8e00,
        "D image carries the type-3 marker and mode bit 10");
      check(count === 1 && entry === 4 && f.length === listAt + 2 + 2 * count,
        `D patch list holds the DATA site at bank offset 4 (count=${count}, entry=${entry})`);
    } catch (e) {
      check(false, `D /bin/t.x65 readable (${e.message})`);
    }
    let found = -1;
    for (let b = 1; b < 16 && found < 0; b++) {
      const base = b << 16;
      if (D.m.mem[base] === 0x80 && D.m.mem[base + 1] === 0xFE &&
          D.m.mem[base + 2] === 0 && D.m.mem[base + 3] === 0) found = b;
    }
    check(found > 0, "D image loaded in a runtime-allocated bank");
    if (found > 0) {
      check(D.m.mem[(found << 16) + 4] === found,
        `D kernel rebased the DATA-site bank byte to the load bank (${found})`);
    }
  }
} finally {
  if (failures === 0) {
    console.log(`t07farlibc: PASS (opt-in -F far-call libc, 2-bank image, exit_sweep clean)`);
    process.exitCode = 0;
  } else {
    console.error(`t07farlibc: FAIL (${failures} failures)`);
    process.exitCode = 1;
  }
  fs.rmSync(work, { recursive: true, force: true });
}
