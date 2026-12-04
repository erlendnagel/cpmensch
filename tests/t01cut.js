#!/usr/bin/env node
/* t01cut.js — canvas §26c Phase 1 script: the emulator simulates a power cut
 * mid-write at 100 random block offsets; fsck clean or recoverable-in
 * fsck-repair every time. Boots build/t01cut.x65 as /bin/sh.x65 (it rewrites
 * /cut.txt forever), snapshots the SD image at 100 seeded-random step offsets
 * after the first full pass, and requires every snapshot to be fsck-clean or
 * fsck-repaired-clean (tools/host/mksd.py --fsck / --fsck-repair via stdin).
 * Run directly or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const img = path.join(root, "build", "t01cut-sd.img");
const b = spawnSync("python3", [path.join(root, "tools", "host", "mksd.py"), img, "4096",
  "sh=build/t01cut.x65"], { maxBuffer: 16 * 1024 * 1024 });
if (b.status !== 0) { console.error("t01cut: FAIL (mksd build)\n" + b.stderr); process.exit(1); }
const before = spawnSync("python3", [path.join(root, "tools", "host", "mksd.py"), "--fsck", img]);
if (before.status !== 0) { console.error("t01cut: FAIL (fsck before not clean)\n" + before.stdout); process.exit(1); }

const K = loadIncludes(root);
const m = new Machine(K, new Uint8Array(fs.readFileSync(img)));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.reset();

// run until the writer signals its first full pass is on disk
const READY = Buffer.from("T01CUT READY");
let steps = 0;
const BOOT_BUDGET = 20000000;
while (steps < BOOT_BUDGET && !m.halted) {
  m.step(); steps++;
  if ((steps & 0x3FFF) === 0 && Buffer.from(m.uart.console).includes(READY)) break;
}
if (!Buffer.from(m.uart.console).includes(READY)) {
  console.error(`t01cut: FAIL (writer never signalled READY, ${steps} steps, halted=${m.halted})`);
  process.exit(1);
}

// 100 seeded-random cut points within the following write span (deterministic)
function mulberry32(a) {
  return function () {
    a |= 0; a = (a + 0x6D2B79F5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
const rand = mulberry32(0xC0FFEE);
const SPAN = 3000000;               // ~several rewrite passes
const cuts = [];
for (let i = 0; i < 100; i++) cuts.push(steps + 1 + Math.floor(rand() * SPAN));
cuts.sort((a, b) => a - b);

function fsck(snapshot, repair) {
  const args = [path.join(root, "tools", "host", "mksd.py"), repair ? "--fsck-repair" : "--fsck", "-"];
  return spawnSync("python3", args, { input: snapshot, maxBuffer: 16 * 1024 * 1024 });
}

let clean = 0, repaired = 0; const bad = [];
for (const target of cuts) {
  while (steps < target && !m.halted) { m.step(); steps++; }
  if (m.halted) { bad.push(`cut@${target}: machine halted`); continue; }
  const snap = Buffer.from(m.sdImage);   // power cut: RAM lost, SD keeps what was written
  const r0 = fsck(snap, false);
  if (r0.status === 0) { clean++; continue; }
  const r1 = fsck(snap, true);
  if (r1.status === 0) { repaired++; continue; }
  bad.push(`cut@${target}: fsck failed and unrecoverable: ${r0.stdout.toString().trim().split("\n")[0]} / ${r1.stdout.toString().trim().split("\n")[0]}`);
}

if (bad.length || m.halted) {
  console.error(`t01cut: FAIL — ${bad.length}/100 cuts bad${m.halted ? " (machine halted)" : ""}`);
  for (const e of bad.slice(0, 10)) console.error("  " + e);
  process.exit(1);
}
console.log(`t01cut: PASS (100 power cuts mid-write: ${clean} fsck-clean, ${repaired} fsck-repaired, ${steps} steps)`);
