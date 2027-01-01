#!/usr/bin/env node
"use strict";
/* t07farheap.js — D221: opt-in __far ergonomics end-to-end.
 *
 * Boot 1 (shell session) builds a far-call single-bank C image entirely on
 * target and runs it:
 *   cpp -D__FAR_CALLS on crt0 + tests/input/t07farheap.asm (helper),
 *   cc816 (default far calls) on tests/input/t07farheap.c,
 *   ld816 c.o m.o h.o > /bin/fh.x65 (single-bank far link, type-3 patch list)
 * The program exercises:
 *   - *p = v far stores: char via _fstore_char, word via _fstore_word
 *     (cc816 pa_star_look/pa_star_eq, D221)
 *   - __far char *msg = "Q" string-literal initializer: .dword _str0 ->
 *     asm816 LONG reloc -> ld816 D215 DATA collection -> kernel li_patch
 *   - far struct member access fpt->x/fpt->y read+write through a
 *     __far struct point * (D222 dogfood; guards the D221 packed-aux fix —
 *     point is struct index 1, so a dropped aux would fail the member
 *     lookup at compile time)
 *   - a C-side far-heap descriptor producer: far_heap() wraps MEM_SBRK and
 *     returns the P_FBASE/P_FLEN descriptor as a __far cell [off][bank];
 *     far_write/far_read wrap MEM_FWRITE/MEM_FREAD (image<->far-heap bounce)
 * Boot 2 boots the produced image directly and checks exit_sweep: MEMBIT
 * must be seen allocated during the run and return to the post-reset
 * baseline afterwards (image bank + far-heap bank both freed).
 *
 * NOTE: the shell truncates external command lines at 61 chars (sh.asm
 * expbuf cap), so the build uses cd /tmp + short relative names.
 * Run directly (node tests/t07farheap.js) or via rebuild.sh.
 */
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

const work = fs.mkdtempSync(path.join(root, "build", "test-farheap-"));
try {
  // ---------- Boot 1: on-target build + run under the shell ----------
  const cmd = [
    "cd /tmp",
    "cpp -x asm -D__FAR_CALLS -I /include -o c.s /src/crt0.asm",
    "asm816 < c.s > c.o",
    "cc816 < /m.c > m.s",
    "echo C=$?",
    "asm816 < m.s > m.o",
    "echo A=$?",
    "cpp -x asm -D__FAR_CALLS -I /include -o h.s h.asm",
    "asm816 < h.s > h.o",
    "echo H=$?",
    "ld816 c.o m.o h.o > /bin/fh.x65",
    "echo L=$?",
    "fh",
    "echo R=$?",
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
    "include/syscalls.inc": path.join(root, "src/include/syscalls.inc"),
    "include/farcalls.inc": path.join(root, "src/include/farcalls.inc"),
    "src/crt0.asm": path.join(root, "src/libc/crt0.asm"),
    "/m.c": path.join(root, "tests/input/t07farheap.c"),
    "tmp/h.asm": path.join(root, "tests/input/t07farheap.asm"),
    "tmp/run.cmd": cmdFile,
  });
  console.log("t07farheap boot 1: on-target build + run under shell:");
  const A = boot(imgA, "/tmp/run.cmd\n",
    (m) => Buffer.from(m.uart.console).includes(Buffer.from("DONE")), 400000000);
  check(!A.m.halted, "1 session completed without halt");
  for (const n of ["C", "A", "H", "L"]) {
    const mm = A.cons.match(new RegExp(`${n}=(\\d+)`));
    check(mm && mm[1] === "0", `1 ${n} exit 0 (got ${mm ? mm[1] : "?"})`);
  }
  const rm = A.cons.match(/R=(\d+)/);
  check(rm && rm[1] === "42",
    `1 far-heap image runs all D221 checks (R=42, got ${rm ? rm[1] : "?"})`);

  // Artifact checks on the produced image.
  let fh = null;
  try {
    fh = readFile(A.m.ch.sd, "/bin/fh.x65");
    fs.writeFileSync(path.join(work, "fh.x65"), Buffer.from(fh));
    check((fh[7] & 0x04) !== 0, "1 fh.x65 advertises the far-call ABI (mode bit 10)");
    check(fh[26] === 1 && fh[27] === 3, "1 fh.x65 carries the TLV type-3 patch marker");
    let off = 26;
    while (fh[off] !== 0) off += 2 + fh[off];
    const textoff = off + 1;
    const tlen = fh[10] | (fh[11] << 8);
    const listAt = textoff + tlen;
    const count = fh[listAt] | (fh[listAt + 1] << 8);
    check(count >= 4,
      `1 patch list has >= 4 sites (crt0->main + 3 helper JSLs + DATA; got ${count})`);
    check(fh.length === listAt + 2 + 2 * count,
      `1 patch list sits immediately after the primary blob (file ${fh.length} = ${listAt}+2+2*${count})`);
  } catch (e) {
    check(false, `1 /bin/fh.x65 readable (${e.message})`);
  }

  // ---------- Boot 2: direct boot + exit_sweep leak check ----------
  if (fh) {
    console.log("t07farheap boot 2: direct boot + exit_sweep:");
    const imgB = path.join(work, "b.img");
    mksd(imgB, {
      "bin/sh.x65": path.join(work, "fh.x65"),
    });
    const B = boot(imgB, null,
      (m, seen) => seen.set && membit(m).equals(seen.baseline), 300000000, 100000);
    check(!B.m.halted, "2 image did not halt the machine");
    check(B.seen.set, "2 image + far-heap banks were allocated during the run");
    check(membit(B.m).equals(B.baseline),
      "2 MEMBIT equals post-reset baseline (zero leaked banks)");
    console.log(`  (1 steps=${A.steps}, 2 steps=${B.steps})`);
  }
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}

if (failures) {
  console.log(`t07farheap: FAIL (${failures} checks)`);
  process.exit(1);
}
console.log("t07farheap: PASS (far *p = v stores, far struct p->m, string-literal far initializer, MEM_FREAD/WRITE C producer, exit_sweep clean)");
