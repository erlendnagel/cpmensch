CP(1) -- CP/MENSCH Phase 2 base utilities

NAME
    cp - copy a file

SYNOPSIS
    cp <src> <dst>

DESCRIPTION
    Copies file `src` to `dst` in 512-byte chunks via
    IO_OPEN/IO_READ/IO_WRITE/IO_CLOSE. `dst` is created or truncated
    (O_CREAT|O_TRUNC).

    Errors are reported on fd 1 in the canvas 13a format:

        cp: cannot open source (2)

    and the exit status is 1 (0 on success).

SEE ALSO
    mv(1), cat(1), rm(1), ls(1), hd(1)
