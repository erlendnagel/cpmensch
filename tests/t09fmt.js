#!/usr/bin/env node
"use strict";

// t09fmt: host-only Phase 4.1 format tests. No emulator, no build/
// artifacts: byte-level checks of the object/image format extensions.
//   - mko65.py: single-bank output byte-identical to the pre-4.1 layout;
//     multi-bank TLV type-2 bank map emitted BEFORE type 1 with exact
//     [count][bank][off][len][flags] entries and blobs in file order.
//   - mkldobj.py: RT_LONG_* ($84/$86/$87 = WORD+4) reloc records on the
//     wire next to unchanged RT_WORD_* records and gap splitting.

const assert = require("assert");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFileSync } = require("child_process");
const root = path.join(__dirname, "..");
const MKO65 = path.join(root, "tools/host/mko65.py");
const MKLDOBJ = path.join(root, "tools/host/mkldobj.py");

const work = fs.mkdtempSync(path.join(os.tmpdir(), "t09fmt-"));

function run(sysargv) {
  return execFileSync("python3", sysargv, { cwd: root, stdio: "pipe" });
}
function runFails(sysargv) {
  try {
    execFileSync("python3", sysargv, { cwd: root, stdio: "pipe" });
    return false;
  } catch (e) {
    return true;
  }
}

