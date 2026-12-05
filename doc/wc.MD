WC(1) -- CP/MENSCH Phase 2 base utilities

NAME
    wc - wordcount

SYNOPSIS
    wc <src>

DESCRIPTION
    It writes lines/words/bytes from stdin, through
    chunked 512 B reads, u32 counters, decimal print to stdout

    wc does not produce errors and the exit status is 0.

EXAMPLES
    wc dog      - 2/30/260

SEE ALSO
    strings(1)
