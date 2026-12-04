RM(1) -- CP/MENSCH Phase 2 base utilities

NAME
    rm - remove a file

SYNOPSIS
    rm <path>

DESCRIPTION
    Unlinks `path` (IO_CTL UNLINK). If the file is still open by any
    task, the directory entry is removed immediately but the inode and
    its data blocks are freed when the last file descriptor is closed
    (POSIX unlink semantics).

    Errors are reported on fd 1 in the canvas 13a format:

        rm: no such file (2)

    and the exit status is 1 (0 on success).

SEE ALSO
    ls(1), rmdir(1), mkdir(1), hd(1)
