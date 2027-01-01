# Phase 4 — JSL / 24-bit pointer ABI (design notes)

Status: draft, docs-only. Date: 2027-01-01. Extends `doc/cc816.MD` "TARGET ABI & RUNTIME".
Scope: design only — no source, build, or test changes. Phase 3.x exit state:
cpp 22,456 B tlen (26,696 B free @ $C000), cc816 36,054 B tlen (13,098 B free @ $C000),
ld816 5,978 B tlen (43,174 B free @ $C000); `func_names` (2 KB) and `src_buf` (4 KB)
offloads deferred to this phase.

## 1. Verified current state

| Fact | Source |
|---|---|
| o65 image = 26-byte header (tbase/tlen/dbase/dlen/bbase/blen/zbase/zlen/stack) + mode `0x8A00` + TLV options + text + 4 empty reloc tables; loader rejects non-empty reloc tables | `tools/host/mko65.py`, `src/kernel/kmain.asm:2139` |
| TLV record format is `[len u8][type u8][payload x len]`, terminator = len byte 0. **Unknown types are skipped, not rejected** (`li_tlv_skip`: next record = type position + 1 + len). **Caveat:** a parsed type-1 record ends the loop (`bra li_tlv_done`) and assumes it is last — a type-2 record must either precede type 1 in the option list, or the loader must be changed to continue after type 1 (Phase 4.2) | `src/kernel/kmain.asm:2362-2387`, `tools/host/mko65.py` (`bytes([4,1])` = len 4, type 1) |
| Link model: linked at `$020000`; ld816 resolves cross-module refs to within-bank 16-bit offsets, output has no relocs; loader re-bases the region. ld816 enforces image total <= `$C000` | `src/applets/ld816.asm:1-5, 182-190`, `src/applets/applet.cfg` |
| Object reloc dialect: `[delta u8][type u8][symref u16]`; `RT_WORD_EXT=$80/TXT=$82/DAT=$83`; `SEG_TXT=2/DAT=3`; `MAX_MOD=8`, `MAX_SYM=64` | `src/applets/ld816.asm:20-33`, `tools/host/mkldobj.py` |
| Pointer tag: image ptr = DBR-relative `<$C000`; stack ptr = bank-0 absolute with bit 15 set; decode = `cpx #$C000; bcs` + `and #$7FFF` in emitted `_deref_word/_deref_char/_store_word/_store_char`; `_fpa` = `_fp + offset` | `src/applets/cc816.asm:8694, 8705-8765` |
| Frame layout (derivation verified, see §3): params at `_fp+5` up, locals negative | `doc/cc816.MD`, `src/applets/cc816.asm:641, 7807-7827` |
| PCB: `P_DBR=$07, P_PBR=$08, P_IMGEND=$1E`, `P_RBASE/P_RLEN` (1 KB blocks, RLEN=64 = one bank), `P_FBASE=$2E/P_FLEN=$2F`; task frame sets DBR/PBR = image bank; COP entry saves caller DBR (`K_CDBR=$1E`), handlers run DBR=0; `exit_sweep` frees region + far banks | `src/kernel/kmain.asm:63-88, 411-471, 543-565, 1036, 2440-2520` |
| asm816 already assembles JSL (`$22`, 24-bit abs), RTL (`$6B`), `a:` long operands, long-indirect `[dp]`, and emits reloc sites | `src/applets/asm816.asm:1932, 2008-2188, 4612-4627, 5005-5116` |
| Free COP slots: 58, even 14-38, 70+ | `src/include/syscalls.inc:17-48`, `src/kernel/kmain.asm:977` |
| Hardware: S is 16-bit, so the stack is always bank 0 | 65816 |

## 2. 24-bit pointer & DBR rules

- **Representation:** far pointer = 32-bit cell, low word = offset, high word = bank —
  identical to the D205 `P_FBASE<<16 | offset` descriptor convention, so
  `MEM_FREAD`/`MEM_FWRITE`/`far_check` remain valid unchanged. Fits the existing
  32-bit return convention (A=low, X=high).
- **Deref without DBR games:** spill the 24-bit pointer to DP scratch and use
  long-indirect `[dp]` / `[dp],Y` (asm816 already supports it), or absolute-long
  `a:bank:off` for static addresses. No new syscalls are needed for data access
  (memory is unprotected); COPs 54/56 stay for bulk copies. Slot 58+ stays reserved
  only in case kernel-mediated access is ever wanted.
- **DBR rules:** (a) DBR = process image bank 0, set by `frame_build`, saved/restored
  on every task switch (`save_ctx` already does this); (b) far data access never
  modifies DBR; (c) any handwritten routine using `PHB`/`PLB` must restore DBR before
  `RTS`/`RTL` — style rule for `libc_crt0.asm` and the syscall wrappers; (d) PBR
  changes only via JSL/RTL/JML (hardware-managed); (e) COP handlers already guarantee
  caller-DBR restoration (`K_CDBR`) — keep that contract for any new COP.
- **Tag retirement path:** 1) add a `__far` qualifier -> new `TY_FARPTR`, 32-bit
  cells, far helpers (`_fderef_word` etc.) emitted alongside the existing `_deref_*`;
  2) opt-in use in applets; 3) flip the default: all pointers 32-bit, stack pointers
  become plain bank-0 24-bit values (`$00C000-$00FFFF`; the bank byte is explicit, so
  no tag is needed), `_deref_*` lose the `cpx #$C000` test, `_sread`/`_swrite` become
  single-path; 4) delete the tag decode. The ld816 `$C000` cap remains on bank 0
  only (stack window); banks 1-15 get the full 64 KB.

