#!/usr/bin/env node
/* t05cc.js — Phase 3 step 6a acceptance (docs/MENSCH-OS-Phase3-Step-Plan.md):
 * crt0 + C compiler stage 1 on-target. Boot the kernel and run /tmp/tcc.cmd,
 * which does:
 *   cc816 < /tmp/t05cc.c > /tmp/t.s     (on-target C -> assembly)
 *   crc32 /tmp/t.s                      (emitted .s artifact check)
 *   asm816 < /tmp/t.s > /tmp/t.o65      (assemble to o65 object)
 *   asm816 < /src/libc_crt0.asm > /tmp/crt0.o65
 *   ld816 /tmp/crt0.o65 /tmp/t.o65 > /o (link with crt0)
 *   cp /o /bin/t.x65 ; t ; echo $?      (run: crt0 -> _main -> PROC_EXIT)
 * and the same for t05cb through t05ck, followed by invalid-input cases.
 *   echo DONE
 * The first sample computes 6*9 - 8/4 - (2+2) = 48, so $? must print 48;
 * t05ce exercises globals/arrays/strings/break/continue (29);
 * t05cf exercises do-while/switch/goto/labels and must print 49.
 * t05cg exercises void, pointer declarations, postfix increment and function scope;
 * t05ch checks postfix updates of byte and word array elements.
 * t05ci checks parameter parsing, local array frames, escapes and postfix expressions.
 * t05cj and t05ck check array/global initializers, comments, and data relocations.
 * t05cq checks forward declarations; generated inputs exercise incremental reads,
 * single and double pipes, and the per-declaration buffer limit.
 * Console transcript verified byte-exact against tests/golden/t05cc.console.txt.
 * Run directly (node tests/t05cc.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t05cc.txt")));
m.reset();
const steps = m.run(1000000000, 1000000000);

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t05cc.console.txt"));

if (got.equals(want) && !m.halted) {
  console.log(`t05cc: PASS (${got.length} console bytes byte-exact, ${steps} steps)`);
  process.exit(0);
}
console.error(`t05cc: FAIL (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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
