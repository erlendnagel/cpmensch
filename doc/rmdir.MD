RMDIR(1) -- CP/MENSCH Phase 2 base utilities

NAME
    rmdir - remove an empty directory

SYNOPSIS
    rmdir <path>

DESCRIPTION
    Removes directory `path` (IO_CTL RMDIR). The directory must be
    empty, otherwise errno 39 (ENOTEMPTY) is returned; removing a
    regular file fails with errno 20 (ENOTDIR).

    Errors are reported on fd 1 in the canvas 13a format:

        rmdir: rmdir failed (39)

    and the exit status is 1 (0 on success).

SEE ALSO
    mkdir(1), rm(1), ls(1), hd(1)
