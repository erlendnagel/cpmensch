MV(1) -- CP/MENSCH Phase 2 base utilities

NAME
    mv - move/rename a file

SYNOPSIS
    mv <src> <dst>

DESCRIPTION
    Copies `src` to `dst` (like cp(1)), then unlinks `src`
    (IO_CTL UNLINK). If the unlink fails, the error is reported and the
    exit status is 1.

    Errors are reported on fd 1 in the canvas 13a format:

        mv: cannot open source (2)

SEE ALSO
    cp(1), rm(1), ls(1), hd(1)
