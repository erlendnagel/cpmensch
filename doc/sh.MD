SH(1) -- CP/Mensch Phase 2 shell

NAME
    sh - command interpreter (/bin/sh.x65, boot task)

SYNOPSIS
    sh            (started automatically at boot as /bin/sh.x65)

DESCRIPTION
    sh reads command lines from the console (fd 0), prints a prompt
    (`<cwd>> `, the current directory from IO_GETWD), and executes each
    line. At boot it first runs /etc/rc.cmd once (each line as a
    command). The line editor supports backspace (0x08/0x7F) and a
    5-entry history ring: 0x11 recalls an older line, 0x12 a newer one;
    accepted lines are pushed onto the ring.

    Word expansion (canvas 28): double/single quotes group words,
    backslash escapes the next character, `$name`/`${name}` expand
    shell variables, `$0..$9`/`$#`/`$?` expand positional parameters and
    status, and a trailing path component containing `*`/`?` is globbed
    against the directory (IO_CTL REWIND/READDIR + wildcard match,
    sorted; a pattern with no match stays literal). Globbing is disabled
    on `let` and `test` lines, where `*` is an operator.

    Commands: a word with a `/` is a path; a bare word resolves to
    /bin/<word>.rc first (script) then /bin/<word>.x65 (executable).
    Scripts run with `$0` = path, `$1..` = arguments, `$#` = argc; the
    caller's cwd and parameters are saved/restored around the call.
    External commands run via PROC_NEW and are waited with PROC_WAIT;
    `$?` is the last command's exit status. Pipes `a | b` (up to 4
    stages) connect stages through IO_PIPE; `for name in w1 w2 ... {
    body }` iterates with `$name` bound per iteration.

    Builtins:
        true / false        exit status 0 / 1
        unset NAME          remove a variable
        return [n]          stop the current script line; `$?` = n
        read NAME           read one console line into NAME
        let NAME = expr     bind NAME to a u16 expression; expr supports
                            + - * /, parentheses, variables and numbers
        test ...            set `$?` only:
                            test w            w non-empty
                            test -z w / -n w  empty / non-empty
                            test -e/-f/-d/-s p   exists / file / dir / non-empty
                            test a OP b       OP in -eq -ne -lt -le -gt -ge
                            (string compare for -eq/-ne, numeric otherwise)
        if COND { then } [else { else }]   single-line if/else; COND is a
                            pipeline whose `$?` picks the branch

    Errors are printed on fd 1 as `sh: not found`, `sh: syntax error`,
    etc., and set `$?`.

EXAMPLES
    let x = 2 + 3 * 2      -> x = 14
    test $x -gt 10         -> $? = 0
    if true { echo yes } else { echo no }
    ls /etc/*.cmd          -> lists /etc/rc.cmd

SEE ALSO
    ls(1), cat(1), type(1), ps(1), mem(1)
