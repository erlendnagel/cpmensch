#!/usr/bin/env node
/* t05rng.js — Phase 3 step 1 branch-range coverage for asm816's emit_rel8:
 * /tmp/t05rng.asm has a backward BRA with displacement -205 (< -128, caught
 * in pass 1 at line 0004), /tmp/t05rng2.asm a forward BRA with displacement
 * +200 (> +127, only resolved in pass 2, caught at line 0001 pass 2).
 * Without the range check both would silently wrap to a wrong rel8.
 * Console verified byte-exact against tests/golden/t05rng.console.txt.
 * Run directly (node tests/t05rng.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t05rng.txt")));
m.reset();
const steps = m.run(30000000, 30000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t05rng.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t05rng: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t05rng: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
