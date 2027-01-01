# SH(1) - CP/Mensch Command Shell

## NAME

**sh** — native command interpreter and scripting shell for CP/Mensch

## SYNOPSIS

```sh
sh
sh -c 'command line'
```

## DESCRIPTION

**sh** (`sh.x65`) is the native command shell for CP/Mensch. With `-c`, it
executes one command line without reading `/etc/rc.cmd`, displaying a prompt,
or entering the interactive editor, then exits with that line's status. This
is the non-interactive path used by `make` recipes. With no arguments, it
duplicates standard output (`fd 1`) onto standard error (`fd 2`), executes
`/etc/rc.cmd` once if present, and enters an interactive read-eval-print loop
displaying the current working directory followed by `> ` (e.g., `/> `).

Standard error (`fd 2`) is a console channel unless a command explicitly
redirects it. Diagnostics never enter standard output (`fd 1`) or pipeline
stdout.

Process exit status is classified as: `1` syntax, `2` capacity, `3` I/O.

Commands are resolved in the following order:
1. Built-in shell commands executed in-process.
2. `.rc` shell scripts (if the command contains `/`, `<path>` then `<path>.rc`; otherwise `/bin/<word>.rc`), executed in-process with isolated `$0`–`$9` positional parameters and working directory (`cwd`) restoration on exit.
3. External `.x65` executables spawned via `PROC_NEW` (which searches `/bin` when no `/` is present) and waited via `PROC_WAIT`.

## INTERACTIVE LINE EDITOR

* **Editing:** Echoes printable characters (`>= $20`), supports Backspace (`$08`) and Delete (`$7F`), and executes on CR (`$0D`) or LF (`$0A`).
* **History:** Maintains a 5-entry circular history ring (up to 255 characters per entry) for non-empty interactive lines.
* **Arrow keys:** Up/Down accept VT100 `ESC [ A` / `ESC [ B` and `ESC O A` / `ESC O B`, decoded to internal `$11`–`$14` codes; raw `$11`/`$12` still work. Left/Right currently decode to no-ops.
* **History aliases:** Ctrl-P (`$10`) and Ctrl-N (`$0E`) act like Up and Down.
* **Kill line:** Ctrl-U (`$15`) erases the current line using Backspace behavior.
* **Redraw:** Ctrl-L (`$0C`) redraws the prompt and current line without clearing the screen.

## SYNTAX & EXPANSIONS

### Comments, Quoting, and Escaping
* **Comments:** `#` outside quotes begins a comment to end-of-line.
* **Quoting:** Single quotes (`'...'`) preserve all characters literally (including `$`, `*`, `?`, and spaces). Double quotes (`"..."`) preserve spaces and glob characters literally while still allowing `$` parameter/variable expansion.
* **Escapes:** Backslash (`\X`) escapes the following character as a literal.

### Variables & Special Parameters
* `$name` / `${name}` — Expands a shell variable (up to 8 active variables; 15-character names, 127-character values). Unset variables expand to empty string.
* `$0`–`$9` — Positional parameters (`$0` is the script path; `$1`–`$9` are script arguments).
* `$#` — Number of positional parameters (`argc`).
* `$?` — Exit status of the most recently executed pipeline, external command, or built-in.

### Filename Globbing
Unquoted words containing `*` or `?` match directory entries in the target directory (last path component only), sorted lexicographically (up to 32 matches, 31-character names). If no entries match, the pattern passes through literally. Globbing is automatically suppressed for `let` and `test` commands.

### Redirections & Pipelines
* **`< file`** — Redirects standard input (`fd 0`) from `file`.
* **`> file`** — Redirects standard output (`fd 1`) to `file` (created/truncated).
* **`>> file`** — Redirects standard output (`fd 1`) to `file` in append mode (opens and reads to EOF).
* **`cmd1 | cmd2 [| ...]`** — Connects stages with `IO_PIPE` (up to 4 stages / 3 pipes per line). Per-stage file redirections override pipe endpoints. `$?` is set to the exit status of the final stage.

