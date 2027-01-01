#!/usr/bin/env python3
"""mko65.py - wrap a flat 65816 binary into an o65 v1.3 'simple' executable.

Canvas 10b: 26-byte header, mode word bits 15 (CPU=65816) | 11 (simple) |
9 (bsszero), obj bit 12 clear.  TLV option list follows the header; we emit
one OS-header option (type 1) carrying the heap size (u16), then the $00
terminator, then the text segment.  The kernel loader (PROC_NEW) validates
magic + mode word, rejects any non-empty relocation tables (Phase 1 images
are single-bank PBR-relative, so no fixups exist), and loads text at the
allocated 64 KB-aligned region base.

Phase 4.1 multi-bank extension: optional `bank=file` arguments append extra
bank blobs and prepend a TLV type-2 bank-map record BEFORE the type-1 record
(the kmain TLV walk stops after a type-1 record, kmain.asm:2362-2387, so
type 2 must come first; pre-4.2 kernels also read the type-1 payload at
fixed STAGE+27..+31 offsets, so type-2-first images need the 4.2 loader
before they can boot - single-bank output is byte-identical to before).

Type-2 record layout (payload follows [len u8][type u8]):
  count u8                       number of bank entries (bank 0 included)
  per entry, in file/blob order:
    bank u8, off u16, len u16, flags u8
  Semantics: entries are in file order; bank 0's blob is the text segment
  (immediately after the TLV terminator) and each extra bank's blob
  immediately follows the previous blob.  off = destination offset within
  the target bank (0 = whole-bank blob), len = blob length, flags bit 0
  reserved for BSS zero-fill (0 in 4.1).  The four empty relocation-table
  terminator bytes trail the last bank blob.

Usage: mko65.py <in.bin> <out.x65> <link-org> <heap-bytes> <entry-offset> [bank=file ...]
  bank=file: extra bank blob, bank number 1..15 decimal, e.g. 1=far1.bin
"""
import struct, sys

def main():
    if len(sys.argv) < 6:
        sys.exit(__doc__)
    inp, outp, org, heap, entry = sys.argv[1], sys.argv[2], int(sys.argv[3], 0), int(sys.argv[4], 0), int(sys.argv[5], 0)
    extra = {}
    for spec in sys.argv[6:]:
        if "=" not in spec:
            sys.exit("mko65.py: bad bank spec %r (want bank=file)" % spec)
        b, f = spec.split("=", 1)
        b = int(b, 0)
        if not 1 <= b <= 15:
            sys.exit("mko65.py: bank %d out of range 1..15" % b)
        if b in extra:
            sys.exit("mko65.py: duplicate bank %d" % b)
        extra[b] = open(f, "rb").read()
        if len(extra[b]) > 0x10000:
            sys.exit("mko65.py: bank %d blob exceeds 64 KB" % b)
    text = open(inp, "rb").read()
    tbase = org
    tlen = len(text)
    dbase = tbase + tlen
    dlen = 0
    bbase = dbase + dlen
    blen = 0
    zbase = 0
    zlen = 0
    stack = 0x200
    mode = 0x8000 | 0x0800 | 0x0200          # 65816 | simple | bsszero, obj=0
    hdr = bytes([0x01, 0x00]) + b"o65" + bytes([0]) + struct.pack("<H", mode)
    hdr += struct.pack("<HHHHHHHHH", tbase, tlen, dbase, dlen, bbase, blen, zbase, zlen, stack)
    assert len(hdr) == 26
    # TLV: type 1 = OS header; payload: heap u16, entry offset u16
    opt = bytes([4, 1]) + struct.pack("<HH", heap, entry)
    if extra:
        # TLV type 2 = bank map, emitted BEFORE type 1 (see docstring).
        banks = sorted(extra)
        count = 1 + len(banks)
        payload = bytes([count])
        payload += bytes([0]) + struct.pack("<HH", 0, tlen) + bytes([0])
        for b in banks:
            payload += bytes([b]) + struct.pack("<HH", 0, len(extra[b])) + bytes([0])
        tlv = bytes([len(payload), 2]) + payload + opt + bytes([0])
    else:
        tlv = opt + bytes([0])
    # empty relocation tables for text/data/bss/zpage: each is a single $00
    # terminator byte (canvas 10b: zero offset byte ends each table)
    rel = bytes([0, 0, 0, 0])
    # no undefined references, no exported globals: o65 v1.3 executable ends
    # after relocation tables
    blobs = b"".join(extra[b] for b in sorted(extra))
    open(outp, "wb").write(hdr + tlv + text + blobs + rel)

if __name__ == "__main__":
    main()
