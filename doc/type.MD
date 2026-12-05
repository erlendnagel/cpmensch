TYPE(1) -- CP/MENSCH Phase 2 system utilities

NAME
    type - resolve how a command word would run

SYNOPSIS
    type WORD

DESCRIPTION
    Resolves WORD per canvas 28 command resolution and prints one line
    on fd 1:

        WORD: builtin                  (echo, cd, pwd, exit)
        WORD: /bin/WORD.rc (script)    (/bin/WORD.RC exists)
        WORD: /bin/WORD.x65 (image)    (/bin/WORD.X65 exists)
        WORD: not found                (exit 1)

    A WORD containing '/' resolves at that path directly, in the same
    .rc-then-.x65 order. Errors are reported on fd 1 in the canvas 13a
    format:

        type: usage: type WORD (errno)

SEE ALSO
    ls(1), ps(1)
