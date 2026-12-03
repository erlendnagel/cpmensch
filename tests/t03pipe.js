#!/usr/bin/env node
/* t03pipe.js — Phase 2 Step 3 acceptance script (pipelines + redirection in
 * pipelines, canvas 28 / §26c):
 *   boot the kernel, run `echo BBBB | cat > /g.txt` (pipe into a last-stage
 *   `>` redirect), then `cat /g.txt` to prove the file got the piped data,
 *   and verify the console log byte-exact against tests/golden/t03pipe.console.txt.
 * Golden output is committed; a passing test means byte-exact console match
 * (ledger D22). Run directly (node tests/t03pipe.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t03pipe.txt")));
m.reset();
const steps = m.run(3000000, 3000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t03pipe.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t03pipe: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t03pipe: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
