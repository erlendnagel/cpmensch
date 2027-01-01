# MENSCH-OS Native C Compiler — Design Brief for the Coding Agent

Target machine: the W65C265S board (65816 native mode, 3.6864 MHz, 1 MB
linear SRAM, hd6fs via CH376S, preemptive 65816 OS). The compiler is a
**native OS task** that self-hosts on the board. The board draft already
fixes the ecosystem pieces this brief builds on: the o65/.x65 formats and
loader validation (§10b), the native assembler requirements (§10c), the
MUL/DIV runtime (§10a), and the libc malloc (§10e). This document is the
missing middle: what `cc` accepts, what it emits, and where optimization
lives.

## 1. Architecture: three tools, four stages

```
  foo.c ── cpp ──> foo.i ── cc ──> foo.s ── as ──> foo.o65 ── link ──> foo.x65
```

- **cpp** (separate, per decision): full C89 preprocessor — file
  inclusion, conditional compilation, macros with parameters, `#pragma`
  passthrough. It reads/writes files via the fd layer; its output is
  plain text, so it is independently testable and skippable (hand-written
  `.i` files exercise the compiler alone).
- **cc** (this brief): C89 subset → 65816 assembly source, accepted
  verbatim by the native assembler (§10c). Emitting assembly rather
  than .o65 directly is deliberate: the assembler already owns the
  opcode table, the M/X length model, relocation bookkeeping
  (WORD/HIGH/LOW/SEGADR), and the listing. The compiler writes text;
  it never does binary relocation math. One fewer place for the
  io[11] class of bug.
- **as / link**: per §10c/§10b, unchanged.
- **lint** (optional, later): parses the same C subset plus the extra
  warnings pass; not required for correct builds, so it never sits on
  the critical path.

## 2. Language feature set (C89 subset, honest scope)

**Supported:**

| Area | Scope |
| --- | --- |
| Types | `char` (8), `short` (16), `int` (16), `long` (32), `unsigned` variants, pointers, arrays, functions, `struct`, `union`, `enum`, `typedef`, `void`, `const`/`volatile` (volatile honored: no caching across sequence points) |
| Storage | `auto`, `static` (file + function scope), `extern`, `register` (hint), initializers incl. aggregate initializers |
| Operators | full C89 set incl. `?:`, comma, compound assignment, `++/--`; bitwise ops map to native AND/OR/XOR |
| Statements | `if/else`, `while`, `do`, `for`, `switch` (jump-table or if-chain by density), `break/continue`, `return`, `goto`/labels |
| Functions | prototypes, old-style tolerated with a warning, recursion, function pointers, `main(argc, argv)` per PROC_NEW's argv ABI |
| Headers | the C library surface: `string.h`, `stdlib.h` (malloc family per §10e), `ctype.h`, `errno.h`, plus the OS header (`syscalls.h`: inline `COP` stubs per §10d) |

**Excluded from rev A** (reject with a clear diagnostic, never silently
miscompile):

| Feature | Why out | Path back in |
| --- | --- | --- |
| `float`/`double` | no FPU; the Q16.16 float build is a separate sheet-app decision, not a compiler ABI | rev B: `fixed` typedef + library ops; true floats only with a stable FP ABI |
| Bitfields | packing/alignment rules are a bug farm; `&`/`|` masks express the same thing | maybe never — masks are idiomatic on the 65816 |
| Variadic functions (`...`) | needs a stack-walk ABI; only `printf`-alikes need it | rev B: one blessed vararg convention if the console I/O wants `printf` |
| `long long`, wide stdlib | not C89 | — |
| Nested/lexical scopes deeper than function scope | supported, but note §5: deep nesting costs frame slots, not correctness | — |
| Non-`REP #$30` code generation (8-bit A fast path) | the M/X discipline rules (§10c) make mixed-mode generation the assembler's warning domain | the separate optimizer may introduce SEP/REP pairs it can prove |

## 3. Memory model (the load-bearing simplification)

A task image is one contiguous block (o65 `simple` mode, §10b) inside a
single 64 KB bank, addressed via DBR/PBR within that bank. Therefore:

