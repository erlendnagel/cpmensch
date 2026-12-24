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
N_DIRECT = 3
N_PTRS_PER_BLK = BS // 4  # 128 u32 pointers per 512 B block
N_SINGLE = N_PTRS_PER_BLK
N_DOUBLE = N_PTRS_PER_BLK * N_PTRS_PER_BLK
MAX_FILE_BLOCKS = N_DIRECT + N_SINGLE + N_DOUBLE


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
        if v:
            self.bitmap[byte] |= mask
        else:
            self.bitmap[byte] &= ~mask & 0xFF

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

    def _alloc_ptr_block(self):
        blk = self.alloc_chunk()
        if blk is None:
            raise ValueError("disk full")
        self.img[blk * BS:(blk + 1) * BS] = bytes(BS)
        return blk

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
        """file_block 0..2 direct, 3..130 single indirect, 131..16514 double indirect."""
        if file_block < N_DIRECT:
            self._wr_inode_field(ino, 8 + 4 * file_block, struct.pack("<I", fs_block + 1))
        elif file_block < N_DIRECT + N_SINGLE:
            iptr_off = 20
            iptr = struct.unpack("<I", self.inodes[ino][iptr_off:iptr_off + 4])[0]
            if iptr == 0:
                iblk = self._alloc_ptr_block()
                self._wr_inode_field(ino, iptr_off, struct.pack("<I", iblk + 1))
            else:
                iblk = iptr - 1
            idx = file_block - N_DIRECT
            off = iblk * BS + 4 * idx
            self.img[off:off + 4] = struct.pack("<I", fs_block + 1)
        elif file_block < MAX_FILE_BLOCKS:
            dptr_off = 24
            dptr = struct.unpack("<I", self.inodes[ino][dptr_off:dptr_off + 4])[0]
            if dptr == 0:
                dblk = self._alloc_ptr_block()
                self._wr_inode_field(ino, dptr_off, struct.pack("<I", dblk + 1))
            else:
                dblk = dptr - 1

            idx = file_block - (N_DIRECT + N_SINGLE)
            l1_idx = idx // N_PTRS_PER_BLK
            l2_idx = idx % N_PTRS_PER_BLK

            l1_off = dblk * BS + 4 * l1_idx
            l1_ptr = struct.unpack("<I", self.img[l1_off:l1_off + 4])[0]
            if l1_ptr == 0:
                l1_blk = self._alloc_ptr_block()
                self.img[l1_off:l1_off + 4] = struct.pack("<I", l1_blk + 1)
            else:
                l1_blk = l1_ptr - 1

            l2_off = l1_blk * BS + 4 * l2_idx
            self.img[l2_off:l2_off + 4] = struct.pack("<I", fs_block + 1)
        else:
            raise ValueError("file exceeds hd6fs v3 double-indirect limit")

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

    def _get_file_ptr(self, ino, fb):
        """Return off-by-one block pointer (0 = hole) for file block index fb."""
        if fb < N_DIRECT:
            return struct.unpack("<I", self.inodes[ino][8 + 4 * fb:12 + 4 * fb])[0]
        if fb < N_DIRECT + N_SINGLE:
            iptr = struct.unpack("<I", self.inodes[ino][20:24])[0]
            if iptr == 0:
                return 0
            off = (iptr - 1) * BS + 4 * (fb - N_DIRECT)
            return struct.unpack("<I", self.img[off:off + 4])[0]
        if fb < MAX_FILE_BLOCKS:
            dptr = struct.unpack("<I", self.inodes[ino][24:28])[0]
            if dptr == 0:
                return 0
            idx = fb - (N_DIRECT + N_SINGLE)
            l1_idx = idx // N_PTRS_PER_BLK
            l2_idx = idx % N_PTRS_PER_BLK
            l1_off = (dptr - 1) * BS + 4 * l1_idx
            l1_ptr = struct.unpack("<I", self.img[l1_off:l1_off + 4])[0]
            if l1_ptr == 0:
                return 0
            l2_off = (l1_ptr - 1) * BS + 4 * l2_idx
            return struct.unpack("<I", self.img[l2_off:l2_off + 4])[0]
        return 0

    def read_file_data(self, ino):
        size = struct.unpack("<I", self.inodes[ino][4:8])[0]
        out = bytearray()
        fb = 0
        while len(out) < size:
            ptr = self._get_file_ptr(ino, fb)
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
    for d in ("boot", "bin", "lib", "include", "etc", "src", "doc", "tmp", "home", "mnt"):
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
    """Check an hd6fs v3 image (bytes). Returns (errs, img, nref)."""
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
        if bit // 8 >= len(bitmap):
            return None
        return (bitmap[bit // 8] >> (bit % 8)) & 1

    def set_used(blk, used, errs):
        b = get_bit(blk)
        if used and b != 1:
            errs.append(f"block {blk} used but bitmap clear")
        if not used and b != 0:
            errs.append(f"block {blk} free but bitmap set")

    for b in range(0, dstart):
        set_used(b, True, errs)

    itab = img[istart * BS:(istart + icount // 8) * BS]
    referenced = {}

    def read_u32(off):
        if off + 4 > len(img):
            return 0
        return struct.unpack("<I", img[off:off + 4])[0]

    def walk(ino, depth=0, dirblk=None, diroff=0):
        if ino == 0 or ino >= icount or depth > 16:
            errs.append(f"bad inode ref {ino}")
            if dirblk is not None:
                dangling.append((dirblk, diroff))
            return
        raw = itab[ino * INODE_SZ:(ino + 1) * INODE_SZ]
        if not any(raw) and dirblk is not None:
            errs.append(f"dirent points at zeroed inode {ino}")
            dangling.append((dirblk, diroff))
            return
        typ = struct.unpack("<H", raw[0:2])[0]
        size = struct.unpack("<I", raw[4:8])[0]
        d_ptrs = list(struct.unpack("<III", raw[8:20]))
        iptr = struct.unpack("<I", raw[20:24])[0]
        dptr = struct.unpack("<I", raw[24:28])[0]
        nblocks = (size + BS - 1) // BS

        def mark_ptr(p):
            if p == 0:
                return
            blk = p - 1
            if blk >= blocks:
                errs.append(f"ino {ino}: ptr {p} out of range")
                return
            if blk in referenced:
                errs.append(f"block {blk} referenced twice")
            referenced[blk] = ino
            set_used(blk, True, errs)

        for i in range(min(nblocks, N_DIRECT)):
            mark_ptr(d_ptrs[i])

        if nblocks > N_DIRECT and iptr:
            mark_ptr(iptr)
            iblk = iptr - 1
            if iblk < blocks:
                for i in range(min(nblocks - N_DIRECT, N_SINGLE)):
                    mark_ptr(read_u32(iblk * BS + 4 * i))

        if nblocks > N_DIRECT + N_SINGLE and dptr:
            mark_ptr(dptr)
            dblk = dptr - 1
            if dblk < blocks:
                rem = nblocks - (N_DIRECT + N_SINGLE)
                n_l1 = min((rem + N_PTRS_PER_BLK - 1) // N_PTRS_PER_BLK, N_PTRS_PER_BLK)
                for l1_i in range(n_l1):
                    l1_p = read_u32(dblk * BS + 4 * l1_i)
                    if l1_p:
                        mark_ptr(l1_p)
                        l1_blk = l1_p - 1
                        if l1_blk < blocks:
                            n_l2 = min(rem - l1_i * N_PTRS_PER_BLK, N_PTRS_PER_BLK)
                            for l2_i in range(n_l2):
                                mark_ptr(read_u32(l1_blk * BS + 4 * l2_i))

        def fb_ptr(fb):
            if fb < N_DIRECT:
                return d_ptrs[fb]
            if fb < N_DIRECT + N_SINGLE:
                if not iptr or (iptr - 1) >= blocks:
                    return 0
                return read_u32((iptr - 1) * BS + 4 * (fb - N_DIRECT))
            if fb < MAX_FILE_BLOCKS:
                if not dptr or (dptr - 1) >= blocks:
                    return 0
                idx = fb - (N_DIRECT + N_SINGLE)
                l1_p = read_u32((dptr - 1) * BS + 4 * (idx // N_PTRS_PER_BLK))
                if not l1_p or (l1_p - 1) >= blocks:
                    return 0
                return read_u32((l1_p - 1) * BS + 4 * (idx % N_PTRS_PER_BLK))
            return 0

        if typ == T_DIR:
            data = bytearray()
            for i in range(nblocks):
                p = fb_ptr(i)
                data += img[(p - 1) * BS:p * BS] if p else bytes(BS)
            for off in range(0, min(size, len(data)) - DIRENT_SZ + 1, DIRENT_SZ):
                ent = data[off:off + DIRENT_SZ]
                if ent[0] == 0:
                    continue
                child = struct.unpack("<H", ent[2:4])[0]
                p = fb_ptr(off // BS)
                walk(child, depth + 1, (p - 1) if p else None, off)

    walk(ROOT_INO)

    for bit in range((dstart + 7) // 8, (blocks + 7) // 8):
        chunk0 = bit * 8
        if get_bit(chunk0) == 1 and not any(b in referenced for b in range(chunk0, min(chunk0 + 8, blocks))):
            errs.append(f"chunk at block {chunk0} bitmap set but unreferenced")

    if repair and errs:
        for (blk, off) in dangling:
            if blk is not None:
                img[blk * BS + off:blk * BS + off + DIRENT_SZ] = bytes(DIRENT_SZ)
        for bit in range((dstart + 7) // 8, (blocks + 7) // 8):
            chunk0 = bit * 8
            byte, mask = bit // 8, 1 << (bit % 8)
            off = bstart * BS + byte
            if off >= len(img):
                continue
            if any(b in referenced for b in range(chunk0, min(chunk0 + 8, blocks))):
                img[off] |= mask
            else:
                img[off] &= ~mask & 0xFF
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
        print("fsck: FAIL")
        [print("  " + e) for e in errs[:20]]
        return 1
    print(f"fsck: clean ({len(data) // BS} blocks, {nref} data blocks referenced)")
    return 0


def fsck_repair(path):
    data = _read_image(path)
    errs, img, nref = fsck_data(data, repair=True)
    if errs:
        print("fsck-repair: FAIL (unrecoverable)")
        [print("  " + e) for e in errs[:20]]
        return 1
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

