# C Self-Hosting Bridge — layout, diagnosis, and differential harness (D223)

Status: **milestone 1 done — cpp.c port at byte-parity with the oracle
(D224, section 7)**; promotion gate not yet passed (`SKIP_C_WIP` still
reserves ` cpp `, the .asm oracle remains `/bin/cpp`). This note records
the Phase 4 close-out follow-up diagnosis (PR #140 / D222 context), the
smallest cpp fix applied, the syscall needs analysis, the exact
source-layout + differential-harness plan, and the milestone-1 result
for porting cpp first, then ld816, then cc816. Default pointers stay
near/tagged; nothing here flips the 24-bit default (shelved per D222).

## 1. Diagnosis: "cpp rejects unistd.h" — not reproducible; one real defect fixed

Probe (on-target, `tests`-style emulator driver): `#include <unistd.h>`,
`#include "unistd.h"`, `#include "/include/unistd.h"`, and a two-header
file all preprocess **successfully** (exit 0) and expand macros correctly
(`STDIN_FILENO` → `0`, `STDOUT_FILENO` → `1`):

| Invocation | Result |
|---|---|
| `cpp -I /include -x c -o o.i /t.c` with `#include <unistd.h>` | exit 0, correct expansion |
| same with `#include "unistd.h"` | exit 0 |
| `cpp -x c -o o.i /t.c` with `#include "/include/unistd.h"` (absolute) | exit 0 |
| `cpp -x c -o o.i /t.c` with `#include <unistd.h>`, **no `-I`** | exit 1 |

Root cause of the only failure: cpp has **no default include directory**
(`inc_dir_count` starts at 0; directories come only from `-I`, which every
build script — `tools/host/build.sh`, `build-c-applet.js`,
`build-c-applets.js` — already passes as `-I /include`). Include search
order is: name as given (relative to CWD), then each `-I` directory.

Real defect found and fixed (D223, `src/applets/cpp.asm`): the
include-open-failure path fell into the generic
`cpp: preprocessor directive error` diagnostic, which mislabels a missing
file as a syntax problem. `do_include` now sets a flag
(`inc_noent`) when `try_open_include_file` fails, and `fatal_diag` prints
the distinct `cpp: cannot open include file`. Bad include *syntax*
(`#include foo`) still reports the directive error, and nesting overflow
keeps its own message. cpp grows 59 B (tlen 22,456 → 22,515; 26,637 B
free at `$C000`). No test golden contains the old message on this path, so
t05cpp/t05cc parity is preserved (re-verified).

**C-port workaround (no code change needed):** always invoke cpp with
`-I /include` (the standard flag) or use absolute include paths; ship
headers in `/include` as build.sh already does.

## 2. Syscall needs analysis: __sstat / __swait / __spipe — all deferred

COP inventory of the assembly oracles (what a C port must reproduce):

| Tool | COPs used | C wrappers needed |
|---|---|---|
| cpp | IO_OPEN/CLOSE/READ/WRITE, MEM_SBRK, MEM_FREAD/WRITE, PROC_EXIT | `__sopen` `__sread` `__swrite` `__sclose` + far-heap helper + `__sexit` |
| ld816 | IO_OPEN/CLOSE/READ/SEEK/WRITE, PROC_EXIT, PROC_YIELD | above + `__sseek` `__syield` |
| cc816 | IO_READ/WRITE, MEM_SBRK, MEM_FREAD/WRITE, PROC_EXIT | subset of cpp's |

**None of `__sstat`, `__swait`, `__spipe` is used by any of the three** —
a minimal C cpp/ld816/cc816 is single-process, does no status queries and
creates no children or pipes. Defer all three (they remain non-bank-aware;
no blocker). Every wrapper actually needed already exists in src/libc and
is far-call tagged (`FFAR`/`farcalls.inc`): `__sopen`/`__sread`/
`__swrite`/`__sclose`/`__sseek` (sysio.asm), `__syield`/`__sexit`
(sysproc.asm); `__sread`/`__swrite` accept both image buffers and tagged
stack buffers, so C locals/arrays work as arguments (proven by
t07farlibc boot A).

## 3. Verified bridge evidence (this entry's dogfood)

The existing C support library already survives the full on-target
pipeline — `cpp -I /include` → `cc816` (default far) → `asm816` → `ld816`
with far crt0 — for `src/include/heap.c`, `src/include/buf.c`, and a
test main: all compile/link exit 0 and the linked image boots and runs
**R=42** (hinit/halloc/buf_init/buf_putc ×10/buf_reset/hreset, including
the buf_reserve growth path and struct member access through near
pointers). One porter note proven by the dogfood: `hinit` requires an
**even** image address and the DATA base parity follows text size, so a
portable main retries one byte up on rejection (heap.h documents the
requirement; the retry is the correct pattern, not a workaround for a
bug).

## 4. C-source layout (plan)

Host side keeps the existing conventions; the SD has a fixed directory
set (boot, bin, lib, include, etc, src, doc, tmp, home, mnt — mksd
creates exactly these), so sources pack flat:

- **C support library (already in place, do not move):** `src/include/`
  `heap.{c,h}`, `buf.{c,h}`, `syscalls.h`, `unistd.h`, `errno.h`,
  `fcntl.h` → packed to `/include/` by build.sh and build-c-applet.js.
  Porters code against these; `syscalls.h` mirrors `syscalls.inc` COP
  numbers for any handwritten helper modules.
- **Tool ports:** `src/applets/<tool>.c` for single-file milestones —
  the existing C-applet path (`build.sh` loop + `build-c-applets.js`)
  already builds these on-target; `SKIP_C_WIP=" cpp "` already reserves
  the cpp slot. Multi-module tools (expected for cc816) get a dedicated
  host driver modeled on `build-c-applet.js` that compiles each
  `src/applets/<tool>_<mod>.c` to `.o` on-target and links them together
  with `ld816 c.o <mod>.o ... > /bin/<tool>.x65` (the pattern proven by
  the D223 dogfood probe), packing sources to `/src/` flat per the
  existing `SRCS` convention.
- **Handwritten helpers** (only where C cannot express the ABI, e.g. COP
  wrappers returning 32-bit far cells): `src/libc/`-style `.asm` modules
  assembled via `cpp -D__FAR_CALLS` + `asm816`, far-tagged with
  `farcalls.inc` `FFAR`/`FRET`/`SA*` — the `tests/input/t07farheap.asm`
  pattern (far_heap/far_read/far_write). Promotion of that helper into
  src/libc is a listed follow-up, not a prerequisite.

Port order and rationale: **cpp first** (smallest oracle, tlen 22,515 B,
plain file I/O + one far-heap table), **ld816 second** (tlen ~9.5 KB,
adds IO_SEEK and object-format logic), **cc816 last** (tlen 38,429 B,
largest state: symbol/type/struct tables, expression codegen; most likely
to need far-heap offload for its tables via the D205 MEM_FREAD/WRITE
pattern cpp already uses for `mac_bodies`).

## 5. Differential test harness (plan)

Goal: prove each C port byte-identical to its .asm oracle before it may
replace it. Harness shape (one driver per tool, modeled on
`tests/t07farheap.js`'s boot pattern — mksd + run.cmd + console polling +
readFile comparisons; no rebuild.sh):

1. **SD setup:** both images present — `bin/<tool>.x65` (asm oracle) and
   `bin/<tool>c.x65` (C port) — plus the corpus files and the C support
   headers in `/include`.
2. **run.cmd** (≤61-char lines, `cd /tmp` + short names): for each corpus
   file `f`, run the oracle → `/tmp/o_asm.<ext>` and the C port →
   `/tmp/o_c.<ext>`, echoing exit codes (`echo A$?`, `echo B$?`).
3. **Host compares:** read both outputs with `readFile` and
   `Buffer.equals` (byte-exact), compare exit codes, and compare
   diagnostics on failure-input corpus entries (each oracle must fail
   identically — same message class, same exit code).
4. **Corpus:** (a) the tool's existing test inputs
   (tests/input/t05cpp.txt, t02exp.txt, t05asm.asm, …); (b) failure
   inputs (missing file, bad directive, oversized line, nesting > 4);
   (c) **self-processing**: cpp on its own C source, ld816 linking the
   C port's own objects, cc816 compiling heap.c/buf.c — the strongest
   differential because the input exercises the full feature set.
5. **Promotion gate:** a C port may replace the .asm oracle in build.sh
   only after its differential driver passes on the full corpus AND the
   standard suite (t05cpp/t05cc/t06capp/t07farheap/t07farlibc) stays
   green with the C binary installed; keep the .asm oracle buildable
   alongside until then (both ship, differential gates the switch).

Porter constraints to design against (cc816 subset, all documented in
cc816(1)): no casts, no `#include` in cc816 input (cpp runs first), no
ternary/sizeof/unions, no chained indexing (`p = av[i]; p[0]` instead),
no multi-declarator comma forms for `__far`, `*p = v` only as
`*ident = expr` and only for `__far` targets, near `*p = v` unsupported,
`unsigned >=` miscompile (heap.c documents the `>` equivalent
workaround), 4,096-byte per-declaration replay buffer (MAX_SRC), shell
command lines ≤ 61 chars, and even-address discipline for hinit arenas.

## 6. Scope of this entry

Changed: `src/applets/cpp.asm` (D223 diagnostic only), this document,
`src/LEDGER.md`. Verified unchanged: `-n` golden parity (t05cc 990
console bytes byte-exact), t05cpp (+stream), t07farheap, t07farlibc.
Not changed: default pointer ABI, MEM_FREAD/MEM_FWRITE, P_FBASE/P_FLEN,
exit_sweep, ld816/cc816 sources.

## 7. Milestone 1 result (D224): cpp.c at byte-parity with the oracle

Delivered: `src/applets/cpp.c` (the port), `src/applets/cpp_far.asm`
(`far_init`/`far_read`/`far_write` COP wrappers, the t07farheap.asm
pattern), and `tools/host/diffcpp.js` (self-contained harness: builds
`build/cppc.x65` on-target, then runs a 21-case differential against
`build/cpp.x65`). `SKIP_C_WIP` still reserves ` cpp ` — the .asm oracle
remains `/bin/cpp`; nothing is promoted yet.

**Result:** `build/cppc.x65` tlen 33,541 B (15,611 B free at `$C000`;
macro bodies in the far heap at `index*256`, include-frame saves at
24576 + level*1024 — one MEM_SBRK bank holds both). All 21 differential
cases byte-exact (output files, exit codes, stderr): C/ASM/GEN dialects,
`-I`/`-D`/`-U` (attached and separate), `"..."`/`<...>` includes,
nested includes, missing-include diagnostic, nesting-depth diagnostic
with path:line, line-too-long diagnostic with line number, `#error`,
unknown/uppercase directives, redefinition/`#undef`/empty-body/`#pragma`
quirks, CRLF input, default output name + extension dialect inference,
input==output clobber, missing input, usage, the t05cpp fixture, and
**self-processing** (both cpps on `src/applets/cpp.c` itself, and on
`cpp_far.asm` in ASM dialect with `-D__FAR_CALLS`).

**Oracle bug found and fixed (D224, `src/applets/cpp.asm`):** any `-U`
flag hung the oracle — `apply_undef_arg`'s `aua_done_8` is reached with
M=1 (8-bit A) on both loop-exit paths, but the assembler's static state
there is M=0 (the loop body's `rep #$30`), so `lda #0` assembled as a
3-byte immediate that executes as 2 bytes + `BRK` (00), vectoring into
the kernel and parking in a `BRA *` loop. One-line fix: `sep #$20` at
`aua_done_8` (the sibling `crt_empty` already carries its own). cpp tlen
22,515 -> 22,516 B. Latent forever because nothing used `-U`; found by
the differential (case 16) and fixed with the owner's okay. t05cpp
(+stream) re-verified byte-exact after the fix.

**Constraints discovered (future porters, all confirmed on-target):**
- `ld816` MAX_SYM=64 exported symbols per link, and cc816 `.global`-exports
  every function definition: with `cpp_far.asm` (3) and the pulled
  syscallfar members (21 exports) a single C file must stay at <= 40
  functions — cpp.c is 38, with single-call-site helpers inlined.
- cc816 MAX_SRC=4096: each function definition's *source text* must stay
  under ~4 KB (declaration replay buffer) — `parse_args` is split out of
  `main` for this reason.
- char arrays are byte-packed (`.res N`), int arrays word-packed; string
  literals can be long (the 90-char usage message compiles fine, despite
  cc816(1)'s 30-char note).
- `src/applets/cpp_far.asm` must stay out of build.sh's host ca65 applet
  loop (`SKIP_WIP` now lists it): its `farcalls.inc` `%ifdef` directives
  exist only in the on-target cpp+asm816 pipeline.
- Keep the oracle's RTC macro names out of cpp.c entirely (even comments):
  the oracle defines them at startup and expands them everywhere, so
  self-processing would diverge (deferred gap, below).

**Deferred gaps (milestone 1, documented in cpp.c's header):** RTC
predefined macros (date/time/timestamp) are not defined by the port; `-m`
is parsed but line markers are not emitted. Both are visible only when
the input uses them; the differential corpus avoids them by design.

**Promotion gate (unchanged from section 5):** the C port may replace
the .asm oracle only after the deferred gaps are closed or explicitly
accepted AND the standard suite stays green with `cppc` installed as
`/bin/cpp`. Until then both ship: oracle as `/bin/cpp`, port built on
demand by `node tools/host/diffcpp.js` (~15-20 min emulated; not a CI
test).
