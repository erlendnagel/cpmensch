# Phase 3 step plan — native development environment (breakdown of canvas §13 Phase 3)

This document breaks Phase 3 (canvas §13, toolchain design briefs
`MENSCH-OS-Native-Assembler-Design-Brief` / `MENSCH-OS-Native-C-Compiler-Design-Brief`)
into small, independently completable steps, following the same save protocol
as `MENSCH-OS-Phase2-Step-Plan.md`. Phase 3's exit criterion is the classic
bootstrap test: **the assembler assembles itself on the target**, after which
the toolchain never crosses back to the host except for emergencies.

## Save protocol (same as Phase 2 — applies to every step)

1. Session start: run `./rebuild.sh` first. Never touch code on a red tree.
2. One step = one commit; never leave the tree dirty between steps.
3. Commit and push immediately after the step's own check is green.
4. Ledger entry per fix (symptom/root cause/regression) in `src/LEDGER.md`;
   doc page for anything that ships a `/bin` entry.
5. Step diffs stay reviewable in one pass (~400 changed lines max — the C
   compiler will need explicit sub-step splitting).
6. Every step keeps `./rebuild.sh` green plus its own acceptance script.

## Standing conventions

- Everything on-target is 65816 assembly until the C compiler exists; host
  builds still use cc65 ca65/ld65 via `tools/host/build.sh` for bootstrapping
  only. WIP tools stay in `SKIP_WIP` in build.sh until they assemble and pass
  their acceptance script — a broken WIP file never ships silently (ledger D29).
- Acceptance is emulator-driven, byte-exact golden console output (§26c),
  plus on-target runs (assemble/compile a file on the emulated machine and
  byte-compare the artifact against the host-built one).
- o65 `simple` layout + base relocation for all `.x65` output (§10b); the
  loader path is already proven (PROC_NEW of /bin applets).

## Current state (verified)

- `asm816` (native assembler) exists, assembles with ca65, is shipped in the
  image, and assembles all applet sources on-target (PR #34, ledger D49–D53).
  Known gap: no relocation table yet; sources >67072 B can't ship as /src.
- WIP, not assembling/shipping yet (SKIP_WIP): `cpp`, `grep`, `make`, `pas816`
  (pas816 now assembles after D68 but is still an incomplete compiler).
- Missing entirely: on-target preprocessor, linker, `ar`, `strip`, `make`,
  `xdb`, `xprof`, `clint`/`plint`, `od65`, libc, crt0, C compiler.

## Steps

### Step 1 — Lock asm816 with an on-target acceptance test

- Done when: a new `tests/t05asm.js` golden drives the emulated machine to
  run `/bin/asm816` on a sample `.asm` (≤62 B console input limit), and the
  produced `.x65` is byte-identical to the host ca65/ld65 artifact; plus
  `./rebuild.sh` green.
- Work: test scaffolding + build.sh packing of a sample source; fix whatever
  latent asm816 bugs surface (each its own ledger entry).

### Step 2 — Preprocessor (`cpp`), shared by asm/C/Pascal

- Governing: canvas §13 Phase 3 (`.asm` files pass through it too; §26b
  include files single-sourced once). Done when: `tests/t05cpp.js` golden —
  `#include/#define/#ifdef` over a sample, byte-exact preprocessed output,
  and asm816 consumes the preprocessed stream.
- Work: finish `src/applets/cpp.asm` until it assembles and passes; remove
  from SKIP_WIP only with its golden green.

### Step 3 — On-target linker (`ld816`): o65 simple + base relocation

- Done when: `tests/t05ld.js` links two small `.o65` modules on-target into a
  `.x65` that PROC_NEW runs, byte-compared against host ld65 output; relocation
  records exercised (cross-module calls/data refs). This also unblocks the
  asm816 relocation-table gap (assembler emits relocs, linker applies them).
- Work: new `src/applets/ld816.asm`; o65 writer per §10b; symbol resolution
  across modules.

### Step 4 — Library tools: `ar` + `strip`

- Done when: `ar t`/`ar x` round-trip a `.a65` archive on-target (byte-exact
  listing), `strip` drops the o65 symbol aux and the stripped image still runs
  (smaller .x65). Golden `tests/t05ar.js`.
- Work: `src/applets/ar.asm`, `strip` mode in ld816 or its own applet.

### Step 5 — libc minimal: syscall wrappers + windowed stdio + malloc

- Governing: §10e malloc over the task heap, §10l windowed file access, §19.
  Done when: a hand-written-asm test program linked against libc calls
  open/read/write/printf-style output and malloc/free, verified byte-exact in
  the emulator.
- Work: libc modules one function per file (§22 granularity) as `.asm` first,
  C once the compiler lands.

### Step 6 — crt0 + C compiler, stage 1: expressions/statements/locals

- Governing: C-compiler design brief §2 (C89 subset, honest scope), §3 memory
  model. Done when: the on-target compiler compiles a small C file to `.o65`,
  links with ld816+crt0, runs, byte-exact output.
- Work: split into sub-steps (parser → codegen → ABI per brief §4/§5); each
  sub-step its own commit. This is the single largest artifact — expect many
  steps; do not attempt it in one commit.

### Step 7 — C compiler, stage 2: full C89 subset + system tools in C

- Done when: `ls`/`wc`/`fsck`-class tools rewritten in C compile on-target and
  pass their existing t02/t04 goldens byte-exact.

### Step 8 — `make` (needs hd6fs mtime, canvas §14 item 13)

- Done when: on-target `make` rebuilds a two-file target from mtimes, golden
  script. Blocked on the mtime syscall/field — do that kernel change first as
  its own ledger entry.

### Step 9 — Debugger `xdb`, profiler `xprof`, lints `clint`/`plint`, `od65`

- Done when: xdb sets a BRK breakpoint and single-steps a target task (§15/§18
  BRK vector, §17 DBR discipline); xprof dumps the PC histogram; clint/plint are
  check-only compiler passes; od65 dumps o65 headers/relocs/symbols. One golden
  script each.

### Step 10 — Bootstrap exit: assembler assembles itself on-target

- Done when: `/bin/asm816` assembles `asm816.asm` (or its shipped /src copy)
  on the emulated machine and the resulting binary is byte-identical to the
  shipped one (modulo the >67072 B /src cap — may need the reloc table from
  Step 3 and a stripped self-image). `./rebuild.sh` green with the full suite.
- Save: final commit + push, Phase 3 exit PR against main.

## Dependency order

asm816 lock-in (1) makes every later step saveable. Preprocessor (2) precedes
the C compiler and is shared by asm. Linker (3) precedes ar/make/multi-file C.
libc (5) precedes C system tools (7). The bootstrap exit (10) is the phase
gate. Debug/lint/od65 (9) can proceed in parallel once the linker exists.
