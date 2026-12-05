MEM(1) -- CP/MENSCH Phase 2 system utilities

NAME
    mem - print the MEM_INFO memory summary

SYNOPSIS
    mem

DESCRIPTION
    Prints the MEM_INFO (44) region/bitmap summary, three lines on fd 1:

        mem: 0 of 1024 KB free
        mem: slots 4 used, 28
        mem: region base 5632 len 32768 KB

    Line 1: free 1 KB region blocks of the 1024-block task RAM window.
    Line 2: PCB slots used / free. Line 3: the caller's own region base
    and length (1 KB blocks). Errors are reported on fd 1 in the canvas
    13a format:

        mem: mem_info failed (errno)

    and the exit status is 1 (0 on success).

SEE ALSO
    ps(1), fsck(1)
