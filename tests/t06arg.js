#!/usr/bin/env node
/* t06arg.js — Phase 3 step 6h acceptance: C argv end-to-end on-target.
 * Boot the kernel and run /tmp/argt.cmd, which does:
 *   cc816 < /tmp/argt.c > /tmp/a.s            (on-target C -> assembly)
 *   asm816 < /tmp/a.s > /tmp/a.o65             (C module -> o65)
 *   asm816 < /tmp/sys816.asm > /tmp/s.o65     (syscall shims -> o65)
 *   asm816 < /src/libc_string.asm > /tmp/t.o65 (_strlen shim -> o65)
 *   asm816 < /src/libc_crt0.asm > /tmp/c.o65   (crt0: relocates argv -> o65)
 *   ld816 /tmp/c.o65 /tmp/s.o65 /tmp/t.o65 /tmp/a.o65 > /o
 *   cp /o /bin/argt.x65 ; argt alpha beta ; echo $?
 *   (must print argc=3, alpha, beta, exit 0)
 *   echo DONE
 * Console transcript verified byte-exact against tests/golden/t06arg.console.txt.
 * Run directly (node tests/t06arg.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t06arg.txt")));
m.reset();
let steps = 0;
for (let i = 0; i < 100 && !m.halted; i++) {
  steps += m.run(10000000, 10000000);
  if (Buffer.from(m.uart.console).toString("latin1").includes("DONE")) break;
}

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t06arg.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t06arg: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t06arg: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
const n = Math.min(got.length, want.length);
for (let i = 0; i < n; i++) {
  if (got[i] !== want[i]) {
    console.error(`first diff at byte ${i}: got 0x${got[i].toString(16)} want 0x${want[i].toString(16)}`);
    console.error("got : " + JSON.stringify(got.toString("latin1").slice(Math.max(0, i - 40), i + 40)));
    console.error("want: " + JSON.stringify(want.toString("latin1").slice(Math.max(0, i - 40), i + 40)));
    break;
  }
}
process.exit(1);
