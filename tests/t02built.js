#!/usr/bin/env node
/* t02built.js - Phase 2 word-expansion acceptance script (canvas 28 for_stmt,
 * ledger D55): boot the kernel, then exercise the shell's `quoting, parameters, globbing
 * { ... }` loop - plain, indented (leading whitespace, the D55 fix), and
 * with a pipeline in the body - and verify the console log byte-exact
 * against tests/golden/t02built.console.txt.
 * Golden output is committed; a passing test means byte-exact console match.
 * Run directly (node tests/t02built.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t02built.txt")));
m.reset();
const steps = m.run(12000000, 12000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t02built.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t02built: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t02built: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
