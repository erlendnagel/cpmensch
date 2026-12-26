LS(1) -- CP/MENSCH Phase 2 base utilities

NAME
    ls - list directory contents

SYNOPSIS
    ls [-l] [path ...]

DESCRIPTION
    Lists directory entries in directory order, or prints a file path.
    With no path, lists the current working directory. Multiple paths
    are preceded by headings.

    With -l, each entry has its read-only/read-write flag, decimal
    32-bit size and raw decimal 32-bit mtime. Directories have a trailing
    slash. Unavailable metadata is shown as "?? ? ?".

    Output and diagnostics go to fd 1. The exit status is 1 if a path
    cannot be opened, stated or read, or if output fails; otherwise 0.

SEE ALSO
    cat(1), cp(1), rm(1), mv(1), mkdir(1), hd(1)
