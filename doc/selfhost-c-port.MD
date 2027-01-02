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

## 8. ld816.c scoping (D225, for the next handoff)

**Oracle facts** (src/applets/ld816.asm; tlen 9,562 B, 39,590 B free at
`$C000`):

- Role: on-target o65 linker — links `.o65` modules + indexed `.a65`
  libraries into a `.x65` executable written to **fd 1 (stdout)** (the
  shell redirects: `ld816 ... > /bin/x.x65`). Usage:
  `ld816 [@N] <input.o65|library.a65> [...]`; `@N` (decimal 0-15) assigns
  all following module/library arguments to hardware bank N (default 0).
- Hard limits: `MAX_MOD=8` modules (more → fatal_fmt); `MAX_SYM=64`
  exported symbols (symtab 64×16 B = 1,024 B, entry = [len][12 name]
  [value u16][bank][spare]; duplicate or overflow → "ld816: duplicate
  symbol or table full"); `NAME_CAP=12` (names truncated); 16 banks with
  bT/bD per-bank text/data u16 totals; D214 patch list 1,024 u16 site
  offsets (2,048 B; overflow → fatal_patchovf); `IO_CHUNK=512` stream
  buffer; `o65_tlvx` 128 B multi-bank TLV buffer; ~20 per-module u16
  arrays (~320 B).
- Reloc types (o65 dialect, tools/host/mkldobj.py): `RT_WORD_EXT=$80`,
  `RT_WORD_TXT=$82`, `RT_WORD_DAT=$83`; `RT_LONG_EXT=$84`,
  `RT_LONG_TXT=$86`, `RT_LONG_DAT=$87` (LONG = WORD+4: 16-bit word +
  bank byte = 24-bit operand); `RT_LONG_MIN=$84`. Cross-bank WORD relocs
  are rejected (fatal_xbank); LONG relocs patch word+bank byte so
  cross-bank `a:`/JSL references resolve.
- Output format (emit_x65): 26-byte header, mode `$8A00` (+ mode bit 10
  when any module is far-tagged, saw_far). Legacy single-bank (only
  bank 0 non-empty): 7-byte type-1 TLV, byte-identical to pre-4.1.
  Multi-bank: TLV type-2 bank map (`[len][02][count]` + `[bank][off u16]
  [len u16][flags]` per non-empty bank, ascending) BEFORE the type-1
  record; bank numbers are ABSOLUTE hardware banks, primary = lowest
  non-empty, bank 0 rejected for multi-bank (fatal_bank0 — it is the
  kernel). Single-bank `@N` with N≠0 emits a count=1 type-2 map.
  D214 runtime-relocated single-bank far images: type-3 marker
  (`01 03 00`) + patch list appended after the blob (kernel `li_patch`
  rebases JSL/data bank bytes at load).
- Ceilings: every bank's text+data ≤ 64 KB (u16 offsets; add carry →
  fatal_bank_size); bank-0 C images (c_image) additionally ≤ `$C000`
  (fatal_c_size).
- Structure: pass1 (module header parse) → pass2 (export collection via
  find_sym, per-bank ceilings, bank loop) → select_libraries (undefined
  symbol → archive member pull via find_library_member/reload_cur_mod) →
  emit_segment/es_copy_loop with resolve_reloc → emit_x65 (header+TLV) /
  emit_patchlist; ~12 fatal paths (usage, open, mixed JSR/JSL, fmt, dup,
  c_size, bank_size, xbank, bank0, patchovf, undef, io); 338 column-0
  labels, ~25-35 logical routines.
- Syscalls (D223 inventory): IO_OPEN/CLOSE/READ/SEEK/WRITE + PROC_EXIT +
  PROC_YIELD. All wrappers exist far-tagged in syscallfar.a65 — the same
  21-export member set cpp uses (sysio 8 + syspath 8 + sysproc 5;
  `__sseek` rides the sysio member, `__syield` the sysproc member, so no
  new archive members are pulled).

**C-port feasibility:**

- Function budget: 64 MAX_SYM − 21 syscallfar exports − helpers ≈ 40
  functions; ld816's ~25-35 logical routines fit with the same
  single-call-site inlining cpp.c needed (38 functions).
- Memory: tables ≈ 4.5 KB BSS (symtab 1 KB + patch_entries 2 KB + stream
  512 B + module arrays ~0.5 KB + misc) — fits near DATA; the oracle's
  39,590 B headroom means even a 2-3x C expansion (cpp precedent:
  22.5→33.5 KB) fits bank 0. No far-heap offload expected.
