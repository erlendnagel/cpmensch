FSCK(1) -- CP/MENSCH Phase 2 system utilities

NAME
    fsck - read-only hd6fs v3 consistency check

SYNOPSIS
    fsck

DESCRIPTION
    Opens /dev/sd0 and checks the mounted image read-only: the
    superblock magic ("HD6F"), the clear dirty flag (a set flag means a
    power loss mid-write), the total block count, and the superblock
    copy in the last block. /dev/sd0 reads are sequential 512-byte
    blocks from position 0, so fsck walks the image to reach the last
    block. On success, prints on fd 1:

        fsck: clean (8192 blocks)

    On failure prints one of "bad superblock magic", "image dirty
    (power loss)", "bad superblock copy" (exit 1), or the canvas 13a
    error form:

        fsck: open /dev/sd0 failed (errno)

SEE ALSO
    mem(1), hd(1)
