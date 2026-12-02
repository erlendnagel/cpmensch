# MENSCH-OS Native Assembler (as) — Design Brief

The assembler is stage 4 of the pipeline (`cpp | cc | as | link`, cc brief
§1) and the foundation the whole toolchain stands on: the C compiler
emits its assembly, hand-written drivers and the §10a runtime are written
in it, and it bootstraps every other tool. It implements the §10c
requirements; this brief is the coding-agent contract.

**Deliberately macro-free**: all macro/include/conditional services belong
to cpp (preprocessor brief §1). The assembler never grows `%define` or
conditional directives. This is the single most important scope decision:
two half-power macro systems is the classic toolchain bug farm; one
engine (cpp) owns text substitution, the other (as) owns encoding.

## 1. Input and output identification

| Question | Rule |
| --- | --- |
| Input | one or more assembly files; extensions ignored (`.s`, `.i`, anything) — the assembler identifies its input by **parsing**, never by extension ("the loader never trusts the filename" applied to tools) |
| Dialect | assembly assumes cpp's asm-dialect output: `%`-directives are ALREADY GONE. The assembler's own directives are `.`-prefixed; a stray `%` or `#`-directive line is an error |
| Line markers | cpp's asm-dialect comments (`; 12 "file"`) are parsed for diagnostics: the assembler tracks file/line for its errors, giving preprocessed sources real positions |
| Output | `-o <name>.o65`, mode.obj=1 (object, §10b), CPU=65816 bit set |
| Listing | `-l <name>` writes `address + bytes + source + symbol dump` — the debugging tool of last resort (§10c), always maintained |

## 2. Language: the §10c checklist as contracts

### 2.1 Syntax

```
[label:]  mnemonic  operand   ; comment
[label:]  .directive args     ; comment
```

- **One instruction or directive per line**; continuations rejected
  (diagnostic) — the C compiler and humans can both live with this,
  and it keeps the line buffer at 512 B.