- **All pointers are 16-bit tagged near pointers**: `char*`, `int*`,
  `struct*`, and function pointers remain one word. Image pointers are
  DBR offsets in `$0000`–`$BFFF`. Task stacks occupy bank 0 at
  `$4000`–`$7FFF`; taking a stack address sets bit 15, representing it as
  `$C000`–`$FFFF`. Generated dereferences clear bit 15 and use bank-0
  long addressing for these tags, so the representation survives calls,
  returns, and pointer arithmetic without widening stack arguments. The
  `_sread`/`_swrite` libc wrappers decode the same tags for kernel buffers;
  other handwritten assembly interfaces remain image-bank-only unless they
  explicitly implement the tag check.
- `ld816` rejects images exporting `_main` when their combined text/data
  exceeds `$C000` bytes, preventing image pointers from aliasing stack
  tags. No `far`/`huge` keywords exist; larger C images need a future
  explicitly banked ABI rather than silent truncation.
- Segments: `.text` (code + const via `const` folding into literal
  pools), `.data` (initialized statics), `.bss` (zeroed by the loader's
  bsszero bit), `.zpage` (the direct-page segment) — compiler uses
  .zpage **only for its own frame temps** (§5), never for user data
  without an explicit `__direct` storage-class extension.
- Stack: the task stack slice, sized by the o65 `stack` header field —
  the compiler computes the worst-case frame chain and emits it so
  `stk_alloc` gets the truth (§10e discipline).

## 4. Data layout and ABI

| Type | Size | Align | Notes |
| --- | --- | --- | --- |
| char | 1 | 1 | signed by default (`-unsigned-char` toggles) |
| short, int | 2 | 2 | int = 16 bits is the ABI (§10a) |
| long | 2×2 | 2 | little-endian pairs; in registers A = low word, X = high word |
| pointer | 2 | 2 | tagged near, per §3 |
| struct/union | packed per member | max member align | arrays row-major; `sizeof` computed at compile time |

**Calling convention** (keep it boring and uniform; the optimizer, not
the compiler, may specialize later):

- Args evaluated left-to-right and pushed (`pha`, 16-bit words; struct
  arguments pushed word-by-word in reverse); caller cleans up after
  `jsr` by adjusting `S` (K&R-style C89 semantics, so old-style
  prototypes work without callee-scan logic).
- Return: 16-bit in A, 32-bit in A (low word) and X (high word);
  `void` returns nothing. Struct-by-value returns are not supported
  (struct parameters pass by value on the stack).
- Callee saves `_fp` (direct-page cell), sets `_fp = S` and allocates
  the frame; parameters at positive offsets from `_fp` starting at
  `+5` (last parameter at `+5`, earlier ones higher), locals at
  negative offsets. Nothing else is callee-saved (X/Y/A caller-saved).
  Authoritative reference: `doc/cc816.MD` (TARGET ABI & RUNTIME).
- All functions entered in `REP #$30` state and leave it that way
  (§10c's hidden-B rule applies to compiler output too: if the compiler
  ever emits SEP, the function re-establishes REP #$30 before every
  call and at return).

## 5. Code generation model

Naive-but-disciplined, tuned for the 65816's register pair:

- **Expression evaluation**: a two-slot virtual register scheme — the
  compiler tracks at most two live expression values in A and X; deeper
  expressions spill to the stack with `PHA`. No global register
  allocation in rev A; the spill depth is the expression nesting depth,
  bounded by a compile-time check with an "expression too complex"
  diagnostic rather than silent stack overflow.
- **Locals and params**: addressed off the frame pointer with
  `LDA (fp),Y` (Y ≤ $FF window per frame; frames bigger than 256 B get
  an adjusted-FP scheme — the compiler knows statically which, no
  runtime patching).
- **Frame temps**: the compiler's per-function scratch (a handful of
  u16 cells: `__T0..__T3`) lives in the function's .zpage frame block,
  giving leaf functions direct-page speed without caller coordination;
  non-leaf frames spill temps to the stack on call.
- **Operators**: `+ - & | ^` inline (16-bit ADC/SBC pairs for longs);
  `* / %` by variables emit `JSR mul16 / divmod16 / divmod16s` (§10a
  runtime, already written and tested); shifts by constants inline,
  shifts by variables loop or call a runtime helper.
- **Divide-by-variable is the budget line** (the board draft's own note:
  the single most expensive C operation here) — the compiler emits a
  comment in the listing at each site so profile-guided cleanup is
  findable by grep, not by a profiler that doesn't exist yet.