- Output contract: x65 bytes on **fd 1 (stdout)**, diagnostics on fd 2 —
  the C port must keep both (the shell redirects stdout; the D225 stderr
  audit pattern applies).
- Differential harness: extend the diffcpp.js pattern (e.g.
  tools/host/diffld.js) over tests/input/t05ld1.o65, t05ld2.o65,
  t05ld1.asm, t05ld2.asm + library archives + `@N` multi-bank cases +
  error cases (dup, undef, xbank, bank0, patchovf, mixed far/near,
  ceiling overflows), comparing output bytes + exit codes + stderr.

## 9. Milestone 2 result (D226): ld816.c port at byte-parity with the oracle

**Deliverables:** src/applets/ld816.c (31 functions), tools/host/diffld.js
(differential harness, 19 cases), tools/host/build.sh (`SKIP_C_WIP`
now ` cpp ld816 ` so the C file coexists with the .asm oracle; the
oracle stays /bin/ld816 until parity is accepted).

**Build:** on-target pipeline (oracle cpp -> cc816 -> asm816 -> oracle
ld816 + crt0 + /lib/syscallfar.a65) produces build/ld816c.x65:
**tlen 38,270 B, dlen 0, blen 0, 10,882 B free at $C000** (above the
8,192 B offload gate; no far-heap offload needed). The oracle ld816
links its own C replacement — first self-hosting dogfood of the
linker. Export budget: 31 functions + crt0 + 21 syscallfar exports
fit MAX_SYM=64.

**Differential result (tools/host/diffld.js):** 19/19 byte-exact vs
the .asm oracle — output bytes, exit codes and stderr on: single-bank
two-module link (tests/input/t05ld1.o65 + t05ld2.o65), multi-bank
`@1/@2` with cross-bank LONG_EXT, ar archive member pull, no-pull,
`@N` bank inheritance through the archive, far legacy single-bank
with TLV type-3 + patch list for TEXT and DATA LONG sites, medium
tlen/dlen with high bytes set (0x1234/0x0120) with WORD_TXT/WORD_DAT
relocs, and every fatal path (dup, undef with partial output, xbank,
mixed JSR/JSL, bank0 multi-bank, bad mode, bad magic, missing file,
usage, $C000 C-image ceiling, 64 KB bank ceiling).

**cc816 subset constraints discovered while porting** (all probed on
target; recorded here so the cc816 port follows them too):

- `MAX_VARS=64` counts globals plus the current function's locals;
  scalar state is packed into one `int st[80]` array with `#define`
  indices (cpp expands them before cc816 runs).
- Identifiers reaching cc816 must be all lowercase (`bT` fails,
  `bt` works); `#define` names are fine (expanded away).
- No `++`/`--` operators (no existing applet uses them):
  `x = x + 1` instead.
- Array-element stores take their width from the RHS expression
  type, not the array's element type (runtime-probed): an int array
  element assigned from a char-derived expression is truncated to
  its low byte — word assembly from byte buffers must go through an
  int local first (`t = (buf[i] & 255) | ((buf[i+1] & 255) << 8);
  st[K] = t;`). Char array elements always store single bytes
  (safe, no overflow).
- `long` and unsigned ordering operators miscompile
  context-dependently (D226 probes): all unsigned 16/32-bit math
  goes through `ult`/`uadd`/`uadd32`/`ult32` on signed-int bit
  patterns; byte loads are masked with `& 255` before assembly.

**Internal representation differences (invisible on the wire):** the
symbol table uses parallel arrays (sy_len/sy_name/sy_bank/sy_val)
instead of packed 16-byte entries; the patch list uses a contiguous
`patch_bytes[2050]` with the count in its first two bytes (the asm
relies on patch_buf immediately preceding patch_entries); the dead
T/D/total_sz stores are dropped. Wire formats (o65 header, TLV
type-1/2/3, patch list, streamed segments) are byte-identical — that
is what the 19/19 differential proves.

**Not done (by design):** the .asm oracle is NOT replaced and
SKIP_C_WIP still lists ld816; ld816c.x65 ships as a separate binary
until the parity gate is accepted (same policy as cpp.c in D224).

## 10. D227 addendum: true 8-bit char in cc816 (oracle) before the cc816.c port

