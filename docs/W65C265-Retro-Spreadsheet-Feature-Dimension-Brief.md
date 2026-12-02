# W65C265 Retro Spreadsheet — Feature & Dimension Brief

Design brief for a VisiCalc-class spreadsheet on the WDC W65C265S
(W65C816S core, 8 KB Mensch monitor ROM, 576 B on-chip SRAM, external
bus via the BCR for system RAM/ROM, four UARTs, TOD clock).

## 1. Grid & Editing

- Cell types: empty, integer/fixed-point number, text label, formula.
- A1-style addressing, columns A.., rows 1..; on-screen row/column headers.
- Entry line: shows raw cell contents while editing, value line shows result (VisiCalc-style).
- Arrow-key navigation, GOTO command, home-key.
- Insert/delete row/column with automatic reference adjustment.
- Copy/move/replicate cell or block; fill down / fill right.
- Split screen (horizontal + vertical) and frozen title rows/columns.
- Global commands: /G (global format, column width, recalc order), /C, /R, /M, /D (delete), /I (insert), /S (save), /L (load), /P (print).

## 2. Formula Engine

- Expressions: `+ - * / ^`, parentheses, unary minus, comparison operators (= <> < > <= >=).
- Relative vs absolute references (`B2` vs `$B$2`), mixed (`$B2`, `B$2`).
- Ranges (`B2..F9`) for aggregate functions.
- Forward references allowed; evaluation by topological (dependency) sort with natural row/column recalc order as fallback.
- Circular-reference detection with ERR marker; optional fixed-iteration count (e.g. 1..50).
- Numeric model: 16-bit integer mode plus optional 32/40-bit fixed-point (Q16.16) or 5-byte float; document precision per mode.
- Special values: NA, ERROR/ERR.

## 3. Function Library

| Category | Functions |
| --- | --- |
| Math | SUM, AVG (AVERAGE), MIN, MAX, ABS, INT, ROUND, SGN, SQRT, MOD, EXP, LN (float builds) |
| Trig (float builds) | SIN, COS, TAN, ATN, PI |
| Logic | IF, AND, OR, NOT, TRUE, FALSE, ISNA, ISERR |
| Statistical | COUNT, COUNTA, NPV, STDEV-lite (SUMSQ-based, optional) |
| Lookup | LOOKUP, VLOOKUP, INDEX, CHOOSE |
| String | LEN, LEFT, RIGHT, MID, VAL, STR, concatenation via & |
| Date/Time | DATE, TODAY (from the W65C265 TOD clock), DOW, elapsed-days arithmetic |
| Financial (optional) | PMT, FV, PV, RATE (iterative, float builds only) |

## 4. Number & Display Formats

- Per-cell and global formats: integer, fixed decimals (0..n), leading `$`, percent (`/P` style), right/left justification, column width 1..n chars, scientific notation (float builds).
- Repeating label character (`/` fill, classic VisiCalc feature).

## 5. Terminal & UI (W65C265 I/O)

- VT100/ANSI terminal on `/dev/con` (UART0, the OS boot console); 80-column target, 40-column fallback.
- Screen editor with cell cursor, status/prompt line, command menu line (letter prompts, VisiCalc-style).
- Output: serial console, printer via second UART (plain text / formatted page dump).
- Beeper/tone feedback via the sound generators on cell-error conditions.

## 6. Storage & Legacy Formats

Native format first, readers second (keep parsers small and streaming,
one line of source at a time via UART or block device):

| Format | Role | Notes |
| --- | --- | --- |
| Own format `BUDGET.SHT` | Native save/load | hd6fs file on the SD card via `/dev/sd0` (CH376S block device); two files worth keeping: a compact cell-directory binary and a plain-text sheet source |
| DIF (Data Interchange Format) | Reader + writer | Simple ASCII, the classic 1980s interchange format (VisiCalc, Lotus, Supercalc); best effort/first target |
| VisiCalc file (Apple/PC .VC) | Reader | Format is essentially the screen-command playback; map to grid + formulas |
| SYLK (.SLK, Multiplan) | Reader | ASCII, `C;X..;Y..` cell records; small parser, good coverage |
| CSV / PRN | Reader + writer | Trivial, text-only (values, no formulas) |
| Lotus 1-2-3 .WKS | Optional/stretch | Binary BIFF-precursor records; only if storage exists |
| Tab-delimited | Reader | Free |

- Storage media: the board's SD card through the CH376S (`/dev/sd0`) — the fd layer's block cache (32-64 KB, write-through, shared) means reads of a sheet file are ordinary cached block reads and never block other tasks; the spreadsheet runs as one OS task among many, not a bare-metal monopoly.
- Streaming discipline: legacy and native files are read a chunk at a time through `IO_READ` into a small buffer (e.g. 512 B), parsed incrementally — a DIF or SYLK file larger than free RAM imports fine because it never needs to fit whole.
- Import maps values + formulas where the format carries them, values only otherwise; unmappable functions become text or NA.
- Concurrency: saves are atomic from the task's viewpoint (single writer per file); a second spreadsheet task opening the same file gets its own OFT entry/position, and the shared block cache keeps both views coherent.

## 7. MENSCH-OS Board Implementation Notes

The reference machine (rev A draft): W65C265S at 3.6864 MHz, 1 MB linear
SRAM (2 × AS6C4008, no banking), paged flash for the OS image, CH376S SD
file host at $DF10/$DF11, preemptive-multitasking 65816 OS with COP
syscalls, o65/.x65 executables.

- **The spreadsheet is an OS task**: a `.x65` image (o65 simple layout, 65816
  mode word, stack-size header feeds `stk_alloc`), loaded by `PROC_NEW`,
  all I/O through the fd layer — console on `/dev/con`, sheet files on
  `/dev/sd0`, wall-clock dates from `/dev/rtc` (ToD) rather than direct
  hardware access.
- **Memory budget**: text+data+bss+heap come out of the 1 MB task window as
  one first-fit region (1 KB-granularity bitmap, no compaction). Reserve
  bank 0 for the kernel; a realistic sheet task needs 24-64 KB of image
  plus a heap sized via the o65 OS-header option. malloc is libc's
  first-fit free list — cell directory blocks are good malloc citizens
  (fixed-size records, no churn).
