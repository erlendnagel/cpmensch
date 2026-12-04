#!/usr/bin/env node
/* t01maxmask.js — canvas §26c Phase 1 script: instrumented emulator reports
 * MAXMASKED (longest I=1 masked path, in cycles) below 500 µs across the
 * syscall suite. Boots build/sd.img, drives a shell session exercising
 * file create/write/read/close, pipes and applets (input/t01maxmask.txt),
 * then asserts m.maxMasked < 500 µs at 3.6864 MHz (= 1843 cycles).
 * Run directly or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.reset();
// Phase A: boot to the shell prompt; the boot sei section is not a syscall
// path, so the MAXMASKED metric starts once the prompt is up.
const SHELL_PROMPT = Buffer.from("/> ");    // shell prompt (trailing space; boot prompt has none)
let steps = 0;
const shellUp = () => { const c = Buffer.from(m.uart.console); return c.length >= 3 && c.subarray(c.length - 3).equals(SHELL_PROMPT); };
while (steps < 2000000 && !m.halted && !shellUp()) { m.step(); steps++; }
m.maxMasked = 0;
m.maskedBase = m.maskedCycles;
// Phase B: drive the syscall suite.
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t01maxmask.txt")));
steps += m.run(4000000, 4000000);

const MHZ = 3.6864;
const LIMIT_CYCLES = 500e-6 * MHZ * 1e6;   // 500 µs in emulator cycles (1843.2)
const maskedUs = (m.maxMasked / (MHZ * 1e6)) * 1e6;

if (!m.halted && m.maxMasked < LIMIT_CYCLES) {
  console.log(`t01maxmask: PASS (MAXMASKED ${m.maxMasked} cycles = ${maskedUs.toFixed(1)} µs < 500 µs, ${steps} steps)`);
  process.exit(0);
}
console.error(`t01maxmask: FAIL (MAXMASKED ${m.maxMasked} cycles = ${maskedUs.toFixed(1)} µs, limit 500 µs${m.halted ? ", machine halted" : ""}, ${steps} steps)`);
process.exit(1);