**Change (src/applets/cc816.asm):** scalar `char` is now truly 8-bit.
Locals and globals occupy 1-byte slots (`.byte` emission, 1-byte frame
slots in both declaration passes), scalar loads are zero-extended bytes
(same semantics as `_deref_char` array/pointer reads, and matching the
existing zero-extension in the return and call-argument paths), scalar
stores are single bytes (truncating), and char initializers emit
`.byte`. Struct char members are 1 byte with align-up offsets and an
even-rounded total struct size; member loads/stores dispatch to the
byte helpers. Function parameters keep word-sized ABI slots (callers
push words; a char parameter reads the low byte of its slot).

**Root-cause fix bundled:** `pa_arr_as` read `sub_ty`/`sub_glob` after
parsing the right-hand side, so any RHS containing an array subscript
clobbered the store-width dispatch (the D226 "RHS-typed store"
truncation of `st[K] = (buf[i] & 255) | ((buf[i+1] & 255) << 8)`).
The LHS element type is now preserved across the RHS parse, so array
stores reliably follow the destination element type. Member stores
likewise preserve `fm_ty` across the RHS parse.

**Headroom:** cc816.x65 tlen 38,429 -> 38,826 B (+397 B); **10,326 B
free at $C000**, above the 8,192 B offload gate (no func_names/src_buf
offload triggered).

**Parity (all with the new compiler on target):**
- Targeted probe (16 result bytes, host-computed expectations): scalar
  truncation (300 -> 44), zero-extension on load (200 stays 200, not
  -56), char parameter low-byte ABI, int array <- char-derived
  expression stores the full word (sub_ty fix), char array <- int
  truncates, struct char members byte-accessed without corrupting the
  neighbouring int member — 16/16 bytes match.
- `cmp`: cppc.x65 and ld816c.x65 rebuilt with the new compiler are
  **byte-identical** to the old-compiler builds (neither C port uses
  scalar chars; no codegen drift on unaffected code).
- diffcpp.js **24/24**, diffld.js **19/19** (including the ld816.c
  high-byte tlen/dlen store cases 17-19).
- Regressions all PASS with byte-exact consoles (no golden refreshes
  needed): t09fmt, t05ld, t07farlibc, t07farheap, t06ed, t06capp,
  t06stackptr (scalar-char `&ch` + `_sread` pattern), t05cpp,
  t05cpp-stream, t05cc (990 bytes). t05struct.c (int members only)
  compiles and links cleanly.

**Impact on the C ports:** ld816.c's int-local word-assembly workaround
(D226) is now redundant — direct `st[K] = (buf[i] & 255) | ...`
assignments store the full word — but it is retained (harmless), and
diffld.js stays 19/19. cpp.c is unaffected (no scalar chars).

## 11. cc816.c scoping (D228): inventory, partition analysis, vertical slice

**Oracle inventory (src/applets/cc816.asm, post-D227):** 9,788 lines /
249,813 B source; **186 distinct JSR-target routines** (1,604 column-0
labels including data and tiny locals); BSS `.res` tables total
**12,339 B** (src_buf 4,096, func_names 2,048, memb_names 2,048,
var_names 1,024, sig_bounce 512 + sig_stage 64, lab_names 512,
call_names 256, param/var/typedef/struct parallel tables, scalars);
emit/helper text constants total **~5,410 B** (as_* fragments ~1,568 B
in ~110 pieces, hlp_text 1,291 B always emitted, hlp_text32 2,551 B
when `long` is used, plus conditional hlp_text_ptr / hlp_text_far).
Oracle binary: tlen **38,826 B**, **10,326 B free at $C000** (gate
8,192 B). Subsystem map (line numbers): parse_params 485,
parse_typedef 1044, get_type_size 1156, parse_struct_spec 1194,
parse_struct_member 1366, parse_global_decl 1490, emit_global_decl
1645, skip_decl 2280, parse_block 2435, parse_decl 2463, parse_expr /
parse_assign 3475, parse_unary 4322, parse_primary / pp_var 4585,
emit_load_var 5783, emit_store_var 5866, emit_ret 6050, kw_match 8125,
source_compact 8330, emit_hex16 8506, emit_file_header 8580,
emit_fn_header 8606, emit_prologue 8623, emit_store_var_pb 8782,
emit_helpers 8837, rsv_tbl 8962, data tables 9062+, src_buf 9289,
hdr1-7 9309, as_* 9329-9635, hlp_text 9638, hlp_text32 9751.

**Partition constraints (the central tension):**
1. **MAX_SYM=64 at link** — cc816 exports every function definition;
   syscallfar pulls whole archive members (sysio 8 + sysproc 5, plus
   syspath 8 if `_sopen` is used) and crt0 adds its exports, leaving a
   budget of roughly **38-46 functions for the entire port across all
   modules**. The oracle's 186 routines force ~4-5:1 merging.
