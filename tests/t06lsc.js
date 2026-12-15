#!/usr/bin/env node
/* t06lsc.js — Phase 3 step 6g acceptance: a real C tool built on-target.
 * Boot the kernel and run /tmp/lsc.cmd, which does:
 *   cc816 < /tmp/lsc.c > /tmp/ls.s          (on-target C -> assembly)
 *   asm816 < /tmp/ls.s > /tmp/ls.o65       (C module -> o65)
 *   asm816 < /tmp/sys816.asm > /tmp/sys.o65 (syscall shims -> o65)
 *   asm816 < /src/libc_crt0.asm > /tmp/crt0.o65
 *   ld816 /tmp/crt0.o65 /tmp/sys.o65 /tmp/ls.o65 > /o   (multi-module link)
 *   cp /o /bin/lsc.x65 ; lsc ; echo $?     (run: must list cwd, exit 0)
 *   echo DONE
 * Console transcript verified byte-exact against tests/golden/t06lsc.console.txt.
 * Run directly (node tests/t06lsc.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t06lsc.txt")));
m.reset();
let steps = 0;
for (let i = 0; i < 100 && !m.halted; i++) {
  steps += m.run(10000000, 10000000);
  if (Buffer.from(m.uart.console).toString("latin1").includes("DONE")) break;
}

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t06lsc.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t06lsc: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t06lsc: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
const n = Math.min(got.length, want.length);
for (let i = 0; i < n; i++) {
  if (got[i] !== want[i]) {
    console.error(`  first diff at byte ${i}: got ${got[i].toString(16)}, want ${want[i].toString(16)}`);
    console.error("  got : " + JSON.stringify(got.slice(Math.max(0, i - 40), i + 40).toString("latin1")));
    console.error("  want: " + JSON.stringify(want.slice(Math.max(0, i - 40), i + 40).toString("latin1")));
    break;
  }
}
process.exit(1);
