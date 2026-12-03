#!/usr/bin/env node
/* t02pipe.js — Phase 2 Step 4 acceptance script (streaming pipe into wc,
 * canvas §13 Phase 2 / §26c): boot the kernel, run `echo hello world | wc`
 * through a real pipe (shell ex_pipe -> IO_PIPE/IO_DUP -> PROC_NEW wc), and
 * verify the console log byte-exact against tests/golden/t02pipe.console.txt.
 * wc must report 1 line / 2 words / 13 bytes ("hello world\r\n").
 * Golden output is committed; a passing test means byte-exact console match.
 * Run directly (node tests/t02pipe.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t02pipe.txt")));
m.reset();
const steps = m.run(3000000, 3000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t02pipe.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t02pipe: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t02pipe: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