2. **MAX_SRC=4096** — each function *definition's* source text must
   stay under ~4 KB (the two-pass parse re-reads the definition into
   src_buf), capping merged functions at ~120-150 lines. 186 routines
   at ~40 lines each need >= 50 functions at that cap — over budget.
   Resolution: stage the port (section below) and, only when actually
   observed as a blocker, consider a minimal ld816 MAX_SYM raise as an
   enabling tweak.
3. **MAX_MOD=8** — crt0 + k cc816.c modules + 2-3 pulled syscallfar
   members per link, so k <= 4-5 source modules.
4. **MAX_VARS=64** per function (globals + locals) — pack compiler
   state into `st[]` arrays with `#define` indices (ld816.c pattern).
5. **ld816 NAME_CAP=12** — exported symbol names <= 11 chars; all
   cc816.c function names must comply (the D228 slice's longest is
   `emit_retnum` / `fatal_usage`, 11).
6. **Size** — observed C expansion: cpp.c 1.49x (22,516 -> 33,541 B),
   ld816.c 4.0x (9,562 -> 38,270 B incl. syscallfar + crt0). At even
   1.5x the full cc816.c is ~58 KB > the 49,152 B bank-0 `$C000` cap
   for C images. Far-heap offload (MEM_FREAD/MEM_FWRITE) of the big
   static tables (src_buf + func_names + memb_names + var_names +
   hlp_text* ~ 13 KB, cf. the cpp `mac_bodies` and cc816 signature
   offloads) brings it to ~45-49 KB — still above the 8,192 B free
   gate. **Conclusion: the full port requires multi-bank `@N` linking
   (Phase 4.1/4.2 TLV type-2 + li_patch rebasing); the D228 slice stays
   single-bank.**
7. **Oracle cpp limits** when preprocessing cc816.c: MAX_MAC=96 macro
   slots (the slice uses 12 `#define`s), LINE_CAP=512 line length.
8. **sh.asm 61-char** command lines in every build/test driver.

**Proposed port stages (each re-runs diffcc.js + core regressions;
SKIP_C_WIP flips only at full parity):**
- **A (D228, this entry):** vertical slice — `int name(void) { return
  <decimal 0..32767>; }` and empty-body definitions, multiple
  definitions per file, `-n` near-mode flag vs default far mode
  (`.farcalls` + `rtl`), syntax-error path (exit 1, fd 2). 21
  functions, ~9.8 KB source, fragment-mirroring emitter.
- **B:** expressions (binops/precedence), locals, calls — enables
  t05cc/t05cd-scale programs; triggers `_mul16`/`_udivmod` helper
  emission.
- **C:** char (D227 semantics), arrays, pointers — triggers
  hlp_text_ptr.
- **D:** globals + initializers, string literals.
- **E:** structs, typedef, control flow (if/while/switch/goto).
- **F:** 32-bit `long` (hlp_text32) — likely descoped or far-heap
  offloaded; decide when reached.

**Parity notion for diffcc.js:** behavioral differential, NOT
byte-parity of the `.s` text. cpp.c and ld816.c could be byte-parity
ports because their wire formats (preprocessed text, o65 objects) are
format-defined; the compiler's assembly output is hand-optimized
codegen that a from-scratch C port cannot reproduce byte-for-byte.
diffcc.js therefore compiles each matrix program with both compilers,
assembles, links and runs both outputs, and compares exit codes and
console output. Deferred matrix categories (activate as stages land):
8-bit char truncation/zero-extension (stage C), struct members
(stage E), expressions/calls/locals (stage B).

### D228 result: vertical slice built, diffcc.js 8/8 behavioral parity

**Slice (src/applets/cc816.c, 21 functions):** builds on-target via
`node tools/host/build-c-applets.js cc816c=src/applets/cc816.c` into
build/cc816c.x65 — tlen **10,956 B**, **38,196 B free at $C000**
(gate 8,192 B: PASS, no offload needed), mode 0x8e00 (far-call default).
Grammar: `int name(void) { return <decimal 0..32767>; }` and empty-body
definitions, multiple definitions per file, `-n` near flag vs default
far mode, syntax errors exit 1 on fd 2.