## 3. JSL/RTL vs JSR/RTS policy (frame derivation verified)

Verified derivation of the current `_fp+5` param base:

- `PHA` stores at S **before** decrementing (`emit_prologue` comment,
  `src/applets/cc816.asm:7819-7821`), so after the callee's `pha` of the saved `_fp`
  and `tsc; sta _fp`, the saved-`_fp` word occupies `_fp+1..+2` (S points one byte
  below the pushed word).
- The JSR return address (2 bytes) occupies `_fp+3..+4`.
- The last-pushed param word therefore starts at `_fp+5`; `ppv_offsets`
  (`src/applets/cc816.asm:641`) starts each param offset from the constant 5 and adds
  the sizes of all subsequent params ("calculated dynamically from the size of
  subsequent parameters", `doc/cc816.MD`).

Policy:

- **Uniform JSL/RTL for all C calls in Phase 4 images.** Mixed JSR/JSL is rejected:
  the callee cannot know the return-address width, so the param base would be
  ambiguous.
- **Stack impact:** JSL pushes 3 bytes (PBR + PC) vs JSR 2, so the return address
  occupies `_fp+3..+5` and the **param base moves `_fp+5` -> `_fp+6`** (+1 byte per
  frame). Locals (negative offsets) and caller arg cleanup are unchanged; the
  frame-alloc `+1` rule (byte at S stays free for the next `PHA`) is unchanged;
  `_fpa` is unchanged. Recursion cost is negligible on the 16 KB bank-0 stack.
- **Implementation:** parameterize the frame-base constant in cc816 codegen (the
  `lda #5` at `cc816.asm:641`) and in handwritten asm that walks frames (crt0,
  syscall wrappers). Pre-4.3 single-bank images keep JSR/RTS untouched — old images
  run unchanged because the kernel is call-agnostic.
- asm816 needs no mnemonic work (JSL/RTL already in the table); only reloc types for
  24-bit operands (§4).

## 4. Object/image format changes

- **Principle: keep load-at-link-bank, no PIC, no runtime fixups** (the kernel
  currently rejects reloc tables — do not add a fixup pass).
- **asm816:** add reloc types `RT_LONG_TXT/DAT` (24-bit operand: bank byte + word)
  for `a:` operands referencing other segments.
- **ld816:** segment-to-bank map directive; per-bank ceiling (bank 0 <= `$C000`,
  banks 1-15 <= 64 KB); emit the bank table; replace the single `$C000` total check
  with per-bank checks.
- **mko65.py / image format:** add TLV **type 2 = bank map**
  `[count u8][bank u8][off u16][len u16][flags u8 (BSS-zero)]...`; keep the header
  `tlen/dlen/blen` and TLV type 1 describing bank 0 exactly as today (count=1 ->
  byte-identical current behavior). Use per-segment `blen` for BSS zero-fill (the
  loader already zeroes via `copy24` from `ZEROBUF`). Entry stays in bank 0 (crt0).
  **Ordering:** because the loader stops after a type-1 record (§1), either emit
  type 2 before type 1 or change the loader to continue after type 1 (Phase 4.2).
- **Kernel PROC_NEW:** parse type 2, allocate banks, copy segments via `copy24`,
  zero BSS. `P_FBASE/P_FLEN` heap semantics untouched; image and heap banks share
  the `MEMBIT` bitmap.

## 5. Contiguous bank-run assumptions (RLEN > 64)

- `P_RBASE/P_RLEN` describe a **contiguous** 1 KB-block region (RLEN=64 = one 64 KB
  bank today). A multi-bank image is RLEN = 64 x N contiguous blocks — no PCB change
  (the PCB pool is fully packed at 32 x 48 B at `$0300`; widening it would need a
  stride change and is explicitly out of scope for Phase 4.2).
- Requires a free contiguous run of N banks in `MEMBIT`. `MEM_SBRK`/`k_meminfo`
  already compute the largest free run. With 16 total banks, fragmentation is the
  main risk; mitigation is load-time `ENOMEM` failure — no defragmentation in
  Phase 4. Revisit a per-PID bank list only if fragmentation appears in practice.
- Bank-0 segments stay capped at `$C000` (stack window `$C000-$FFFF` in bank 0);
  banks 1-15 are usable in full.
- `exit_sweep`'s region free already releases the whole contiguous run, so teardown
  needs no change; the far-heap descriptor (`P_FBASE/P_FLEN`) is independent.

## 6. Phased rollout

| Phase | Work | Verification (no rebuild.sh) |
|---|---|---|
| 4.0 | These notes + `doc/cc816.MD` ABI update | — |
| 4.1 | Toolchain format: asm816 long relocs, ld816 bank map + per-bank ceilings, mko65 TLV type 2, mkldobj dialect | Host-side byte inspection of a 2-bank test image; t08host-style host tests |
| 4.2 | Kernel multi-bank loader (TLV type 2, contiguous run, `copy24`, BSS zero; continue-after-type-1 or type-2-first ordering) | Targeted emulator driver (build/measure pattern): 2-bank hello; count=1 images behave byte-identically |
| 4.3 | cc816 opt-in `__far`: `TY_FARPTR`, 32-bit cells, `[dp]` far helpers, far pointer arithmetic helper (recommend normalizing: offset wrap increments bank), uniform JSL/RTL + param base +6 behind a multi-bank flag; near/tag path retained | Differential: near-only inputs must produce byte-identical output vs 4.2 cc816 (D205/D206 pattern); far-pointer unit compile |
| 4.4 | Flip default to far; retire the tag; then offload deferred `func_names` (2 KB) + `src_buf` (4 KB) into far banks; self-hosted recompile check | On-target recompile of cc816/cpp/ld816, byte-diff vs host references; grep.c + ed.c acceptance run |

**grep.c-scale caveats:** 1) far pointer arithmetic crosses banks (string loops past
`$FFFF`) — helper-call cost per pointer op; measure on grep.c before the flip;
2) self-hosting cc816 with all-far pointers grows code — watch the bank-0 <= `$C000`
budget, which is why the `func_names`/`src_buf` offload is ordered before the flip
(4.4a -> 4.4b); 3) handwritten asm (crt0, syscall wrappers, `_sread`/`_swrite`) must
become far-aware or explicitly near-only with copies at boundaries; 4) `p->m` through
far pointers needs far-base + constant-offset helpers; 5) returns need no ABI change
(32-bit A/X already carries a far pointer).