- Labels: case-**sensitive** (matches cpp's default and the C toolchain);
  mnemonics and directives: case-insensitive (era convention; `lda` and
  `LDA` are the same opcode, `MYLOOP` and `myloop` are different labels).
- Comments: `;` to end of line, passed into the listing.
- Operand forms: all 65816 addressing modes incl. long (`[addr]`,
  `jsrabs`-style), with `<`/`>` byte-extraction operators driving
  LOW/HIGH relocation types (§10c).

### 2.2 Directives (fixed set, no additions without a format review)

| Directive | Meaning |
| --- | --- |
| `.text`, `.data`, `.bss`, `.zpage` | segment selection; `.zpage` = the direct-page segment (§10b segment ID 5) |
| `.org <expr>` | set location counter within current segment |
| `.byte`, `.word`, `.long` | data emission (1/2/3 B), comma-separated lists |
| `.asc "text"` | ASCII bytes, no escapes beyond `\"` rev A |
| `.align n` | pad to 2 max in rev A (65816 alignment needs are word-level) |
| `.global <sym>` | export symbol (needed by link; default is file-local) |
| `.extern <sym>` | declare undefined ref explicitly (documentation + early error on typo) |
| `.equ` / `=` | symbol = constant (labels take the location counter otherwise) |
| `.rep n` ... `.endr` | repeat block n times? **NO — rejected**: cpp does repetition via macros; keep the assembler loop-free |
| `.list on/off` | listing control |

### 2.3 The length model (pass-1 correctness item — §10c's own warning)

Instruction length depends on the addressing mode **and the M/X state**.
The assembler tracks `REP/SEP` effects:

- It maintains M and X size state per file, starting `REP #$30`
  (16/16) — the ecosystem standard state.
- Every instruction's emitted length is computed from that state in
  **pass 1**: a wrong pass-1 length makes every following label wrong;
  this is the single most important internal invariant.
- A label reachable by branches from **inconsistent** M/X states is a
  **warning** (§10c: conservative, at label scope). The assembler
  never silently picks one length; the listing shows mode context per
  line so a human can audit exactly this.
- `opt`'s SEP/REP rewrites (cc brief §6) are the reason the warnings
  stay warnings, not errors: the optimizer must be able to prove
  modes that pass through; humans get the warning.

## 3. Expression evaluator

- Operators `+ - * /` and `<`/`>`, parentheses, unary `-`; all integer,
  24-bit internal values (§10c: symbols are u24; 16 MB space).
- `*` (location counter) and symbols in expressions; forward references
  are legal — pass 2 resolves.
- Division by zero, non-power-of-2 folding: **no folding requirement**
  — the evaluator computes at assembly time with the §10a runtime
  routines linked into the assembler itself; an assembler on this
  machine is allowed to be slow, not wrong.
- A `*` or `/` on **relocatable** symbols (label in a segment vs
  constant) is a hard error — no relocation type can express it
  (o65's real constraint, surfaced early instead of at link time).

## 4. Symbol table and pass structure

- Two passes, line-oriented (§10c architecture class).
- Pass 1: tokenize, track M/X, assign tentative lengths, define labels
  and `.equ` symbols; **the M/X-length table and symbol table are
  hashed** (a big assembly cannot afford O(n²) — same rule as cc).
- Pass 2: emit bytes, record relocations, evaluate forward refs.
- Symbols are `{segment, 24-bit value}` pairs; file-local vs `.global`
  in the flag byte. No types, no scopes beyond file — flat and
  debuggable.
- Serialization discipline (the kernel.lst.json lesson, §10c): symbols
  dumped as fixed-width hex strings in the listing; no decimal/hex
  mixing inside one tool.

## 5. o65 emission (§10b compliance)

| Field | Value |
| --- | --- |
| Marker + magic | `$01,$00,"o65"`, version 0 |
| Mode word | obj=1, CPU=65816 (bit 15), alignment byte, all unused bits **zero** |
| tbase/tlen, dbase/dlen, bbase/blen, zbase/zlen | per segment |
| Relocation | WORD $80, HIGH $40, LOW $20 only (SEGADR/SEG reserved, unused — near pointers per the cc brief §3); delta-encoded per §10b |
| Undefined refs | every `.extern` without a local definition → the undefined-ref list (late binding against the kernel export table at load, or resolution by the linker) |
| TLV options | type 0 filename, type 4 date from `/dev/rtc`; **not** the OS-header type 1 (that is the linker's, from cc's stack computation) |

The assembler **never** flips the obj bit or writes the stack header:
`.x65` is the linker's job alone (cc brief §7: the linker is the only
component that flips the mode bits).

## 6. Diagnostics, limits, CLI

- Diagnostics in the toolchain format: `file:line: severity: message`
  on fd 2, using cpp's marker state when present, else the raw position.
- Limits: 512-B source line; 4096 symbol table (hash, heap-backed, with
  a diagnostic at exhaustion — the mul16-style honest cap); expression
  nesting 16; `.asc` strings 256 B.
- CLI (argv per PROC_NEW): `as [-o out] [-l listing] [-D sym=val] input...`
  — `-D` is a convenience pass-through of defines? **No**: defines
  belong to cpp; `-D` is rejected with a hint ("run cpp first"). Exit
  status nonzero on any error.

## 7. Ledger rules

- **Pass-1 length correctness is the invariant**: every opcode-table
  entry carries its M/X-dependent lengths as data (a table, not code
  paths) so the invariant is auditable in one place.
- The `<`/`>` operators select relocation types; the assembler must
  reject `<`/`>` applied to anything but a relocatable or constant
  symbol — the io[11]-vs-io[$11] rule: explicit forms only.
- `.rep` and friends stay out (§2.2): macro power is cpp's monopoly;
  the day the assembler grows macros is the day the differential tests
  between cpp-based and assembler-based sources diverge silently.
- The listing is a **supported output**, not debug residue: it carries
  mode context per line, the symbol dump, and relocation annotations —
  it is the toolchain's only code-review surface until any debugger
  exists (cc brief's DWARF-lite note).
- Goldens: every opcode in every M/X state × addressing mode produces
  a checked-in listing; any byte change is a reviewed change.

## 8. Build priorities

1. Tokenizer + line parser + pass skeleton; `.byte/.word/.org/.equ`
   emission to a flat binary (no relocations) — hello-world on bare
   .text.
2. Full 65816 opcode table (the ~244-opcode length table), M/X state
   tracking, mode-context listing.
3. Segments, `.global/.extern`, symbol hashing; two-pass forward refs.
4. o65 emission with WORD/HIGH/LOW relocations; link with the host-side
   xa65 to cross-validate the object format byte-for-byte (§10c: the
   format comes with a reference implementation — use it as the oracle).
5. Marker-state diagnostics; the full golden suite; listing hardening.
6. Self-host gate: as assembles the runtime and driver sources used by
   the rest of the toolchain, error-free, listing-identical across two
   consecutive runs (determinism check).