**Oracle bug found and worked around (oracle unchanged):** a nested
subscript used as an index — `inbuf[st[S_POS]]` — miscompiles: parsing
the inner subscript clobbers the shared sub_ty/expr_ty cell, so the
outer load takes the INNER array's element type (scale-2 `_deref_word`
instead of scale-1 `_deref_char` for a char array). Same clobber class
as the D227 pa_arr_as store-side fix, but on the pp_sub load path.
Found by dumping the generated .s on-target and comparing the
`tok[i]` (local index: correct) vs `inbuf[st[S_POS]]` (array-element
index: wrong) codegen. Workaround in cc816.c: copy the index to a
plain local first (`p = st[S_POS]; c = inbuf[p];`). Pointer arithmetic
(`inbuf + st[S_LEN]`) is unscaled and unaffected. **The full port must
keep this workaround pattern (or fix pp_sub in a dedicated oracle PR).**

**diffcc.js (tools/host/diffcc.js):** behavioral differential — each
matrix program is compiled by both compilers, assembled, linked
(far/near crt0 as appropriate) and run; compile and run exit codes
compared. Initial matrix 8/8 PASS: constant returns (42, 7, 1000,
32767 — shell $? truncates to 8 bits identically for both), multiple
definitions, fall-off-end (0), `-n` near mode (255), two syntax-error
programs (both exit 1). Deferred categories per stage plan above.

### D229 result: Slice B - expressions, control flow, function calls

**Scope delivered (src/applets/cc816.c, 44 functions, ~28.6 KB
source):** locals (`int x;` / `int x = expr;`, <= 8 per function,
fixed 17-byte frame emitted unconditionally), params (<= 8, int only;
last param at `_fp+6` far / `_fp+5` near), expressions (constants,
local/param refs, parens, calls, unary `-`/`!`, binops `* / % + -
<< >> < <= > >= == != & ^ | && ||` with C precedence via recursive
precedence climbing, `&&`/`||` short-circuit), statements (blocks,
declarations, assignment, expression statements, `return expr;`,
`if`/`else`, `while`, `for` with all three parts), calls (args pushed
left-to-right, caller cleans `adc #2N`, `jsl`/`jsr` by mode),
recursion. Runtime helpers (`_fpa`, `_mul16`, `_udivmod`,
`_divmod16s`, `_shl16`, `_shr16` + DATA cells) always emitted,
split across two functions for MAX_SRC.

**Build:** `node tools/host/build-c-applets.js
cc816c=src/applets/cc816.c` -> build/cc816c.x65 tlen **35,562 B**,
**13,590 B free at $C000** (8,192 B gate PASS; Slice A was
10,956 B / 38,196 B free), mode 0x8e00. Exports 57 of MAX_SYM=64
(44 own + 13 syscallfar members); link success is the proof.

**Four pipeline/oracle constraints discovered (oracle unchanged):**
1. **4 KB source window:** the oracle compacts `src_buf` (MAX_SRC=
   4096) only at top-level declarations, so text before the first
   declaration and gaps between any two top-level declarations must
   stay well under 4 KB. The first Slice B build failed with
   "declaration exceeds source buffer" because a 62-line header
   comment pushed the first declaration to byte 4166. Fix: compact
   header; post-fix first decl at byte 1570, worst inter-decl gap
   2,573 B (window 4096).
2. **cpp preserves `/* */` block comments** in its output (verified
   by dumping preprocessed ld816.c/cc816.c), so cc816c's lexer must
   skip comments itself: added `skip_cmt` (`//` to newline, `/* */`
   to close, fatal on unterminated).
3. **`cname` clobber (port bug):** call-argument parsing overwrote
   the global function-name buffer, emitting `jsl _n` instead of
   `jsl _fact` (undefined symbol at link). Fixed by re-lexing the
   name from saved source positions after args; nested calls safe
   via per-frame locals.
4. **Shell `filebuf` is 4096 B:** diffcc scripts larger than ~4 KB
   truncate mid-line ("sh: not found"). diffcc.js now chunks cases
   5 per boot (~2.4 KB scripts) with a 3,800-byte guard.

**diffcc.js: 26/26 PASS** (behavioral differential, chunked boots):
all 8 Slice A cases plus 18 Slice B cases - precedence (14),
parens (20), locals+while (6), if/else (15), calls (9), calls near
(9), recursion fact(5)=120, for (10), div/mod (16), shifts (32),
logic (2), bitops (13), unary (6), while near (6), undeclared-ident
error (both exit 1), bad-expression error (both exit 1), comments
(3), nested calls (11).

