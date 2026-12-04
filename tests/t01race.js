#!/usr/bin/env node
/* t01race.js — driver for the canvas §26c Phase 1 script t01race.t65:
 * two tasks racing file create/delete 1000 iterations; fsck clean before
 * AND after. Boots build/t01race.x65 as /bin/sh.x65 on a dedicated test SD
 * image, requires a byte-exact console match against
 * tests/golden/t01race.console.txt, and fsck's the image before the run and
 * the dumped after-image (mksd.py --fsck). Run directly or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const img = path.join(root, "build", "t01race-sd.img");

function mksd(args, input) {
  const r = spawnSync("python3", [path.join(root, "tools", "host", "mksd.py"), ...args],
    { input, maxBuffer: 16 * 1024 * 1024 });
  return r;
}

// dedicated test image: the test applet is the boot applet and the spawn target
const b = mksd([img, "4096", "sh=build/t01race.x65", "t01race=build/t01race.x65"]);
if (b.status !== 0) { console.error("t01race: FAIL (mksd build)\n" + b.stderr); process.exit(1); }
const before = mksd(["--fsck", img]);
if (before.status !== 0) { console.error("t01race: FAIL (fsck before not clean)\n" + before.stdout); process.exit(1); }

const K = loadIncludes(root);
const sd = new Uint8Array(fs.readFileSync(img));
const m = new Machine(K, sd);
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.reset();

// step until both racers' DONE markers appear (or the budget runs out)
const DONE_A = Buffer.from("T01RACE a DONE");
const DONE_B = Buffer.from("T01RACE b DONE");
const BUDGET = 400000000;
let steps = 0;
while (steps < BUDGET && !m.halted) {
  m.step();
  steps++;
  if ((steps & 0xFFFF) === 0) {
    const c = Buffer.from(m.uart.console);
    if (c.includes(DONE_A) && c.includes(DONE_B)) break;
  }
}

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t01race.console.txt"));
const fails = [];
if (m.halted) fails.push("machine halted");
if (!got.includes(DONE_A) || !got.includes(DONE_B)) fails.push(`racer DONE markers missing after ${steps} steps`);
if (!got.equals(want)) fails.push(`console not byte-exact (got ${got.length} B, want ${want.length} B)`);

// fsck the after-image (power-flushed SD state)
const after = mksd(["--fsck", "-"], Buffer.from(m.sdImage));
if (after.status !== 0) fails.push("fsck after not clean:\n" + after.stdout);

if (fails.length) {
  console.error(`t01race: FAIL — ${fails.join("; ")} (${steps} steps)`);
  const n = Math.min(got.length, want.length);
  for (let i = 0; i < n; i++) {
    if (got[i] !== want[i]) {
      console.error(`  first console diff at byte ${i}: got 0x${got[i].toString(16)}, want 0x${want[i].toString(16)}`);
      console.error(`  context got : ${JSON.stringify(got.subarray(Math.max(0, i - 20), i + 20).toString("latin1"))}`);
      console.error(`  context want: ${JSON.stringify(want.subarray(Math.max(0, i - 20), i + 20).toString("latin1"))}`);
      break;
    }
  }
  process.exit(1);
}
console.log(`t01race: PASS (fsck clean before+after, ${got.length} console bytes byte-exact, ${steps} steps)`);
