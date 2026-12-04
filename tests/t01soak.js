#!/usr/bin/env node
/* t01soak.js — driver for the canvas §26c Phase 1 script t01soak.t65:
 * PROC_NEW/EXIT/WAIT loop 10k cycles, no pid leaks (MEM_INFO region/bitmap
 * stable). Boots build/t01soak.x65 as /bin/sh.x65 on a dedicated test SD
 * image and requires a byte-exact console match against
 * tests/golden/t01soak.console.txt (which must contain T01SOAK ... PASS).
 * Run directly or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const img = path.join(root, "build", "t01soak-sd.img");
const b = spawnSync("python3", [path.join(root, "tools", "host", "mksd.py"), img, "4096",
  "sh=build/t01soak.x65", "t01soak=build/t01soak.x65"], { maxBuffer: 16 * 1024 * 1024 });
if (b.status !== 0) { console.error("t01soak: FAIL (mksd build)\n" + b.stderr); process.exit(1); }

const K = loadIncludes(root);
const m = new Machine(K, new Uint8Array(fs.readFileSync(img)));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.reset();

// step until the soak result line appears (or the budget runs out)
const PASS = Buffer.from("T01SOAK C=");
const BUDGET = 600000000;
let steps = 0;
while (steps < BUDGET && !m.halted) {
  m.step();
  steps++;
  if ((steps & 0xFFFF) === 0 && Buffer.from(m.uart.console).includes(PASS)) break;
}

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t01soak.console.txt"));
const fails = [];
if (m.halted) fails.push("machine halted");
if (!got.includes(PASS)) fails.push(`no result line after ${steps} steps`);
if (!got.includes(Buffer.from("PASS"))) fails.push("no PASS in output");
if (!got.equals(want)) fails.push(`console not byte-exact (got ${got.length} B, want ${want.length} B)`);

if (fails.length) {
  console.error(`t01soak: FAIL — ${fails.join("; ")} (${steps} steps)`);
  console.error("  output tail: " + JSON.stringify(got.subarray(Math.max(0, got.length - 80)).toString("latin1")));
  process.exit(1);
}
console.log(`t01soak: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