**Regressions:** probeB1 through the real cpp -> cc816c pipeline
prints X20 (comment-skipping verified end-to-end), diffcpp.js 24/24,
diffld.js 19/19, t07farheap, t07farlibc, t05cpp, t05cpp-stream,
t05cc (-n pinned, 990 console bytes byte-exact) all PASS.

**Deferred to later slices:** globals + initializers, char/arrays/
pointers (Slice C), string literals (D), structs/typedef (E), 32-bit
long (F); also void functions, bare `return;`, empty `for` parts,
assignment-as-expression, signed-overflow-correct compares.

**Files:** src/applets/cc816.c (Slice B rewrite), tools/host/
diffcc.js (26 cases, chunked boots), doc/selfhost-c-port.MD (this
section), src/LEDGER.md (D229).

## 12. Host shim and low-credit failure protocol (D230)

**Purpose:** give `cc816.c` and `ld816.c` a fast inner edit loop without
spending emulator boots on every parser or bounds-check edit. This is test
infrastructure only: it adds no Slice C language features and does not
replace the `.asm` oracles, the differential harnesses, or the target build.

**Host shim:** `tools/host/shim/compat65816.h` models target `int` as a
16-bit type, checks 8-bit `char` and 32-bit `long` widths, and records the
`MAX_MOD=8`, `MAX_SYM=64`, `MAX_VARS=64`, `NAME_CAP=12`, `MAX_SRC=4096`,
and 1,024-entry patch-list caps. The runners include the real applet C
sources without editing them; entry points are renamed, and the cc816 runner
uses the checked-in exact prototypes in `tools/host/shim/cc816_protos.h`
for host C's stricter type checking. `syscall_shim.c` supplies memory-backed standard I/O, host-file
descriptors, far-heap read/write stubs, relocation-width instrumentation,
fatal-exit capture, and descriptor / far-block leak counters. Host pointers
are scaffolding, not a model of the target's tagged 16-bit pointer layout;
target parity still requires the emulator gate.

Run the complete fast suite with:

```sh
sh tools/host/shim/run_tests.sh
# or, through the host-test discovery used by rebuild.sh:
node tests/t08shim.js
```

The script compiles both runners with `-fsanitize=address,undefined` and
`-funsigned-char`, then runs the cc816 token/budget, Slice C global/char/
array/pointer, reset, reserved-name, far/near emission, syntax-error,
ld816 bank-0 `$C000`, `MAX_SYM`, patch-list, far-heap, reloc-stub, and leak
checks. The Slice C suite has 28 cc816 checks plus 11 ld816 checks; the
same suite passes against the source in this section. It also checks the
distiller with a synthetic raw log. Generated runners and logs stay in ignored `.artifacts/`;
no emulator is started.

**Two-tier workflow:**

1. **Inner loop:** edit one hypothesis, run `sh tools/host/shim/run_tests.sh`,
   and fix the first sanitizer or boundary failure before considering an
   emulator run.
2. **External gate:** when target behavior is involved, run one targeted
   existing harness, capture its raw output once, and distill a failure
   instead of repeatedly rerunning the full emulator suite:

```sh
mkdir -p .artifacts/emu_fail
if node tools/host/diffld.js --diff-only > .artifacts/emu_fail/latest.raw 2>&1; then
    echo "diffld: PASS"
else
    python3 tools/host/distill_emu_fail.py .artifacts/emu_fail/latest.raw
    cat .artifacts/emu_fail/latest.summary
fi
```

