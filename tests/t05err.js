#!/usr/bin/env node
/* t05err.js — Phase 3 step 1 error-path coverage for asm816: line-0 error
 * reporting (err_show_line must show line 0000, not skip to line 1) via
 * /tmp/t05err.asm (out-of-range BRA $1000 on line 0), and the duplicate
 * symbol check via /tmp/t05dup.asm (label A defined twice -> error at line
 * 0002). Console verified byte-exact against tests/golden/t05err.console.txt.
 * Run directly (node tests/t05err.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t05err.txt")));
m.reset();
const steps = m.run(30000000, 30000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t05err.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t05err: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t05err: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
