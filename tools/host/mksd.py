#!/usr/bin/env python3
"""mksd.py - build / inspect hd6fs v3 SD card images (canvas 10g).

Layout: block 0 boot (zeros), block 1 superblock (+ copy in last block),
then free-space bitmap (8 blocks per bit = 4 KB granularity), then the
inode table (64 B inodes, 8 per block), then data blocks.
Block pointers are stored off by one (0 = hole), per 10g.

Build:  mksd.py <out.img> <size-kb> [name=file.x65 ...]   (files land in /bin)
Fsck:   mksd.py --fsck <image>          (exit 0 = clean)
"""
import struct, sys, os

MAGIC = 0x46443648          # "HD6F"
VERSION = 3
BS = 512
INODE_SZ = 64
DIRENT_SZ = 32
T_FILE, T_DIR = 1, 2
ROOT_INO = 1

class HD6FS:
    def __init__(self, blocks):
        self.blocks = blocks
        self.img = bytearray(blocks * BS)
        self.bitmap_start = 2
        self.bitmap_blocks = (blocks + 8 * BS - 1) // (8 * BS)
        self.inode_start = self.bitmap_start + self.bitmap_blocks
        self.inode_count = 1024
        self.inode_blocks = (self.inode_count * INODE_SZ + BS - 1) // BS
        self.data_start = self.inode_start + self.inode_blocks
        self.bitmap = bytearray(self.bitmap_blocks * BS)
        self.inodes = {}                    # ino -> 64 B bytearray
        self._mark_meta()

    def _mark_meta(self):
        for b in range(0, self.data_start):
            self._set_bit(b, 1)

    def _set_bit(self, blk, v):
        bit = blk // 8
        byte = bit // 8
        if byte >= len(self.bitmap):
            raise ValueError("bitmap overflow")
        mask = 1 << (bit % 8)
        if v: self.bitmap[byte] |= mask
        else: self.bitmap[byte] &= ~mask & 0xFF

    def _get_bit(self, blk):
        bit = blk // 8
        return (self.bitmap[bit // 8] >> (bit % 8)) & 1

    def alloc_chunk(self):
        """Allocate one 4 KB chunk (8 blocks); returns first block or None."""
        n = self.blocks // 8
        for c in range(self.data_start // 8, n):
            if all(self._get_bit(c * 8 + i) == 0 for i in range(8)):
                for i in range(8):
                    self._set_bit(c * 8 + i, 1)
                return c * 8
        return None

    def alloc_inode(self, typ):
        for ino in range(1, self.inode_count):
            if ino not in self.inodes:
                self.inodes[ino] = bytearray(INODE_SZ)
                self._wr_inode_field(ino, 0, struct.pack("<H", typ))
                self._wr_inode_field(ino, 2, bytes([1, 0]))       # nlink=1
                return ino
        return None

    def _ino_off(self, ino):
        return ino * INODE_SZ

    def _wr_inode_field(self, ino, off, data):
        self.inodes[ino][off:off + len(data)] = data

    def set_inode_size(self, ino, size):
        self._wr_inode_field(ino, 4, struct.pack("<I", size))

    def add_block_ptr(self, ino, file_block, fs_block):
        """file_block 0..2 direct, then single indirect (128 entries)."""
        if file_block < 3:
            self._wr_inode_field(ino, 8 + 4 * file_block, struct.pack("<I", fs_block + 1))
        elif file_block < 3 + 128:
            iptr_off = 20
            iptr = struct.unpack("<I", self.inodes[ino][iptr_off:iptr_off + 4])[0]
            if iptr == 0:
                iptr = self.alloc_chunk()
                self._wr_inode_field(ino, iptr_off, struct.pack("<I", iptr + 1))
                self.img[iptr * BS:(iptr + 1) * BS] = bytes(BS)  # zero the indirect block (ptr stored off by one)
            else:
                iptr -= 1
            self.img[iptr * BS + 4 * (file_block - 3):iptr * BS + 4 * (file_block - 3) + 4] = struct.pack("<I", fs_block + 1)
        else:
            raise ValueError("double indirect not needed for phase 1 applets")

    def add_dirent(self, dir_ino, name, ino, typ):
        if not hasattr(self, "dirbuf"):
            self.dirbuf = {}
        data = self.dirbuf.get(dir_ino, b"")
        nameb = name.encode()[:28]
        ent = bytes([len(nameb), typ]) + struct.pack("<H", ino) + nameb + bytes(DIRENT_SZ - 4 - len(nameb))
        self.dirbuf[dir_ino] = data + ent

    def new_dir(self, name, parent_ino):
        ino = self.alloc_inode(T_DIR)
        self.add_dirent(parent_ino, name, ino, T_DIR)
        return ino

    def new_file(self, name, parent_ino, content):
        ino = self.alloc_inode(T_FILE)
        self.add_dirent(parent_ino, name, ino, T_FILE)
        self.write_file_data(ino, content)
        return ino

    def write_file_data(self, ino, data):
        # free old blocks
        for fb in range((len(self.read_file_data(ino)) + BS - 1) // BS if ino in self.inodes else 0):
            pass  # fresh files only in mkfs; keep simple
        self.set_inode_size(ino, len(data))
        off = 0
        fb = 0
        while off < len(data):
            chunk = self.alloc_chunk()
            if chunk is None:
                raise ValueError("disk full")
            self.add_block_ptr(ino, fb, chunk)
            n = min(BS, len(data) - off)
            self.img[chunk * BS:chunk * BS + n] = data[off:off + n]
            off += n
            fb += 1

    def read_file_data(self, ino):
        size = struct.unpack("<I", self.inodes[ino][4:8])[0]
        out = bytearray()
        fb = 0
        while len(out) < size:
            ptr = struct.unpack("<I", self.inodes[ino][8 + 4 * fb:12 + 4 * fb])[0] if fb < 3 else 0
            if fb >= 3:
                iptr = struct.unpack("<I", self.inodes[ino][20:24])[0]
                if iptr == 0:
                    ptr = 0
                else:
                    ptr = struct.unpack("<I", self.img[(iptr - 1) * BS + 4 * (fb - 3):(iptr - 1) * BS + 4 * (fb - 3) + 4])[0]
            blk = ptr - 1 if ptr else None
            out += self.img[blk * BS:(blk + 1) * BS] if blk is not None else bytes(BS)
            fb += 1
        return bytes(out[:size])

    def serialize(self):
        for ino, data in getattr(self, "dirbuf", {}).items():
            self.write_file_data(ino, data)
        sb = bytearray(BS)
        sb[0:4] = struct.pack("<I", MAGIC)
        sb[4:6] = struct.pack("<H", VERSION)
        sb[6:8] = struct.pack("<H", BS)
        sb[8:12] = struct.pack("<I", self.blocks)
        sb[12:16] = struct.pack("<I", self.bitmap_start)
        sb[16:20] = struct.pack("<I", self.bitmap_blocks)
        sb[20:24] = struct.pack("<I", self.inode_start)
        sb[24:28] = struct.pack("<I", self.inode_count)
        sb[28:32] = struct.pack("<I", self.data_start)
        sb[32] = 0                                          # dirty flag
        self.img[BS:2 * BS] = sb
        self.img[(self.blocks - 1) * BS:self.blocks * BS] = sb
        self.img[self.bitmap_start * BS:(self.bitmap_start + self.bitmap_blocks) * BS] = self.bitmap
        itab = bytearray(self.inode_blocks * BS)
        for ino, data in self.inodes.items():
            itab[self._ino_off(ino):self._ino_off(ino) + INODE_SZ] = data
        self.img[self.inode_start * BS:(self.inode_start + self.inode_blocks) * BS] = itab
        return bytes(self.img)


def build(out_path, size_kb, files):
    blocks = size_kb * 1024 // BS
    fs = HD6FS(blocks)
    root = fs.alloc_inode(T_DIR)
    assert root == ROOT_INO
    for d in ("boot", "bin", "lib", "etc", "src", "doc", "tmp", "home", "mnt"):
        fs.new_dir(d, root)
    bin_ino = None
    root_data = fs.dirbuf.get(root, b"")
    for ent_off in range(0, len(root_data), DIRENT_SZ):
        ent = root_data[ent_off:ent_off + DIRENT_SZ]
        if ent[0] and ent[4:4 + ent[0]] == b"bin":
            bin_ino = struct.unpack("<H", ent[2:4])[0]
    assert bin_ino
    def dir_ino_of(d):
        data = fs.dirbuf.get(root, b"")
        for off in range(0, len(data), DIRENT_SZ):
            ent = data[off:off + DIRENT_SZ]
            if ent[0] and ent[4:4 + ent[0]] == d.encode():
                return struct.unpack("<H", ent[2:4])[0]
        raise ValueError("no such dir: " + d)
    for spec in files:
        name, path = spec.split("=", 1)
        if "/" in name:
            d, base = name.split("/", 1)
            parent = root if d == "" else dir_ino_of(d)
            fs.new_file(base, parent, open(path, "rb").read())
        else:
            fs.new_file(name + ".x65", bin_ino, open(path, "rb").read())
    img = fs.serialize()
    open(out_path, "wb").write(img)
    print(f"mksd: {out_path} {blocks} blocks, {len(img)} bytes")


def fsck_data(img, repair=False):
    """Check an hd6fs v3 image (bytes). Returns (errs, img). With repair=True and
    errors present, applies the recoverable-class fixes (canvas 26c t01cut:
    'fsck clean or recoverable-in fsck-repair'): drops dirents whose child inode
    is missing or zeroed (torn create), rebuilds the data-area bitmap from the
    referenced set, clears the superblock dirty flag and re-syncs its copy, then
    re-checks. Unrepairable classes (ptr out of range, block referenced twice)
    still fail."""
    img = bytearray(img)
    blocks = len(img) // BS
    errs = []
    dangling = []                     # (dir_block, dirent_off) entries to drop
    if len(img) < 2 * BS:
        return ["image shorter than a superblock"], bytes(img), 0
    sb = img[BS:2 * BS]
    if struct.unpack("<I", sb[0:4])[0] != MAGIC:
        errs.append("bad superblock magic")
    if struct.unpack("<I", img[(blocks - 1) * BS:(blocks - 1) * BS + 4])[0] != MAGIC:
        errs.append("bad superblock copy magic")
    if "bad superblock magic" in errs:
        return errs, bytes(img), 0
    bstart, bblocks = struct.unpack("<II", sb[12:20])
    istart, icount = struct.unpack("<II", sb[20:28])
    dstart = struct.unpack("<I", sb[28:32])[0]
    bitmap = img[bstart * BS:(bstart + bblocks) * BS]
    def get_bit(blk):
        bit = blk // 8
        if bit // 8 >= len(bitmap): return None
        return (bitmap[bit // 8] >> (bit % 8)) & 1
    def set_used(blk, used, errs):
        b = get_bit(blk)
        if used and b != 1: errs.append(f"block {blk} used but bitmap clear")
        if not used and b != 0: errs.append(f"block {blk} free but bitmap set")
    for b in range(0, dstart):
        set_used(b, True, errs)
    # walk inodes
    itab = img[istart * BS:(istart + icount // 8) * BS]
    referenced = {}
    def walk(ino, depth=0, dirblk=None, diroff=0):
        if ino == 0 or ino >= icount or depth > 16:
            errs.append(f"bad inode ref {ino}")
            if dirblk is not None: dangling.append((dirblk, diroff))
            return
        raw = itab[ino * INODE_SZ:(ino + 1) * INODE_SZ]
        if not any(raw) and dirblk is not None:
            errs.append(f"dirent points at zeroed inode {ino}")
            dangling.append((dirblk, diroff))
            return
        typ = struct.unpack("<H", raw[0:2])[0]
        size = struct.unpack("<I", raw[4:8])[0]
        ptrs = list(struct.unpack("<III", raw[8:20])) + [struct.unpack("<I", raw[20:24])[0]]
        nblocks = (size + BS - 1) // BS
        def mark_ptr(p):
            if p == 0: return
            blk = p - 1
            if blk >= blocks: errs.append(f"ino {ino}: ptr {p} out of range"); return
            if blk in referenced: errs.append(f"block {blk} referenced twice")
            referenced[blk] = ino
            set_used(blk, True, errs)
        for i, p in enumerate(ptrs[:3]):
            if i < nblocks: mark_ptr(p)
        if nblocks > 3 and ptrs[3]:
            mark_ptr(ptrs[3])
            iblk = ptrs[3] - 1
            for i in range(max(0, nblocks - 3)):
                p = struct.unpack("<I", img[iblk * BS + 4 * i:iblk * BS + 4 * i + 4])[0]
                mark_ptr(p)
        if typ == T_DIR:
            data = bytearray()
            for i in range(nblocks):
                p = ptrs[i] if i < 3 else struct.unpack("<I", img[(ptrs[3] - 1) * BS + 4 * (i - 3):(ptrs[3] - 1) * BS + 4 * (i - 3) + 4])[0] if ptrs[3] else 0
                data += img[(p - 1) * BS:p * BS] if p else bytes(BS)
            for off in range(0, min(size, len(data)) - DIRENT_SZ + 1, DIRENT_SZ):
                ent = data[off:off + DIRENT_SZ]
                if ent[0] == 0: continue
                child = struct.unpack("<H", ent[2:4])[0]
                fb = off // BS
                p = ptrs[fb] if fb < 3 else struct.unpack("<I", img[(ptrs[3] - 1) * BS + 4 * (fb - 3):(ptrs[3] - 1) * BS + 4 * (fb - 3) + 4])[0] if ptrs[3] else 0
                walk(child, depth + 1, (p - 1) if p else None, off)
    walk(ROOT_INO)
    # 4 KB allocation granularity: a set bit (chunk of 8 blocks) is valid if
    # at least one block of the chunk is referenced (canvas 10g)
    for bit in range((dstart + 7) // 8, (blocks + 7) // 8):
        chunk0 = bit * 8
        if get_bit(chunk0) == 1 and not any(b in referenced for b in range(chunk0, min(chunk0 + 8, blocks))):
            errs.append(f"chunk at block {chunk0} bitmap set but unreferenced")
    if repair and errs:
        for (blk, off) in dangling:
            if blk is not None:
                img[blk * BS + off:blk * BS + off + DIRENT_SZ] = bytes(DIRENT_SZ)
        # rebuild data-area bitmap bits (chunk granularity, canvas 10g) from the
        # referenced set; bits covering metadata blocks are left untouched
        for bit in range((dstart + 7) // 8, (blocks + 7) // 8):
            chunk0 = bit * 8
            byte, mask = bit // 8, 1 << (bit % 8)
            off = bstart * BS + byte
            if off >= len(img): continue
            if any(b in referenced for b in range(chunk0, min(chunk0 + 8, blocks))):
                img[off] |= mask
            else:
                img[off] &= ~mask & 0xFF
        # superblock: clear dirty flag, re-sync the last-sector copy
        img[BS + 32] = 0
        img[(blocks - 1) * BS:blocks * BS] = img[BS:2 * BS]
        return fsck_data(bytes(img), repair=False)
    return errs, bytes(img), len(referenced)


def _read_image(path):
    if path == "-":
        return sys.stdin.buffer.read()
    return open(path, "rb").read()


def fsck(path):
    data = _read_image(path)
    errs, _, nref = fsck_data(data)
    if errs:
        print("fsck: FAIL"); [print("  " + e) for e in errs[:20]]; return 1
    print(f"fsck: clean ({len(data) // BS} blocks, {nref} data blocks referenced)")
    return 0


def fsck_repair(path):
    data = _read_image(path)
    errs, img, nref = fsck_data(data, repair=True)
    if errs:
        print("fsck-repair: FAIL (unrecoverable)"); [print("  " + e) for e in errs[:20]]; return 1
    was = fsck_data(data, repair=False)[0]
    if was:
        print(f"fsck-repair: recovered ({len(was)} issue(s) repaired, {len(img) // BS} blocks, {nref} data blocks referenced)")
        if path != "-":
            open(path, "wb").write(img)
    else:
        print(f"fsck: clean ({len(data) // BS} blocks, {nref} data blocks referenced)")
    return 0


if __name__ == "__main__":
    if sys.argv[1] == "--fsck":
        sys.exit(fsck(sys.argv[2]))
    if sys.argv[1] == "--fsck-repair":
        sys.exit(fsck_repair(sys.argv[2]))
    out, size_kb = sys.argv[1], int(sys.argv[2], 0)
    build(out, size_kb, sys.argv[3:])
