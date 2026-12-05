STRINGS(1) -- CP/MENSCH Phase 2 base utilities

NAME
    strings - display strings in files and print on the standard output

SYNOPSIS
    strings <src>

DESCRIPTION
    It emits sequences of >= 4 printable chars (or tab) followed by CRLF.
    Reads argv[1] if given, else stdin (fd 0).
    
    It can produce errors 'strings: open failed' and 'strings: i/o error'

EXAMPLES
    strings strings.x65     - strings: open failed

SEE ALSO
    cat(1)
