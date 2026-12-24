# CPP(1) — CP/Mensch General & Language Preprocessor

## NAME
**cpp** — macro and file preprocessor for C, assembly, and general text files on CP/Mensch

## SYNOPSIS
`cpp` [`-x` `c`|`asm`|`gen`] [`-o` *file*|`-`] [`-D` *name*[`=`*val*]] [`-U` *name*] [`-I` *dir*] [`-i`] [`-m`] [`-k`] *file*

## DESCRIPTION
**cpp** (`cpp.x65`) is a multi-dialect macro preprocessor written for the 65816-based CP/Mensch operating system. It performs lexical macro substitution, conditional compilation/inclusion, and recursive file inclusion prior to compilation, assembly, or general text processing.

By default, if an output path is not explicitly provided via `-o`, **cpp** strips the file extension from the input *file* (if present) and writes the preprocessed output to `<basename>.i`. To prevent accidental data loss, **cpp** aborts if the resolved output path matches the input path.

## PURPOSE & DIALECTS
Unlike standard C-only preprocessors, **cpp** supports three distinct processing dialects to accommodate different toolchains and text workflows without colliding with language-specific syntax (such as `#` immediate addressing in 6502/65816 assembly):

* **`c` (C Dialect):** Recognizes `#` as the sole directive prefix. Automatically inferred for input files ending in `.c` or `.h`. Consumed directive lines emit a blank newline to preserve line numbering.
* **`asm` (Assembly Dialect):** Recognizes `%` and `#` as directive prefixes, as well as the specific dot-prefixed directives `.include`, `.ifndef`, `.define`, and `.endif`. This allows NASM-style, C-style, and assembler-style directives to coexist. Automatically inferred for input files ending in `.a` or `.s` (e.g., `.asm`, `.s`).
* **`gen` (General Dialect):** Recognizes `%` as the sole directive prefix. Used as the default fallback when no `-x` flag is supplied and the input file extension does not match C or assembly extensions.

## OPTIONS
Options may be passed with an attached argument (e.g., `-DFOO=1`) or separated by whitespace (e.g., `-D FOO=1`).

* **`-x` `c`|`asm`|`gen`**
  Explicitly set the preprocessing dialect, overriding automatic file extension inference.
* **`-o` *file*|`-`**
  Write preprocessed output to *file*. If `-` is specified, output is written directly to standard output (`stdout`).
* **`-D` *name*[`=`*val*]**
  Predefine *name* as a macro with value *val*. If `=`*val* is omitted, the macro defaults to `1`.
* **`-U` *name***
  Undefine a previously defined macro *name* (including predefined date/time macros).
* **`-I` *dir***
  Append *dir* to the search path list used when resolving included files. Up to 8 search directories may be specified.
* **`-i`**
  Enable case-insensitive macro matching mode (flag accepted and recorded).
* **`-m`**
  Emit line synchronization markers (e.g., `# 1 "filename.ext" 1`) at file boundaries and include transitions when operating in `gen` dialect mode.
* **`-k`**
  Accepted for command-line compatibility (no-op).

## DIRECTIVES
Directives must appear as the first non-whitespace token on a line, prefixed by `#`, `%`, or (in `asm` mode for supported keywords) `.` according to the active dialect:

* **`define` *name* [*value*]**
  Define an object-like macro *name* that expands to *value* (or `1` if *value* is omitted). Subsequent occurrences of the identifier *name* in active text lines are replaced with *value*.
* **`undef` *name***
  Remove the macro definition for *name*.
* **`include` `"file"` | `<file>`**
  Read and preprocess the specified file inline. **cpp** first attempts to open the path directly, then searches each directory registered via `-I` in order. Supports up to 4 levels of nested inclusion. Unread bytes from the parent file's input buffer are preserved across nested includes.
* **`ifdef` *name***
  Conditionally emit subsequent lines only if *name* is currently defined.
* **`ifndef` *name***
  Conditionally emit subsequent lines only if *name* is not currently defined.
* **`else`**
  Invert the emission state of the innermost active `ifdef` or `ifndef` block.
* **`endif`**
  Close the innermost conditional block. Conditional blocks may be nested up to 16 levels deep.
* **`error` [*message*]**
  Immediately halt preprocessing and exit with a directive error status.
* **`pragma` [*tokens*]**
  Accepted and silently ignored without error.

## PREDEFINED MACROS
At startup, **cpp** queries `/dev/rtc` (32-bit Unix epoch timestamp) to populate standard date and time macros. If `/dev/rtc` is unavailable, timestamps default to the Unix epoch (`Jan  1 1970`).

* **`__DATE__`** — Current date formatted as `"Mmm DD YYYY"` (e.g., `"Dec 16 2026"`).
* **`__TIME__`** — Current time formatted as `"HH:MM:SS"` (e.g., `"12:06:00"`).
* **`__TIMESTAMP__`** — Full timestamp formatted as `"Www Mmm DD HH:MM:SS YYYY"` (e.g., `"Wed Dec 16 12:06:00 2026"`).

## SYSTEM LIMITS & CONSTRAINTS
Due to static buffer allocation in the 65816 memory model, the following architectural limits apply:

* **Maximum Defined Macros:** 64 simultaneous macros
* **Maximum Macro Name Length:** 31 characters
* **Maximum Macro Body Length:** 255 characters
* **Maximum Recursive Macro Expansion Depth:** 16 levels
* **Maximum Include Nesting Depth:** 4 levels (exceeding this triggers a fatal error reporting the current file and line number)
* **Maximum Conditional Nesting Depth:** 16 levels
* **Maximum `-I` Include Directories:** 8 directories
* **Maximum Line Length:** 511 characters (exceeding this triggers a fatal error reporting the line number)
* **Maximum Path Length:** 127 characters

## EXIT STATUS
* **`0`** — Preprocessing completed successfully.
* **`1`** — Preprocessor directive or limit error (e.g., `%error` / `#error` triggered, malformed directive, unmatched `%else`/`%endif`, missing include file, line too long, or include nesting too deep).
* **`2`** — Command-line usage error, input/output path collision, or file I/O failure.

## EXAMPLES
Preprocess an assembly source file using `%`, `#`, or supported `.` directives and output to stdout:
```sh
cpp -x asm -I ./inc -D DEBUG=1 -o - main.s
```

Preprocess a C source file into a specific output file:
```sh
cpp -D PLATFORM_65816 -o build/kernel.i src/kernel.c
```

Preprocess a general configuration template with line markers enabled:
```sh
cpp -m -D VERSION=2 config.tpl
```
