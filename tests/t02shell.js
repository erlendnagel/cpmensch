#!/usr/bin/env node
/* t02shell.js — Phase 2 Step 1 acceptance script (canvas §13 Phase 2 / §26c):
 *   boot the Phase 1 kernel on the emulator with the build SD image, let it
 *   spawn /bin/sh.x65, run /etc/rc.cmd, then drive an interactive session
 *   (echo, pwd, cd, external applet, exit) and verify the console log is
 *   byte-exact against tests/golden/t02shell.console.txt.
 * Golden output is committed; a passing test means byte-exact console match,
 * not eyeballing (§26c). Run directly (node tests/t02shell.js) or via
 * rebuild.sh. Requires build/kernel.bin + build/sd.img (tools/host/build.sh).
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t02shell.txt")));
m.reset();
// Full step budget: input is injected up front, so the run() quiet-window
// heuristic would stop during boot before the UART RX IRQ is live; run the
// whole budget like t01sched and compare the final console instead.
const steps = m.run(3000000, 3000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t02shell.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t02shell: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t02shell: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
