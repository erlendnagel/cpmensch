#!/usr/bin/env node
/* t02utils.js - Phase 2 Step 8 acceptance script (file utilities, canvas
 * 13 Phase 2): boot the kernel, create /f.txt via the shell, then exercise
 * the file utilities and verify the console log byte-exact against
 * tests/golden/t02utils.console.txt.
 * Current batch: ls (/ , /bin, cwd, missing path). Golden output is
 * committed; a passing test means byte-exact console match.
 * Run directly (node tests/t02utils.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t02utils.txt")));
m.reset();
const steps = m.run(30000000, 30000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t02utils.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t02utils: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t02utils: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
