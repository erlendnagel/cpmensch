#!/usr/bin/env node
/* t02cp.js - Phase 2 Step 8 acceptance script (cp/mv utilities): boot the
 * kernel, create /a.txt via the shell, then cp it to /b.txt, mv /b.txt to
 * /c.txt, list / and remove both files; verify the console log byte-exact
 * against tests/golden/t02cp.console.txt.
 * Run directly (node tests/t02cp.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t02cp.txt")));
m.reset();
const steps = m.run(8000000, 8000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t02cp.console.txt"));

const fsck = spawnSync("python3", [path.join(root, "tools", "host", "mksd.py"), "--fsck", "-"],
  { input: Buffer.from(m.sdImage), maxBuffer: 16 * 1024 * 1024 });
if (got.equals(want) && !m.halted && fsck.status === 0) {
  console.log(`t02cp: PASS (${got.length} console bytes byte-exact, fsck clean, ${steps} steps)`);
  process.exit(0);
}
if (fsck.status !== 0) console.error("t02cp: fsck after not clean:\n" + fsck.stdout);
console.error(`t02cp: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
