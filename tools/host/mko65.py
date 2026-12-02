#!/usr/bin/env python3
"""mko65.py - wrap a flat 65816 binary into an o65 v1.3 'simple' executable.

Canvas 10b: 26-byte header, mode word bits 15 (CPU=65816) | 11 (simple) |
9 (bsszero), obj bit 12 clear.  TLV option list follows the header; we emit
one OS-header option (type 1) carrying the heap size (u16), then the $00
terminator, then the text segment.  The kernel loader (PROC_NEW) validates
magic + mode word, rejects any non-empty relocation tables (Phase 1 images
are single-bank PBR-relative, so no fixups exist), and loads text at the
allocated 64 KB-aligned region base.

Usage: mko65.py <in.bin> <out.x65> <link-org> <heap-bytes> <entry-offset>
"""
import struct, sys

def main():
    if len(sys.argv) != 6:
        sys.exit(__doc__)
    inp, outp, org, heap, entry = sys.argv[1], sys.argv[2], int(sys.argv[3], 0), int(sys.argv[4], 0), int(sys.argv[5], 0)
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
    tlv = opt + bytes([0])
    # empty relocation tables for text/data/bss/zpage: each is a single $00
    # terminator byte (canvas 10b: zero offset byte ends each table)
    rel = bytes([0, 0, 0, 0])
    # no undefined references, no exported globals: o65 v1.3 executable ends
    # after relocation tables
    open(outp, "wb").write(hdr + tlv + text + rel)

if __name__ == "__main__":
    main()