- **Syscalls**: `syscalls.h` provides `static inline` wrappers emitting
  `COP #n` with args per §10d; errno lands in the task DP cell, and the
  wrapper returns C-flag-faithful `-1`/errno semantics so C code reads
  normally.
- **Function pointers**: indirect via `JMP (ptr)`; the o65 SEGADR
  relocation never appears because everything is near (§3) — undefined
  references (kernel syscalls) resolve against the kernel export table
  at load time exactly as §10b specifies.

## 6. What the compiler optimizes (and what it doesn't)

**In-compiler, always on** (cheap, load-bearing, wrong to omit):

| Pass | Effect |
| --- | --- |
| Constant folding | compile-time arithmetic; `x*4` → `ASL`/shift sequences — never calls mul16 for foldable ops (§10a's rule) |
| Strength reduction of constants | `/8` → shifts, `%2` → AND |
| Identity/strength peephole (tiny) | `LDA #0 + CLC + ADC #0` → `LDA #0`; dead label removal |
| Jump threading | `else` over empty statements; `break` short-circuits |
| Direct addressing of small frames | locals via Y-indexed direct-page frame |

**Deliberately NOT in the compiler** — a separate optimizer tool
(`opt`), consuming `.s` assembly between `cc` and `as`:

| Optimization | Why separate |
| --- | --- |
| Register allocation / CSE across statements | needs dataflow over whole functions; the wrong thing to bolt into a one-pass compiler |
| Loop-invariant code motion, induction variables | needs loop analysis |
| SEP/REP 8-bit A specialization | the M/X correctness trap (§10c) — belongs in a tool that can prove mode state across basic blocks, with the assembler's warnings as backstop |
| Call/return overhead elision, inlining | ABI-preserving rewrites; independently testable on .s files |
| Dead-code elimination beyond jumps | dataflow again |

Rationale for the split (answering the question directly): **yes, leave
heavy optimization to a separate optimizer.** The compiler must be
correct, self-hosting, and small — every optimization pass in `cc` grows
the tool that must compile the OS's own applets and doubles the surface
where a miscompile can hide. An assembly-level `opt` is: independently
testable (golden .s files through `opt | as` must assemble and run
bit-identically), optional (the pipeline works without it), skippable
per-file (development vs release), and it composes with the assembler's
M/X warnings instead of fighting them. The one cost — .s is not a
preserved ABI — is handled by rule: **`cc -O` pipes through `opt`;
without it, `cc | as` is the contract.** The optimizer never edits
anything except its own emitted assembly; correctness is defined by
`as` accepting what `opt` produces and the result passing the test suite.

## 7. File formats and pipeline contracts

| Stage | Input | Output | Format notes |
| --- | --- | --- | --- |
| cpp | `.c` + headers | `.i` | plain text, line markers (`# 1 "file"`) so cc's diagnostics point at real files |
| cc | `.i` | `.s` | §10c assembly: segments declared, .zpage frame temps, listing-compatible, M/X state documented per function header comment |
| opt (optional) | `.s` | `.s` | same dialect only; refuses to rewrite unknown constructs (skip, don't break) |
| as | `.s` | `.o65` | mode.obj=1, CPU=65816, undefined refs = externs, relocs WORD/HIGH/LOW only (SEGADR unused per §3) |
| link | `.o65`s | `.x65` | flips obj bit, `simple`=1, bsszero=1, stack header from cc's worst-frame computation |

The compiler emits the o65 OS-header **stack option** (§10b TLV type 1)
with its computed worst-case stack need; the loader's `stk_alloc` then
sizes the slice for real (§10e).

## 8. Implementation profile for the coding agent

- **cc is a two-pass compiler** over an in-memory token stream:
  pass 1 parses and builds a symbol/type table sized for the task heap
  (symbols hashed, not linear — a big C file at 3.7 MHz cannot afford
  O(n²) lookups); pass 2 generates code per function with a small
  expression-stack scheduler. No IR file unless `opt` is invoked.
- **All temps on the task stack, DP cells for the current function's
  frame pointer and .zpage scratch** — reentrant by construction, the
  same rule as the §10a runtime.
- **Estimated image**: 24-40 KB (parser + tables dominate); runs as a
  normal applet, heap from the o65 header. A full self-host (cc
  compiling cc) must fit the compile-time budget: reading a 30 KB
  source with 3.7 MHz I/O-bound stages takes seconds-to-tens-of-seconds
  — acceptable, same class as the §10c assembler estimate.
- **Diagnostics**: warnings/errors to stderr (fd 2) with file:line from
  cpp line markers; errors return a nonzero exit status via PROC_EXIT
  so the shell and make-like drivers can react.

## 9. Ledger rules for this module

- Every omitted feature emits a **diagnostic, never a guess**: unknown
  constructs are hard errors (the o65 unknown-mode-bit rule — reject,
  don't ignore; the reverse rule from the DIF profile, because this is
  code, not data).
- The `REP #$30` prologue/epilogue rule is absolute in emitted code;
  the only sanctioned deviation is `opt`'s proven SEP/REP rewrites,
  which must still restore the standard state at every call boundary
  and function return (§10c's hidden-B trap).
- Calling convention and type sizes are **frozen at rev A** (§4): the
  ABI is load-bearing for libc, the syscall wrappers, and every existing
  applet; changing `sizeof(int)` or arg order is a rev-with-new-name
  event, never a silent change.
- The stack-size header must be computed **conservatively** (worst-case
  recursion depth = declared, else 1 frame + diagnostic suggesting
  iteration); a stack smash on this OS corrupts the task silently —
  the loader's `stk_alloc` can only honor what it is told.
- Test discipline mirrors the runtime's: golden files for every
  construct in §2, differential tests once `opt` exists (cc | as vs
  cc | opt | as must agree bit-for-bit on behavior).

## 10. Linking across translation units & symbol conventions

- **Name mapping**: external C symbols get one leading underscore
  (`_main`, `_malloc_init`); `static` symbols stay file-local (assembler
  scope). No name mangling beyond the underscore — C89 has no
  overloading, and a flat namespace is debuggable in `ls`-style symbol
  dumps.
- **Cross-TU externs**: the compiler emits an undefined-reference list
  per §10b; resolution order is (1) other linked `.o65` globals,
  (2) the kernel export table (late binding, ENOEXEC on miss). The
  underscore convention must match the kernel's export table naming —
  decide once, document in `syscalls.h`, never drift.
- **Duplicate/missing globals**: duplicate definition = link error;
  declaration without definition = link error (no commons; C89's
  tentative definitions become a warning + definition in the defining
  TU only — explicit over implicit, the reject-don't-ignore rule).
- **No symbol interposition**, no weak symbols in rev A: the loader has
  no such concept and inventing one in the linker creates formats the
  kernel rejects.

## 11. Program environment: crt0

Every `.x65` needs a tiny startup the compiler suite owns:

```asm
_start: REP #$30
        ; DP = the task's direct page (kernel-set at PROC_NEW)
        ; SP already at the stack slice top; heap not yet known
        JSR _malloc_init        ; HEAPB/FREEL from MEM_SBRK(0) per §10e
        JSR _main              ; argv/argc already in the start frame
        COP #2                 ; PROC_EXIT with A = main's return value
```

- `_start` is emitted by the **linker** (or a canned `crt0.o65`), not
  hand-copied into each program: the linker owns entry conventions.
- Exit status = main's return, straight to PROC_EXIT (the shell shows
  it per the office-shell §1 contract).
- Optional `atexit`-lite: rev A has none; document that cleanup is
  explicit (the kernel frees the whole region on EXIT anyway, so the
  usual reason for atexit disappears).
- `errno` cell, `environ`-equivalents: none — errno is the task DP cell
  per the kernel ABI; there is no environ in rev A.

## 12. Interop with hand-written assembly

Not an afterthought: the §10a runtime, drivers, and the sheet's hot
loops live in `.s` files linked beside C. The contract for `.s`
functions callable from C:

- Same calling convention as §4 verbatim (args left-to-right on stack,
  A / A:X return with A = low word, REP #$30 on entry and exit,
  Y may be clobbered).
- Underscored label = extern-visible; plain labels stay local.
- Header contract: each hand-written routine gets a C prototype in the
  matching header (`int16_t mul16(int16_t, int16_t);`) so the compiler
  type-checks call sites — prototype-less asm calls are a warning.
- **No inline `__asm` in rev A** (keeps cc's codegen purely its own; the
  differential-test contract with `opt` stays clean). An `.s` file in
  the link list is the sanctioned escape hatch.

## 13. Command-line & file conventions

`cc` is driven by argv (PROC_NEW ABI), flags parsed before compilation:

| Flag | Meaning |
| --- | --- |
| `-o <name>` | output basename (default = input basename) |
| `-c` | compile to `.o65` only (no link) |
| `-S` | stop after cc (emit `.s`) |
| `-I <dir>` | include search dir (cpp), searched before the default |
| `-D<macro>[=val]`, `-U<macro>` | passed through to cpp verbatim |
| `-O` | pipe through `opt` (§6) |
| `-funsigned-char` | flip default char signedness |

- Default include dir: `/include` on hd6fs (one system dir; `-I`
  prepends). Library objects for the link stage: `/lib` (crt0.o65,
  runtime.o65, libc pieces), linked automatically unless `-c`.
- Multiple source files in one command compile separately then link in
  one shot; a build driver (`make`-lite) is a separate later tool, not
  cc's job.

## 14. Language corner-case decisions (frozen at rev A)

Write these down or the coding agent will pick differently per function:

| Question | Decision |
| --- | --- |
| Integer promotions | C89 rules (char/short → int before arithmetic) |
| Signed overflow | **defined as wrap** (no UB hunt in a no-optimizer world; wrap matches 65816 ADC/SBC hardware) |
| `char` signedness | signed; `-funsigned-char` flips |
| `enum` size | int (2 B); values must fit int, else diagnostic |
| `sizeof` type | unsigned int (16-bit: fine, no object can exceed the bank) |
| Comparison of signed/unsigned | usual C89 arithmetic conversions; document the classic `-1 > 1u` result in the manual |
| Bit shift of negative values | implementation-defined = hardware (ASL/ROL patterns); document in manual |
| Function without return value used | warning (control-flow purity is lint's job, not cc's) |
| Tentative definitions | warning + defining-TU rule (§10) |
| Old-style (K&R) params | tolerated with warning; new prototypes required in system headers |

## 15. Limits (compile-time, all with diagnostics)

| Limit | Value |
| --- | --- |
| Symbols per TU | heap-bounded (no fixed cap; symbol table is hashed, §8) |
| Include depth (cpp) | 16 |
| Macro expansion depth | 64 |
| Expression complexity | bounded by spill-depth check with diagnostic (§5) |
| Function frame size | 32 KB (beyond: the fp-adjusted scheme refuses with a diagnostic) |
| Source line length | 512 B |
| Diagnostic output | fd 2, `file:line: severity: message`, one per line |

## 16. Testing strategy

1. **Golden tests**: every §2 construct compiles to a checked-in `.s`
   (assembly snapshots — the assembler's listing is the review surface).
2. **Runtime goldens**: compiled programs run on the Verilog/emulator
   host and assert behavior (the §10a `mul16` test-harness bootstrap,
   then the full suite).
3. **Differential** (once `opt` exists): `cc|as` vs `cc|opt|as` outputs
   run bit-identically over the whole suite.
4. **Self-host gate**: cc compiles cc; the compiled cc passes the same
   suite (a compile is a test run — the strongest regression signal
   available on this machine).
5. **ABI contract tests**: crt0 + link conventions validated by one
   mixed C/asm program per calling-convention fact (16-bit return,
   32-bit A(low)/X(high) return, left-to-right arg push with caller
   cleanup, Y-clobber).

## 17. Build priorities

1. Parser + codegen for the core subset (no structs first): integers,
   pointers, control flow, functions, calls into mul16/divmod16 —
   enough to compile the §10a runtime's own test harness (self-test
   by bootstrapping the bootstrap).
2. Structs/unions/enums/typedefs + aggregate initializers.
3. o65 emission path end to end: cc | as | link | PROC_NEW running a
   hello-task on the board/Verilog host.
4. syscalls.h + libc surface (malloc per §10e, string.h).
5. cpp as a separate task, line markers plumbed through diagnostics.
6. Self-host: cc compiles cc (the §10c pipeline test case at full
   scale).
7. opt as a separate .s-to-.s tool: peephole + CSE first, loop passes
   later; differential tests from day one.
8. lint (last; it is a nicer-to-have that shares cc's parser).