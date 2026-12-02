#!/usr/bin/env node
/* t00boot.js — Phase 0 acceptance script (canvas §26c):
 *   emulator: banner string byte-exact on console; bare-metal: same on hardware.
 * Golden output is committed at tests/golden/t00boot.console.txt; a passing
 * test means byte-exact console match, not eyeballing (§26c).
 * Run directly (node tests/t00boot.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const K = loadIncludes(root);
const m = new Machine(K);
m.loadFlashPage0(fs.readFileSync(path.join(root, "src", "kernel", "boot.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t00boot.txt")));
m.reset();
const steps = m.run(1000000, 20000);   // Phase 1 kernel: banner prints under the 100 Hz tick; allow a full quiet window

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t00boot.console.txt"));

if (got.equals(want)) {
  console.log(`t00boot: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t00boot: FAIL (got ${got.length} bytes, want ${want.length})`);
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
