WC(1) -- CP/MENSCH Phase 2 base utilities

NAME
    wc - wordcount

SYNOPSIS
    wc [-lwcL] [file ...]

DESCRIPTION
    Counts lines, words, and bytes from files or, if none are given,
    standard input. The -l, -w, and -c options select lines, words, and
    bytes respectively; -L selects the maximum line length. Options can
    be combined. If none are given, all three counts are printed.

    Spaces, tabs, CR and LF separate words. CR is excluded from line
    lengths. Counts use 32-bit unsigned arithmetic. Multiple files
    produce a total line, whose maximum line length is the largest of
    the individual files.

    Output and diagnostics go to fd 1. The exit status is 1 on an
    invalid option or an input/output error, otherwise 0.

EXAMPLES
    wc file
    wc -l file1 file2

SEE ALSO
    strings(1)
