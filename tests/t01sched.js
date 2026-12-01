#!/usr/bin/env node
/* t01sched.js — Phase 1 progress acceptance (canvas §13 Phase 1 / §26c test
 * harness): boot the kernel on the emulator, let the 100 Hz tick + COP
 * dispatch run, and verify round-robin scheduling of the two demo tasks:
 * both run, roughly equally, and the tick counter advances steadily.
 * Run directly or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.reset();
const STEPS = 3000000;
try {
  m.run(STEPS, STEPS);   // no input: run the full budget
} catch (e) {
  console.error(`t01sched: FAIL (emulator exception at ${((m.pbr << 16) | m.pc).toString(16)}: ${e.message})`);
  process.exit(1);
}

const ticks = m.read16(0x0206);          // K_TICKS (KDP+$06)
const counts = [0, 1, 2].map((s) => m.read(0x0E00 + s));  // CNT[]
const cur = m.read16(0x0200);            // K_CUR (PCB offset)
const logix = m.read16(0x0208);

const fails = [];
if (m.halted) fails.push("machine halted");
if (ticks < 100) fails.push(`ticks=${ticks} < 100 (tick IRQ not running)`);
if (counts[1] < 5) fails.push(`task1 ran ${counts[1]}x < 5`);
if (counts[2] < 5) fails.push(`task2 ran ${counts[2]}x < 5`);
if (Math.abs(counts[1] - counts[2]) > Math.max(counts[1], counts[2]) * 0.5 + 5)
  fails.push(`unfair rotation: task1=${counts[1]} task2=${counts[2]}`);
if (![0, 0x30, 0x60].includes(cur)) fails.push(`K_CUR=${cur.toString(16)} not a task offset`);
if (logix <= 0) fails.push("schedlog empty");

if (fails.length) {
  console.error(`t01sched: FAIL — ${fails.join("; ")} (ticks=${ticks} counts=${counts} K_CUR=${cur.toString(16)})`);
  process.exit(1);
}
console.log(`t01sched: PASS (ticks=${ticks}, dispatch counts idle/task1/task2 = ${counts.join("/")}, K_CUR=${cur.toString(16)})`);
