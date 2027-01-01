#!/usr/bin/env python3
"""mko65.py - wrap a flat 65816 binary into an o65 v1.3 'simple' executable.

Canvas 10b: 26-byte header, mode word bits 15 (CPU=65816) | 11 (simple) |
9 (bsszero), obj bit 12 clear.  TLV option list follows the header; we emit
one OS-header option (type 1) carrying the heap size (u16), then the $00
terminator, then the text segment.  The kernel loader (PROC_NEW) validates
magic + mode word, rejects any non-empty relocation tables (Phase 1 images
are single-bank PBR-relative, so no fixups exist), and loads text at the
allocated 64 KB-aligned region base.

Phase 4.1/4.2 multi-bank extension: optional `primary=N` + `bank=M=file`
arguments emit a TLV type-2 bank-map record BEFORE the type-1 record (the
kmain TLV walk used to stop after a type-1 record; 4.2 walks dynamically and
derives the text offset from the terminator).  Semantics (Phase 4.2):

  - Bank numbers are ABSOLUTE hardware banks.  Bank 0 is the kernel and is
    rejected for multi-bank images; valid banks are 1..15 (the loader also
    requires the run to fit the 1008-block MEMBIT window, i.e. last <= 14).
  - `primary=N` names the bank of the input binary (the primary blob: header
    tlen describes it, the type-1 entry offset is within it, DBR/PBR = N).
  - Each `bank=M=file` appends one extra blob for absolute bank M.  Banks
    must be contiguous ascending from the primary (primary, primary+1, ...)
    so the loader can cover the image with one P_RBASE/P_RLEN run.
  - Multi-bank images are position-fixed: the loader allocates exactly the
    named banks, so only one instance can be loaded at a time.

Type-2 record layout (payload follows [len u8][type u8]):
  count u8                       number of bank entries (primary included)
  per entry, in file/blob order:
    bank u8, off u16, len u16, flags u8
  Semantics: entries are in file order; the primary blob is the text segment
  (immediately after the TLV terminator) and each extra bank's blob
  immediately follows the previous blob.  off = destination offset within
  the target bank (0 = whole-bank blob), len = blob length, flags = zero-fill
  length in 256-byte units (0 = none; the loader zero-fills
  [off+len, off+len+flags*256) from ZEROBUF).  The four empty relocation-table
  terminator bytes trail the last bank blob.

Usage: mko65.py <in.bin> <out.x65> <link-org> <heap-bytes> <entry-offset> [primary=N] [bank=M=file ...]
  primary=N : absolute bank of in.bin (1..15); required with bank= args
  bank=M=file : extra blob for absolute bank M (contiguous from primary)
  With neither, output is byte-identical to the pre-4.1 single-bank layout.
"""
import struct, sys

def main():
    if len(sys.argv) < 6:
        sys.exit(__doc__)
    inp, outp, org, heap, entry = sys.argv[1], sys.argv[2], int(sys.argv[3], 0), int(sys.argv[4], 0), int(sys.argv[5], 0)
    primary = None
    extra = {}
    for spec in sys.argv[6:]:
        if "=" not in spec:
            sys.exit("mko65.py: bad spec %r (want primary=N or bank=M=file)" % spec)
        key, val = spec.split("=", 1)
        if key == "primary":
            if primary is not None:
                sys.exit("mko65.py: duplicate primary spec")
            primary = int(val, 0)
        elif key == "bank":
            if "=" not in val:
                sys.exit("mko65.py: bad bank spec %r (want bank=M=file)" % spec)
            b, f = val.split("=", 1)
            b = int(b, 0)
            if b in extra:
                sys.exit("mko65.py: duplicate bank %d" % b)
            extra[b] = open(f, "rb").read()
            if len(extra[b]) > 0x10000:
                sys.exit("mko65.py: bank %d blob exceeds 64 KB" % b)
        else:
            sys.exit("mko65.py: unknown spec %r" % spec)
    if extra and primary is None:
        sys.exit("mko65.py: bank= args require primary=N")
    if primary is not None and not extra:
        sys.exit("mko65.py: primary=N requires at least one bank=M=file arg")
    if primary is not None:
        if not 1 <= primary <= 15:
            sys.exit("mko65.py: primary bank %d out of range 1..15 (0 is the kernel)" % primary)
        banks = sorted(extra)
        for i, b in enumerate(banks):
            if b != primary + 1 + i:
                sys.exit("mko65.py: banks must be contiguous ascending from primary %d "
                         "(got %s)" % (primary, banks))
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
        payload += bytes([primary]) + struct.pack("<HH", 0, tlen) + bytes([0])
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
    blobs = b"".join(extra[b] for b in sorted(extra)) if extra else b""
    open(outp, "wb").write(hdr + tlv + text + blobs + rel)

if __name__ == "__main__":
    main()
