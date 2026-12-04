LS(1) -- CP/MENSCH Phase 2 base utilities

NAME
    ls - list directory contents

SYNOPSIS
    ls [path]

DESCRIPTION
    Lists the entries of directory `path`, one name per line, in
    directory order. With no `path`, lists the current working
    directory (IO_GETWD).

    Entries are read with IO_CTL REWINDDIR/READDIR (32-byte hd6fs
    dirents). Output goes to fd 1; errors are reported on fd 1 in the
    canvas 13a format:

        ls: open failed (2)

    and the exit status is 1 (0 on success).

SEE ALSO
    cat(1), cp(1), rm(1), mv(1), mkdir(1), hd(1)