try {
  // ---- mko65.py single-bank: byte-identical to the pre-4.1 layout ------
  const text = Buffer.alloc(300);
  for (let i = 0; i < text.length; i++) text[i] = (i * 7) & 0xFF;
  const bin = path.join(work, "t.bin");
  const x65 = path.join(work, "t.x65");
  fs.writeFileSync(bin, text);
  run([MKO65, bin, x65, "0x0000", "4096", "0"]);
  const o = fs.readFileSync(x65);
  const hdr = Buffer.alloc(26);
  hdr[0] = 1; hdr[2] = 0x6F; hdr[3] = 0x36; hdr[4] = 0x35; // "o65"
  hdr.writeUInt16LE(0x8A00, 6);
  hdr.writeUInt16LE(0, 8);            // tbase
  hdr.writeUInt16LE(text.length, 10); // tlen
  hdr.writeUInt16LE(text.length, 12); // dbase
  hdr.writeUInt16LE(0, 14);           // dlen
  hdr.writeUInt16LE(text.length, 16);// bbase
  hdr.writeUInt16LE(0, 18);           // blen
  hdr.writeUInt16LE(0, 20);           // zbase
  hdr.writeUInt16LE(0, 22);           // zlen
  hdr.writeUInt16LE(0x200, 24);       // stack
  const tlv1 = Buffer.from([4, 1, 0x00, 0x10, 0, 0, 0]); // heap=4096 entry=0 term
  const expected = Buffer.concat([hdr, tlv1, text, Buffer.from([0, 0, 0, 0])]);
  assert.deepStrictEqual(o, expected, "single-bank image must be byte-identical");

  // ---- mko65.py two-bank image (absolute banks: primary=2, extra bank 3) --
  const far1 = Buffer.alloc(100);
  for (let i = 0; i < far1.length; i++) far1[i] = 0xA0 + (i & 0x0F);
  const far1Path = path.join(work, "far1.bin");
  const x652 = path.join(work, "t2.x65");
  fs.writeFileSync(far1Path, far1);
  run([MKO65, bin, x652, "0x0000", "4096", "0", "primary=2", `bank=3=${far1Path}`]);
  const o2 = fs.readFileSync(x652);
  // header identical to single-bank
  assert.deepStrictEqual(o2.subarray(0, 26), hdr, "2-bank header unchanged");
  // TLV type 2 first: [len][02][count=2][entry0][entry1]
  // entry = [bank u8][off u16][len u16][flags u8] = 6 bytes
  const len2 = 1 + 6 * 2; // count byte + 2 entries
  assert.strictEqual(o2[26], len2, "type-2 record length");
  assert.strictEqual(o2[27], 2, "type-2 record type");
  assert.strictEqual(o2[28], 2, "bank count");
  assert.strictEqual(o2[29], 2, "entry0 bank = primary 2");
  assert.strictEqual(o2.readUInt16LE(30), 0, "entry0 off");
  assert.strictEqual(o2.readUInt16LE(32), text.length, "entry0 len = tlen");
  assert.strictEqual(o2[34], 0, "entry0 flags");
  assert.strictEqual(o2[35], 3, "entry1 bank = 3");
  assert.strictEqual(o2.readUInt16LE(36), 0, "entry1 off");
  assert.strictEqual(o2.readUInt16LE(38), far1.length, "entry1 len");
  assert.strictEqual(o2[40], 0, "entry1 flags");
  // then type 1 record + terminator, exactly as single-bank
  const t1at = 26 + 2 + len2;
  assert.deepStrictEqual(o2.subarray(t1at, t1at + 7), tlv1, "type-1 record after type-2");
  // blobs in file order: primary text, then the extra blob, then reloc terminators
  const blobAt = t1at + 7;
  assert.deepStrictEqual(o2.subarray(blobAt, blobAt + text.length), text, "primary blob");
  assert.deepStrictEqual(o2.subarray(blobAt + text.length, blobAt + text.length + far1.length),
    far1, "extra blob follows primary blob");
  assert.deepStrictEqual([...o2.subarray(blobAt + text.length + far1.length)], [0, 0, 0, 0],
    "reloc terminators trail the last blob");
  assert.strictEqual(o2.length, blobAt + text.length + far1.length + 4, "2-bank total size");

  // ---- mko65.py extra banks are sorted; contiguous runs accepted ----------
  const far3 = Buffer.from([1, 2, 3]);
  const far4 = Buffer.from([4, 5]);
  const far3Path = path.join(work, "far3.bin");
  const far4Path = path.join(work, "far4.bin");
  const x653 = path.join(work, "t3.x65");
  fs.writeFileSync(far3Path, far3);
  fs.writeFileSync(far4Path, far4);
  run([MKO65, bin, x653, "0x0000", "4096", "0", "primary=2",
    `bank=4=${far4Path}`, `bank=3=${far3Path}`]); // given out of order
  const o3 = fs.readFileSync(x653);
  assert.strictEqual(o3[28], 3, "3-bank count");
  assert.strictEqual(o3[29], 2, "entry0 bank = primary");
  assert.strictEqual(o3[35], 3, "entry1 bank sorted first");
  assert.strictEqual(o3.readUInt16LE(38), far3.length, "entry1 len");
  assert.strictEqual(o3[41], 4, "entry2 bank sorted second");
  assert.strictEqual(o3.readUInt16LE(44), far4.length, "entry2 len");

  // ---- mko65.py rejects bad bank specs -----------------------------------
  assert.ok(runFails([MKO65, bin, x65, "0x0000", "4096", "0", `bank=3=${far1Path}`]),
    "bank= without primary must be rejected");
  assert.ok(runFails([MKO65, bin, x65, "0x0000", "4096", "0", "primary=2"]),
    "primary without bank= must be rejected");
  assert.ok(runFails([MKO65, bin, x65, "0x0000", "4096", "0", "primary=0", `bank=3=${far1Path}`]),
    "primary bank 0 (kernel) must be rejected");
  assert.ok(runFails([MKO65, bin, x65, "0x0000", "4096", "0", "primary=16", `bank=3=${far1Path}`]),
    "primary bank 16 must be rejected");
  assert.ok(runFails([MKO65, bin, x65, "0x0000", "4096", "0", "primary=2", `bank=4=${far1Path}`]),
    "non-contiguous banks must be rejected");
  assert.ok(runFails([MKO65, bin, x65, "0x0000", "4096", "0", "primary=2",
    `bank=3=${far1Path}`, `bank=3=${far1Path}`]),
    "duplicate bank must be rejected");
  assert.ok(runFails([MKO65, bin, x65, "0x0000", "4096", "0", "noequals"]),
    "spec without = must be rejected");
  const big = path.join(work, "big.bin");
  fs.writeFileSync(big, Buffer.alloc(0x10001));
  assert.ok(runFails([MKO65, bin, x65, "0x0000", "4096", "0", "primary=2", `bank=3=${big}`]),
    "blob over 64 KB must be rejected");

  // ---- mkldobj.py: LONG reloc records on the wire ------------------------
  // text: 8 bytes; relocs at off 2 (LONG ext $84, undef 0) and off 5
  // (LONG text-local $86, symref 0x10); data reloc at dataoff 1
  // (LONG data-local $87, symref 0x20 -> module-flat 8+1=9).
  const obj = path.join(work, "t.o65");
  run([MKLDOBJ, obj, "8", "4", "aa bb cc dd ee ff 11 22", "01 02 03 04",
    "extsym", "2:84:0,5:86:16", "1:87:32", "main:2:0"]);
  const b = fs.readFileSync(obj);
  assert.strictEqual(b.readUInt16LE(6), 0x9A00, "obj mode word");
  assert.strictEqual(b.readUInt16LE(10), 8, "obj tlen");
  assert.strictEqual(b.readUInt16LE(14), 4, "obj dlen");
  assert.strictEqual(b[26], 0, "obj TLV terminator");
  // text at 27..34, data at 35..38
  // undefs at 39: count u16 = 1, then len+name
  let p = 39;
  assert.strictEqual(b.readUInt16LE(p), 1, "undef count");
  p += 2;
  assert.strictEqual(b[p], 6, "undef name len");
  p += 1 + 6;
  // text reloc table: [delta=2][type=0x84][symref u16=0] [delta=3][type=0x86][symref=0x10] [00]
  assert.strictEqual(b[p], 2, "trel delta 1");
  assert.strictEqual(b[p + 1], 0x84, "trel type LONG ext");
  assert.strictEqual(b.readUInt16LE(p + 2), 0, "trel symref 1");
  assert.strictEqual(b[p + 4], 3, "trel delta 2");
  assert.strictEqual(b[p + 5], 0x86, "trel type LONG txt");
  assert.strictEqual(b.readUInt16LE(p + 6), 0x10, "trel symref 2");
  assert.strictEqual(b[p + 8], 0, "trel terminator");
  p += 9;
  // data reloc table: csv off 1 -> module-flat 9; delta 9 from 0
  assert.strictEqual(b[p], 9, "drel delta (module-flat)");
  assert.strictEqual(b[p + 1], 0x87, "drel type LONG dat");
  assert.strictEqual(b.readUInt16LE(p + 2), 0x20, "drel symref");
  assert.strictEqual(b[p + 4], 0, "drel terminator");
  p += 5;
  // exports: count u16 = 1, len+name+segid+off
  assert.strictEqual(b.readUInt16LE(p), 1, "export count");
  p += 2;
  assert.strictEqual(b[p], 4, "export name len");
  assert.strictEqual(b.subarray(p + 1, p + 5).toString("latin1"), "main", "export name");
  assert.strictEqual(b[p + 5], 2, "export segid TXT");
  assert.strictEqual(b.readUInt16LE(p + 6), 0, "export off");
  assert.strictEqual(p + 8, b.length, "object total size");

  // WORD records unchanged + gap splitting still works with LONG types.
  // (Reloc off 0 is invalid per dialect - delta 0 ends the table - so the
  // first record sits at off 1.)
  const bigText = "aa ".repeat(300).trim(); // 300 bytes
  const obj3 = path.join(work, "t3.o65");
  run([MKLDOBJ, obj3, "300", "0", bigText, "", "",
    "1:80:0,300:84:1", "", ""]);
  const b3 = fs.readFileSync(obj3);
  let r = 27 + 300 + 2;
  assert.strictEqual(b3[r], 1, "word reloc delta");
  assert.strictEqual(b3[r + 1], 0x80, "WORD ext type unchanged");
  assert.strictEqual(b3.readUInt16LE(r + 2), 0, "WORD symref");
  r += 4;
  // delta 299 > 255 -> gap entry [255][00][0000] then delta 44
  assert.strictEqual(b3[r], 255, "gap delta");
  assert.strictEqual(b3[r + 1], 0x00, "gap type");
  assert.strictEqual(b3.readUInt16LE(r + 2), 0, "gap symref");
  r += 4;
  assert.strictEqual(b3[r], 44, "remaining delta after gap");
  assert.strictEqual(b3[r + 1], 0x84, "LONG ext type after gap");
  assert.strictEqual(b3.readUInt16LE(r + 2), 1, "LONG symref after gap");

  console.log("t09fmt: PASS (mko65 single-bank byte-identical, TLV type-2 bank map " +
    "layout/order, bank spec validation, mkldobj RT_LONG wire records + gap splitting; no emulator)");
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