`tools/host/distill_emu_fail.py` accepts a raw file or stdin and writes
`.artifacts/emu_fail/latest.summary` by default. The summary is capped at
60 lines and contains failure/event lines plus a short tail; when present,
it also extracts `cpu:`, `pc:`, and `last-opcodes:` fields (including the
emulator's `unimplemented opcode ... at ...` diagnostic). Use `--output` for
another destination, `--stdout` to print the summary, and `--max-lines` to
lower the cap. Raw logs, temporary summaries, and shim binaries are ignored
by git. **Allow at most one retry per hypothesis: record the hypothesis and
result, change one variable, and never blindly re-run an unchanged failing
command.**

## 13. Slice C result (D231): globals, 8-bit char, arrays, and pointers

**Scope delivered in `src/applets/cc816.c`:** global scalars and arrays
with zero-initialized storage, decimal/unary-signed global scalar
initializers, 8-bit `char` scalars/arrays/parameters/returns, word-sized
parameter ABI slots, int and byte-packed char array indexing, nested
subscripts, array-to-pointer parameter decay, integer pointer arithmetic,
and near pointer address-of/dereference/assignment. Default far calls
retain `JSL`/`RTL`; `-n` retains `JSR`/`RTS`. Local frames retain the
Slice B 17-byte prologue and emit bounded extra allocation only above 16
bytes; the frame cap is 64 bytes and the parameter cap is eight.

The implementation has **50 function definitions** and **56 global
objects**. The largest function signature plus outermost locals is seven
slots, giving a static **63/64 MAX_VARS** estimate; the host suite also
verifies rejection at 65 globals. The link has **50 own exports + 13
syscallfar exports = 63/64 MAX_SYM**, with three undefined syscall imports
and a successful link as the target proof. Export-name truncation
collisions are checked explicitly rather than imposing an unverified
blanket 11-character rule.

**Target build:**

```sh
node tools/host/build-c-applets.js cc816c=src/applets/cc816.c
```

The final build completed in 2,490,000,000 emulated steps and produced
`build/cc816c.x65` with mode `0x8e00`, **tlen 40,767 B**, `dlen=0`,
`blen=0`, and **8,385 B free at $C000**. The 8,192 B gate passes with
193 B margin. Slice B was 35,562 B / 13,590 B free, so the Slice C delta
is +5,205 B and -5,205 B free respectively.

**Size and source-window controls:** scalar hot state avoids generic
array-dereference expansion; dead stores were removed; declarator parsing,
name copying, comparison tails, and operator dispatch are shared;
precedence/operator tables and fixed helper text are packed; frequent
emit strings are deduplicated. The original prologue is retained for old
code paths. The final source is pure ASCII, with first top-level
declaration at byte **1,430** and worst raw inter-declaration gap
**2,989 B**, below the 4,096 B oracle window. The successful on-target
build is the preprocessed-window proof. Numeric initializer tables are
implementation data for the oracle-built compiler; input string literals
and input array initializers remain deferred.

**Host verification:** `node tests/t08shim.js` passes static definition,
global, local-slot, export, prototype, name-truncation, ASCII,
forbidden-construct, nested-subscript, and source-window checks, followed
by ASan/UBSan runners: **28 cc816 checks + 11 ld816 checks**. Coverage
includes zero-init and reset between invocations, `300 -> 44`,
`-1 -> 0xFF`, `200 -> 0x00C8`, word-sized char parameter slots,
destination-element array stores, byte/word packing, nested subscripts, frame and
MAX_VARS caps, reserved names, 15/16-character names, pointer DBR/tagged
stack emission, far-heap bounds, and descriptor/heap leak counters.

**Target behavioral verification:** `node tools/host/diffcc.js
--diff-only` passes **41/41 cases**: all 26 Slice A/B cases, 13 common
Slice C differential cases, and two explicit Slice C-only cases.
`c-probeC-pipeline` exercises real `cpp -> cc816c` preprocessing and exits
9. Pointer arithmetic exits 5, array parameters 9, char return 44, and
near pointers 7. The oracle intentionally rejects near `*p = value`, so
common differential cases use `p[0] = value`; `c-star-assign-far` and
`c-star-assign-near` independently verify the requested Slice C extension
and both exit 7.

**Regressions:** diffld.js **19/19**, diffcpp.js **24/24**, t07farheap,
t07farlibc, t05cpp, t05cpp-stream, and pinned t05cc all pass. t05cc remains
**990 console bytes byte-exact**. `MEM_FREAD`/`MEM_FWRITE`, `P_FBASE`/
`P_FLEN`, `li_patch`, `exit_sweep`, the oracle `cc816.asm`, existing
goldens, and `-n` behavior were not changed.

**Deferred:** input strings and array initializers, structs/typedef,
32-bit long, void functions, pointer-to-pointer/far-pointer types, bare
`return;`, empty `for` parts, assignment-as-expression, and
signed-overflow-correct compares. Full self-hosting still requires the
later slices and potentially multi-bank linking described in section 11.

**Files:** `src/applets/cc816.c`, `tools/host/diffcc.js`,
`tools/host/shim/cc816_protos.h`,
`tools/host/shim/shim_cc816_main.c`, `tests/t08shim.js`, this document,
and `src/LEDGER.md` D231.

## 14. Slice D result (D232): literals, pooling, and initializers

**Scope delivered in `src/applets/cc816.c`:** string and character
literals; `\n`, `\t`, `\0`, `\"`, and `\\` escapes (unknown escapes decode
to the escaped character, matching the oracle); a 32-entry deduplicating
string pool; global and local scalar, pointer, and array initializers;
constant global expressions with unary `+`/`-`, `+`, `-`, `*`, and
parentheses; global address initializers; and char-array string
initializers. The lexer accepts 127 decoded string bytes and rejects the
128th. Pool comparison uses saved raw source positions and decoded bytes,
including embedded NULs. Array initializers support trailing commas,
zero-fill, exact-fit strings, odd-sized global char-array padding, and
rejection of excess elements. Far and `-n` output modes are covered.

The oracle emits a fresh record for every literal and does not deduplicate.
Pool pointer-equality cases are therefore `sliceOnly` differential cases;
common cases retain syntax accepted by both compilers. Existing oracle
fixtures for strings and initializers were not changed.

**Headroom first, then Slice D:** commit `23687f3` reclaimed shared scratch
state, folded small paths, and packed token/reserved storage before the
feature work. That checkpoint had 41 definitions + 13 syscall exports =
**54/64 MAX_SYM**, 50 globals + 7 maximum local slots = **57/64 MAX_VARS**,
and 39,748 B total image size with **9,404 B free**.

The final Slice D image has 49 definitions + 13 syscall exports =
**62/64 MAX_SYM**, and the same **57/64 MAX_VARS** estimate. `cc816c.x65`
has mode **0x8a00**, tlen **40,694 B**, dlen/blen zero, and **8,458 B free
at $C000**, passing the 8,192 B gate with **266 B margin**. Slice C was
40,767 B / 8,385 B free, so the final Slice D image is 73 B smaller and
has 73 B more free space. Relative to the headroom checkpoint, Slice D
adds 946 B. The first top-level declaration is at byte **1,840**, the
worst raw declaration gap is **3,068 B**, the tail is 1,483 B, and the
maximum source line is 121 bytes.

**Size and ABI controls:** direct truthiness/difference tests, branch
inversion, sign-bit tests, shared scratch cells, and the shared `emit_num`
path reduce oracle expansion without changing generated output. Non-zero
`!(a-b)` was measured to be larger and was not used. The WIP `cc816c`
executable itself is built with `-n`, near crt0, and `/lib/syscall.a65` to
fit the gate; `-f` was also built but left the image over the gate. This
changes only the compiler binary's own ABI. Its input programs still
default to far `JSL`/`RTL`, and their own `-n` option still selects
`JSR`/`RTS`. Other C applets retain the default far build. The
`build-c-applets.js` cache key includes the per-applet mode.

**Host verification:** `node tests/t08shim.js` passes static definition,
global/local-slot, export, prototype, name-truncation, ASCII,
forbidden-construct, nested-subscript, and source-window checks, followed
by ASan/UBSan runners: **38 cc816 checks + 11 ld816 checks**. The focused
Slice D checks cover escapes, empty and embedded-NUL dedup, string-array
fill/padding and excess rejection, 127/128-byte bounds, and 32/33-entry
pool bounds. `CC816_X65=build/cc816c.x65 node tests/t08shim.js` also
validates the x65 header, required near mode, and image gate. A host-only
byte comparison of the saved pre-optimization and final compilers was
identical on all 54 differential inputs.

**Target verification:** the final canonical build completed in
1,695,000,000 steps and produced SHA-256
`c1148a797d584277643e49e50ed63696104502b79b3cdeafdecfcd01c9aa1993`.
`tools/host/diffcc.js --diff-only` passes **54/54** cases with `GROUP=5`
and the 3,800-byte script guard. Regressions pass sequentially: diffld
**19/19**, diffcpp **24/24**, t07farheap, t07farlibc, t05cpp, t05cpp-stream,
and pinned t05cc (**990 console bytes byte-exact**). The final build's
distilled status is `no-failure-marker`.

`cc816.asm`, existing goldens, `MEM_FREAD`/`MEM_FWRITE`, `P_FBASE`/
`P_FLEN`, `li_patch`, and `exit_sweep` were not changed. Deferred input
features remain structs/typedef, 32-bit long, void functions,
pointer-to-pointer/far-pointer types, bare `return;`, empty `for` parts,
assignment-as-expression, and signed-overflow-correct compares. Full
self-hosting still requires later slices and potentially multi-bank
linking as described in section 11.

**Files:** `src/applets/cc816.c`, `tools/host/build-c-applets.js`,
`tools/host/diffcc.js`, `tools/host/shim/cc816_protos.h`,
`tools/host/shim/shim_cc816_main.c`, `tests/t08shim.js`, this document,
and `src/LEDGER.md` D232.
