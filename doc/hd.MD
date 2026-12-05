HD(1) -- CP/MENSCH Phase 2 base utilities

NAME
    hd - hexdump a file to standard output

SYNOPSIS
    hd <src>

DESCRIPTION
    It Hexdump utility with side-by-side ASCII and VT100 SGR styling
    Format per line:
    00000000  48 45 4C 4C 4F 20 57 4F  52 4C 44 0D 0A .. .. ..  |HELLO WORLD.....|

    Reads argv[1] if provided, else stdin (fd 0).

    can produce errors 'hd: open failed' and 'hd: i/o error'

EXAMPLES
    hd hd.x65

SEE ALSO
    cat(1)
