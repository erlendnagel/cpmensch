MKDIR(1) -- CP/MENSCH Phase 2 base utilities

NAME
    mkdir - create a directory

SYNOPSIS
    mkdir <path>

DESCRIPTION
    Creates directory `path` (IO_CTL MKDIR) with an empty hd6fs
    directory inode. Fails with errno 17 (EEXIST) if the name already
    exists.

    Errors are reported on fd 1 in the canvas 13a format:

        mkdir: mkdir failed (17)

    and the exit status is 1 (0 on success).

SEE ALSO
    rmdir(1), rm(1), ls(1), hd(1)