**Compatibility promise during migration:** COPs 54/56, `P_FBASE/P_FLEN`,
`far_check` errors, mode `$8A00` single-bank images, the JSR/RTS ABI, and the
bit-15 tag all remain valid until their respective 4.3/4.4 retirement steps.

---

## Addendum 2027-01-01 — Phase 4.1 implemented (format extensions)

Shipped in the 4.1 change (see `src/LEDGER.md` D208):

- **Reloc types:** LONG = WORD + 4 — `RT_LONG_EXT=$84`, `RT_LONG_TXT=$86`,
  `RT_LONG_DAT=$87`. `asm816` emits them for 24-bit operands (`a:` long
  addresses, `JSL`, `JMPL`) in object mode; the operand site carries a word
  addend u16 + bank addend u8 (both 0 from the assembler). `ld816` patches
  word + bank byte; cross-bank WORD relocs are rejected
  (`ld816: cross-bank word reloc (use a: operand or JSL)`).
- **Bank assignment:** `ld816 @N <modules>` directive (N decimal 0-15,
  default 0); library members inherit their archive's bank. Per-bank
  text-then-data layout; per-bank ceilings (bank 0 C images <= `$C000`,
  every bank <= 64 KB). Symbol table entries carry the bank in the spare
  byte at entry+13 (stride unchanged at 16 bytes).
- **Image format:** TLV type-2 bank map `[len][02][count][bank][off][len][flags]...`
  emitted BEFORE the type-1 record by both `ld816` (on-target) and
  `mko65.py` (host, optional `bank=file` args). Entries are in file order;
  bank 0's blob is the text segment, extra blobs follow immediately; `off`
  is the destination offset within the target bank (0 = whole-bank blob).
  Single-bank output is byte-identical to pre-4.1 (verified old-vs-new
  differential on-target and host-side in `tests/t09fmt.js`).
- **Kernel constraint (resolved in 4.2):** pre-4.2 loaders read the type-1
  payload at hardcoded `STAGE+27..+31` offsets and stopped the TLV walk
  after a type-1 record, so type-2-first images could not boot. The 4.2
  loader (below) walks TLV records dynamically and derives the text offset
  from the terminator position; count=1 images remain byte-identical.

## Addendum: Phase 4.2 implemented (multi-bank image loading)

- **Dynamic TLV walk** in `load_image` (16-bit mode, byte fields extracted
  with `and #$00FF`): unknown record types are skipped, type-1 captures
  heap/entry, type-2 captures the bank map (count <= 16), and the text
  payload offset is derived from the terminator position — no hardcoded
  `STAGE+27..+31` reads remain. The staging window grew from 64 B to 144 B
  (`STAGE` $1800-$188F; `NAMEBUF` moved $1840 -> $1890) so a header plus up
  to 16 bank entries fits; every record is fit-checked against the window.
- **Absolute-bank semantics:** type-2 entry bank bytes are absolute hardware
  banks (matching the bank bytes `ld816` patches into `a:`/JSL operands).
  The primary bank is the first (lowest) entry: header `tlen` describes its
  flat size, the type-1 entry offset is within it, DBR/PBR = primary bank.
  Bank 0 (kernel) is rejected; banks must be ascending contiguous and the
  run must fit the 1008-block MEMBIT window (last bank <= 14).
- **Allocation:** the loader validates the whole bank map BEFORE allocating
  (corrupt images leak nothing), then allocates one fixed contiguous run
  via `region_alloc_at` (new; first-fit `region_alloc64` unchanged for
  legacy images). Because the run is contiguous, `P_RBASE`/`P_RLEN`
  (RLEN = 64*count blocks) plus the existing `exit_sweep` free the whole
  image with no PCB-stride change (still 32 x 48 B) and no teardown change.
