PS(1) -- CP/MENSCH Phase 2 system utilities

NAME
    ps - list live tasks

SYNOPSIS
    ps

DESCRIPTION
    Prints the live-task summary from MEM_INFO (44) plus the caller's
    own identity from PROC_GETPID (12):

        ps: 4 tasks live, 28 slots free
        ps: pid 5 ppid 4

    The kernel exposes no per-task enumeration in v1, so the count line
    is the authoritative "who is alive" view. Output goes to fd 1;
    errors are reported on fd 1 in the canvas 13a format:

        ps: mem_info failed (errno)

    and the exit status is 1 (0 on success).

SEE ALSO
    mem(1), fsck(1)
