#!/usr/bin/env node
/* t02fd2.js — D80 regression test: child fd-2 writes reach the console.
 *
 * Boots the kernel with a minimal SD image (shell + fd2test applet), runs
 * `fd2test` which writes "FD1-OK" to fd 1 and "FD2-OK" to fd 2. Before the
 * D80 fix, load_image's li_fdc loop corrupted its loop counter (phy pushed
 * Y after tay doubled it), so fd 2 was never copied from parent to child
 * and the fd-2 write returned EBADF silently. After the fix, both lines
 * must appear on the console.
 *
 * Requires build/kernel.bin + build/sd-fd2test.img (built by the targeted
 * build steps, not full build.sh).
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd-fd2test.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t02fd2.txt")));
m.reset();
const steps = m.run(3000000, 3000000);

const got = Buffer.from(m.uart.console).toString("latin1");

const hasFd1 = got.includes("FD1-OK");
const hasFd2 = got.includes("FD2-OK");

if (hasFd1 && hasFd2 && !m.halted) {
  console.log(`t02fd2: PASS (fd1=${hasFd1}, fd2=${hasFd2}, ${steps} steps)`);
  process.exit(0);
}
console.error(`t02fd2: FAIL (fd1=${hasFd1}, fd2=${hasFd2}${m.halted ? ", machine halted" : ""})`);
console.error(`  console output: ${JSON.stringify(got)}`);
process.exit(1);
