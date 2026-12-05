DATE(1) -- CP/MENSCH Phase 2 system utilities

NAME
    date - print the wall clock

SYNOPSIS
    date

DESCRIPTION
    Reads /dev/rtc (4-byte little-endian u32 wall seconds since
    2000-01-01T00:00:00, seeded by the 100 Hz tick) and prints the
    civil date/time on fd 1:

        date: 2000-1-1 0:0:0

    Errors are reported on fd 1 in the canvas 13a format:

        date: open /dev/rtc failed (errno)

    and the exit status is 1 (0 on success).

SEE ALSO
    ps(1), mem(1)
