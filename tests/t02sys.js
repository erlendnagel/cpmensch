#!/usr/bin/env node
/* t02sys.js - Phase 2 Step 9 acceptance script (system utilities, canvas
 * 13 Phase 2 / 10d MEM_INFO / /dev/rtc / 28 type): boot the kernel, then
 * exercise ps, mem, fsck, date, type and verify the console log byte-exact
 * against tests/golden/t02sys.console.txt.
 * Golden output is committed; a passing test means byte-exact console match.
 * Run directly (node tests/t02sys.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))), { rtcSeconds: 0 });
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t02sys.txt")));
m.reset();
// fsck walks all 32768 blocks; the full 7-command session needs ~3e8 steps
// (ledger D55: the old 3e7 budget silently truncated the golden at fsck).
const steps = m.run(300000000, 300000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t02sys.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t02sys: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t02sys: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
