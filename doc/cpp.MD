# CPP(1) - Native 65816 Preprocessor for CP/Mensch

## NAME

**cpp** — native multi-dialect preprocessor supporting C, assembly, and generic source files

## SYNOPSIS

```sh
cpp [-x c|asm|gen] [-o file|-] [-D name[=val]] [-U name] [-I dir] [-i] [-m] [-k] <file>
```

## DESCRIPTION

**cpp** is a native macro and conditional preprocessor written in 65816 assembly for CP/Mensch. It processes an input source file, expands object-like macros, evaluates `#ifdef`/`#ifndef` conditionals, includes files recursively, and writes the preprocessed output to `<file>.i`, a specified output path, or standard output (`-o -`).

Unlike `cc816`, `asm816`, and `ld816`, **cpp** takes the input source filename as a positional command-line argument rather than reading from standard input (`fd 0`).

## OPTIONS

* **`-x c|asm|gen`** — Explicitly sets the directive prefix dialect:
  * `c` — Recognizes `#` directives (e.g., `#include`, `#define`).
  * `asm` — Recognizes both `%` and `#` directives.
  * `gen` — Recognizes `%` directives only (default when file extension is unrecognized).
  * If `-x` is omitted, the dialect is inferred from the input file extension: `.c`/`.h` select `c`, `.s`/`.a` select `asm`, and all others (including `.asm`) select `gen`.
* **`-o <file|->`** — Writes output to `<file>`, or to standard output (`fd 1`) when `-` is given. If omitted, output defaults to the input filename with its extension replaced by `.i` (or `.i` appended if no extension is present).
* **`-D name[=val]`** — Predefines macro `name` with value `val` (or `1` if `=val` is omitted). Supports both `-DFOO=1` and `-D FOO=1` forms.
* **`-U name`** — Undefines macro `name` if defined.
* **`-I dir`** — Appends `dir` to the include search directory list (up to 8 directories).
* **`-i`** — Parsed for case-insensitive macro mode (currently accepted without altering macro lookup).
* **`-m`** — Emits `# <line> "<file>" <flag>` line markers at file boundaries when operating in `gen` dialect mode (`DIAL_GEN`).
* **`-k`** — Accepted for command-line compatibility (no-op).

## DIRECTIVES & PREDEFINED MACROS

### Supported Directives
Depending on the active dialect (`#` for `c`, `%` for `gen`, `%` or `#` for `asm`), **cpp** recognizes:

* **`include "file"` / `include <file>`** — Includes a file up to 16 levels deep. Searches the path as specified first, then searches each `-I` directory in order.
* **`define NAME [VALUE]`** — Defines or redefines an object-like macro. If `VALUE` is omitted, defaults to `1`.
* **`undef NAME`** — Removes a macro definition.
* **`ifdef NAME`** / **`ifndef NAME`** — Begins a conditional compilation block based on whether `NAME` is defined (nestable up to 16 levels).
* **`else`** — Toggles emission for the innermost conditional block if its enclosing scope is active.
* **`endif`** — Closes the innermost conditional block.
* **`error`** — Immediately aborts preprocessing and exits with status `1` (`cpp: preprocessor directive error`).
* **`pragma`** — Accepted and ignored.

### Predefined Macros
At startup, **cpp** reads 32-bit Unix epoch seconds from `/dev/rtc` (defaulting to `0` if unavailable) and defines:

* **`__DATE__`** — Formatted as `Mmm DD YYYY` (e.g., `Jan  1 1970`).
* **`__TIME__`** — Formatted as `HH:MM:SS` (e.g., `00:00:00`).
* **`__TIMESTAMP__`** — Formatted as `Www Mmm DD HH:MM:SS YYYY` (e.g., `Thu Jan  1 00:00:00 1970`).

### Macro Expansion Semantics
* Only object-like macros are supported (no function-like parameters, `#` stringification, or `##` token pasting).
* Macro replacement bodies are emitted verbatim without recursive rescanning, though `exp_depth` is tracked up to 16 levels.
* Expansion occurs across all non-directive lines without distinguishing string literals or comments.

## LIMITS

* **Maximum Macros (`MAX_MAC`):** 64 active macro definitions.
* **Maximum Macro Name Length (`NAME_CAP`):** 32 bytes (31 characters + NUL).
* **Maximum Macro Value Length (`VAL_CAP`):** 128 bytes (127 characters + NUL).
* **Maximum Line Length (`LINE_CAP`):** 256 bytes (255 characters + NUL; excess characters on a line are truncated).
* **Maximum Include Depth (`MAX_INC`):** 16 nested files.
* **Maximum Conditional Depth (`MAX_COND`):** 16 nested `#ifdef`/`#ifndef` blocks.
* **Maximum Include Directories (`MAX_INC_DIRS`):** 8 `-I` paths.
* **Maximum Kernel Path Staging (`PATH_DP`):** 43 characters (staged into bank-0 direct page `$14..$3F` prior to `IO_OPEN`).

## EXIT STATUS

* `0` — Preprocessing completed successfully.
* `1` — Directive error (e.g., malformed directive, unmatched `else`/`endif`, include/macro overflow, or `error` directive).
* `2` — Usage error, matching input and output paths (`cpp: input and output paths match`), file open failure, or I/O error.

## EXAMPLE

Preprocess a C source file with a macro definition and pipe into `cc816`, `asm816`, and `ld816`:

```sh
cpp -x c -D DEBUG=1 -I include -o main.i main.c
cc816 < main.i > main.s
asm816 < main.s > main.o65
ld816 main.o65 > main.x65
```

Preprocess an assembly file with `%` or `#` directives directly to stdout:

```sh
cpp -x asm -o - boot.asm | asm816 > boot.o65
```

## SEE ALSO

**cc816**(1), **asm816**(1), **ld816**(1)