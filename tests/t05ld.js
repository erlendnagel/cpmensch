#!/usr/bin/env node
/* t05ld.js — Phase 3 step 3 acceptance (docs/MENSCH-OS-Phase3-Step-Plan.md):
 * lock the on-target linker ld816 with a two-module link. Boot the kernel,
 * run
 *   ld816 /tmp/a.o65 /tmp/b.o65 > /o
 *   cp /o /bin/o.x65
 *   o
 *   echo $?
 * in the shell, then verify two things byte-exact: (1) the console transcript
 * against tests/golden/t05ld.console.txt (the linked program exits with
 * status 52 = $1234 & $FF, so `echo $?` prints 52), and (2) /tmp/o.x65 read
 * back out of the emulated SD image (m.ch.sd, hd6fs v3) against the host
 * ca65/ld65 reference build/t05ld.ref.x65. (The console input ring holds
 * ~62 B, so the script uses short names and the /o scratch file.)
 * Run directly (node tests/t05ld.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t05ld.txt")));
m.reset();
const steps = m.run(60000000, 60000000);

/* hd6fs v3 reader (tools/host/mksd.py layout): block 1 superblock, 64 B
 * inodes at inode_start, dirents 32 B (len, typ, ino u16, name), direct
 * ptrs at inode+8/+12/+16 and single-indirect ptr at inode+20, all block
 * pointers stored off by one (0 = hole).
 */
function hd6fsReadFile(img, name) {
  const BS = 512;
  const u16 = (o) => img[o] | (img[o + 1] << 8);
  const u32 = (o) => (img[o] | (img[o + 1] << 8) | (img[o + 2] << 16) | (img[o + 3] << 24)) >>> 0;
  const sb = BS;
  const inodeStart = u32(sb + 20) * BS;
  const inoBase = (ino) => inodeStart + ino * 64;
  function readData(base, size) {
    const out = Buffer.alloc(size);
    for (let fb = 0, off = 0; off < size; fb++, off += BS) {
      let ptr = 0;
      if (fb < 3) ptr = u32(base + 8 + 4 * fb);
      else {
        const iptr = u32(base + 20);
        if (iptr) ptr = u32((iptr - 1) * BS + 4 * (fb - 3));
      }
      if (!ptr) break;
      out.set(img.subarray((ptr - 1) * BS, (ptr - 1) * BS + Math.min(BS, size - off)), off);
    }
    return out;
  }
  let ino = 1;
  for (const comp of name.split("/").filter(Boolean)) {
    const base = inoBase(ino);
    const dir = readData(base, u32(base + 4));
    let next = 0;
    for (let off = 0; off + 32 <= dir.length; off += 32) {
      const len = dir[off];
      if (!len) break;
      if (dir.subarray(off + 4, off + 4 + len).toString("latin1") === comp) { next = dir[off + 2] | (dir[off + 3] << 8); break; }
    }
    if (!next) return null;
    ino = next;
  }
  const base = inoBase(ino);
  return readData(base, u32(base + 4));
}

const got = Buffer.from(m.uart.console);
const want = fs.readFileSync(path.join(__dirname, "golden", "t05ld.console.txt"));
const out = hd6fsReadFile(m.ch.sd, "o");
const ref = fs.readFileSync(path.join(root, "build", "t05ld.ref.x65"));

let ok = got.equals(want) && !m.halted;
if (!ok) {
  console.error(`t05ld: FAIL console (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
  const n = Math.min(got.length, want.length);
  for (let i = 0; i < n; i++) {
    if (got[i] !== want[i]) {
      console.error(`  first diff at byte ${i}: got 0x${got[i].toString(16)}, want 0x${want[i].toString(16)}`);
      console.error(`  context got : ${JSON.stringify(got.subarray(Math.max(0, i - 20), i + 20).toString("latin1"))}`);
      console.error(`  context want: ${JSON.stringify(want.subarray(Math.max(0, i - 20), i + 20).toString("latin1"))}`);
      break;
    }
  }
}
if (!out) {
  ok = false;
  console.error("t05ld: FAIL /o not found in emulated SD image");
} else if (!out.equals(ref)) {
  ok = false;
  console.error(`t05ld: FAIL /o not byte-identical to host reference (got ${out.length} bytes, want ${ref.length})`);
  const n = Math.min(out.length, ref.length);
  for (let i = 0; i < n; i++) {
    if (out[i] !== ref[i]) {
      console.error(`  first diff at byte ${i}: got 0x${out[i].toString(16)}, want 0x${ref[i].toString(16)}`);
      break;
    }
  }
}
if (ok) {
  console.log(`t05ld: PASS (console ${got.length} bytes byte-exact, /o ${out.length} bytes byte-identical to host ca65/ld65 artifact, ${steps} steps)`);
  process.exit(0);
}
process.exit(1);
