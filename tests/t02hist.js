#!/usr/bin/env node
/* t02hist.js - byte-exact shell line-editor key and redraw regression. */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const input = Buffer.concat([
  Buffer.from("echo aa\necho bb\necho cc\n\n"),
  Buffer.from([
    0x1B, 0x5B, 0x41, 0x1B, 0x5B, 0x41,
    0x1B, 0x5B, 0x42, 13, 0x1B, 0x5B, 0x42,
    0x10, 0x0E,
    0x10, 0x0C, 0x0E, 0x0C,
    97, 98, 99, 0x15, 13,
    97, 98, 99, 8, 8, 8, 13,
    0x1B, 120, 13,
  ]),
]);
if (input.length > 62) throw new Error(`console input is ${input.length} bytes (maximum 62)`);

const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(input);
m.reset();
const steps = m.run(20000000, 20000000);
const got = Buffer.from(m.uart.console);
const golden = path.join(__dirname, "golden", "t02hist.console.txt");
const want = fs.readFileSync(golden);
if (got.equals(want) && !m.halted) {
  console.log(`t02hist: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t02hist: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
const n = Math.min(got.length, want.length);
for (let i = 0; i < n; i++) {
  if (got[i] !== want[i]) {
    console.error(`  first diff at byte ${i}: got 0x${got[i].toString(16)}, want 0x${want[i].toString(16)}`);
    console.error(`  context got : ${JSON.stringify(got.subarray(Math.max(0, i - 20), i + 40).toString("latin1"))}`);
    console.error(`  context want: ${JSON.stringify(want.subarray(Math.max(0, i - 20), i + 40).toString("latin1"))}`);
    break;
  }
}
process.exit(1);
