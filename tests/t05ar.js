#!/usr/bin/env node
/* t05ar.js — Phase 3 step 4 acceptance (docs/MENSCH-OS-Phase3-Step-Plan.md):
 * lock the ar + strip applets on-target. Boot the kernel and run /tmp/t.cmd,
 * which does:
 *   ar c /tmp/l.a65 /tmp/a.o65 /tmp/b.o65   (create archive from modules)
 *   ar t /tmp/l.a65                          (byte-exact listing in golden)
 *   ar x /tmp/l.a65 /tmp                     (extract; round-trip)
 *   crc32 /tmp/a.o65, crc32 /tmp/b.o65       (extracted == originals)
 *   ld816 /tmp/a.o65 /tmp/l.a65 > /o ; cp /o /bin/o.x65 ; o ; echo $?  (52)
 *   strip /tmp/a.o65 /tmp/as.o65             (object aux dropped)
 *   strip /bin/crc32.x65 /tmp/sc.x65 ; cp /tmp/sc.x65 /bin/sc.x65 ; sc /tmp/l.a65
 * Then verify byte-exact in the emulated SD image (m.ch.sd, hd6fs v3):
 * /tmp/a.o65, /tmp/b.o65 vs the fixtures, /o vs build/t05ld.ref.x65,
 * /tmp/as.o65 vs the fixture truncated to hdr+TLV+text+data (43 B),
 * /tmp/sc.x65 vs build/crc32.x65 minus its 4 trailing reloc-zero bytes.
 * Console transcript against tests/golden/t05ar.console.txt.
 * Run directly (node tests/t05ar.js) or via rebuild.sh.
 */
"use strict";
const fs = require("fs");
const path = require("path");
const { Machine, loadIncludes } = require(path.join(__dirname, "..", "emu", "mensch.js"));

const root = path.join(__dirname, "..");
const m = new Machine(loadIncludes(root), new Uint8Array(fs.readFileSync(path.join(root, "build", "sd.img"))));
m.loadFlashPage0(fs.readFileSync(path.join(root, "build", "kernel.bin")));
m.uart.inject(fs.readFileSync(path.join(__dirname, "input", "t05ar.txt")));
m.reset();
const steps = m.run(60000000, 60000000);

function hd6fsReadFile(img, name) {
  const BS = 512;
  const u32 = (o) => (img[o] | (img[o + 1] << 8) | (img[o + 2] << 16) | (img[o + 3] << 24)) >>> 0;
  const inodeStart = u32(BS + 20) * BS;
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
const want = fs.readFileSync(path.join(__dirname, "golden", "t05ar.console.txt"));
let ok = got.equals(want) && !m.halted;
if (!ok) {
  console.error(`t05ar: FAIL console (got ${got.length} bytes, want ${want.length}${m.halted ? ", machine halted" : ""})`);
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

function check(name, wantBuf) {
  const f = hd6fsReadFile(m.ch.sd, name);
  if (!f) { ok = false; console.error(`t05ar: FAIL /${name} not found in emulated SD image`); return; }
  if (!f.equals(wantBuf)) {
    ok = false;
    console.error(`t05ar: FAIL /${name} mismatch (got ${f.length} bytes, want ${wantBuf.length})`);
    const n = Math.min(f.length, wantBuf.length);
    for (let i = 0; i < n; i++) if (f[i] !== wantBuf[i]) { console.error(`  first diff at byte ${i}: got 0x${f[i].toString(16)}, want 0x${wantBuf[i].toString(16)}`); break; }
  }
}

check("tmp/a.o65", fs.readFileSync(path.join(__dirname, "input", "t05ld1.o65")));
check("tmp/b.o65", fs.readFileSync(path.join(__dirname, "input", "t05ld2.o65")));
check("o", fs.readFileSync(path.join(root, "build", "t05ld.ref.x65")));
// stripped object = fixture truncated after hdr(26)+TLV(1)+text(14)+data(2)
const obj1 = fs.readFileSync(path.join(__dirname, "input", "t05ld1.o65"));
check("tmp/as.o65", obj1.subarray(0, 26 + 1 + 14 + 2));
const archive = hd6fsReadFile(m.ch.sd, "tmp/l.a65");
if (!archive || archive.subarray(0, 4).toString("hex") !== "61363502") {
  ok = false;
  console.error("t05ar: FAIL missing version 2 archive header");
} else {
  const index = new Map();
  let pos = archive.readUInt32LE(6);
  while (pos < archive.length && archive[pos]) {
    const n = archive[pos++];
    const name = archive.subarray(pos, pos + n).toString("ascii");
    pos += n;
    const off = archive.readUInt32LE(pos);
    const size = archive.readUInt32LE(pos + 4);
    pos += 8;
    index.set(name, archive.subarray(off, off + size));
  }
  const obj2 = fs.readFileSync(path.join(__dirname, "input", "t05ld2.o65"));
  for (const [name, object] of [["main", obj1], ["my_data", obj1],
    ["ext_func", obj2], ["ext_data", obj2]]) {
    if (!index.get(name)?.equals(object)) {
      ok = false;
      console.error(`t05ar: FAIL incorrect index entry for ${name}`);
    }
  }
}
// stripped applet = crc32.x65 without its 4 trailing reloc-terminator bytes
const crc = fs.readFileSync(path.join(root, "build", "crc32.x65"));
check("tmp/sc.x65", crc.subarray(0, crc.length - 4));

if (ok) {
  console.log(`t05ar: PASS (console ${got.length} bytes byte-exact, archive round-trip + relink + stripped exec all byte-exact, ${steps} steps)`);
  process.exit(0);
}
process.exit(1);
