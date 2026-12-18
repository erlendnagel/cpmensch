#!/usr/bin/env node
/* t02pipe.js — Phase 2 Step 4 acceptance script (streaming pipes,
 * canvas §13 Phase 2 / §26c): boot the kernel, run a wc pipeline followed by
 * repeated multi-stage pipelines and a file larger than the ring to check slot
 * reuse and ring wrap. Compare byte-exact with tests/golden/t02pipe.console.txt.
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
m.reset();
let steps = 0;
const prompt = Buffer.from("/> ");
const shellReady = () => {
  const c = Buffer.from(m.uart.console);
  return c.includes(Buffer.from("SHELL UP")) && c.length >= prompt.length &&
    c.subarray(c.length - prompt.length).equals(prompt);
};
while (steps < 2000000 && !m.halted && !shellReady()) {
  m.step();
  steps++;
}

for (const line of fs.readFileSync(path.join(__dirname, "input", "t02pipe.txt"), "utf8").split(/\r?\n/).filter(Boolean)) {
  const before = m.uart.console.length;
  m.uart.inject(Buffer.from(`${line}\r`));
  let commandSteps = 0;
  while (commandSteps < 5000000 && !m.halted) {
    m.step();
    commandSteps++;
    const c = Buffer.from(m.uart.console);
    if (c.length > before + prompt.length && c.subarray(c.length - prompt.length).equals(prompt)) break;
  }
  steps += commandSteps;
}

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
