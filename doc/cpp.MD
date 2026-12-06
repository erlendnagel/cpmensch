# cpp — preprocessor (C/asm/gen dialects)

`cpp [-x c|asm|gen] [-o out|-] [-D name[=val]] [-U name] [-I dir] [-i] [-m] file`

Directives: `#include`/`%include` (16 levels), `#define`/`%define`,
`#undef`/`%undef`, `#ifdef`/`#ifndef`/`#else`/`#endif` (16 levels),
`#error`, `#pragma`. Dialects: `c` (#-style), `asm` (%-style), `gen` (both).
Writes to `-o` file or stdout (`-`). Used by asm816/ld816 and the C/Pascal
compilers for shared includes.