- **Arithmetic reality**: no hardware MUL/DIV. The runtime's `mul16` /
  `divmod16` cost ~700-800 cycles (~190-220 µs) per non-folded multiply
  or divide; constant folding handles `*4`, `/8` etc. for free. Design
  consequence: **16-bit integer mode is the native mode**; Q16.16
  fixed-point is the upgrade; 5-byte float is a luxury build only for
  users who accept ~1 ms per multiply-heavy cell. The recalc engine
  should cache per-cell dependency values and avoid re-dividing in
  sweeps (division by a variable is the most expensive C operation on
  this machine, per the draft's own optimization notes).
- **Recalc scheduling**: recalculation is foreground (on entry, on command),
  not interrupt-driven — the 100 Hz tick belongs to the scheduler. If a
  periodic auto-recalc is wanted, the task `PROC_SLEEP`s in ticks and
  recalcs on wake; heavy recalcs are chunkable across yields
  (`PROC_YIELD`) so one big sheet never starves other tasks.
- **Storage I/O**: sheet saves go through `IO_WRITE` in buffer-sized
  chunks (SD writes are queued via the 8-entry request ring; the task
  sleeps on `WCHAN_SD` and the P56 interrupt wakes it — keep the write
  chunk ≥ 128 B to avoid a flood of tiny sectors).
- **Keyboard**: console reads on `/dev/con` block when empty (the blocking
  IO_READ contract), so the event loop is naturally `read → edit →
  recalc → write`, no polling.

## 8. Suggested Maximum Dimensions

Tiered, so the product scales with the amount of external RAM:

| Tier | Columns × Rows | Index storage | Notes |
| --- | --- | --- | --- |
| Minimum (VisiCalc-class) | 63 × 254 | 16-bit cell address | ~1 KB sheet; fits in a tiny heap alongside the image |
| Recommended default | 256 (A..IV) × 4,096 | 16-bit row + 8-bit column, sparse directory | Sweet spot: a fully populated 2,000-cell sheet with formulas is ~40-64 KB of heap, comfortable in the 1 MB task window |
| Hard maximum (65816 natural) | 256 (A..IV) × 65,535 | 24-bit linear cell number | Row is a 16-bit value; column index 8 bits; sparse cells only |

Rationale:

- 256 columns keeps the column letter pair (A..IV) and an 8-bit column field; 65,535 rows keeps the row a native 65816 16-bit value, so cell addressing is one 16×8 multiply/shift away from a 24-bit linear index — and since the board's 1 MB is **linear, no banking**, a 24-bit cell number is a direct address offset with no page juggling.
- Sparse directory means max dimensions are nominal, not preallocated; cells are malloc'd on demand from the task heap (libc free list), so grid size costs nothing until cells exist.
- Budget 20 B per populated cell (16-B record + malloc header, §9) plus formula text in a pooled block; a dense full 256×4,096 sheet would be ~4,000 cells realistically, not the nominal 1 M — but even the pathological case (~16 MB) degrades gracefully: the malloc ENOMEM path reports a full-sheet error, and the dimension caps import gracefully with an out-of-range marker.
- The board's 1 MB gives the sheet task a workable heap even with the OS resident: bank 0 (~56 KB minus kernel pools) is OS territory, but the remaining ~15 banks are the task window — a 128-256 KB heap for the spreadsheet is generous for this class.
- Legacy format import never needs the whole file in RAM (fd-streamed), so sheet size, not file size, is the binding constraint.

## 9. Byte-Level Cell-Record Layout

Sized for the board's memory model: libc malloc returns **DBR-offset u16
pointers** into the task's heap region, blocks are even-addressed with a
4-B header (`+0 size u16 | +2 next u16`), minimum block 8 B, allocation via
first-fit with `MEM_SBRK` growth. All record pointers below are u16
heap offsets; `$0000` is the null pointer (matches malloc's list-end
sentinel), and no structure ever holds a 24-bit address.

### 9.1 Cell record — 16 B payload, 20 B malloc block

One `malloc(16)` per populated cell; even alignment comes free from the
allocator. Accessed as `(rec),Y` with Y ≤ $0F, so every field is one
`LDA (rec),Y` away — no 32-bit math in the access path.

| Off | Len | Field | Contents |
| --- | --- | --- | --- |
| +$00 | 2 | row | u16, 1..65535 (0 invalid → free-record marker) |
| +$02 | 1 | col | u8, 0..255 (A..IV) |
| +$03 | 1 | attr | type[7:5] (0 empty, 1 int, 2 fixed-pt, 3 text, 4 formula), format[4:2] (integer/fixed-n/`$`/%/sci), justify[1:0] (def/left/right/center) |
| +$04 | 4 | value | i32 Q16.16 result (integer builds use i16 at +$04, +$06 spare); text cells: u16 string offset here + u16 length at +$06 |
| +$08 | 2 | expr | u16 offset into the expression pool, `$FFFF` = none (literal cells) |
| +$0A | 2 | chain | u16 hash-bucket link, `$0000` = end of chain |
| +$0C | 2 | dirty | u16 link on the recalc dirty list, `$0000` = not queued |
| +$0E | 2 | aux | u16 spare: prec-count (number of cells this one references) for topological sort |

### 9.2 Cell directory — hash table, static, no per-cell cost

- 1,024 buckets × 2 B head pointers = **2 KB in the image's bss**, not the
  heap (bss is zeroed by the loader's `bsszero` mode bit — free init).
- Hash: `(row * 257 + col) & $3FF` — one `mul16`-free mix (row<<1 + row +
  col uses shifts only; a real multiply here is fine too, it is once per
  lookup, but the shift-mix is free and good enough at 1,024 buckets).
- Insert: `malloc(16)`, fill, link at bucket head. Lookup: walk the chain,
  compare row/col (one 16-bit compare + one 8-bit).
- Load factor: at 2,048 cells / 1,024 buckets the average chain is 2;
  at 8,192 cells grow to 4,096 buckets (8 KB bss) — still static.
- Delete: row := 0 marks the record dead; free-list reuse via malloc
  `free` (block returns to libc's free list; no separate cell pool).

### 9.3 Expression pool — one big block, grown by sbrk

- Formulas live as NUL-terminated ASCII in a single heap block, grown
  by `MEM_SBRK` in 1 KB steps (not one malloc per formula — 4 B headers
  would dominate small expressions).
- `expr` is a u16 offset into this block; `$FFFF` = none. Re-editing a
  formula appends the new text and leaves the old as garbage; the pool
  is **compacted once on save** (walk records, rebuild, one pass).
- Budget ~8-16 B average per formula.

### 9.4 Dependency edges — pool, not per-cell lists

Topological recalc needs "who reads me" edges. A separate 4-B edge pool,
malloc-grown in chunks:

| Off | Len | Field |
| --- | --- | --- |
| +$00 | 2 | dest | u16 record offset (the cell that depends on src) |
| +$02 | 2 | next | u16 next edge from the same source, `$0000` = end |

- Source → edge-list head lives in a second 1,024-bucket hash (2 KB bss),
  keyed like the cell directory; edges are inserted when a formula is
  compiled and unlinked on re-edit (dead edges linger until compaction,
  same GC moment as the expression pool).
- `aux` (+$0E) counts live predecessors; a cell with `aux = 0` whose
  inputs changed goes on the dirty list head-first, giving the natural
  row/column order for free in acyclic sheets.

### 9.5 Heap budget against the board

| Sheet size | Records (20 B ea. incl. header) | Expr pool | Edge pool | Total heap |
| --- | --- | --- | --- | --- |
| 500 cells (typical) | 10 KB | 4 KB | 2 KB | ~16 KB |
| 2,000 cells | 40 KB | 16 KB | 8 KB | ~64 KB |
| 10,000 cells | 200 KB | 80 KB | 40 KB | ~320 KB (approaches a 32-task system's share) |
| 4,096 dense (tier default) | 82 KB | 33 KB | 16 KB | ~130 KB — comfortable |

Static (bss, not heap): 2 directory hash tables + bucket heads ≈ 6 KB.
Console redraw buffers and parse scratch ride the task stack slice
(`stack` field in the o65 header; 512 B is ample given no recursion in
the parser if written as a loop — or size it 1 KB and let a recursive
descent parser breathe).

### 9.6 On-disk `.SHT` mirror (streaming save)

The file layout mirrors the heap so a save is mostly `IO_WRITE` of
existing memory (chunked at 512 B):

| Section | Content |
| --- | --- |
| Header (32 B) | magic "MSHT", version, tier (cols/rows caps), cell count, expr pool size, flags (int vs Q16.16 build) |
| Records | cell records packed 16 B, row-major, dead rows skipped |
| Expression pool | raw bytes, offsets preserved |
| Trailer | CRC16, ToD timestamp (via `/dev/rtc`) |

Load = header, one pass allocating records via malloc, then the pool.
No compaction needed on load (the pool was compacted on save).

### 9.7 65816 access idioms

```asm
        ; X = record offset (u16), DP has FDTBL-style base cells
        LDA #RECVAL        ; DP cell = record base + $04
        STA RECPTR         ; stash rec in DP, use (ptr),Y
        LDA (RECPTR),Y     ; value low word, Y = $04
        ; Q16.16 add of two cells: two 16-bit ADCs, no mul/div
        ; attr test: one AND #+$E0 + CMP on +$03
```

- Everything except `mul16`/`divmod16` calls (and those only for `^`,
  non-foldable products, averages) is register work on 16-B records.
- The dirty list link at +$0C doubles as the "modified since save" mark:
  the save path skips cells whose chain it last wrote — a cheap
  incremental-save hook if partial saves are ever wanted.

## 10. Expression Parser/Tokenizer — Loops Only, Zero Recursion

The rule from the board draft (the `sq_insert` off-by-one class): the
expression evaluator is **a state machine over an explicit DP-resident
stack pair, not recursive descent**. A recursive-descent parser at 512 B
of task stack is one deep formula away from a silent frame overwrite —
and the kernel ledger's `REP #$30` prologue rule means an IRQ landing
mid-recursion compounds the cost. Solution: shunting-yard with everything
in direct page. Stack usage during evaluation: **0 bytes of the 512 B
task stack** (that stack belongs to the RTI frame and IO buffers).

### 10.1 Memory layout — all scratch in the task's DP page

The fd table owns DP+$40-$5E; the parser takes DP+$80-$BF (128 B):

| DP range | Size | Use |
| --- | --- | --- |
| $80-$87 | 8 × u32 | value stack (Q16.16 operands), depth 8 |
| $88-$8F | 8 B | operator stack: {op u8, prec u8} pairs — 8 entries |
| $90-$93 | 4 B | function/arg-nest stack: {fn id, arg count} nibble pairs, depth 4 |
| $94-$97 | 4 B | token scratch: {type, b0, b1, b2} current token |
| $98-$99 | 2 B | expr scan pointer (offset into the expression pool) |
| $9A-$9B | 2 B | range-scan cursor (row) for aggregates |
| $9C-$9D | 2 B | accumulator (SUM/AVG running Q16.16; AVG counts in $9E) |
| $9E-$9F | 2 B | flags: depth-overflow, ERR/NA poisoned, compare result |

Depth limits are hard: formulas nested deeper than 8 operands or 4
function levels compile to ERR rather than corrupting neighbors — a
defined, reportable limit (VisiCalc itself had formula-complexity caps).

### 10.2 Tokenizer — one byte at a time, no lookahead buffer

Token types (u8): `NUM`, `CELLREF` (packed as row:col in the 3 token
bytes), `RANGESEP` (`..`), `IDENT` (function name, 2-char abbreviation
minihash), `LP`, `RP`, `COMMA`, `OP` (the operator byte itself), `END`.

- Numbers: decimal digits accumulate into $9C as Q16.16 (scale by 10 =
  shift-add, never mul16; the `.` sets the fractional shift counter).
- Cell refs: `[A-Z][A-Z]?[0-9]+` → col letter(s) − 'A' arithmetic, row
  decimal; `$` prefix sets an ABS bit in the token (used by the
  copy/replicate adjuster, not the evaluator).
- Function id: first 2 chars hashed into a 16-entry dispatch nibble
  (`SU` SUM, `AV` AVG, `MI`, `MA`, `IF`, `CO`, `LO`...); collisions
  resolved by a 3rd-char nibble — the whole dispatch is a u16 jump
  table in the image, indexed once per call.
- The tokenizer is a flat loop with a `state` byte in X: the classic
  table-per-state design; no backtracking needed because the grammar is
  LL(1) once `..` and `$` are decided by their first byte.

### 10.3 Evaluator — shunting-yard, parse and eval fused

No RPN is stored; the expression pool keeps ASCII as the source of
truth (§9.3) and each recalc re-tokenizes. This is deliberate: RPN
storage would need a second pool, a second compaction, and a decompiler
for `.SHT` saves, while re-tokenizing costs only register work — the
expensive parts of a formula (mul16/divmod16 calls) are paid either way,
and text-pool memory is the scarcer resource.

Loop structure (one pass, precedence-driven):

```asm
ev_loop:
        JSR next_token         ; fills $94-$97, advances $98
        ; --- operand path: push value (cell lookup or number) ---
        ; --- operator path: while op.prec <= top.prec: apply top ---
        ; --- LP: push marker; RP/COMMA: apply until marker; ---
        ;     RP closes fn: dispatch jump table, pop args
        ; --- RANGESEP: enter range mode for aggregates ---
        BRA ev_loop            ; until END: apply operator stack down
```

- **Apply** pops two u32 values, one ALU step: add/sub are two 16-bit
  ADC/SBC pairs; compare stores a condition nibble for IF/branches;
  `*`, `/`, `^` call the kernel runtime (`mul16`/`divmod16`, ~200 µs —
  the only expensive ops, so constant folding in the tokenizer matters:
  `*2`, `/4`, `/100` become shift sequences, never calling mul16).
- **Cell references** resolve through the directory (§9.2): one hash +
  average 2-chain walk, then a `LDA (rec),Y` for the value. Forward and
  circular refs are already resolved by recalc order (§2): the dirty
  list guarantees a cell's precedents carry current values; a poisoned
  cell propagates the ERR sentinel as an ordinary u32 ($80000001 ERR,
  $80000002 NA) — arithmetic on it stays poisoned, no branches needed.
- **Ranges/aggregates** never materialize: SUM walks the row cursor
  $9A from ref1 to ref2, probing the directory per row (miss = skip);
  a 256-cell range costs 256 hash probes (~2-3 ms) and zero heap.
- **Multi-argument functions** (IF, LOOKUP, CHOOSE) use the $90 nest:
  a COMMA bumps the arg count; RP dispatches with the count, popping
  args right-to-left. Depth-4 nesting covers any sane sheet formula.

### 10.4 Cycle budget (per recalc)

| Formula shape | Tokens | Est. cycles @ 3.6864 MHz |
| --- | --- | --- |
| `+C1+C8` | 5 | ~250 (< 70 µs) |
| `@SUM(C3:C7)` (5-cell range) | 6 | ~2,500 (range probes) |
| `B2*1.21/3` (one mul16, one folded div) | 7 | ~1,900 |
| IF with 3 args | ~10 | ~600 |

A 2,000-cell sheet with a realistic mix recalcs in roughly **30-80 ms**
of pure CPU — chunked across `PROC_YIELD`s in 10 ms quanta slices it
into ≤ 8 scheduler turns without ever blocking other tasks. The
tokenizer is never the bottleneck; mul16/divmod16 density is.

### 10.5 Ledger rules for this module

- `$0000` is null in the value stack too: never push a raw record
  offset as a value — the ERR sentinels start at $8000_0001 exactly so
  no legal Q16.16 value collides with a pointer-like zero.
- The operator stack's bottom marker must be a prec-0 sentinel, not an
  empty-stack test (`empty` vs `sentinel` off-by-one, the `sq_insert`
  species — write the empty-stack apply test first).
- `REP #$30` discipline: the evaluator runs in 16-bit standard state
  throughout; the 8-bit A detour (tokenizer byte fetch) must `REP #$30`
  before any stack/store that assumes 16-bit A — the hidden-B trap.
- All of DP+$80-$9F is task-private by construction (each task owns its
  direct page); no kernel DP cells are ever touched, so the evaluator
  is interrupt-safe without any masking.

## 11. `.SHT` Load/Save Path — Pseudo-65816 Against the fd Layer

Conventions per the kernel ABI (§10d of the board draft): args in A/X/Y,
pointers are DBR offsets, results in A, `C = 1` + errno in the caller's DP
cell on failure. The 512-B file buffer lives in the image's bss (not the
task stack) so a save interrupted by a full pipe... no — a save to SD can
block on `WCHAN_SD`; the blocking happens inside `IO_WRITE` on the task's
own stack frame, which is exactly what the stack slice is sized for.

### 11.1 Shared scaffolding

```asm
; DP cells (task page, parser block is $80-$9F; file I/O uses $A0-$AF)
;   FDNUM  $A0  u16  open fd
;   BUFP   $A2  u16  bss buffer offset (512 B)
;   BLEFT  $A4  u16  bytes unconsumed in buffer
;   BPOS   $A6  u16  read cursor in buffer
;   CRC    $A8  u16  running CRC16
;   CELLN  $AA  u16  cells written/read counter
;   errno  per ABI: kernel writes it, we only read + map to ERR strings

; --- refill: one buffered IO_READ, 512 B ---
refill: LDA #$0000
        STA BPOS
        LDA #FDNUM      ; A = fd  (u16 read of DP cell)
        LDX #BUFP       ; X = buf (DBR offset)
        LDY #$0200      ; Y = 512
        COP #64         ; IO_READ — blocks if SD in flight; scheduler
                        ; runs other tasks while we sleep on WCHAN_SD
        BCS io_err      ; C=1: errno in DP (EIO from driver, EBADF...)
        STA BLEFT
        CMP #$0000
        BNE refill_ok
        LDA #$FFFF      ; 0 = EOF: mark empty
        STA BLEFT
refill_ok: RTS
```

Buffered byte-out is symmetric (`BPOS == 512` → flush via `COP #66`).
The 512-B size matches the block cache's 512-B blocks: a save of a
compacted sheet is a whole number of block writes, no read-modify-write
teardown at the tail.

### 11.2 Save — compact-then-write, one pass

Precondition: `expr_compact` (§9.3) has already rebuilt the expression
pool with dead strings removed and every record's `expr` offset patched.
Save order = record order = directory walk, so no sort is needed; the
format is the §9.6 mirror.

```asm
save:   JSR expr_compact        ; fix offsets first — a save with stale
                                ; expr offsets is a corrupt file, the
                                ; KEEP-vs-PREV bug class
        LDX #FNAME              ; DBR offset of "BUDGET.SHT" path
        LDA #WO|CREAT|TRUNC     ; flags
        COP #60                 ; IO_OPEN -> A = fd
        BCS io_err
        STA FDNUM
        JSR crc_init
        ; --- header: 32 B, built in the buffer, flush ---
        JSR hdr_build           ; magic "MSHT", ver, tier caps, cell
                                ; count (from CELLN we are about to
                                ; count — no: walk once to count first;
                                ; single pass, count recorded after
                                ; records? NO: count first — two-pass
                                ; over the directory is 2 × cheap
        JSR walk_count         ; CELLN = live records (row != 0)
        JSR hdr_build           ; now the count is known
        ; --- records: directory walk, 16 B each, streaming ---
        LDX #$0000
save_rc:JSR dir_next            ; X = next live record offset, C=1 done
        BCS save_pool
        JSR rec_emit            ; 16 B into buffer + CRC16 update
        BRA save_rc
save_pool:
        ; expression pool bytes: chunked straight from the heap block
        JSR pool_emit           ; BLEFT-sized IO_WRITEs to the end
        ; --- trailer: CRC16 + ToD timestamp ---
        JSR rtc_stamp           ; IO_OPEN "/dev/rtc" -> IO_READ 6 B
                                ; -> close; or SYS_TIME short form if
                                ; the kernel gains it
        JSR tr_emit             ; CRC + stamp, flush
        LDA FDNUM
        COP #62                 ; IO_CLOSE
        ; --- clear modified marks: cells' +$0C dirty links released,
        ;     the save-time GC moment (§9.3/§9.4) already ran ---
        RTS
io_err: ; errno already in DP; map EIO/ENOSPC/ENOENT to status line
        ; "SAVE ERR: <e>" — the amber status field, never a silent fail
        RTS
```

Notes:
- **ENOSPC on SD is the real mid-save hazard**: records are already
  flushed. Keep the old file by saving to `BUDGET.$$$` then rename
  (`IO_CTL RENAME`) on success — rename-after-write gives atomic-enough
  saves for a non-journaling fs without kernel changes.
- **Count-first then emit** (two directory passes) is deliberate: writing
  a placeholder count and seeking back costs an `IO_SEEK` plus a
  read-modify-write of one block; two cheap walks win on this machine.

### 11.3 Load — allocate-records pass, then pool, then rebuild graph

```asm
load:   LDX #FNAME
        LDA #RO
        COP #60                 ; IO_OPEN
        BCS io_err
        STA FDNUM
        JSR refill             ; header arrives in the first block
        JSR hdr_check          ; magic, version <= ours, tier caps <=
        BCS bad_file           ; ENOEXEC-style reject, never muddle on
                                ; an unknown magic bit — the o65 lesson
        ; --- records pass: CELLN × 16 B ---
        LDX #$0000
load_rc:CPX CELLN
        BCS load_pool
        PHY                    ; save loop index across malloc call
        LDA #$0010
        JSR malloc             ; libc: A = 16, returns DBR-off ptr
        BCS heap_full          ; ENOMEM: report "SHEET TOO LARGE",
                                ; free partial records, close, exit C=1
        PLY
        JSR rec_fill           ; read 16 B from buffer into the record
        JSR dir_link           ; hash-insert (row,col) — directory is
                                ; empty, no dup possible
        INX
        BRA load_rc
load_pool:
        ; expression pool: read pooled bytes, MEM_SBRK the block once
        ;   (size from header), then IO_READ straight into it in
        ;   512-B chunks — no per-byte buffering on this pass
        LDA POOLSZ
        COP #40                 ; MEM_SBRK (A = bytes) — one region
        BCS heap_full
        JSR pool_fill           ; chunked IO_READ into the sbrk'd block
        ; --- rebuild what is NOT stored on disk ---
        JSR dep_scan            ; walk records with expr != $FFFF,
                                ; tokenize each once, insert dependency
                                ; edges (§9.4) + set aux prec-counts
        JSR dirty_init          ; all formula cells queued for one
                                ; full recalc — values on disk are a
                                ; cache, never trusted across versions
        LDA FDNUM
        COP #62                 ; IO_CLOSE
        RTS
heap_full:
        JSR free_partial        ; walk dir buckets, free records
        LDA FDNUM / COP #62
        LDA #ENOMEM / SEC / RTS
bad_file:
        LDA FDNUM / COP #62
        LDA #ENOEXEC / SEC / RTS
```

Notes:
- **Values on disk are a cache**: `dirty_init` recalcs everything once
  after load, because a file written by a different build (integer vs
  Q16.16, the header's flags word says which) must not leak its stale
  numerics into a sheet whose formulas now mean something else. Cost:
  one full recalc (§10.4: 30-80 ms for a big sheet), paid once.
- **`dep_scan` re-tokenizes but does not evaluate** — the §10 parser
  runs with evaluation suppressed (a flag in $9F), reusing the exact
  same loop for compile and for recalc. One parser, one bug surface.
- **Partial-failure discipline**: `heap_full` and `bad_file` both close
  the fd and free what was allocated before returning; the
  free-clobbers-X rule applies — save the walk cursor in Y before any
  `free` call, the `free8` bug class.

### 11.4 Concurrency against the rest of the OS

- Save/load block on `WCHAN_SD` inside `IO_READ`/`IO_WRITE` with the
  task off the run queue — other tasks keep running; the console task
  is not stalled by a spreadsheet save.
- The block cache is write-through and shared: a save's blocks are
  visible to a concurrent reader of the same file immediately; the
  `$.$$`-then-rename protocol makes even that window harmless.
- `COP #60/#62` cost nothing measurable; the syscall fast path serves
  the whole save from cache after the first block of each region.

## 12. Copy/Replicate Reference Adjuster

The last engine module. Copy moves a formula's **source text** to a new
cell with references rewritten; replicate is copy applied across a
target range. It consumes the tokenizer's ABS bit directly — the same
LL(1) scan loop from §10.2 runs in a third mode (`rewrite`), so the
adjuster never parses anything the evaluator cannot.

### 12.1 Rewrite rules (per reference token)

Delta from source cell (r0,c0) to target (r1,c1): `dr = r1 - r0`,
`dc = c1 - c0`, both signed 16-bit (one SBC pair; ranges/rows never
exceed u16 anyway).

| Token form | Column part | Row part | Result |
| --- | --- | --- | --- |
| `B2` | +dc | +dr | fully relative, the default |
| `$B2` | absolute | +dr | col pinned, row moves |
| `B$2` | +dc | absolute | row pinned, col moves |
| `$B$2` | absolute | absolute | copied verbatim |
| `B2..F9` (range) | each endpoint adjusted **independently** | idem | a copied SUM range shifts as a rectangle, exactly like VisiCalc |

Out-of-range results (row < 1 or > 65,535, col < 0 or > 255): the
reference is emitted as the literal `REF!` ident — a token type the
tokenizer classifies as a poison value (§10.3: $8000_0003), so a bad
copy produces a visible ERR cell, never a silently wrapped reference
that points at the wrong data. **Wrap is forbidden** — a wrapped ref
is the spreadsheet's equivalent of the `sq_insert` off-by-one: it
compiles, it recalcs, and it is wrong.

### 12.2 Rewriter loop — tokenizer mode 3

The tokenizer's token scratch $94-$97 already carries
`{type, b0=row.lo, b1=row.hi, b2=col|ABS bits}` (§10.2); the ABS bit
pair (col-abs in b2.6, row-abs in b2.7) is consumed here, nowhere
else — which is why the adjuster and the evaluator can share one
scanner: evaluation ignores the bits, rewriting ignores the values.

```asm
; in:  X = source record offset, (TGT_R, TGT_C) = target cell
;      SRC_R/SRC_C in DP cells ($B0/$B2)
; out: new expr text appended to the pool, Y = new expr offset,
;      target record's expr field patched; C=1 on pool overflow
rewrite:
        LDA REC_EXPR,X          ; u16 pool offset of source text
        STA SCANP              ; $98 — the §10.2 scan pointer
        JSR pool_reserve        ; append cursor + 64 B guard; ENOMEM
        BCS pool_full           ;   path returns C=1, no partial text
rw_loop: JSR next_token         ; mode flag in $9F.0: rewrite — the
                                ;   SAME loop; NUM/OP/IDENT bytes are
                                ;   copied through verbatim
        CMP #T_END
        BEQ rw_done
        CMP #T_REF
        BEQ rw_ref
        JSR emit_raw            ; token bytes straight to the pool
        BRA rw_loop
rw_ref: ; --- b2.7 = row abs, b2.6 = col abs ---
        BIT #$0080              ; row absolute?
        BNE rw_rowabs
        LDA TKN_ROW             ; signed add: dr in DELTAR ($B4)
        CLC
        ADC DELTAR
        BMI rw_bad              ; < 1 after a legal source? no:
        BEQ rw_bad              ;   row 0 is the dead-record marker,
        STA TKN_ROW             ;   so 0 AND negative are both REF!
        BRA rw_col
rw_rowabs:
        NOP                     ; row byte passes through untouched
rw_col: BIT #$0040              ; col absolute?
        BNE rw_emit
        LDA TKN_COL
        AND #$00FF
        CLC
        ADC DELTAC
        BMI rw_bad              ; same rule, col underflow
        CMP #$0100
        BCS rw_bad              ; > 255 = REF!
        STA TKN_COL
rw_emit: JSR emit_ref           ; re-serialize: [$][$]col[row]
        BRA rw_loop
rw_bad: JSR emit_refERR         ; the literal "REF!" ident
        BRA rw_loop
rw_done: JSR emit_nul           ; terminate text
        ; patch target record: expr := append cursor at entry
        RTS
```

Constant folding interplay: the tokenizer folds `*2`-style ops during
evaluation, but rewrite mode copies the **raw bytes** — a copied
formula must keep its source text so a later re-edit unfolds the same
original. Never store the folded form.

### 12.3 Copy vs move

- **Copy**: target gets adjusted text; source untouched (its expr
  offset still points at the original text — text is shared until one
  side re-edits, which appends rather than mutates; the §9.3 pool is
  append-only, so sharing is free and safe).
- **Move**: references *to* the moved cell from elsewhere are the
  hazard. VisiCalc-style simple rule for this build: **references to a
  moved cell are NOT rewritten** (cells recalcing through it show REF!
  where the move left a hole). Full move-adjustment is deferred; the
  dependency edge pool (§9.4) already knows every referrer, so a later
  revision can walk the reverse edges and patch text without new
  structures.

### 12.4 Replicate — copy in a loop, delta from the SOURCE

```asm
repl:   ; in: source cell (r0,c0), target range corners (r1,c1)-(r2,c2)
        ; VisiCalc semantics: source row/col replicates along the
        ; target range; each target's delta is measured from the
        ; SOURCE cell, never from the previous target.
repl_loop:
        JSR copy_cell           ; §12.2 with (TGT_R,TGT_C) = cursor
        BCS repl_err
        JSR tgt_advance          ; column-first within the range,
        BRA repl_loop            ;   wrapping to the next row
repl_err: ; ENOMEM or REF!-storm: stop, report the target cell on the
        ;   status line, leave completed targets in place (idempotent
        ;   retry: re-replicating over written targets is a no-op copy)
```

Delta-from-source (not cumulative) is the load-bearing choice: a 10-cell
fill with a +1-per-cell intent needs the user to write `B1+1`, not
`B1+B1`-chain semantics; and cumulative deltas would make retry
semantics depend on prior state. Each iteration is one hash insert +
one pool append (~40-80 B per formula target): a 100-cell fill over a
small formula costs ~8 KB of pool growth, reclaimed at save-time
compaction.

### 12.5 Ledger rules for this module

- The `BEQ rw_bad` on row 0 exists because row 0 is the dead-record
  marker (§9.1): a delta landing exactly on 0 must be REF!, not a
  resurrected dead cell — write that test first.
- `pool_reserve` before the first emitted byte, not after: a rewrite
  that fails mid-text must leave **no partial formula** in the pool
  (the append-only pool never truncates; a dangling fragment would
  survive until save compaction and confuse nothing except the byte
  budget — but the ENOMEM contract is a clean refusal).
- Delta adds are signed on u16 data but the reference domain is
  1..65535/0..255: every adjusted field is range-checked on emit, never
  masked (`AND` instead of a compare is the io[11]-vs-io[$11] species).
- Replicate stops on first error with the failing target named —
  bulk operations must not report "100 cells, some errors".

## 13. Legacy Readers — DIF, SYLK, VisiCalc

All three ride the §11 buffered-refill scaffolding unchanged: a 512-B bss
buffer, `refill` via `IO_READ`, a 256-B line buffer, and the same
`malloc(16)` + `dir_link` cell-creation path that `.SHT` load uses. Each
reader is a **cell pump**: it yields one `{row, col, type, value/text}`
per call; the shared driver inserts cells, counts them, and enforces the
import budget.

### 13.1 Shared driver skeleton

```asm
import: LDX #FNAME
        LDA #RO
        COP #60                 ; IO_OPEN (any of the three formats)
        BCS io_err
        STA FDNUM
        JSR budget_calc         ; free heap (MEM_INFO) / 20 B = cell cap;
                                ;   half of that = import limit — leave
                                ;   the user room to actually edit after
imp_loop:
        JSR next_cell           ; per-format state machine (below)
        BCS imp_done            ; C=1 clean EOF
        BCC imp_cell
        ; A/X/Y: row,col packed; type; DP holds value or text offset
imp_cell:
        LDA #$0010
        JSR malloc
        BCS imp_full            ; ENOMEM: stop here, not a failure —
        JSR rec_fill_import     ;   "imported N of M cells, stopped at
        JSR dir_link            ;    row R" on the status line
        JSR count_bump
        BRA imp_loop
imp_full:
        JSR note_partial        ; partial sheets are USEFUL — DIF/SYLK
                                ;   files are often bigger than one task
imp_done:
        LDA FDNUM / COP #62     ; IO_CLOSE
```

Design rule carried from §11.3: the import limit is heap-derived, so a
huge file degrades to a partial sheet with a clear message — never a
refusal to import anything, and never a mid-cell truncation (the pump
returns whole cells or stops).

### 13.2 DIF reader — values only, simplest, do first

DIF (Data Interchange Format) is ASCII tuples: a header of
`KEY,VALUE` pairs with quoted-string second lines (`TABLE`, `VECTORS`,
`TUPLES`, `LABEL`), then a `DATA` section of *(type, value)* pairs —
each pair is one short line plus, for types carrying it, a second line
with the string/value:

| Tuple | Meaning | Import action |
| --- | --- | --- |
| `-1,0` | BOT — start of tuple (row/column record) | bump tuple cursor |
| `-1,1` | EOD | clean EOF, `C=1` |
| `0,n` | NA / marker value | cell = NA poison |
| `1,s` | string (second line) | text cell |
| `-1,n` | numeric (second line holds the number) | Q16.16 cell |

- DIF carries **values only, no formulas** — by format design, not by
  our limitation. The header's `VECTORS`/`TUPLES` sizes set the sheet
  extent; a VECTOR label row becomes column-A header text if present.
- Mapping: DIF tuples are column-major per BOT group; the reader
  maintains (row, col) cursors per the spec's row/vector conventions —
  get the axis order from the header (`VECTORS` = columns), the
  classic DIF import bug.
- Quoted strings: unescape `""` → `"`, strip the quotes; DIF strings are
  raw bytes, assume ASCII, map high-bit to `.`.
- Number parsing reuses the §10.2 Q16.16 accumulator loop verbatim —
  one routine, same rounding, so an imported 3.14 and a typed 3.14 are
  bit-identical cells.

### 13.3 SYLK reader — constants plus (partial) formulas

SYLK is semicolon/comma records, one per line:

| Record | Import action |
| --- | --- |
| `ID;...` | accept, ignore the app tag (Excel/LSLK variants differ only here) |
| `B;Y{r};X{c}` | sheet dimensions hint; used only for the extent message |
| `C;X{c};Y{r};K{v}` | cell: `K` numeric → Q16.16; `K"text"` → text cell; `K;E...`/`K#ERR`-style → ERR/NA poison |
| `C;...;F` | format record: map Multiplan formats onto attr (integer/fixed-n/`$`/%/sci) where representable; unknown → default format, never a reject |
| `F;X;Y;{formula}` | formula cell in SYLK's function dialect — see the honest note below |
| `E` | end of file |

- **Honest scope for formulas**: SYLK `F`-record formulas arrive in a
  cell-coordinate dialect (`RC[-1]`-style relative refs in Multiplan
  records) with a function-name set close to ours. The reader parses
  numbers, cell refs, ranges, `+-*/()`, and the function names in the
  §3 table; anything else imports the record as a **text cell holding
  the formula source** (marked in attr as source-text) — the user sees
  what the original meant instead of a false value. Values lost this
  way are recoverable by re-typing, not silently wrong.
- `K` constants import with full fidelity — this is where SYLK beats
  DIF (labels and constants at specific sparse coordinates, no
  BOT-pair cursor to mis-track).
- Unknown record letters (`P` print setup, `N` name, `NU`, `NE`, ...)
  are skipped to end-of-line — **skip, never reject**: SYLK writers
  sprinkle records that mean nothing to a spreadsheet, and the o65
  lesson applies in reverse (accept known-dim, ignore extensions, only
  reject on structure you must interpret).

### 13.4 VisiCalc reader — keystroke replay

A VisiCalc save file is not a data format; it is a **semantic
playback** of the editing session: lines of keystrokes where cursor
movement (`←→↑↓` chars / control codes for arrows) repositions the
cursor and typed characters between moves are cell entries. The
reader is therefore a small cursor FSM, not a line parser:

```asm
vc_next: JSR vc_byte            ; buffered byte, not line
        ; ↑↓←→ / ctrl-arrow: update VC_R/VC_C cursor cells
        ; '"' or "'" start: label entry — accumulate until the next
        ;   cursor move / newline
        ; '+' or digit start: formula/number — accumulate, then
        ;   tokenize with §10.2 (VisiCalc formula syntax ≈ ours:
        ;   +, -, *, /, @-free function calls, cell refs, ranges)
        ; '/' start: command — only /R(eplicate) is interpreted
        ;   (replays the §12.3 logic against the replayed cursor);
        ;   every other / command is skipped to its terminator
        ; /R matters because era sheets lean on it for fill-down —
        ;   skipping it silently loses the bottom half of a sheet
```

- Entry semantics: a typed entry binds to the **current cursor
  position** and lands as one cell via the normal pump; the file
  replays top-left to bottom-right, so cells arrive roughly row-major.
- The tricky byte is the arrow-as-enter: in the playback an arrow
  implies the Enter that terminated the entry before the move — the
  FSM treats "cursor move" as the entry terminator, which is what the
  format actually encodes. The one thing the reader must not do is
  interpret arrows as both enter-then-move and bare move; era files
  use them consistently, but a viewer that emits stray arrows produces
  `REF!` noise harmlessly (§12.1's poison, doing its job).
- Range functions (`@SUM(A1...A5)`: VisiCalc uses `...` not `..`) are
  translated on import — a one-byte substitution in the tokenizer's
  RANGESEP acceptance, not a separate code path.
- **The killer feature**: VisiCalc formulas import as formulas (real
  expression text), unlike DIF, so recalculation works after edit.
  That is the reason this reader outranks SYLK formulas in payoff
  despite the FSM complexity.

### 13.5 Priority and code budget

| Reader | Est. code | Payload | Priority |
| --- | --- | --- | --- |
| DIF | ~600 B | values + text | 1st (proves the pump, smallest surface) |
| VisiCalc | ~1.2 KB | formulas + /R playback | 2nd (highest data fidelity per era file) |
| SYLK | ~1 KB | constants + partial formulas + formats | 3rd (widest writer base, partial formulas) |

All three fit inside the same applet image (§9.5) without disturbing
the heap budget; they share the number parser, cell pump, and poison
values with everything above. A fourth reader (WKS) stays a stretch
goal: BIFF-precursor binary records need a u16-length framing loop and
formula PTG decoding — worth it only if real `.WKS` files show up.

### 13.6 Ledger rules for this module

- Every reader stops on **whole cells**; a partial last cell is
  discarded, not inserted (an import that stops mid-cell leaves a
  record whose text ran past the line buffer — worse than losing it).
- Line buffer overflow = malformed line = skip to newline + count the
  skip (status line reports "N bad lines"); era files in the wild
  have trailing garbage, mixed EOLs (`CR`, `LF`, `CRLF` — accept all
  three, the 65816 `CMP` chain is cheap), and sometimes a stray EOF.
- High-bit bytes map to `.` in text cells — never propagate raw
-1 bits into Q16.16 math downstream (a text cell with $80xx bytes
poisons any later formula that treats it as a number).
- DIF's axis order, VisiCalc's arrow-as-enter, and SYLK's skip rule
  are the three classic import bugs; each gets its first unit test
  (a hand-made minimal file per format, checked against expected
  cell dumps).

## 14. Communicating With the Rest of the System

### 14.1 The four channels the kernel already provides

The board's OS is Plan-9-flavored (everything-is-a-file, OFT type
dispatch, fd inheritance); the spreadsheet should use exactly these four
channels and invent none:

| Channel | Mechanism | Spreadsheet use |
| --- | --- | --- |
| **Files (hd6fs via fd layer)** | `IO_OPEN/READ/WRITE/CTL` on `/dev/sd0` files; block cache keeps concurrent readers coherent | `.SHT` sheets, DIF/SYLK/CSV interchange, print dumps, merge data |
| **Pipes + fd inheritance** | `IO_PIPE` + RFORK fd semantics; shell pipelines; positions shared per-OFT-entry (§10 of the board draft) | `db-export | calc-import` chains; scripted/batch recalcs driven from the shell with redirected fds 0-2 |
| **IPC rendezvous** | `IPC_RENDZ` (tag, value), tags often pid-derived | Live links between running tasks: db pushes query results, calc pushes recalced values back |
| **IPC notes** | `IPC_NOTE` (target pid, u16 value); early-wake from SLEEP/WAIT | Spooler "job done", kermit "file arrived", db "source data changed — refresh?" |

Rule: **files are the contract, IPC is the accelerator.** Any exchange
that must survive a reboot or cross a machine (kermit) goes through a
file; IPC only ever accelerates exchanges between tasks that both
already understand the same file format.

### 14.2 Per-companion protocols

**Database (to-be-specified)** — the highest-value link, define the
contract now so both sides build against it:

- Batch: db exports a query result as **DIF** (interchange format
  already specced §6/§13.2); calc imports it as values. One format,
  zero new code on the calc side.
- Live: db task and calc task rendezvous on a tag = query id; db
  passes a u16 file-position or row cursor, both tasks read the shared
  cached blocks. A "linked frame" (db row edits reappear in the sheet
  after /G recalc) costs one rendezvous pair per refresh cycle, no
  shared memory, no polling.
- Direction both ways: calc exports a range to DIF/CSV for the db to
  ingest (forms data entry is a classic spreadsheet job).

**Word processor** — no live coupling; merge is the contract:

- Calc writes merge data as **PRN/CSV** (values only, formulas
  resolved), or the WP opens the `.SHT` read-only and reads cells
  through a tiny shared `shtlib` (header + records walk, §9.6 — a
  documented format beats a private API; ~200 B of reader code).
- Merge fields reference cells by coordinate (`<<B4>>`); recalc
  ordering guarantees the dump happens after a clean sweep.
- Rejected: embedding live sheet frames inside WP documents — that is
  Framework-style integration and buys little at 3.7 MHz.

**Kermit (file transfer)** — pure files, calc never knows it exists:

- `.SHT`/DIF/SYLK files ride kermit like any hd6fs file; that is the
  whole protocol. The only extra worth having: kermet finishing a
  download sends the calc task an IPC note ("file arrived"), so an
  interactive session re-lists its directory without polling.

**Spooler (print)** — write-to-queue + note-back:

- Calc formats the print dump itself (§6 /P: page layout, column
  widths) and writes it as a file or into the spooler's pipe — the
  OFT's position semantics mean one append stream, no framing
  protocol.
- Spooler sends an IPC note on job completion; calc (probably in
  `PROC_SLEEP`) wakes early, shows "PRINTED OK" on the amber status
  line — the notes-as-early-wake contract from the kernel draft.
- A print-to-file fallback (`dump to PRN file`) exists anyway for
  kermit-ing output to a modern machine.

### 14.3 Does a Framework-style office shell make sense?

Ashton-Tate's Framework was a **monolithic integrated environment**:
one program containing outline + spreadsheet + database + word
processing, one data model ("frames"), one memory space. On this board
that architecture is the wrong shape for three reasons:

- **Memory model conflict**: §10e gives each task one first-fit region
  and no compaction; a monolith with calc + db + WP resident at once
  spends its heap budget on *co-residency* instead of sheet data, and
  one applet's heap bug takes down everything (isolation is a kernel
  feature — don't defeat it in user space).
- **The kernel already is the integrator**: files, pipes, rendezvous,
  and notes are Framework's "frame links", but crash-isolated and
  individually updatable. Building integration *into* one binary
  re-solves solved problems.
- **o65 discipline**: separate `.x65` applets each stay small, load
  independently via `PROC_NEW`, and swap in seconds from SD.

What *does* make sense is a **thin office shell** — closer to a
menu-driven CP/M COMMAND.COM plus Framework's *console* than to
Framework itself:

| Shell feature | Implementation on this OS |
| --- | --- |
| App launcher menu (Calc, DB, WP, Kermit, Spool, Commander) | Ordinary task; spawns `.x65` images with `PROC_NEW` + argv, waits or detaches (RFNOWAIT) |
| Global clipboard | A spool file `/tmp/clip` + convention: writers append DIF fragments, readers consume; or a tiny clipboard daemon with rendezvous tags — start with the file |
| System status line (print queue depth, kermit progress, ToD) | Shell polls its children via `PROC_WAIT`/notes and redraws the bottom line; each applet honors a shared VT100 bottom-row protocol |
| "Live frame" feel | IPC links between *running* applets (§14.2 db/calc) — opt-in per pair, not a global data model |
| Consistent UI | A style guide, not a library: the yellow/black scheme, F-key menu line, amber status field — a one-page doc each applet follows |

So: **yes to an office shell as coordinator, no to Framework as
architecture.** The shell is a few KB of launcher + status conventions;
integration lives in the kernel's files/pipes/IPC and in the shared
interchange formats (DIF above all). The one Framework idea worth
stealing is the *user experience* — everything visible in one screen,
one keypress away — which the launcher + status line + clipboard file
reproduce without the monolith.

## 15. Suggested Priorities

1. Grid engine + editing + integer math + own save/load (RAM image).
2. Formula engine with relative/absolute refs + dependency recalc.
3. Function library core (SUM/AVG/MIN/MAX/IF/COUNT/LOOKUP).
4. DIF + CSV import/export.
5. SYLK and VisiCalc readers.
6. Fixed-point/float build, financial + trig functions.
7. WKS reader, printer/PDF-style formatted dump (stretch).