### Tracing
* **`asm816 -v` / `asm816 -v1`** — Enable assembler trace level 1 on
  fd 2. **`asm816 -v2`** — Enable per-pass/per-stage trace level 2.
  Tracing is off by default, and normal goldens remain unchanged.
* **`dstrace +`** — Enable kernel heap tracing at level 1.
  **`dstrace 2`** — Enable level 2 per-call tracing and counters.
  **`dstrace -`** — Disable tracing.

### Control Flow
* **`for ( var in w1 w2 ... ) { stmt1; stmt2 }`** — Single-line loop binding `var` to each word in the list and executing semicolon-separated statements in `{ ... }` (non-nestable).
* **`if <cond> { then_stmts } [else { else_stmts }]`** — Single-line conditional executing `<cond>` and running `{ then_stmts }` if `$? == 0`, or `{ else_stmts }` otherwise.

## BUILT-IN COMMANDS

* **`echo [arg ...]`** — Prints arguments separated by single spaces followed by CRLF.
* **`cd <dir>`** — Changes the current working directory via `IO_CHDIR`.
* **`pwd`** — Prints the current working directory (from DP `$60`) followed by CRLF.
* **`exit`** — Terminates the shell with exit status `0`.
* **`true`** — Sets `$? = 0`.
* **`false`** — Sets `$? = 1`.
* **`unset <name>`** — Removes variable `<name>` from the variable table.
* **`return [status]`** — Exits the current `.rc` script (or top-level line), optionally setting `$?` to `status`.
* **`read <var>`** — Reads a single echoed line from standard input (without history) into `<var>`.
* **`let <var> = <expr>`** — Evaluates an unsigned 16-bit integer arithmetic expression supporting `+`, `-`, `*`, `/`, unary `-`, parentheses `( ... )`, decimal literals, and variable names (unset variables evaluate to `0`), storing the decimal result in `<var>`.
* **`test <expr>`** — Evaluates conditional expressions and sets `$?` (`0` = true, `1` = false, `2` = syntax error):
  * `test <word>` — True if `<word>` is non-empty.
  * `test -z <word>` / `test -n <word>` — True if `<word>` is empty / non-empty.
  * `test -e <path>` — True if `<path>` can be opened.
  * `test -f <path>` / `test -d <path>` — True if `<path>` is a regular file / directory.
  * `test -s <path>` — True if `<path>` is non-empty (at least 1 byte readable).
  * `test <a> = <b>` / `test <a> != <b>` — String equality / inequality.
  * `test <a> -eq|-ne|-lt|-le|-gt|-ge <b>` — Unsigned 16-bit integer comparisons.

## LIMITS

* **Input Line Length (`linebuf`):** 255 characters; commands staged for execution and their expansions must fit in **61 bytes** (`LINE_DP`, `$02`–`$3E`). Those exceeding this limit are rejected with status 2. The line editor still stops accepting input at its 255-character limit.
* **Pipeline Stages:** Maximum **4** stages (3 pipes) per pipeline; maximum **4** redirections per stage.
* **Shell Variables (`VAR_MAX`):** Maximum **8** variables (15-char names, 127-char values).
* **Positional Parameters:** `$0`–`$9` (10 slots, 127 chars each).
* **Script File Size (`filebuf`):** Maximum **4,096 bytes** per `.rc` script or `/etc/rc.cmd` (supports 1 level of nested `.rc` invocation).
* **Glob Expansion (`globuf` / `matchbuf`):** Up to **32** matches per word (31 chars each); the expanded command must fit in `LINE_DP`.
* **Control Block Buffer (`forbuf`):** Maximum **191 bytes** for `for` / `if` body blocks.

## FILES

* `/etc/rc.cmd` — Startup script executed automatically once when the shell initializes.
* `/bin/<cmd>.rc`, `/bin/<cmd>.x65` — Default search locations for scripts and external binaries.

## SEE ALSO

**cpp**(1), **cc816**(1), **asm816**(1), **ld816**(1)