- **Blob load:** per-entry `fs_read` with a 32-bit file offset (K_P11:K_P4)
  — multi-bank files exceed 64 KB, so the 16-bit `fs_read16` wrapper is not
  used — plus BSS zero-fill: the entry `flags` byte is a zero-fill length in
  256-byte units; the loader zero-fills `[off+len, off+len+flags*256)` from
  `ZEROBUF` via `copy24` (bounded: off+len+flags*256 <= 65536, 17-bit check).
- **Limitations:** multi-bank images are position-fixed (exactly the named
  banks are allocated, so one instance at a time); `rfork` copy-fork of a
  multi-bank image fails with EAGAIN (RFMEM shared forks unaffected);
  single-bank `@N` != 0 links emit a count=1 type-2 fixed-bank image.
- **Compatibility:** single-bank / no-type-2 images behave byte-identically
  (old-vs-new kernel differential: cpp/cc816/asm816/ld816 outputs and
  console transcript identical; t05cpp, t06ed, t06lswc, t09fmt pass).
  Phase 3.x far-heap (MEM_FREAD/MEM_FWRITE, P_FBASE/P_FLEN, exit_sweep)
  is untouched; cc816 pointer ABI and the `_fp+5` frame base are unchanged
  (4.3/4.4 work).

## Addendum: Phase 4.3 implemented (opt-in `__far` + far-call mode)

- `cc816 -F` emits uniform `jsl`/`rtl` C calls with the parameter frame base
  at `_fp+6`; the default remains `jsr`/`rts` at `_fp+5` (4.4 flips it).
  Objects are tagged via the `.farcalls` directive -> o65 mode-word bit 10
  (`asm816`); `ld816` rejects images mixing tagged and untagged modules.
- `cc816` accepts the `__far` qualifier -> `TY_FARPTR`, a 4-byte
  `[offset u16][bank u16]` cell (the `P_FBASE<<16|offset` descriptor layout),
  with `[dp]`-based deref/store helpers that never mutate `DBR`, `p->m`
  read/write, and normalized byte-granular `p +/- n` (offset wrap carries
  into the bank word). Near/tagged pointers are unchanged; with the flag off,
  near-only output is byte-identical to pre-4.3 (verified differentially).
- Verified on-target: a 2-bank image (crt0+main in bank 2, helper in bank 3)
  boots under the 4.2 loader and exercises far reads/writes, `p->m`, a
  bank-crossing `*(q+2)` wrap read, a cross-bank `jsl`/`rtl` call, and
  `exit_sweep` teardown of the whole run.

## Addendum: Phase 4.4a/4.4b (D212/D213) — far libc shipped; default call-ABI flip DEFERRED

