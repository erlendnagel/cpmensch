#!/usr/bin/env node
/* t05lib.js — Phase 3 step 5 acceptance (docs/MENSCH-OS-Phase3-Step-Plan.md):
 * libc minimal (syscall wrappers + malloc/free + stdio) exercised on-target.
 * Boot the kernel and run /tmp/tl.cmd, which does:
 *   asm816 < /tmp/t05lib.i > /o    (on-target assemble of the libc test)
 *   cp /o /bin/tl.x65              (install as /bin/tl.x65)
 *   tl                             (malloc_init + open/write/close + puts:
 *                                   writes /tmp/t05lib.txt, prints to con)
 *   crc32 /tmp/t05lib.txt          (file content check via golden console)
 *   echo DONE
 * The libc test calls sbrk (malloc) — this is the regression test for the
 * D92 sbrk-grow cop hang fixed in D97. Console transcript verified
 * byte-exact against tests/golden/t05lib.console.txt.
 * Run directly (node tests/t05lib.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t05lib.txt")));
m.reset();
const steps = m.run(120000000, 120000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t05lib.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t05lib: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t05lib: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
const n = Math.min(got.length, want.length);
for (let i = 0; i < n; i++) {
  if (got[i] !== want[i]) {
    console.error(`  first diff at byte ${i}: got 0x${got[i].toString(16)}, want 0x${want[i].toString(16)}`);
    console.error(`  context got : ${JSON.stringify(got.subarray(Math.max(0, i - 20), i + 20).toString("latin1"))}`);
    console.error(`  context want: ${JSON.stringify(want.subarray(Math.max(0, i - 20), i + 20).toString("latin1"))}`);
    break;
  }
}
process.exit(1);
