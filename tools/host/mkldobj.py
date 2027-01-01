#!/usr/bin/env python3
"""mkldobj.py - build a CP/Mensch o65-dialect OBJECT (.o65, mode.obj=1) fixture.

Our o65 dialect (docs/MENSCH-OS-Board-PCB.md 10b ordering, simplified for the
single-bank 'simple' layout the PROC_NEW loader uses):

  26-byte header: $01,$00,"o65", ver 0, mode u16 @6 ($9A00 = CPU65816|obj|simple|bsszero),
                  tbase u16 @8 = 0, tlen u16 @$A, dbase u16 @$C = 0, dlen u16 @$E,
                  bbase/blen/zbase/zlen = 0, stack u16 @$18
  TLV: single $00 terminator
  text segment (tlen bytes), data segment (dlen bytes)
  undefined refs: u16 count, then per ref: u8 namelen + name
  text reloc table: entries [delta u8][type u8][symref u16], delta 0 ends the table
                  (single-byte delta, no escape; deltas > 255 are split by the
                  producer into type $00 gap entries: advance-only, no write)
                  type $80 = WORD external (symref = undef index),
                       $82 = WORD text-local (symref = text offset),
                       $83 = WORD data-local (symref = data offset)
                  Phase 4.1 LONG types = WORD type + 4 (ld816 patches 3 bytes:
                  word addend u16 + bank addend u8 at the site; resolved value
                  is base+symref+addend for the word and the target segment's
                  bank + bank addend for the bank byte):
                       $84 = LONG external, $86 = LONG text-local,
                       $87 = LONG data-local
  data reloc table: same encoding, but offsets are module-FLAT (tlen+dataoff),
                  matching asm816's record_rel (avoids delta-0 at dataoff 0);
                  this script adds tlen to the csv offsets itself
  exports: u16 count, then per export: u8 namelen + name + segid u8 (2=text,3=data) + off u16

Usage: mkldobj.py <out.o65> <tlen> <dlen> <text hex> <data hex> <undefs csv> <textrelocs csv> <datarelocs csv> <exports csv>
  reloc csv item: off,type,symref   export csv item: name,segid,off   undefs: comma names
"""
import struct, sys

def build(tlen, dlen, text_hex, data_hex, undefs, trelocs, drelocs, exports):
    text = bytes.fromhex(text_hex)
    data = bytes.fromhex(data_hex)
    assert len(text) == tlen and len(data) == dlen, (len(text), tlen, len(data), dlen)
    hdr = bytearray(26)
    hdr[0] = 1; hdr[2:5] = b"o65"
    struct.pack_into("<H", hdr, 6, 0x9A00)      # CPU65816 | obj | simple | bsszero
    struct.pack_into("<H", hdr, 8, 0)            # tbase
    struct.pack_into("<H", hdr, 10, tlen)
    struct.pack_into("<H", hdr, 12, 0)           # dbase
    struct.pack_into("<H", hdr, 14, dlen)
    struct.pack_into("<H", hdr, 24, 0x0400)      # stack
    out = bytes(hdr) + b"\x00" + text + data
    u = undefs.split(",") if undefs else []
    out += struct.pack("<H", len(u))
    for name in u:
        nb = name.encode()
        out += bytes([len(nb)]) + nb
    for is_drel, relocs in ((False, trelocs), (True, drelocs)):
        items = [tuple(int(x, 16) if i == 1 else int(x) for i, x in enumerate(it.split(":"))) for it in relocs.split(",")] if relocs else []
        prev = 0
        for off, typ, sym in items:
            if is_drel:
                off += tlen          # csv offsets are data-relative; wire format is module-flat
            delta = off - prev
            prev = off
            assert 0 < delta <= 0xFFFF, "delta encoding: single byte chunks (dialect)"
            while delta > 255:
                out += bytes([255, 0x00]) + struct.pack("<H", 0)  # gap entry
                delta -= 255
            out += bytes([delta, typ]) + struct.pack("<H", sym)
        out += b"\x00"                           # end of table
    e = [tuple(x.split(":")) for x in exports.split(",")] if exports else []
    out += struct.pack("<H", len(e))
    for name, seg, off in e:
        nb = name.encode()
        out += bytes([len(nb)]) + nb + bytes([int(seg)]) + struct.pack("<H", int(off, 0))
    return out

if __name__ == "__main__":
    a = sys.argv
    open(a[1], "wb").write(build(int(a[2]), int(a[3]), a[4], a[5], a[6], a[7], a[8], a[9]))
