#!/usr/bin/env node
/* t02fd2.js — D80 regression test: child fd-2 writes reach the console.
 *
 * Boots the kernel with the standard build SD image (which includes
 * /bin/fd2test.x65, built from src/applets/fd2test.asm by tools/host/build.sh),
 * runs `fd2test` which writes "FD1-OK" to fd 1 and "FD2-OK" to fd 2.
 *
 * Before the D152 fix, load_image's li_fdc loop corrupted its loop counter
 * (phy pushed Y after tay doubled it), so fd 2 was never copied from parent
 * to child and the fd-2 write returned EBADF silently — only FD1-OK appeared.
 * After the fix, both lines must appear on the console.
 *
 * Run directly (node tests/t02fd2.js) or via rebuild.sh.
 * Requires build/kernel.bin + build/sd.img (tools/host/build.sh).
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t02fd2.txt")));
m.reset();
const steps = m.run(8000000, 8000000);

const got = Buffer.from(m.uart.console).toString("latin1");

const hasFd1 = got.includes("FD1-OK");
const hasFd2 = got.includes("FD2-OK");

if (hasFd1 && hasFd2 && !m.halted) {
  console.log(`t02fd2: PASS (fd1=${hasFd1}, fd2=${hasFd2}, ${steps} steps)`);
  process.exit(0);
}
console.error(`t02fd2: FAIL (fd1=${hasFd1}, fd2=${hasFd2}${m.halted ? ", machine halted" : ""})`);
console.error(`  console tail: ${JSON.stringify(got.slice(-200))}`);
process.exit(1);