- **4.4a (D212, PR #119):** `src/include/farcalls.inc` + `/lib/syscallfar.a65`
  make `-F` images linkable against libc (no-prologue design: JSL's extra
  `pbr` byte only shifts argument reads to `S+3/+5/+7`; `FRET`=rtl, `FFAR`=
  `.farcalls`). Near objects stay byte-identical.
- **4.4b (D213) — attempted default flip, root-caused, deferred.** Flipping
  the `cc816` default to far calls (`call_far=1`, near branches) was
  implemented and differential-verified at the `.s` level, but every
  single-bank far-call image crashed at runtime. Root cause: `JSL` encodes
  an ABSOLUTE target bank (link-time bank 0), while the kernel loads legacy
  single-bank images into a runtime-ALLOCATED bank — every far call jumped
  into kernel bank 0 and executed garbage. Confirmed empirically: patching
  the JSL bank bytes to the actual load bank makes the same binary run
  correctly (t06capp returns 42). Multi-bank `@N` images are unaffected
  because `ld816` patches operand bank bytes to absolute hardware banks.
- **Decision (task allowed "stage behind a clearly documented switch"):**
  the default stays near calls (`jsr`/`rts`, `_fp+5`); `-F` remains the
  opt-in far-call mode, valid only for position-fixed multi-bank links.
  All default-flip build-system changes were reverted; `cc816` is
  byte-identical to pre-4.4b.
- **Shipped instead (D213):** `ld816` rejects far-tagged single-bank links
  with a clear error ("JSL-call objects need a position-fixed multi-bank
  (@bank) link", exit 2) instead of silently emitting crashing images, and
  advertises mode-word bit 10 in the `.x65` header when any input module
  carries the far-call tag (kernel ignores the bit today). Regression
  coverage: `tests/t07farlibc.js` (boot A: on-target `-F` 2-bank libc
  pipeline + run; boot B: direct boot + `exit_sweep` zero-leak check;
  boot C: far single-bank link rejected).
- **Headroom gate:** cc816 tlen 37,082 B → 12,070 B free at $C000 (≥ 8,192 B
  threshold) — `func_names`/`src_buf` offload NOT required, stays deferred.
  ld816 grew to 7,391 B tlen (41,761 B free) with the D213 guard.
- **Unblock paths for the default flip (Phase 4.5 candidates):**
  (a) move the fleet to position-fixed multi-bank `@N` links (one instance
  at a time per image; `rfork` copy-fork limitation applies), or
  (b) kernel load-time patching: emit a TLV patch list of same-bank `JSL`
  operand bank-byte offsets from `ld816` and have the 4.2 loader rewrite
  them to the allocated bank after `copy24` (keeps single-bank images
  runtime-relocatable). The 24-bit pointer default (4.4c) is NOT blocked by
  this — far pointers carry the bank in data (`[dp]` long-indirect), not in
  the instruction stream — but the bit-15 tag retirement should be sequenced
  after the call-ABI strategy is decided.

## Addendum: Phase 4.5 prototype implemented (D214) — load-time bank patching for relocatable images

- **Mechanism:** `ld816` collects every same-bank LONG relocation site in
  TEXT segments of a legacy single-bank far-tagged link (bank-relative offset
  of the operand bank byte = `mb_t + roff + 2`) and emits a 3-byte TLV
  type-3 marker (`01 03 00`) between the header and the type-1 record, plus
  a patch list `[count u16][off u16 * count]` appended immediately after the
  primary bank blob. The kernel (new `li_patch` in `load_image`) reads the
  list at `LI_TEXTOFF + LI_TLEN` in 64-entry chunks through STAGE and rebases
  each site byte read-modify-write (`+= load bank`, preserving bank addends)
  before the heap zero-fill and entry. Near images emit no marker and stay
  byte-identical (verified by `cmp`); multi-bank `@N` images are untouched.
- **Replaces the D213 rejection:** far-tagged single-bank links now link and
  run instead of failing with exit 2. Verified end-to-end: minimal far image
  (3 JSL sites, nested JSL/RTL, R=42 — committed as t07farlibc boot C);
  synthetic 100-site list (2 chunks, R=42); full libc single-bank `-F` image
  (t07farlibc.c: FAR1/XY/FAR2, R=0). Kernel growth: +282 B flash
  (code end $C622 -> $C73C; ~14.5 KB flash still free). ld816 growth:
  tlen 7,391 -> 9,548 B (39,604 B free at $C000; 1024-site list cap).
- **Correction to the D213 note on 4.4c:** default 24-bit data pointers are
  blocked by the same absolute-bank encoding for pointer *constants*
  (string-literal/`&global` initializers in DATA carry link-time bank words),
  not just for JSL. The D214 mechanism generalizes: collecting data-segment
  LONG sites too (currently text-only, since `roff`/`segment_bias` semantics
  for data segments need a careful look) would cover far-pointer
  initializers. That collection extension + the pointer codegen default
  remain the 4.4c work; the call-ABI default flip is now unblocked
  technically but still deferred pending fleet policy (near images stay the
  default because they are smaller and every golden pins their output).
- **Compatibility caveat:** an image with a type-3 marker loaded by a
  pre-D214 kernel skips the unknown TLV and runs UNPATCHED (crashes on far
  calls). Kernel and tools ship together via `tools/host/build.sh`; mixing
  versions by hand is unsupported.

## Addendum: Phase 4.4c step 1 + flip dry-run (D215) — DATA sites collected; flip stays gated

- **DATA-segment LONG collection (ld816, D215):** the D214 collector now
  covers DATA segments too (24-bit pointer initializers). Data reloc wire
  offsets are module-flat, so the bank-relative bank-byte offset is
  `bT[bank] + mb_d + patch_off + 2` (text sites: `mb_t + patch_off + 2`,
  unchanged). The kernel needed no change: `li_patch` rebases any
  bank-relative site identically. Verified end-to-end with a synthetic
  far-tagged mkldobj fixture (DATA far-pointer cell + LONG text-local reloc,
  text = `bra self`): patch list entry = 4 exactly as predicted, and the
  loaded image's data-site bank byte equals the runtime load bank
  (committed as t07farlibc boot D). Near output cmp-identical; ld816 tlen
  9,548 -> 9,562 B (39,590 B free at $C000).
- **Default call-flip dry-run (scratch build, not committed):** cc816 with
  default `call_far=1` (JSL/RTL + `_fp+6`, near branches; +3 B, tlen 37,085,
  12,067 B free at $C000 — above the 8,192 B offload gate) compiled
  t07farsingle.c and t07farlibc.c with NO flag; both linked single-bank and
  ran correctly through D214 patching (R=42; FAR1/XY/FAR2, R=0). The call
  flip is therefore technically unblocked on relocatable images.
- **Exact remaining blockers for staging the default flip (kept gated):**
  1. *Golden churn:* t05cc/t05cpp and friends pin byte-exact compiler output
     (crc32/console goldens). A default flip changes every emitted call
     (`jsl` vs `jsr`, `rtl` vs `rts`, `.farcalls`, `_fp+6` immediates), so
     all compiler goldens must be regenerated and a legacy near flag
     (main has only `-f`/`-F`, no `-n`) added for byte-identical near output.
  2. *asm816 far-branch duplicate-label bug (pre-existing):* default far
     calls grow code (~1 B per call site), pushing rel8 branches out of
     range in large functions (wc/make/grep failed this way in D213); the
     escape is far branches (`-f`/`-F` far_mode), which hits the duplicate
     label bug on some inputs (nm.c, t06capp.c). A fleet-wide flip is blocked
     on that asm816 fix for big applets.
  3. *Image size:* far-call images grow per call site; large applets (ed)
     approach the $C000 bank-0 cap.
  4. *Pointer default (24-bit) is a much larger change:* 4-byte cells
     everywhere, `[dp]` derefs, param/return conventions; cc816 emits
     initializers as code stores today (no global address initializers), so
     DATA pointer tables do not exist yet — the D215 linker side is ready
     for when they do. Same golden/policy blockers apply.
- **Decision:** flip NOT committed; `-F` remains the opt-in far-call mode and
  near remains the default. Revisit after the asm816 far-branch fix and a
  golden-regeneration policy decision.

## Addendum: D216 — far-branch duplicate-label bug fixed at root cause; `-n` added

- **Root cause (cc816, not asm816):** `emit_far_branch` kept its far-escape
  skip-label id in the shared `x_skip` cell. Callers hold live label ids in
  `x_skip` across `emit_branch_id` — `emit_sext` (long sign-extension
  compare) and the do-while statement — so in far mode (`-f`/`-F`) the branch
  emission overwrote their target id with the `far_seq` skip counter. The
  subsequent `emit_label_here` then defined `Lc<far_seq>:` instead of
  `Lc<target>:`, producing duplicate `Lc` definitions (asm816: "duplicate
  label LC36") and undefined targets. The near path never touches `x_skip`,
  which is why only `-f`/`-F` output was affected. asm816 correctly
  diagnosed the bad input; it was not the buggy component.
- **Fix:** `emit_far_branch` now uses a private cell `x_fskip` for the skip
  id (3 uses), leaving `x_skip` untouched. Audited the other shared cells:
  `x_target`/`x_invptr`/`x_invlen` are used only inside the two branch
  routines; `emit_jmp`/`emit_label_here`/`emit_dec16` clobber only
  `tmp_a/tmp_b/tmp_r/tmp_ov` (already documented at call sites). +23 B
  (tlen 37,082 -> 37,105; 12,047 B free at $C000).
- **`-n` flag added** (detect_far `df_lown`): explicit near calls + near
  branches (`stz call_far; stz far_mode`), byte-identical to the current
  default (cmp-verified) and still near after any future default flip —
  the golden-protection mechanism for the flip (blocker 1 mechanism ready;
  the golden-refresh policy itself is still open).
- **Verification:** t06capp.c `-F` now compiles+assembles clean (was
  "duplicate label LC36"); host analysis of the .s: 320 label defs, zero
  duplicates, zero undefined refs (was 2 dups + undefined targets). Fleet
  `-F` compile+assemble all clean: nm.c, wc.c, make.c (998M steps), grep.c,
  ed.c (634M steps) — every one exit 0 from both cc816 and asm816. Near
  output cmp-identical pre/post fix; `-n` output cmp-identical to default.
  `tests/input/t07farsingle.c` extended with do-while + long-compare
  patterns (the two fixed code paths) so t07farlibc boot C guards the fix
  end-to-end (links, runs R=42 through patched JSL sites).
- **Updated flip blocker list:** (1) golden-refresh policy — open (the `-n`
  mechanism is now ready); (2) asm816 far-branch duplicate labels —
  RESOLVED by this fix; (3) ed far-image size vs $C000 — not re-measured
  (near ed.x65 is ~29 KB, far growth is ~1 B/call site, likely fits but
  unverified); (4) 24-bit pointer codegen default — unchanged, large.

## Addendum: D218/D219 — default call ABI flipped (D218); 24-bit pointer default audit + Handoff 15 plan (D219)

**D218 (shipped):** the default C call ABI is now far (`jsl`/`rtl`, `_fp+6`,
mode bit 10). `-F` is an alias of the default; `-n` pins the legacy near
call convention byte-identically; `-f` = near calls + far branches. Build
scripts link the far crt0 + `/lib/syscallfar.a65` by default; all byte-exact
golden pipelines are pinned `-n`. Fleet: all 7 C applets far-tagged, 16-44 KB
free at `$C000`.

**D219 audit — default 24-bit pointer codegen is an invasive ABI break, not a
self-contained change.** Exact touchpoints mapped:

1. **Bit-15 tag scheme (near pointers, 16-bit)** — the scheme to retire:
   - `cc816.asm` `emit_addr_local_ptr` (was line ~5465) appends `as_ora_stack_tag`
     (`" ora #$8000"`, line ~8890) when materializing a local/stack address.
   - `hlp_text_ptr` (line ~9048) emits `_deref_word`/`_deref_char`/
     `_store_word`/`_store_char`, each with `cpx #$C000` + `and #$7FFF`
     (8 tag-instruction sites, lines ~9051-9105): pointers < $C000 are
     DBR-relative image addresses, >= $C000 are bank-0 stack addresses with
     bit 15 masked off.
   - `emit_deref_word_b0`/`emit_deref_char_b0`/`emit_sta_at_word_b0`
     (line ~5635) are the bank-0 direct variants.
   - `libc/sysio.asm` `__sread`/`__swrite` repeat the tag check on the buffer
     argument (`cmp #$c000` / `and #$7fff`, DBR switch via `phb`/`plb`).
   - `libc/crt0.asm` builds `_argvt` as 16-bit DBR-relative word pointers.
   - Reserved-name hazard: runtime globals `_fp`, `_tmp_rhs`, `_tmp_rem`,
     `_sw_val`, `_fpa`, `_mul16`... collide with same-named C globals
     (empirically reproduced: a global named `fp` yields "duplicate label
     _FP" from asm816). Pre-existing, near mode included.
2. **Type-size cascade** — making every pointer 4-byte changes
   `get_var_size`/`is32ty` (line ~5346/6122) results for TY_PCHAR/PINT/PVOID/
   PPCHAR/PPVOID/PSTRUCT and array decay; that cascades into struct layouts
   (`struct_sizes`), array element sizes, parameter sizes (`ppv_offsets`
   line ~670 sums later-param sizes), local frame offsets (`slot_off16`),
   and every fleet applet's DATA layout. Pointer arrays become 4-byte
   elements. This is the core invasiveness: it cannot be opt-in per
   expression, only per compile (a `-n`-style near-pointer escape flag would
   be required to keep pinned goldens, doubling the pointer codegen paths).
3. **Address materialization** — `emit_addr_global` (line ~5448) emits
   `lda #(_name & $ffff)` (16-bit DBR offset); a 24-bit default needs the
   bank byte too (an `a:` LONG operand -> RT_LONG reloc, which asm816 already
   supports for code operands via `rr_long`, line ~2143). `&local` must
   produce bank 0 + fp offset instead of the `ora #$8000` tag.
4. **Deref/store helpers** — the `cpx #$C000` tag decode is replaced by
   bank-aware long-indirect access; the D210 `hlp_text_far` helpers
   (`_fderef_word` etc., A=offset X=bank, `[dp]`) are the pattern, but they
   are currently only emitted for explicit `__far` types (`used_far`).
5. **libc/crt0** — every wrapper's pointer args become two words
   (`farcalls.inc` SA* macros double for pointer args); `__sread`/`__swrite`
   tag checks become bank-word checks; `crt0` `_argvt` becomes 4-byte
   entries and `build_argv` stores bank words. Kernel COP ABI can stay
   unchanged (wrappers set DBR from the bank word before the COP).
6. **Headroom** — cc816 has 12,041 B free at `$C000` (D218). Carrying both
   pointer codegen paths (default far + `-n` near escape) plus 32-bit
   materialization is estimated +2-4 KB; the 8,192 B gate may trigger the
   `func_names` (2 KB) / `src_buf` (4 KB) MEM_FREAD/MEM_FWRITE offload.
   Must be measured on the first flip draft.

**Empirical `__far` (D210 opt-in) parity findings (D219 probe):**
- Global `__far` declarations compile but the emitted DATA cell uses
  `.dword 0`; asm816 `ds_dot_dword` (line ~1058) does NOT set `rr_long`, so
  `.dword _sym` records a WORD-typed reloc while writing 4 bytes — the bank
  bytes stay literal zeros and are never collected for `li_patch` rebasing.
  **Prerequisite (small):** set `rr_long` around `record_rel` in
  `ds_dot_dword` (mirroring the JSL/JMPL sites at lines ~4669/4697); the
  reloc record format ([off u16][ref u16][type u8], addends read from the
  site stream) already matches what ld816 `es_reloc` reads for LONG types
  (rd16 addend + rd8 bank addend), and ld816's D215 DATA LONG collection +
  kernel `li_patch` then rebase the bank byte with no further changes.
- Near-to-far assignment (`fp = &g;`) compiles but emits wrong bank logic
  (`cmp #$8000` -> bank $FFFF/$0000; image pointers need the runtime image
  bank, e.g. DBR/PHB, not 0). Far-pointer value materialization is
  otherwise undocumented — no C construct currently yields a usable `__far`
  pointer, which is why the opt-in path has zero test coverage.
- `__far` has no test input anywhere (grep-verified); struct definitions
  spanning multiple lines fail to parse (single-line form untested here).
- Near global address initializers (`int *ref = &sentinel;`,
  `char *msg = "Q";` — `egd_address`/`egd_string_ptr`, lines ~1707/1752)
  **already work under the D218 far-call default**: probe compiled,
  assembled, linked (far crt0, freestanding) and ran R=42; t05ck.c coverage
  was previously `-n`-pinned only. D219 lands a committed guard for this in
  `tests/input/t07farsingle.c` (t07farlibc boot C, far single-bank +
  type-3 patch list).

**Handoff 15 entry plan (priced prerequisites, in order):**
1. asm816: set `rr_long` in `ds_dot_dword` so `.dword _sym` emits an
   RT_LONG_DAT reloc (bank addend byte read from the site). Verify JSL
   patching (D214) is untouched; re-run t07farlibc boots C/D.
2. cc816: `egd_address` accepts TY_FARPTR and emits `.dword _name` for
   `__far T *p = &g;` global initializers; add a t07farlibc boot verifying
   the DATA bank byte is collected (D215) and rebased by `li_patch` at load
   (boot D pattern). This creates the first producer for the D215 DATA LONG
   path and the first usable `__far` value materialization.
3. Design + implement far-pointer value materialization for expressions
   (near->far conversion with runtime bank from DBR/PHB; far-heap descriptor
   loads via MEM_FREAD), with tests; fix or remove the broken near->far
   assignment bank logic found in D219.
4. Only then scope the default flip itself: per-compile near-pointer escape
   flag (goldens), type-size cascade, materialization, helpers, libc/crt0
   wrapper args, fleet DATA layouts, headroom measurement against the
   8,192 B gate (func_names/src_buf offload if triggered).

**D220 — Handoff 15 steps 1-3 executed (opt-in `__far` now works end-to-end):**
- asm816 `ds_dot_dword` sets `rr_long` around `record_rel` (JSL/JMPL idiom),
  so `.dword _sym` emits a LONG reloc; `.dword 0` (no symbol) still records
  nothing (`eval_expr` clears `last_sym` per expression).
- cc816 `egd_address` accepts TY_FARPTR and emits `.dword _name`; verified
  on-target: the DATA bank byte is collected into the TLV type-3 patch list
  (count 3 -> 4 in t07farlibc boot C) and `li_patch` rebases it to the load
  bank — differential probe: pre-fix asm816 boots the same image with patch
  count 1 and the far initializer reads the wrong bank (R=1); post-fix
  count 2 and R=42.
- Near->far assignment conversion replaced sign extension (`emit_sext`
  `cmp #$8000`) with `emit_near_to_far` at the four widening sites
  (var store, local decl init, return, call argument), keyed on
  target==TY_FARPTR && pointer source so near output is byte-identical
  (verified by cmp on t05ck.c pre/post builds and by t05cc/t05cpp goldens):
  tagged stack pointers (>= $C000) -> bank 0 + `and #$7FFF` untagged offset;
  image pointers -> offset unchanged + runtime DBR bank (`phb`/`plx` under
  `sep #$10`), matching `_deref_word`'s decode exactly.
- Reserved-name guard: cc816 rejects global/function names that collide with
  emitted runtime symbols (34-entry table: `fp`, `fpa`, `tmp_rhs`, `tmp_rem`,
  `sw_val`, `mul16`, `udivmod`, `divmod16s`, `shl16`, `shr16`, `_deref_*`/
  `_store_*`/`_fderef_*`/`_fstore_*` helpers, 32-bit helpers) plus the
  `str<digits>` string-label pattern, at declaration time (syntax error)
  instead of an asm816 duplicate-label failure after a full compile; locals
  unaffected. Byte compares run in 8-bit A mode (`sep #$20`/`rep #$30`).
- cc816 headroom after D220: 11,021 B free at $C000 (was 12,041 B; +1,020 B
  for the table + conversion + guard) — above the 8,192 B gate, no offload.
- Remaining gaps (deferred): string-literal `__far` initializers, `*p = v`
  writes through far pointers, far-heap descriptor loads via MEM_FREAD as a
  C-level producer, and the default 24-bit pointer flip itself (step 4).

**D221 — remaining opt-in `__far` ergonomics (the D220 defer list):**
- `*p = v` far stores: `parse_assign` gains a token-wise `*` IDENT `=`
  lookahead (`pa_star_look`); anything else restores the lexer and parses as
  an expression, so rvalue `*p` output is unchanged. The commit path
  (`pa_star_eq`) mirrors the `p->m` far write discipline: load the cell
  (A=off, X=bank), push bank+off, evaluate the rhs, `plx`/`ply`, then
  `jsr _fstore_word`/`_fstore_char` selected by the packed aux element type.
  Near `*p = v` remains a syntax error; `*(expr) = v` is unsupported.
- String-literal far initializers: `egd_init` routes TY_FARPTR with
  char/void packed elements to `egd_string_ptr`; `egd_str_end` emits
  `.dword _str<N>` (new `init_far` cell preserves far-ness across the string
  emission, which rewrites `init_ty` to TY_ACHAR). Same DATA LONG ->
  type-3 patch list -> `li_patch` chain as D220 `&global` initializers.
- Latent D210 declaration bugs fixed (exposed by the new tests):
  prefix-star `__far T *p` declarations dropped the packed elem/struct aux
  (global `pg_scn`, local `pd_scok3`) and sized local far cells at 2 bytes
  in both the registration path (`pd_scok5`) and the frame-sizing pass
  (`skip_decl` `sd_sc2`/`sd_ptr`) — the prologue under-allocated while
  offsets used 4 bytes, corrupting the stack. All now keep the aux and
  allocate 4 bytes; postfix forms were already correct. Pre-existing rel8
  branches in `skip_decl` needed local trampolines after the additions.
- C-side far-heap producer (test-scoped, `tests/input/t07farheap.asm`):
  `far_heap(banks)` wraps MEM_SBRK and returns the P_FBASE/P_FLEN descriptor
  directly as a __far cell (A=off, X=bank — the cc816 32-bit return
  convention), so C dereferences far-heap memory through `*p`/`p->m` with no
  bounce; `far_read`/`far_write` wrap MEM_FREAD/MEM_FWRITE for the
  image<->far-heap bounce (buffer must be an image/DBR address — pass
  globals, not tagged stack locals). Promotion to src/libc is a follow-up.
- Verification: `tests/t07farheap.js` (new; auto-discovered by rebuild.sh)
  builds the image on-target and checks R=42 with offset-separated
  char/word store+read checks (a word-sized char access would corrupt the
  neighbouring word and fail), the string initializer, the MEM_FREAD/WRITE
  bounce, patch-list artifact shape (count 5 = 4 TEXT + 1 DATA), and a
  direct-boot exit_sweep check (MEMBIT returns to post-reset baseline).
  t07farlibc, t06ed, t06capp, t09fmt, t05cpp, t05cc (990 console bytes
  byte-exact) all PASS. cc816 headroom 10,723 B free at $C000 (D220:
  11,021 B) — above the 8,192 B gate.
- Known limitation (documented in doc/cc816.MD): `.dword` initializer bank
  rebasing is collected only for far-call-tagged objects (`saw_far` gate in
  ld816 D215), so `__far` initializers in `-n` near-call images keep bank
  byte 0; runtime assignment (DBR-based) works in any image.
- Remaining: default 24-bit pointer flip (Handoff 15 step 4), `*(expr) = v`
  store forms, promotion of the far-heap helper into libc.
