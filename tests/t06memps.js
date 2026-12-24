"use strict";

const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require("../emu/mensch.js");

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build/sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build/kernel.bin")));
m.uart.inject(Buffer.from("mem\nps\nexit\n"));
m.reset();

let steps = 0;
while (steps < 300000000 && !m.halted) {
  steps += m.run(5000000, 5000000);
  const text = Buffer.from(m.uart.console).toString("latin1");
  if (text.includes("mem: ") && text.includes("tasks live") && text.includes("pid ")) break;
}

const transcript = Buffer.from(m.uart.console).toString("latin1");
if (m.halted || !transcript.includes("mem: ") || !transcript.includes("tasks live") || !transcript.includes("pid ")) {
  throw new Error(`mem/ps smoke failed (${steps} steps): ${JSON.stringify(transcript.slice(-500))}`);
}

console.log(`t06memps: PASS (${steps} steps)`);
