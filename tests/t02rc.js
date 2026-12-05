#!/usr/bin/env node
/* t02rc.js - Phase 2 Step 6 acceptance script (command resolution + .RC
 * scripts): boot the kernel (rc.cmd runs its 5 commands), create /tmp/t.rc
 * via the shell and run it with an argument, run the packed /bin/t.rc via
 * the bare word `t`, and verify a missing command still reports not-found;
 * verify the console log byte-exact against tests/golden/t02rc.console.txt.
 * Run directly (node tests/t02rc.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t02rc.txt")));
m.reset();
const steps = m.run(30000000, 30000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t02rc.console.txt"));

const fsck = spawnSync("python3", [path.join(root, "tools", "host", "mksd.py"), "--fsck", "-"],
  { input: Buffer.from(m.sdImage), maxBuffer: 16 * 1024 * 1024 });
if (got.equals(want) && !m.halted && fsck.status === 0) {
  console.log(`t02rc: PASS (${got.length} console bytes byte-exact, fsck clean, ${steps} steps)`);
  process.exit(0);
}
if (fsck.status !== 0) console.error("t02rc: fsck after not clean:\n" + fsck.stdout);
console.error(`t02rc: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
