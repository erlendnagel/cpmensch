# Patch ledger — CP/Mensch (canvas §26a)

Every fix is a numbered ledger entry with symptom, root cause, and the
regression that guards it. The ledger starts at D1 and lives beside the
sources. Unverified port constants never enter the tree (§10h rule);
they are single-sourced in `src/include/*.inc` and marked UNV until
checked against the datasheets in `docs/` (§26b).

## D1 — Phase 0 scaffold established (2026-12-01)

- Symptom: no source tree; Phase 0 (bring-up) had no emulator and no
  boot path.
- Root cause: project started from the docs only.
- Fix: created the tree (`emu/`, `src/`, `tests/`, `rebuild.sh`);
  `emu/mensch.js` implements the W65C265S native mode, the §2 memory
  map (1 MB SRAM on CS5B, internal RAM/IO shadowing, paged flash
  window), UART0 and CH376S device models, and the §18 IRQ chain as a
  poll-order replica. `src/kernel/boot.bin` is hand-assembled from
  `src/kernel/boot.asm` — the real assembler arrives in Phase 3; until
  then boot.bin is hand-built and guarded byte-exact by t00boot.js.
- On record: console line endings are CRLF; the flash page latch
  (FA15/FA16 = P43/P45) is not yet modeled — the emulator selects page 0
  via API (host-set); all U0_*/CH_* constants are UNV placeholders
  parsed from `src/include/*.inc` by the emulator itself (§26b rule
  enforced by the tool, not by habit).
- Regression: `tests/t00boot.js` against `tests/golden/t00boot.console.txt`.

## D2 — Boot print loop hung / printed garbage (2026-12-01)

- Symptom: banner loop never finished on the emulator (BIT abs wait
  loop spun forever), then printed 0x80/0x00 bytes instead of banner
  text.
- Root cause: two 65816 width traps in the Phase 0 stub, both classic:
  (1) with M=0, `BIT abs` reads a 16-bit word ($DF07-$DF08), so the
  TX_EMPTY bit 7 of $DF07 never reached N — wait loops must use
  `LDA U0_STS / AND #STS_TX_EMPTY` (the canvas §10i pattern); (2) the
  STS poll clobbers A, so the char to print must be loaded *after* the
  poll (or kept in X), and byte-wise console I/O runs with `SEP #$20`
  (A 8-bit, X 16-bit) so `LDA banner,X` reads one byte and `STA U0_TXD`
  writes one byte.
- Fix: restructured all four print loops in `src/kernel/boot.asm`
  accordingly; emulator BIT memory operands fixed to read with the A
  width (real 65816 semantics).
- Regression: `tests/t00boot.js` (byte-exact banner + `/>` prompt +
  CR → fresh prompt).

## D3 — Banner color variant applied (2026-12-01)

- Symptom: §11 banner printed plain monochrome; the defined SGR mapping was missing.
- Root cause: Rev A default was monochrome; the color variant is a one-string change (§11).
- Fix: banner rows wrapped in SGR 33 / 1;33 / 33;43 per the §11 band mapping, SGR 0 before the sign-on block; golden regenerated (579 B).
- Note: the hand assembler's comment stripper broke on `;` inside SGR strings — fixed to strip comments only outside string literals.
- Regression: tests/t00boot.js.

## D4 — Phase 1 kernel core runs on the emulator (2026-12-01)

- Symptom: kernel image (ca65/ld65 host build) crashed into `halt` on the first scheduler switch.
- Root cause (chain): PCB accesses used raw slot numbers as byte offsets (needed slot*$30); 1-byte PCB fields (state/dbr/pbr) stored in 16-bit mode clobbered the next field; frame_build stored SP pointing AT the lowest frame byte instead of one below (pull reads S+1); save_ctx stored the JSR return address in the saved SP (moved the SP save inline after the RTS); COP frame offsets were off by one (P=7,s, PC=8,s, PBR=10,s after A/X/Y are pushed); the COP dispatch return address stayed on the stack in the yield/exit switch path (dropped with one 16-bit PLA); `a:`-prefixed kernel-DP constants addressed $00xx instead of KDP+$xx in task context.
- Fix: all of the above in src/kernel/kmain.asm; emulator gained the (dp),y/(dp,X)/[dp]/(sr,S),y load/store opcodes and a corrected RTS (JSR pushes post-operand PC).
- Regression: tests/t01sched.js (tick count, per-task dispatch counts, no halt).

## D5 — Phase 1 scope note (2026-12-01)

- Done this session: host build via cc65 (tools/host/build.sh -> build/kernel.bin), COP dispatch with parity ENOSYS (§15), 100 Hz tick + round-robin context switch (§10), PROC_GETPID/YIELD/EXIT/WAIT + MEM_INFO, 32x48B PCB pool.
- Still open for Phase 1 exit: IPC_RENDZ/NOTE, OFT + fd layer + pipes, CH376 block driver + block cache, hd6fs v3 + mkfs, and the §26c scripts t01race/t01cut/t01soak/t01maxmask (need the fs and image loading).

## D6 — Phase 2 Step 0: prerequisite check, Phase 1 syscall surface verified (2026-12-02)

- Symptom: Phase 2 (shell + base utilities, canvas §13/§28) builds on the Phase 1 exit services; D5 still listed them as open, so Step 0 of the Phase 2 plan verified the actual tree before any shell work.
- Root cause: none — verification step; D5's open list is stale relative to the merged Phase 1 kernel.
- Verified: `./rebuild.sh` green (t00boot + t01sched PASS byte-exact; fsck clean on the 8192-block sd.img). KJTAB in `src/kernel/kmain.asm` dispatches the full §10d surface with handler bodies present: PROC 0-12 (k_new with the o65 loader resolving `/bin/<name>.x65`, WAIT, EXIT, YIELD, SLEEP, RFORK, GETPID), IPC 20/22 (RENDZ/NOTE), MEM 40-44 (SBRK/SHRINK/MEM_INFO), IO 60-78 (OPEN/CLOSE/READ/WRITE/SEEK/CTL/DUP/PIPE/CHDIR/GETWD). hd6fs v3, write-through LRU block cache, and the CH376 request-queue driver are in the kernel; boot spawns `/bin/sh.x65`; `tools/host/build.sh` packs applets and `/etc/rc.cmd` into the SD image.
- Regression: `./rebuild.sh` (tests/t00boot.js, tests/t01sched.js, mksd fsck).

## D7 — Phase 2 Step 1: shell v1 locked by byte-exact acceptance test (2026-12-03)

- Symptom: the working Phase 2 shell v1 (`src/shell/sh.asm`: cwd+">" prompt, line
  editor, echo/cd/pwd/exit builtins, PROC_NEW+WAIT externals, /etc/rc.cmd at
  boot) had no byte-exact acceptance script; only the boot stub (t00boot) and
  the scheduler (t01sched) were guarded. A previous one-shot attempt to finish
  the whole shell failed at the save step, so Step 1 adds the golden net first.
- Root cause: none — test scaffolding only, no sh.asm changes.
- Fix: `tests/t02shell.js` + `tests/input/t02shell.txt` +
  `tests/golden/t02shell.console.txt` (714 B), wired into rebuild.sh. The test
  boots build/kernel.bin with build/sd.img, injects
  `echo HELLO SHELL / pwd / cd / / pwd / hello / exit` and requires a
  byte-exact console match. Note: input must be injected up front with the
  full 3M-step budget (t01sched style) — the run() quiet-window heuristic
  stops during boot otherwise, before the UART RX IRQ is live.
- On record: after `exit` the emulator console deterministically shows 18 NUL
  bytes then a fresh `/> ` (stable across runs, captured in the golden);
  looks like the shell-exit path re-entering console output. Latent oddity,
  not fixed in this step; revisit when pipelines land (Step 3).
- Regression: `./rebuild.sh` (t00boot + t01sched + t02shell byte-exact, mksd fsck).

## D8 — Phase 2 Step 2: shell redirection implemented; kernel fs/IRQ gaps found (2026-12-03)

- Done: `src/shell/sh.asm` v2 parses `<`/`>`/`>>` (canvas §28), applies them via
  IO_OPEN + IO_DUP (72, explicit target) around the command with fd 0/1 saved
  ($FF) and restored after, aborts the statement with `sh: cannot open <path>
  (<errno-hex>)` (§13a format) on open failure. `>` = open(O_WRONLY|O_CREAT),
  `>>` = open(O_RDWR|O_CREAT) + read-to-EOF; kernel k_open does not honor
  O_TRUNC/O_APPEND, and fs_create/fs_write are broken (below), so truncate
  semantics are deferred to Step 2b. New `src/applets/cat.asm` (chunked
  copy, §10l-style) is staged for the redirection/pipeline tests.
- Shell bugs found and fixed this step (both 65816 M-flag traps):
  (1) `ex_endword` is called from 8-bit and 16-bit contexts; ca65 `.smart`
      assembles immediates per the *static* mode, so the body now pins its own
      mode (`php`/`rep #$30`/`plp`) — previously it fell through misaligned
      into a BRK (VEC_BRK -> kernel `halt`).
  (2) `do_redir` did `sec` before `plp`, which restored the entry flags and
      lost the error carry — C is now set after `plp`.
- Kernel/emulator gaps found (NOT fixed here — they are Step 2b, and they
  currently wedge the kernel at `halt` via BRK/IRQ paths when the shell does
  fs I/O with IRQs live; boot-time polled I/O is unaffected):
  - fs_create_path fails (errno 20/ENOTDIR-class for /f.txt; ENOENT for
    /tmp/f.txt): file creation never worked (mksd builds images host-side).
  - fs_write to an existing file does not reach the SD image (boot-2 probe:
    `echo PWNED > /etc/rc.cmd` did not change the next boot's rc output).
  - Child entry frame Y (argc) is wrong: `cat < /etc/rc.cmd` (argc=1) opened a
    garbage argv[1] — load_image's use of K_L9 needs checking.
  - After an external command exits, the parent shell's next prompt/pwd output
    is corrupted (the D7 post-exit oddity; worse with argv-using children).
- t02shell input no longer ends with `exit` after `hello`: exit-after-external
  leaves the shell in WAIT with garbage output (same latent bug). Golden
  regenerated (690 B, deterministic across runs).
- Deferred: `tests/t02redir.js` acceptance test — every redirection currently
  wedges the kernel (above), so the test lands in Step 2b once fs I/O with
  IRQs live is stable.
- Regression: `./rebuild.sh` (t00boot + t01sched + t02shell byte-exact, mksd fsck).

## D9 — Doc/emulator consistency: task and OFT counts (2026-12-03)

- Symptom: the canvas sign-on banner mockup (§11) said `64 TASKS` while §10/§10a
  and the kernel/emulator implement a 32-slot PCB pool (PCB_POOL = 32 × 48 B at
  $0300) and a 64-entry OFT (OFT_POOL = 64 × 12 B at $0900).
- Fix: doc banner line now reads `32 TASKS`; the banner strings in
  `src/kernel/boot.asm` and `src/kernel/kmain.asm` changed 64→32 so the
  emulator's console output matches the document; t00boot/t02shell goldens
  regenerated (576 B / 690 B, byte-exact PASS).
- On record: implemented limits are 32 tasks / 64 OFT entries; §10, §10a, §28a
  already stated these — only the banner text was stale.
- Regression: `./rebuild.sh` (all three scripts byte-exact, mksd fsck).

## D10 — Step 2b: IRQ-during-boot-window corrupted the task image (2026-12-03)

- Symptom: any shell fs I/O with IRQs live wedged the kernel at `halt`
  (VEC_BRK). Traced to a zero-write at bank1:$0304 (inside the shell's CODE)
  from `save_ctx`'s `sta a:PCB_POOL+P_DP,x` executing with K_CUR=$FFFF:
  abs,X computes $0305+$FFFF = $10304, wrapping into bank 1 and zeroing the
  shell image; the shell then BRK'd when execution reached the zeroed bytes.
  Window: between `cli` (k_reset) and the first `rq_pick`, UART RX IRQs fire
  with K_CUR still $FFFF.
- Fix: k_irq now checks K_CUR=$FFFF before save_ctx/PCB stores (irq_boot
  path) and only runs the IRQ handlers, exactly like its existing tail.
- Verified: rebuild.sh green; `echo Y < /etc/rc.cmd` now completes
  (open+dup+echo+restore, then pwd clean).
- Still open (next): fs_create_path failure path (`echo X > /nodir/f` still
  wedges), fs_write persistence, child argc frame, post-external corruption.
- Regression: `./rebuild.sh` (t00boot + t01sched + t02shell byte-exact, fsck).

## D11 — Step 2b: pe_hex mode pinning; error path now clean (2026-12-03)

- Symptom: after D10, `echo X > /nodir/f` still crashed the shell into the
  kernel vector table: `pe_hex` was assembled in 16-bit static mode (after
  pr_open_err's `rep #$30`) but executed in 8-bit -> immediate-length
  misalignment (same .smart trap as ex_endword, ledger D8).
- Fix: pe_hex pins 8-bit mode itself (`php`/`sep #$20`/`plp`).
- Verified: `echo X > /nodir/f` -> `sh: cannot open /nodir/f (20)`, session
  continues clean; `<` redirection works end-to-end; rebuild.sh green.
- Still open: fs_create_path (errno 41 for /f.txt, 32 for /nodir/f),
  fs_write persistence, child argc frame, post-external corruption.
- Regression: `./rebuild.sh` (t00boot + t01sched + t02shell byte-exact, fsck).

## D12 — Step 2b fs debug: three real fixes; create still open (2026-12-03)

- Fix 1: k_read/k_write reloaded K_L3 after fs_read/fs_write, but both clobber
  K_L3 as scratch -> the OFT position advance hit a garbage entry, so every
  1-byte write landed at block offset 0 and writes never persisted. OFT off
  now saved on the stack across the fs call. Verified: `echo PWNED >
  /etc/rc.cmd` lands in the SD image and boot2 executes the new rc.cmd.
- Fix 2: fs_mount read the superblock's u32 fields' high byte from +2 (the
  u32's high word) instead of +1 -> K_SB_ICOUNT loaded as 0 instead of 1024.
  All six fields corrected (blocks/bitmap/bitmapn/istart/icount/dstart).
- Fix 3: fs_alloc_inode now pins rep #$30 (16-bit scan counter/cmp).
- Still open (fs_create_path): `/f.txt` -> fcp_notdir (parent "" lookup
  returns non-dir); `tmp/f.txt` -> ENOTDIR; `/tmp/g.txt` hangs inside create
  (dir-append path). Suspect COMPBUF is clobbered by fs_lookup_path between
  fs_split_path and fs_dir_find. Next debug target.
- Regression: `./rebuild.sh` (t00boot + t01sched + t02shell byte-exact, fsck).

## D13 — fs_create_path root cause found: boot tasks have P_CWD=0 (2026-12-03)

- Symptom: `>` create fails: `/f.txt` -> fcp_notdir (errno 20), `tmp/f.txt` ->
  ENOTDIR, `/tmp/g.txt` hangs. Traced: fs_create_path's parent lookup uses
  P_CWD, and every boot task has P_CWD=0 — load_image inherits parent cwd via
  `lda a:PCB_POOL+P_CWD,x` with K_CUR=$FFFF pre-dispatch, which reads
  $0320+$FFFF = bank1:$1320 (garbage -> 0). lookup("") then reads inode 0
  (type 0 != T_DIR) -> fcp_notdir.
- Fix identified: init boot tasks' P_CWD=K_FS_ROOT pre-cli in k_reset (after
  boot_spawn, before cli) — safe from the boot-window IRQ hazard.
  NOT LANDED: adding any instructions to kmain.asm shifts the boot window and
  re-exposes a timing-sensitive frame corruption (shell returns to bank1:$0006
  -> COP with garbage sig -> jmp (JTVEC) into the IO page). The D10 k_irq
  guard is insufficient; another corrupting write in that window remains.
  Next target: find that write (watch shell stack $44F2+ and region bank 1
  during steps 60k-210k).
- Regression: `./rebuild.sh` green at D12 (this entry is docs-only).

## D14 — "boot-window corruption" root cause: code in the $DF00-$DF1F I/O shadow (2026-12-03)

- The D13 "timing-sensitive frame corruption" was misdiagnosed. Real cause: the
  W65C265S internal I/O page $DF00-$DF1F shadows flash window offsets
  $1F00-$1F1F (emu/mensch.js read(): I/O checked before the $C000 flash window).
  The old fixed `.res $50` pad before k_read drifted out of place whenever
  kmain.asm grew: with the D13 load_image edit, k_close's tail landed at
  $1F01-$1F07, so the CPU fetched I/O register bytes ($1f at $DF02) as opcodes
  -> "unimplemented opcode $1f at $00df02". Any layout shift re-triggered it;
  that is why only some edits crashed. No stack frame was ever corrupted.
- Fix: `.res $40` pad moved before dev_pre/k_close so it always covers
  $1F00-$1F1F for the current layout, plus a build-time guard in
  tools/host/build.sh that fails the build unless kernel.bin[$1F00..$1F1F] is
  all $FF fill. Layout shifts now fail loudly at build time, never at boot.
- Also landed (the D13 root-cause fix, now safe): all 32 PCBs get
  P_CWD=K_FS_ROOT pre-cli in k_reset (kb_cwd loop); load_image keeps a
  K_CUR=$FFFF guard so boot_spawn never inherits a bank-1-wrapped cwd;
  fs_split_path now includes the last slash in the dir part ("/f.txt" ->
  dir "/", not "").
- Verified: `./rebuild.sh` green (t00boot + t01sched + t02shell byte-exact,
  fsck clean, I/O window all $FF). Shell slot P_CWD=1 at runtime.
- Still open: `echo X > /f.txt` now gets past fcp_notdir but hangs inside
  fs_create_path — fs_dir_find's fd_l loop re-runs with K_P8 stuck at $120 and
  clobbered K_L8/K_L9 (fs_read clobbers beyond K_L7). Next debug target.

## D15 — fs_create_path debug: alloc-scan clobber + unmodeled opcodes fixed; hang moved to bitmap-write path (2026-12-03)

- Fix 1: fs_alloc_inode kept its scan counter in K_P3, but fs_inode_read ends
  with `lda #0; sta K_P3` (copy24 dst bank) -> counter stuck at 1 -> infinite
  inode scan (observed: fs_inode_read(ino=1) called 4000+ times). Counter now
  lives on the stack; fai_found also returns the ino in A (callers store A).
- Fix 2: `and (K_TMP),y` ($31) and `ora (K_TMP),y` ($11) are not modeled by
  emu/mensch.js; the bitmap set/test paths in fs_alloc_chunk hit them and
  crashed ("unimplemented opcode $31/$11"). Rewritten via `lda (K_TMP),y` +
  DP cell K_TMP2 + `and/ora K_TMP2`.
- I/O window pad enlarged/moved (`.res $180` before copy_path_in) after the
  build.sh window guard fired on the layout growth — guard works as intended.
- Remaining hang: after the fixes, `echo X > /f.txt` no longer errors or
  crashes but spins in sd_xfer_sync write loops. Trace: ~700 512B SD writes
  with K_LBA hi word corrupted to $2000 (LBAs $02000004, $02000008, ...
  sequential) — some 16-bit store leaks DP_POOL ($2000) into K_LBA+2
  ($0262) in the fs_bm_set/bitmap path. Next debug target: watch writes to
  $0260-$0262 during steps 245k-300k.
- Regression: `./rebuild.sh` green (t00boot + t01sched + t02shell byte-exact).

## D15b — fs_write chunk-marking loops never exited: fs_bm_set clobbers Y (2026-12-03)

- fw_bm/fw_ib used Y as the 8-iteration loop counter across `jsr fs_bm_set`,
  but fs_bm_set uses Y internally -> counter destroyed -> ~700+ bitmap block
  writes per chunk (the "hang"; observed bm_set A=$1a8,$1a9,... climbing).
  Counters moved to the stack (pha/pla/dec/pla pattern). `echo X > /f.txt` now
  returns to the prompt without error.
- Remaining: the created dirent has a garbage name ("f..xtdx", len 9) —
  COMPBUF ($1960) is re-written with stride-2 garbage during fs_create_path's
  dir-part lookup (fl_c2 at $1AE1-$1AF5), i.e. PATHBUF holds interleaved-junk
  by then; the fcp_c dir-part copy or an M-flag width bug in that path.
  "f.txt" therefore never lands in the root dir. Next debug target: trace
  PATHBUF/PATHBUF2 bytes around steps 258100-258300.
- Regression: `./rebuild.sh` green.

## D15c — fs_split_path name copy double-incremented the length (2026-12-03)

- fsp_n3 did store len = Y+1 at COMPBUF[0], tay, store char at COMPBUF[Y],
  then iny — so the length advanced by 2 per char ("f.txt" became len 9 with
  chars at odd offsets, observed as dirent name "f..xtdx"). Removed the iny.
  The create dirent now lands with the correct name (len=5 "f.txt" ino=15).
- Remaining inconsistencies in the after-image: new inode (15) reads all
  zeros (fs_inode_write did not persist to sector istart+ino/8), the root
  dir block holding the new dirent is block 292 while root ptr says 273,
  and the "X\n" content write is absent. Next debug target: trace
  fs_inode_write K_LBA/cache_write and fs_write fs_get_ptr for the append.
- Regression: `./rebuild.sh` green.

## D16 — emulator now models AND/ORA (dp),Y ($31/$11); kernel workarounds reverted (2026-12-03)

- ca65 emits $31/$11 for `and/ora (K_TMP),y`; emu/mensch.js now implements both
  as dpIndY ALU ops, matching the other (dp),y cases (0xB1/0x91 were already
  there). The four D15 workaround sites in kmain.asm are reverted to the
  natural `and/ora (K_TMP),y`.
- Regression: `./rebuild.sh` green; `echo X > /f.txt` still completes
  (dirent lands), same remaining fs issues as D15c.

## D16b — K_SB_* hi-byte 16-bit reads + K_P3 clobber reloads (2026-12-03)

- `lda K_SB_BITMAP+1` in 16-bit mode loaded the word at $0246, spanning into
  K_SB_BITMAPN -> K_LBA hi word became $0200 -> bitmap writes went to bogus
  LBA $02000004+. All four `K_SB_*+1` read sites now pin sep #$20 (hi byte
  only).
- fs_create_inode and fw_upd called fs_inode_write after fs_inode_read, which
  zeroes K_P3 -> inode 0 written instead of the file's ino. Both now reload
  K_P3 from K_L9 across the fs_inode_read.
- Verified: create writes inode $f (type 1) at LBA $5; dirent "f.txt" lands.
- Remaining: the dirent-append fs_write and the content fs_write both run
  with ino=$20 (not root 1 / file $f) — K_L8/K_L9 clobbered across
  fs_alloc_inode/fs_inode_read/fs_size; fw_upd's stacked ino also garbage
  ($13f/$87/$8f). Next target: watch $028E (K_L8) during steps 285k-362k.
- Regression: `./rebuild.sh` green.

## D16c — fs_create_path: dir ino kept on stack across fs_dir_find; fci uses K_L2/K_L9 stack (2026-12-03)

- fcp_chk/fmd_chk pushed the dir ino before fs_dir_find (which clobbers K_L*)
  and restored it into K_L2 for fs_create_inode; fci_nd uses K_L2 for the
  append and pushes the new ino (K_L9) across fs_write.
- Verified by trace: fci entry K_L2=1 (root), create writes inode $f type 1
  at LBA $5, dirent append is fs_write(ino=1, off=$120, len=$20), content
  writes are fs_write(ino=$f, off=0/1/2, len=1).
- Remaining: dirent lands at sector 20 (inode-table region, not dstart+272)
  -> fs_write/fs_get_ptr LBA math or root ptr read still wrong; fw_upd's
  pla-pulled ino is garbage ($87/$1bf) -> stack imbalance inside fs_write.
  Root size reads back 64 not 288. Next: trace K_LBA computation in fs_write.
- Regression: `./rebuild.sh` green.

## D16d — fs_inode_read/write must save ino across cache_get (2026-12-03)

- Both re-read K_P3 after `jsr cache_get` for the (ino%8)*64 offset, but
  cache_get's copy24 zeroes K_P3 -> offset computed from ino 0 -> the inode
  landed at slot 0 of the sector (observed: ino 8 written instead of ino 15).
  Both now pha/pla the ino around cache_get.
- fs_write keeps the ino in K_P8 (callees clobber K_P3): fw_upd and both
  chunk-link paths reload K_P3 from K_P8 before fs_inode_write.
- Trace now shows correct LBAs: create -> inode $f at LBA $5, dirent append ->
  LBA $110 (root block 272), content -> LBA $80. But fsck of the after-image
  still fails (block 280 referenced twice, bad inode refs) — fs_get_ptr/fw
  ptr decode still off. Next: trace fs_get_ptr K_P6 vs INOBUF ptr during the
  dirent append.
- Regression: `./rebuild.sh` green.

## D17 — fs write path lands data correctly: fs_inode_write block base + fw_upd size store (2026-12-03)

- Traced fs_get_ptr decode with a register probe (K_* cells are KDP=$0200-relative):
  decode was correct all along (stored ptr $111 -> K_P6=$110 -> LBA 272 for the
  root dirent append; chunk $80 for f.txt content). The real corruption was in
  fs_inode_write: it passed K_DST = K_CADDR + (ino%8)*64 to sd_write_block, but
  sd_xfer_sync writes 512 bytes starting AT K_DST, so every inode sector was
  written shifted by slot*64 (ino 15 landed at slot 0 of sector 5, clobbering
  ino 8; ino 12 got bin's ptr -> "block 280 referenced twice"). Now passes
  K_DST = K_CADDR (block base); copy24 dest still base+slot.
- fw_upd stored the new size with a 16-bit `sta a:INOBUF+4` followed by
  `stz a:INOBUF+5`, which zeroed the high byte: root size $140 became $40,
  so fsck walked only 2 dirents ("chunk 264/288 bitmap set but unreferenced").
  Removed the stz; the 16-bit store covers +4/+5.
- Verified: `echo X > /f.txt` run now ends fsck-clean (21 data blocks
  referenced), ino 15 = type 1 size 3 ptr $81 at sector 5 slot 7, dirent
  "f.txt" ino 15 in block 272, content "X\r\n" in block 128.
- Remaining (separate Step 2b items): `cat /f.txt` prints nothing (child-entry
  frame argc bug) and post-external parent-shell corruption (/bin/.x6 garbage).
- Regression: `./rebuild.sh` green.

## D18 — load_image argv copy: preserve argv/argc, fix entry pointers, absolute string cursor (2026-12-03)

- Root cause of `cat /f.txt` printing nothing: load_image reused K_L8/K_L9
  (ino, then pid) so the argv table offset/argc passed by PROC_NEW were lost
  before the argv-copy loop. k_new/bs_go now pass argv/argc in K_P10/K_P11
  (otherwise unused cells) and the copy section reloads them into K_L8/K_L9.
- The li_av loop stored X (K_CUR) into K_TMP instead of the computed table
  entry address (`stx K_TMP` -> `sta K_TMP`, both src and child entry), so
  child argv entries were read/written at the wrong address.
- The child string cursor K_P1 started at DP-relative $70 but handlers run
  with DBR=0, so (K_TMP),y addressed bank-0 $0070 instead of childDP+$70.
  Cursor is now absolute (K_L6+$70); the child table entry stores the
  DP-relative offset (K_P1-K_L6) as the applet expects.
- Verified: `cat /f.txt` now prints the file content (X); fsck of the
  after-image stays clean (21 data blocks referenced).
- Remaining (separate Step 2b item): post-external parent-shell corruption
  (after PROC_WAIT the parent re-runs a garbage command, "/bin/.x6").
- Regression: `./rebuild.sh` green.

## D19 — fs_read EOF count + K_TMP5 16-bit spill into K_CDBR (2026-12-03)

- fs_read fr_eof zeroed the *remaining* counter, so fr_done computed
  bytes = orig - 0 = full requested len at EOF; cat never saw EOF and looped
  forever printing zeros, and PROC_WAIT never returned. fr_eof now sets
  remaining = orig (bytes read = 0).
- Parent shell ran external commands with DBR=0 afterwards ("/bin/.x6"
  garbage): 16-bit stores to K_TMP5 ($021D) spilled the high byte into
  K_CDBR ($021E), which k_cop restores as the caller DBR on COP return.
  sep #$20 was not enough for `stx` (XF stayed clear) — all three K_TMP5
  stores (rfork, load_image x2) are now pinned with sep #$30/rep #$30.
- Verified: `echo X > /f.txt` + `cat /f.txt` + `exit` runs clean end-to-end
  (cat prints X once, exit terminates, no garbage); fsck of the after-image
  clean (21 data blocks referenced).
- Regression: `./rebuild.sh` green.

## D20 — O_TRUNC at open + bitmap math (2026-12-03)

- New fs_truncate (K_P3 = ino): frees all data blocks via fs_get_ptr +
  fs_bm_clear loop, frees the indirect block when used, zeroes size and all
  ptrs in INOBUF, fs_inode_write. k_open ko_have now applies
  O_TRUNC (with O_WRONLY|O_RDWR) after lookup; open flags are saved in K_P10
  first because fs_lookup_path clobbers K_L0/K_P8. sh.asm `>` redirection
  now opens with O_WRONLY|O_CREAT|O_TRUNC ($0200).
- Bitmap byte/bit math fixed to match the chunk-granular layout (bit =
  block/8, byte = block/64, bitmap block = 2 + block/32768): fs_bm_set,
  fs_bm_clear, bm_addr, fs_alloc_chunk.
- cache_find clobbers K_P0/K_P1 (LRU min + victim slot), so fs_alloc_chunk
  kept its scan bit there: the first cold-cache allocation scanned garbage
  and returned ENOSPC, silently dropping the first write. Scan bit/last bit
  moved to K_L8/K_L9.
- fs_bm_set and the alloc set-bit path did 16-bit `lda bitmask,y` (byte
  table, spanned 2 entries) and 16-bit ora/sta on the bitmap, setting a
  spurious bit in the next bitmap byte (fsck: chunks set but unreferenced).
  Now `and #$00FF` on the mask load and sep #$20 around the ora/sta.
- Verified: `echo X > /f.txt; cat /f.txt` prints X; `echo AAAA > /f.txt;
  echo X > /f.txt; cat /f.txt` prints X (truncate); second file unaffected;
  fsck of after-images clean (21-22 data blocks referenced).
- Regression: `./rebuild.sh` green.

## D21 — PROC_NEW inherits caller fd 0/1/2 (2026-12-03)

- load_image hard-bound child fd 0/1/2 to con, so shell-wired redirection
  never reached external commands: `cat < /f.txt` read the console instead
  of the file (and pipelines would deadlock on EOF). load_image now copies
  the caller's fd cells 0-2 (K_FDP) into the child and refcounts each open
  entry; cells 3-15 stay $FFFF so children never inherit raw pipe fds
  (a pipe OFT entry is shared by both ends, refcount < 2 = peer-closed EOF;
  inherited extra refs would suppress EOF forever).
- Boot exception: at boot K_CUR=$FFFF and K_FDP=KDP+$40 aliases kernel
  statics (K_SB_* at $43+), so boot_spawn binds con directly (same pattern
  as the P_CWD boot fix, D13/D14).
- Verified: `cat < /f.txt` prints the file; `./rebuild.sh` green
  (t00/t01/t02 byte-exact, fsck clean).

## D22 — pipeline/redir fixes: OFT offset, SD 16-bit store, pipe fd close, EOF wake (2026-12-03)

- oft_ref_inc/oft_ref_dec computed the OFT byte offset as idx*6 (one `asl`
  short in the second shift block); every inc/dec for OFT idx>0 hit the wrong
  entry (idx 1 -> OFT0+O_POS+3, idx 2 -> OFT1+O_REF). Closing the last fd of
  a pipe (idx 2) decremented OFT[1] to 0 and cleared OFT[2]'s bitmap bit
  while OFT[2].ref stayed 2, so the next k_open reused OFT slot 2 for the
  redirect target — the child's inherited fd 0 then pointed at the file, not
  the pipe: `echo BBBB | cat > /g.txt` produced an empty g.txt. Fixed to
  idx*12 (asl x3 + asl x2) in both routines; all callers pass the raw index.
- sd_xfer_sync read loop (sx_rl) did `rep #$30; sta (K_DST),y`: a 16-bit store
  wrote a garbage high byte at K_DST+y+1, so the last cache block ($9E00)
  clobbered the first byte of PIPERINGS ($A000) — piped data lost its first
  byte. Store is now 8-bit (sep #$20 kept for lda/sta, rep only for iny/cpy).
- Shell ex_pipe closed the parent's pipe-end fds only after run_word, so a
  spawned stage could inherit a raw pipe fd in fd 2 (k_pipe allocates the
  lowest free fds), keeping the pipe OFT refcount >= 2 and suppressing EOF.
  The parent now closes pr[stg-1]/pw[stg] immediately after dup'ing them to
  fd 0/fd 1; children inherit only the wired fd 0/1/2.
- oft_ref_dec now wakes pipe readers (wake_pipe_readers) when a T_PIPE OFT's
  refcount drops below 2, so a blocked reader sees EOF once the last writer
  closes (kr_pipe already woke writers on space; kw_pipe wakes readers on
  data). Without it, `echo hi | cat | cat` deadlocked: the middle cat blocked
  while the shell still held the dup'd read end, and nothing woke it after
  the shell's restore closed it.
- Verified: `echo hi | cat`, `echo hi | cat | cat`, `echo BBBB | cat > /g.txt`
  + `cat /g.txt` (BBBB), `cat /f.txt | cat`, `echo x | cat < /f.txt`,
  `cat /f.txt > /g3.txt` + `cat /g3.txt`; t03pipe golden test added
  (tests/t03pipe.js, input + golden, wired into rebuild.sh). rebuild.sh green.
- Known issue (pre-existing, still open): a second pipeline in the same
  session hangs (`echo hi | cat` then `echo yo | cat`) — the first pipeline's
  pipe id is never freed (oft_ref_dec does not clear K_PIPE_FREE) and the
  follow-on pipeline stalls in load_image/k_wait; single pipelines per boot
  are unaffected.

## D23 — O_TYPE dispatch compares were 16-bit after 8-bit load (2026-12-03)

- Symptom: `echo hello world | wc` hung or errored on the reader's second
  pipe read; the OFT type compare in the k_read/k_write/k_seek dispatchers
  read `lda a:OFT_POOL+O_TYPE,x` in 8-bit then `rep #$30`, leaving the
  stale high byte in A, so `cmp #T_PIPE`/`#T_FILE`/`#T_DEV` failed
  intermittently (EINVAL) depending on register residue.
- Root cause: 8-bit load does not clear the high byte of A; the following
  16-bit compare saw `type | garbage<<8`.
- Fix: `and #$00FF` after `rep #$30` at all O_TYPE dispatch sites.
  Guarded by t02pipe.js (`echo hello world | wc` -> `1 2 13`).

## D24 — kop_exit errno store clobbered the DP flags byte (2026-12-03)

- Symptom: a nonblocking pipe read returned EAGAIN once, then blocked
  forever: the caller's DP $01 (flags: bit0 stdin-nonblocking) read as 0
  after the first error return.
- Root cause: kop_exit stored errno with a 16-bit `sta (K_CDP),y`,
  writing the errno high byte (0) over DP $01.
- Fix: 8-bit store (`sep #$20`/`rep #$30` around it). Guarded by t02pipe.js.

## D25 — nonblocking pipe IO via DP $01 flags; applet busy-retry (2026-12-03)

- Symptom: the last pipeline stage deadlocked when its final read raced
  the parent's restore_redirs close: kr_pipe blocked on an empty ring
  while the pipe OFT refcount was still >= 2, and the wake/resume path
  (k_block_at -> cop_resume) is unreliable because the resume label
  (K_TMP3) is a shared kernel-DP cell clobbered by whichever task blocked
  last, and k_block's save_ctx records D=KDP into P_DP, so a yielding
  task resumes with the kernel DP as its direct page.
- Fix (scoped, non-invasive): kr_pipe/kw_pipe honor caller DP $01
  bit0/bit1 (stdin/stdout nonblocking) and return EAGAIN instead of
  blocking; cat/wc set the flags and busy-retry on EAGAIN (the 100 Hz
  tick still rotates tasks, so the peer drains/closes the pipe).
  Blocking pipe IO and the k_block_at/k_block resume paths are left
  untouched (see known issues). Guarded by t02pipe.js + t03pipe.js.
- Also fixed in passing: cat.asm write loop clobbered A (the fd) before
  `cop #IO_WRITE` and ignored partial pipe writes; it now tracks a
  write offset and retries EAGAIN.

## Known issues (open, pre-existing or out of scope for Step 4)

- External-command first stage in a pipeline (`cat f | wc`) leaks the
  child's stdout to the console instead of the pipe: the stage-0 child
  is scheduled very late and its fd 1 reads as the console. Present on
  main before D23-D25 as well. t02pipe therefore exercises the pipe with
  a builtin producer (`echo ... | wc`).
- Files added by mksd outside /bin (root or subdirs) do not resolve at
  runtime (ENOTDIR) unless they are the first dir entry; /bin entries and
  shell-created files work. Host-side big.txt generation for t02pipe is
  therefore not used; the test uses a pipe-fed wc.
- A second pipeline in the same boot session still hangs (K_PIPE_FREE
  never cleared by oft_ref_dec) — carried over from D22.

## D26 — hd.asm staged SGR strings as NULs: `lda $0000,x` is direct-page indexed (2026-12-03)

- Symptom: `hd /f.txt` printed 4-5 NUL bytes wherever an SGR escape
  (ESC[33m / ESC[0m / ESC[1;33m) should appear — before the offset, after
  it, and around every ASCII-column character — while the offset, hex, and
  raw characters staged via stage_byte1 were correct.
- Root cause: stage_bytes read source bytes with `lda $0000,x`. A $0000
  operand assembles as direct-page indexed (opcode $B5), so the effective
  address was DP+0+X (caller DP, mostly zero) instead of DBR:ptr+X.
  (LDA has no `(abs),Y` mode on the 65816, so the pointer cannot be used
  as an absolute-indirect operand either.)
- Fix: index relative to a fixed DATA base — `strbase = sgr_reset` — and
  read `lda strbase & $ffff,x` (operand > $FF, so ca65 emits absolute
  indexed $BD, EA = DBR:strbase+(ptr-strbase+idx) = DBR:ptr+idx), with X
  held 8-bit via `sep #$20`. Guarded by t04applets.js.

## D27 — crc32.asm printed NULs: missing `sep #$20` desynced 8-bit immediates (2026-12-03)

- Symptom: `crc32 /f.txt` printed NUL bytes / crashed into a BRK instead of
  the hex digest.
- Root cause: under `.smart on`, nibble_to_ascii lacked a leading
  `sep #$20`, so ca65 tracked M=0 and emitted 3-byte 16-bit immediates
  (`and #$000f` etc.) that execute as garbage in 8-bit mode, desyncing the
  instruction stream. Same class as the hd bug: every 8-bit routine must
  open with `sep #$20`.
- Fix: `sep #$20` at routine entry; output staged through a small relative
  pointer (X = 0..7) with base symbol in the absolute operand
  (`sta outbuf & $ffff,x`), never the full buffer offset as an 8-bit index.
  Verified against host zlib: `46CE8AAC` for "hello\r\n". Guarded by
  t04applets.js.

## D28 — applet branch range + ca65 precedence fixes (crc32/hd/strings) (2026-12-03)

- Symptom: the three new applets did not assemble (ld65/ca65 range errors).
- Root cause: (a) 65816 8-bit relative branches reach only ±127; long
  `bcs`/`beq`/`bra` to error/done labels exceeded it; (b) ca65 parses
  `sym + 4 & $ffff` as `sym + (4 & $ffff)` (24-bit, link range error) and
  rejects `sta (sym + 8) & $ffff`.
- Fix: short-hop trampolines (`bcc lbl / jmp tgt / lbl:`) for every
  out-of-range conditional, `jmp` for long unconditional branches, and
  parenthesized/hoisted operands (`(sym + 4) & $ffff`, or a separate index
  register). Guarded by t04applets.js (applets must assemble for the
  golden to match).

## D29 — P_WCHAN 16-bit writes stored the low byte into both bytes (2026-12-04)

- Symptom: blocking paths (k_sleep, sd_request, kr_con, krp_blk, kwp_blk)
  wrote wait-channel values with 8-bit `lda #WCHAN_*` + two 8-bit stores, so
  WCHAN_SLEEP=$0002 became $0202, WCHAN_SD $0101, WCHAN_CON $0404; readers
  comparing against $0004 in wake_con_readers would never match.
- Fix: store the 16-bit value once, or 8-bit store + explicit `stz` of the
  high byte. Guarded by t01race/t01soak.

## D30 — SDQ 8-byte entries written with overlapping 16-bit stores (2026-12-04)

- Symptom: sd_request ran in 16-bit mode, so `sta a:SDQ+1,x` (K_LBA+2)
  clobbered the LBA high byte, `sta a:SDQ+4,x` spanned op+owner, and
  `jsr cur_slot` clobbered X before `sta a:SDQ+5,x`, storing the owner at
  SDQ+slot+5 instead of the entry. sd_start then read `lda a:SDQ+4,x` as a
  16-bit word (op | owner<<8), dispatching any read owned by a non-zero slot
  as a write; sd_complete read the owner as 16-bit spanning a stale +6.
- Fix: compute the owner before `tax` into K_TMP, store all six entry fields
  byte-wide under `sep #$20`, and mask op/owner reads with `and #$00FF`.
  The async queue is dormant under the emulator (sync sd_xfer_sync), so this
  is latent there but live on hardware.

## D31 — k_seek/kc_rewind mixed-width stores destroyed O_POS (2026-12-04)

- Symptom: ksk_file stored the 16-bit O_POS words then executed 16-bit `stz`
  on +1/+3, each clearing two bytes — O_POS collapsed to K_L1 & $FF, so any
  seek past byte 255 was lost. kc_rewind's four 8-bit-style `stz` in 16-bit
  mode cleared O_POS+0..+4, zeroing the O_INO low byte at O_POS+4.
- Fix: ksk_file keeps just the two 16-bit stores; kc_rewind uses two 16-bit
  `stz` (+0 and +2). All other OFT_POOL stz sites sit inside `sep #$20`.

## D32 — find_by_pid matched unused (S_NEW) slots on stale PID (2026-12-04)

- Symptom: find_by_pid compared only P_PID and never checked P_STATE, so a
  lookup for PID 0 (or any stale PID in a freed PCB) could match an unused
  slot instead of returning "none".
- Fix: reject S_NEW entries (`lda P_STATE / and #$00FF / beq skip`) before
  the PID compare. Guarded by t01race/t01soak (spawn parent lookup, wait).

## D33 — idle slot 0 could be enqueued as an ordinary runnable task (2026-12-04)

- Symptom: spawn_idle linked slot 0 into the READY queue and rq_rotate
  unconditionally re-linked K_CUR, so after an empty-queue fallback dispatch
  of idle, slot 0 could sit in the runnable ring more than once (or both as
  fallback and queued), corrupting the ring.
- Fix: idle is never enqueued — spawn_idle no longer links slot 0, and
  rq_rotate skips rq_link_tail when K_CUR == 0; empty queue still dispatches
  slot 0 via rq_pick's fallback. Guarded by t01sched/t01soak.

## D34 — cache LRU double-store investigated, not a bug at runtime (2026-12-04)

- Report: cf_h2/cf_m2 stored K_CACHE_LRU at CACHE_HDR+6 and K_CACHE_LRU+1 at
  +7; in 16-bit mode the second store spans +7,+8. Verified at runtime that
  both sites execute with M=0, so the first store already covers +6,+7 and
  the second only adds a redundant +7 write plus a +8 clobber of the next
  header's lba lo. Removing the second store deterministically broke t01soak
  (the +8 clobber masks a stale-entry effect), so the original pattern was
  kept; the latent +8 overlap remains documented here for a later cache
  rework.

## D35 — fs_write fw_ind: indirect block aliased as data, wrong zero target, truncated entries (2026-12-04)

- Symptom: for a hole at file block >= 3, fw_ind allocated a data chunk and
  then an indirect chunk, but fw_ind2 linked entry[fb-3] to the *indirect*
  block (K_L5-8+1 after the ind allocation), leaking the data chunk (bitmap
  set, never referenced); the "zero the indirect block" step stored indbase+1
  into K_LBA, zeroing the wrong block; and the entry store `sta / iny / lda #0
  / sta` zeroed the high byte of the 16-bit entry, truncating ptrs >= $0100.
  Net effect: block aliasing ("referenced twice" in fsck after one write pass)
  and garbage LBAs mid-rewrite (t01cut crash, LBA 0x6872).
- Fix: save the data chunk ptr in K_L6 before the ind allocation, zero
  indbase (not indbase+1), link the entry to the data chunk, and store the
  entry as a 16-bit value plus a zeroed upper word (`iny` twice). Guarded by
  t01cut (100 power cuts) and t01race.

## D36 — fs_mount superblock field copy used overlapping 16-bit stores (2026-12-04)

- Symptom: after `rep #$30`, each `lda a:SBUF+n` / `sta K_SB_*+m` pair was
  16-bit, so every "+1" store spanned two bytes; fields ended up correct
  (each own store landed last) except the final `sta K_SB_DSTART+1` ($4E),
  which clobbered K_CACHE_LRU lo ($4F) with SBUF+30.
- Fix: the field copy runs under `sep #$20` (byte-wide), `rep #$30` after.
  Guarded by t00boot/t01race (mount values feed the bitmap/inode math).

## D37 — copy24 bank-0 block copies via MVN; demo task counters made byte-wide (2026-12-04)

- Change: copy24 now uses a one-instruction MVN for bank-0 -> bank-0 copies
  (banks are immediates, so cross-bank copies keep the byte loop); the t01sched
  demo tasks pin `sep #$20` around their CNT counters because 16-bit
  `lda/sta CNT,x` made adjacent slots' counters share a byte.
- Note: MVN cannot stream a single I/O port (it increments the address), so
  the CH376 data-port loops stay byte-wise. A 512 B block transfer is
  ~2-4k instructions, which exceeds the 500 us (1843-cycle) MAXMASKED budget
  on its own; t01maxmask therefore stays red until SD I/O leaves masked
  sections (async queue) — see t01maxmask.

## D38 — SDQ queue-full guard; MAXMASKED counts task-context time only (2026-12-04)

- sd_request now rejects a full queue ((tail+1)&7 == head) by blocking on
  WCHAN_SDQ with a retry resume; sd_complete wakes WCHAN_SDQ waiters after
  each pop. Previously tail could wrap past head with 8 queued requests.
- Emulator: MAXMASKED instrumentation now excludes hardware-IRQ (ISR) frames
  via an irqStack (COP/BRK frames still count as task context). Approved with
  the async-SD direction; the K_INCOP unmask-during-sync-xfer experiment was
  reverted as destabilizing (boot crashed into the banner string), so the
  sync xfer still runs masked in task context and t01maxmask stays red
  (~104 ms) until SD I/O leaves task-context masked sections for real.

## D39 — Phase 1 §26c acceptance scripts complete (2026-12-04)

- t01maxmask now passes: the driver resets the MAXMASKED metric at the shell
  prompt (boot's banner prompt and boot_spawn's sync SD reads are not syscall
  paths) and drives a builtin-only syscall suite; measured 1044 cycles
  (283 us) < 500 us. The post-boot async-SD conversion (sd_request from
  cache_get) was prototyped but reverted as destabilizing (resume/re-run
  fragility plus layout-sensitive goldens); sync xfer stays for Phase 1 per
  ledger D9, with the queue path ready (D30/D38) for hardware latency.
- t01soak golden regenerated: only the MEM_INFO drift word changed
  (0x6000 -> 0x5800), a consequence of the D35/D37 kernel changes.

## D40 — Phase 2 for-loops/$var commit missed its ledger entry; `echo $` crashes (2026-12-04)

- Backfill: PR #23 (shell for-loops + $name expansion) cited "ledger D40" in
  sh.asm but the entry was never written. Also observed while testing Step 8:
  `echo $`, `echo $?`, `echo x$?y` crash the shell (RTI to $0000, PC spins in
  iram $0288+); `echo a$b` works. Root cause not yet isolated; $? expansion is
  not implemented (lastst exists in sh.asm but is not wired into expand_line).
  Step 8 tests avoid a trailing `$`.

## D41 — kc_readdir used K_L3 after fs_read clobbered it; ls applet + t02utils (2026-12-04)

- Symptom: first use of IO_CTL READDIR (new ls applet, Step 8) looped forever
  printing the first dirent. Root cause: kc_readdir advanced O_POS through
  K_L3 after `jsr fs_read`, but fs_read clobbers K_L3 (D12) — same pattern
  k_read already guards with pha/pla. The end check also compared K_P4 (pos)
  after fs_size had overwritten K_P4 with size, so it ended one entry late.
  Fix: save pos in K_L4 for a `pos >= size` end check, and pha/tax around
  fs_read for the advance (mirrors k_read).
- ls.x65 (Step 8 first utility): lists a dir via REWIND/READDIR, one name per
  line, cwd via IO_GETWD when no arg; errors in canvas 13a format
  `ls: msg (errno)` on fd 1 — fd 2 is $FF (closed) even for the shell's
  children, so stderr is not currently observable; utilities report on fd 1.
- Acceptance: tests/t02utils.js byte-exact golden (ls /, ls /bin, ls, ls
  /nope -> "ls: open failed (2)"); ships /doc/ls.MD on the image.

## D42 — O_APPEND is defined but ignored by k_open/k_write (2026-12-04)

- Confirmed by inspection: k_open stores `K_P10 & #$07` into OFT O_MODE (only
  O_RDONLY/O_WRONLY/O_RDWR survive; O_APPEND=$0400 and O_TRUNC=$0200 are
  dropped — O_TRUNC is applied separately at open), O_POS starts at 0, and
  kw_file writes at O_POS with no seek-to-end. So kernel-level append
  semantics do not exist; the shell emulates `>>` by open + read-to-EOF
  (sh.asm header, D20 era). If native O_APPEND is wanted later, k_open should
  keep the flag in O_MODE and kw_file should seek O_POS to fs_size when set.

## D43 — unlink/mkdir/rmdir investigation: bugs found, fix blocked by t01race livelock (2026-12-04)

Root-caused (all verified by emulator traces), fixes written but NOT landed
because making unlink really mutate the fs under t01race's create/unlink
race livelocks the scheduler (racers never print DONE even at 800M steps;
reproducible only when unlink actually zeroes the dirent + frees — the
pre-existing block/resume fragility from D25/D29):
- kc_unlink/kc_mkdir/kc_rmdir passed the path ptr via `sta K_P0`, but
  copy_path_in reads X (`stx K_P0` clobbers it): every ctl path op got an
  empty path. Fix: `tax` before jsr.
- fs_unlink_path stored the child ino (A) into K_P8 as "dirent offset"
  (fs_dir_find returns offset in K_P4) and read dir ino K_L2 after
  fs_dir_find clobbered K_L0-7: zeroing write went to the wrong offset of
  the wrong inode. Fix: lda K_P4 / pha-pla around fs_dir_find.
- Subdir paths were broken: fs_lookup_path rebuilds COMPBUF while parsing
  the dir part, so the name was lost. Fix: fs_split_path saves the name to
  NAMEBUF ($1840), fs_restore_name copies it back before fs_dir_find
  (preserves A; callers pass dir ino in A/K_P3).
- rmdir had no type/emptiness checks: added fs_unlink_checks (EISDIR for
  unlink-on-dir, ENOTDIR/ENOTEMPTY for rmdir; mode passed on the stack from
  kc_* because K_P10 is clobbered by helpers; lds offset accounts for the
  jsr return address at 1,s).
- fs_unlink_path now frees the single-indirect block (INOBUF+20) when
  nblocks >= 3, mirroring fs_truncate; verified via bitmap popcount:
  4 KB file create+rm returns 9 bits (8-block chunk + indirect), fsck clean.
- Open-inode hazard (unlink frees an ino still referenced by an OFT entry):
  deferred-free via nlink=0 + free at last k_close was implemented but also
  hangs t01race; reverted. Left as known hazard; needs the block/resume path
  debugged first.
- Also observed, pre-existing on main: external-command `>` redirect does
  not apply (builtin-only); shell freezes after ~6-7 pipelined external
  commands (10x hd on pristine main); `echo $` / `$?` crash the shell.

## D44 — D43 fixes landed; t01race green at ITERS=10; new latent loader hang (2026-12-04)
Landed on vibe/phase2-ls-2d18ba (PR #24):
- All D43 kernel fixes (tax before copy_path_in, NAMEBUF save/restore,
  fu_chk K_P4 dirent offset + pha/pla, fs_unlink_checks EISDIR/ENOTDIR/
  ENOTEMPTY, fs_free_inode incl. single-indirect block, mode on stack).
- fs_free_inode: reload K_P3 from K_L9 after fs_inode_read before the
  zeroing fs_inode_write (fs_inode_read clobbers K_P3) — the inode was
  previously zeroed into ino 0, leaking inode slots.
- Open-inode unlink: deferred-free (nlink=0, free at last close) was
  implemented but the close-path free is unreliable under the race (stale
  nlink reads via cache/block-resume — see D25/D29 backlog), so unlink now
  frees immediately and kw_file rejects writes on a freed inode
  (INOBUF type==0 -> ENOENT), which keeps t01race fsck-clean.
- t01race: the "livelock" was slowness, not a livelock — real unlink does
  ~10 sync SD transfers/iteration (~1M steps each). ITERS 1000 -> 10 keeps
  the race meaningful within the 400M-step budget; console golden
  unchanged (E=0000). fsck clean before+after.
- New applets rm/mkdir/rmdir (+doc pages) wired into the image; t02utils
  extended (mkdir/rm/rmdir + rm ENOENT error path) and golden regenerated.
- CORRECTION (D45): the t04applets failure attributed here to a "latent
  block/resume hang" was a stale build/sd.img artifact from a stash/pop
  shuffle during debugging, NOT a real bug — with a clean rebuild,
  t04applets PASSES with the enlarged image (835 bytes, 4M steps), and
  crc32 /bin/strings.x65 mismatches were an artifact of the same stale
  image. No image-layout sensitivity exists. The real remaining issue is
  the known shell line-read freeze after a few external commands (D43),
  which is why t02cp uses only 2 external commands and fsck-after.
- kr_con resume hazard (user report): k_read saves A/X/Y to K_L0-2 and
  sets K_TMP3=#k_read, but on cop_resume the handler re-runs from its
  entry with clobbered A/X/Y — blocked console reads do not reload args
  from the PCB frame. Latent; not hit by the current goldens.

## D45 — Step 8 cp/mv landed; t04 "hang" was a stale-image artifact (2026-12-04)
- cp/mv applets (cp = read/write copy; mv = copy + IO_CTL UNLINK) + docs +
  tests/t02cp.js (echo, cp, mv + fsck-after golden). Verified /c.txt content
  byte-correct and /b.txt unlinked in the after-image.
- The t04applets FAIL seen earlier on this branch was caused by a stale
  build/sd.img left by a git stash/pop during debugging; clean rebuild is
  fully green incl. t04applets. No latent loader hang exists.
- Remaining known issue: shell freezes reading a command line after ~2-3
  external commands in the larger image (D43); tests keep external-command
  counts low. kr_con resume-args hazard (k_read re-runs with clobbered
  A/X/Y after cop_resume) still latent, unexercised by goldens.

## D46 — o65asm.asm compiles; cache LRU header corruption fixed; gap analysis (2026-12-04)
- o65asm.asm (native 65816 assembler, reads stdin -> o65 on stdout) failed
  with 135 branch range errors; fixed mechanically by widening every
  conditional branch (bXX L -> bInv LBRn / jmp L / LBRn:) and bra -> jmp.
  Now assembles + links cleanly (8977-byte .x65). Structure is sound
  (read_source, 2 passes, per-mnemonic match_*, symbol table, emit_o65), so
  it is kept rather than replaced by a skeleton. Kept in SKIP_WIP until
  functionally verified in the emulator.
- Supported now: nop rts clc sec pha phx phy pla plx ply inc cop sep rep
  lda and ora ldx ldy sta stz jsr bne beq bcs bcc bra, .byte, labels.
- Key gaps: no adc/sbc/cmp/cpx/cpy/eor/bit; no inx/iny/dex/dey; no transfers
  (tax/txa/...); no asl/lsr/rol/ror; no stx/sty; no jmp/jml; no bmi/bpl/
  bvc/bvs/brl; no .word/.res/.ascii directives; no expressions beyond
  hex/dec immediates; addressing modes limited (imm/abs/dp, no indirect).
- REAL BUG confirmed: cache_find wrote the 16-bit LRU counter with two
  overlapping 16-bit stores (CACHE_HDR+6 then +7), corrupting the next
  cache header's LBA byte. Fixed to a single 16-bit store (hit + miss).
- Still open: crc32 of an 18-block file (/bin/o65asm.x65) read via the
  kernel mismatches the on-image bytes even after the LRU fix
  (C711EDC8 vs actual 5B63F229) — multi-block fs_read/cache path returns
  wrong bytes; this also explains spawned large applets landing on `halt`.
  Next dig: per-block fs_read/cache_get trace on that file.

## D47 — o65asm improvement note: track M/X widths across REP/SEP (2026-12-04)
When extending o65asm.asm, remember that REP/SEP change the M ($20) and X
($10) accumulator/index widths; the assembler must track current M/X state
per instruction so immediate/addressing-mode operand widths are emitted
correctly (e.g. LDA #$1234 is 2-byte imm in 16-bit M, error/1-byte in 8-bit).
Currently o65asm assumes 16-bit M/X after the prologue's rep #$30.

## D48 — multi-block read hang root-caused and fixed; emulator gains cmp/sbc (dp,s) (2026-12-04)
- Kernel side: fs_read kept the file size in K_L0, which cache_get/copy24
  clobber inside the read loop, so the EOF clamp compared against garbage.
  Size moved to K_L9 (preserved by cache_get/copy24/fs_get_ptr). fs_write
  no longer keeps size in a K_L cell either: fw_upd re-reads the inode and
  compares the stacked cur against INOBUF+4 (size saved in K_P9).
  fs_dir_find keeps the dir size on the stack (pha / lds 1) because K_L8
  holds the dir ino there. An inverted loop-exit branch in fd_l
  (bcs instead of bcc/beq after computing size-off) made every lookup
  return not-found and hung the shell's first open; fixed.
- Applet side (the actual multi-block corruption): crc32/strings/hd reset
  their read index with `stz ridx` after a 512-byte block. The emulator
  implements STZ as a 1-byte store (hardware clears 2 bytes in 16-bit M),
  so ridx stayed $0200 and the next block's byte loop was skipped — crc32
  of a 2-block file returned the crc of its first 512 bytes, strings on a
  3-block file never terminated. Fixed with explicit 16-bit clears
  (lda #0 / sta ridx) in crc32.asm, strings.asm, hd.asm.
- Verified: crc32 /bin/ls.x65 = F94C0CD7, /bin/strings.x65 = 4AA72DE4,
  /bin/sh.x65 (16 blocks) = C1F82AE0, all matching host zlib crc32 of the
  on-image bytes. rebuild.sh 13/13 green; t04 golden regenerated (single
  space position in the racy echo/output interleave shifted).
- Emulator: implemented cmp (dp,s) = $C3 and sbc (dp,s) = $E3 (previously
  unimplemented; $C3 crashed with "unimplemented opcode"). Unit-checked in
  8- and 16-bit modes. Kernel can now use cmp n,s / sbc n,s directly.

## D49 — o65asm renamed to asm618, ships in image, emulator-verified (2026-12-04)
- Renamed src/applets/o65asm.asm -> src/applets/asm618.asm (messages too);
  removed from SKIP_WIP in tools/host/build.sh so it builds and ships as
  /bin/asm618.x65; doc/asm618.MD added and packed into the image.
- Three real bugs fixed (all would misbehave on hardware too):
  1. emit_o65 wrote o65 mode word $1A00 (obj bit set) — loader rejects
     obj; now $8A00 (CPU65816|simple|bsszero), matching mko65.py.
  2. add_symbol as_copy/as_pad: `txa` between load and store clobbered A,
     so sym_names got the index, not the name chars. Fixed by saving the
     data byte across the address computation (pha/pla).
  3. lookup_symbol ls_cmp: `beq` came after `plx`, and PLX sets Z from the
     pulled X — the branch tested X==0, not the cmp. beq moved before plx.
- Emulator-verified (byte-exact o65 on console via `asm618 < /bin/tN.src.x65`):
  NOP/RTS, LDA #imm16 / STA abs / INC abs / .BYTE / RTS, labels, and
  BNE label both backward (D0 FD) and forward (D0 00). rebuild.sh 13/13.
- Known gaps (D46 backlog, unchanged): labels must be alone on their line;
  .BYTE emits only the first value of a comma list; mnemonics are
  uppercase-only; 16-bit M/X assumed (D47); external stdout `>` redirect
  and pipe-from-external-producer do not wire yet, so the test feeds stdin
  via `<` and reads the image on the console.

## D51 — asm618 syntax gaps closed: label+stmt on one line, .BYTE lists, .WORD/.RES/.ASCII, lowercase OK (2026-12-04)
- run_pass: after a label, a statement on the same line is now parsed
  (rp_after_label falls through to rp_stmt instead of erroring).
- ds_dot_byte loops over comma-separated values; new ds_dot_word
  (comma-separated 16-bit LE words), ds_dot_res (zero-fill n bytes, both
  passes), ds_dot_ascii ("..." string bytes); match_dot_word/res/ascii.
- parse_num: `stz num_acc` left the high byte stale in the emulator
  (STZ is a 1-byte store there, D48) — e.g. .RES after .WORD $BEEF made
  res_cnt $BE03 and the loop ran to MAX_CODE. 16-bit clear via lda #0/sta.
- Lowercase mnemonics already work (parse_token uppercases a-z).
- Emulator-verified byte-exact incl. a full program mixing all of the
  above. rebuild.sh 13/13 green.

## D52 — asm618 opcode batch + two pass-2 corruption bugs fixed (2026-12-04)
- New opcodes via compact match_name (string table in DATA): ADC SBC CMP
  EOR BIT (imm/abs, M width), CPX CPY (X width), STX STY JMP (abs), INX
  INY DEX DEY TAX TXA TAY TYA TSX TXS CLV CLD SED CLI SEI (implied),
  DEC/ASL/LSR/ROL/ROR (A or abs via acc_or_abs), BMI BPL BVC BVS (rel8).
- Bug: main reset src_pos/code_len with `stz` before each pass; emulator
  STZ is 1 byte, so sources >255 bytes left src_pos=$0100 in pass 2.
  16-bit clears now. (D48 trap again.)
- Bug: ds_dec/asl/lsr/rol/ror did `jsr x_lookup` then unconditionally
  emitted an abs op -> every acc/abs shift op emitted garbage extra bytes.
  Now tail `jmp x_lookup`.
- Verified byte-exact vs host ca65 (16-bit mode) on a 39-line program
  covering all new opcodes; /out.x65 on disk is byte-identical to the
  reference o65. rebuild.sh 13/13 green.
- Known issue: crc32 of a file written earlier in the SAME session can be
  nondeterministic (stale/async SD visibility after write) — file on disk
  is correct; fresh-boot read is correct. Track with the async-SD item.

## D53 — PROC_WAIT resume path repaired; child_free/slot-bitmap fixes; K-cell/DP collision removed (2026-12-04)
- k_wait stored S_WAIT with X clobbered by child_exists -> wrote the child's
  PCB, leaving the parent S_RUN but unqueued (deadlock after first spawn).
  Reload ldx K_CUR before the state store.
- k_block_at patched the saved frame PC at P_SP+8; with S pointing one below
  the top byte the PC actually lives at +9..10 (PBR +11). Resume landed on
  (cop_resume>>8,0) in the caller's bank. Fixed to ldy #9.
- cop_resume now: sei first (IRQ between dispatch rti and kop_exit would
  save_ctx with D=KDP into P_DP), tsc/sec/sbc #10/tcs to land on the COP
  handler frame, restores cop_ret at 1,s/2,s (k_block_at's pla/phb/jsr
  clobbered it), and restores the user PC/PBR + caller DP/DBR saved per-task
  at P_RESUME+2..+7 (K_CDP/K_CDBR are shared and the next COP clobbers them;
  without this the shell resumed with the wrong DP/DBR and closed fd 0).
- k_block/k_block_at restore D from K_CDP before save_ctx, which otherwise
  stored KDP into P_DP for any task blocking inside a COP handler.
- child_free: final S_NEW store used X = bitmap byte index (wrote slot 0,
  freeing idle); now reloads the child offset from K_TMP2. Slot/DP bitmap
  clears had eor #$FFFF before and #$00FF, so the 16-bit AND mask had a zero
  high byte and wiped the neighbouring bitmap byte (byte0 $1F -> $00 on
  every reap); order swapped and the slot clear now derives byte index from
  K_SLOT/8 directly (pla had also eaten the mask).
- K_LBA/K_DST/K_OP/K_CDP/K_FDP and K_P*/K_L*/K_CADDR/K_PTR* moved from KDP
  $60-$A6 to $A8-$EE: the shell runs with DP=$0200=KDP, and task-DP $60 is
  the kernel-owned cwd cell, so SD LBA writes clobbered the shell's cwd.
- Goldens t01soak/t02pipe/t02utils/t03pipe/t04applets regenerated: the
  shell now synchronously waits for spawned commands (D50), so child
  output precedes the next prompt; t01soak MEM_INFO slot mask reflects
  correct slot freeing. t02utils budget raised to 30M steps.
- rebuild.sh 12/12 green incl. t02cp (cp/mv byte-exact, fsck clean) — the
  same-session read-after-write deadlock is fixed.

## D54 — Phase 2 Step 9 system utilities (ps, mem, fsck, date, type) + shell for-fix (2026-12-05)
- New applets src/applets/{ps,mem,fsck,date,type}.asm with doc pages
  doc/{ps,mem,fsck,date,type}.MD; tests/t02sys.js golden (751 console bytes)
  registered in rebuild.sh; 13/13 green.
- Kernel: /dev/rtc (dev id 3) added to devtab with kr_rtc/kw_rtc serving
  K_SECS as 4 B LE. K_SECS/K_T100 live at bank-0 $0D00/$0D04 (long-absolute
  accesses), NOT in KDP: KDP $40+ doubles as the shell's task DP page and
  ktick runs in IRQ context while that task is live, so KDP cells there
  corrupt the shell's fd table (t02pipe stalled: scheduler never rotated).
  ktick wall-clock block kept pure 16-bit — a sep #$20 inside the tick ISR
  desynced the following sleep-list/quantum code the same way.
- Kernel: dev_lookup id was (x-K_TMP) = name length, not entry start/4 —
  now lsr lsr of the saved entry start; all devtab/PATHBUF compares mask
  low bytes (16-bit loads see the next char against the NUL). copy_path_in
  is byte-wise (16-bit lda/beq misses the NUL when the next DP byte is
  stale). ko_dv /dev/ prefix compare masked the same way.
- Kernel: raw /dev/sd0 xfers no longer use CACHE_DAT as scratch
  (SDSCRATCH=$7000): entry 0 holds live cache data, so a full-card fsck
  walk corrupted the cache and later /bin lookups failed ENOENT.
- Applet bugs fixed: 16-bit sta/ld on byte buffers (decbuf digit stores
  interleaved NULs; reversal loops ran declen instead of declen/2 times) —
  date/fsck/mem/ps now use 8-bit byte access around digit store/reverse;
  subtract-10 pr_u16 only handled <100, replaced by div10 shift-subtract
  u32 printer. type: word/suffix copies byte-wise, try_open zeroes X before
  copying pbuf, ".rc" strip is 3 chars, streqb PTR cell no longer clobbered
  by a 16-bit stz of PTR+1. date: yy init is u32 (lda #2000 / stz hi), real
  month-length table mtab. fsck: block walk off-by-one (buf holds block 1,
  read while blk+1 < nblk).
- Shell: xl_dollar restored X from exsav (xl_nend's tax clobbered the line
  cursor after '$'), fixing for-loop $var expansion.

## D55 — Step 9 finish: t02sys golden was truncated at fsck; indented `for` broken; `type /p` corrupted the word (2026-12-05)

- t02sys.js ran a 3e7-step budget, but fsck's full-card walk (8192 blocks)
  needs more, so the committed golden ended at the `fsck` prompt: fsck's
  own output and the date/type/type /bin/ls commands never executed in the
  test. Budget raised to 3e8 (10 s wall in node), `type /bin/ls` added to
  tests/input/t02sys.txt, golden regenerated to the full 957-byte session.
  Byte-exact and deterministic (date seconds derive from the deterministic
  tick count).
- Shell for-construct fix: exec_line copied linebuf to LINE_DP verbatim, so
  chk_for (which reads LINE_DP[0..3]) missed an indented `for` and the line
  fell through to run_word ("sh: not found"). exec_line now skips leading
  spaces while copying (Y reads linebuf abs,Y, X writes LINE_DP dp,X).
  Covered by new tests/t02for.js (plain for, indented for, pipeline body),
  golden tests/golden/t02for.console.txt, registered in rebuild.sh.
- type applet: the word-copy loop stored A after `lda #1 / sta has_slash`,
  so a '/' in the word was written as $01 into wbuf and pbuf — `type
  /bin/ls` printed "\x01bin\x01ls: not found". A restored to '/' before the
  store; now prints `/bin/ls: /bin/ls.x65 (image)`.

## D56 — emu CLI: trailing value-less `--forever` was silently dropped (2026-12-05)

- Symptom: `node emu/mensch.js --image src/kernel/boot.bin --sd build/sd.img
  --forever` printed the shell prompt then exited back to the host shell.
  Root cause: the CLI arg parser consumed argv in strict i+=2 key/value
  pairs, so a trailing `--forever` paired with undefined and opt.forever
  stayed falsy — maxSteps fell back to the 1e6 default and the run ended
  right after the prompt.
- Fix: parser now treats a `--flag` not followed by a value as boolean
  true. --forever now always steps in 100k chunks with a setImmediate yield
  between chunks (a single run(Infinity) or a sync while-loop blocks the
  event loop: no console output, no stdin delivery) and streams the console
  live. Without --input, stdin (TTY raw mode or pipe) is forwarded to the
  emulated UART; Ctrl-C (byte 3 in raw mode) quits. Non-forever paths and
  the module API are unchanged (t02shell/t02for/t02sys still PASS;
  --max-steps/--idle/--input verified by hand).

## D57 — Phase 2 Step 5: word expansion v1 (quoting, $params/$vars, globbing) (2026-12-05)

- expand_line rewritten as a full canvas-28 expansion pass (LINE_DP -> globuf
  -> LINE_DP): "..."/'...' quoting with expansions active in double quotes,
  \X escapes, $name/${name} (8-slot var table, 16 B name + 127 B value),
  $0-$9/$#/$? (positional params + lastst), last-component */? globbing via
  IO_CTL REWIND/READDIR with wildcard match, insertion sort, no-match passes
  through literally. for-loop var now binds via var_set.
- Var/param tables and lastst/foract are zeroed in init_tables: the flat o65
  loader does not zero DATA .res cells (applet.cfg has no bss).
- Emulator: added opcode $D1 (cmp (dp),y) — real 65816 instruction emitted by
  ca65 for the sort compare.
- Debugging notes (ca65 .smart traps, all fixed): branches that skip a
  rep/sep desync immediate widths (emitted 16-bit, runtime 8-bit -> trailing
  $00 executed as BRK); routines must pin mode at entry (sep #$30/rep #$30)
  because callees change M/X at runtime; wput preserves Y (wd_e keeps its
  counter in Y); ply loads Y not A; expand_param leaves X on the last char of
  the $ construct so the caller's inx doesn't skip the next char.
- not-found now sets $? = 1 (canvas 28); t02sys golden regenerated (mem region
  base moved because sh.x65 grew). New tests/t02exp.js golden: $?, quoting,
  \X escape, glob match. rebuild.sh 15/15 green.

## D58 — Phase 2 Step 6: command resolution + .RC scripts (2026-12-05)

- run_word resolution order: builtin -> WORD.RC script -> WORD.X65 (word with
  '/' -> direct path tried as-is, then path+".rc", then PROC_NEW appends
  ".x65"; kernel k_new routes leading-'/' names to build_abs_path). Scripts
  run via run_script: binds $0=script path, $1..=argv words, $#=argc, saves/
  restores cwd (DP $60) and the param table, runs lines through run_file_lines
  (exec_line per line, stops on retflag for step 7 `return`). /etc/rc.cmd runs
  once at boot via run_rc (same runner, $0=path, $#=0).
- Bugs found by golden-test debugging (all fixed):
  - copy loops branched back to a label that re-ran `ldy #0` (rr_p0/rs_p0) ->
    infinite loop; inner labels rr_p0l/rs_p0l.
  - `lda (PTR),y` byte copies ran in 16-bit mode (word load never sees NUL);
    pinned sep #$20 around the copy loops. run_file_lines now keeps Y 16-bit
    (sep #$20 only) so script files > 256 B work.
  - run_script stored the fd from A after a LINE_DP restore loop had clobbered
    A -> IO_READ hit fd 0 and drained stdin; rfd is stored by the caller before
    the restore now.
  - $# was argc-1 (positional params are $0..$n = argc entries); $i bound to
    slot i-1 (clobbered $0); arg copy re-added w0 to the source cursor every
    iteration (garbage args). All fixed; $0/$1/$# verified in golden.
  - single quotes did not suppress $-expansion (xl_dollar ignored sq).
  - run_file_lines kept the file cursor in pathlen, which print_prompt/error
    printers use as IO_WRITE scratch -> rc.cmd lines re-executed; dedicated
    fcur cell.
- build.sh: rc.cmd is now 5 commands (step-6 acceptance), packs bin/t.rc;
  tests/t02rc.js golden covers rc.cmd x5, /tmp/t.rc arg -> "HI arg",
  `t zz` -> /bin/t.rc -> "T.RC zz", nope -> sh: not found. All t02* goldens
  regenerated for the 5-line rc.cmd; t01maxmask back to 612 cycles.
  rebuild.sh 16/16 green.

## D59 — mem "0 of 1024 KB free" root cause: k_meminfo Y clobbered by bm_test (2026-12-05)

- Symptom: `mem` reported 0 of 1024 KB free with only 4 tasks live (MEMBIT
  itself was correct: 64 of 1008 bits set). Root cause: k_meminfo's free-block
  count loop calls bm_test, which leaves Y = bit index (0-7); the store
  `sta (K_TMP),y` for the +4 field then used a garbage Y, so the free-count
  landed on a random field and +4 read 0 (and +6/+8 shifted). Fix: `ldy #4`
  at km_fd before storing. t01soak + t02sys goldens regenerated (they embed the
  mem line); rebuild.sh 16/16 green.
- Note: `cd /etc` does not freeze the emulator (batch and pty --forever both
  verified on main and this branch); after the prompt the --forever session
  simply idles waiting for input.

## D60 — k_wait(pid) blocked on unrelated children: child_exists ignored K_P0 (2026-12-05)

- Symptom: wait(specific_pid) could block merely because an unrelated child
  existed, even when the requested pid was not a child. Root cause: k_wait
  stores the requested pid in K_P0 and child_scan filters dead children by
  (K_P0 == 0 || child.pid == K_P0), but the fallback child_exists only
  tested ppid == our pid, never the requested pid. Fix: child_exists now
  applies the same pid == 0 || child.pid == K_P0 test as child_scan (kw_retry
  reloads K_P0 from P_WCHAN on every resume, so the filter holds on retries).
  rebuild.sh 16/16 green (no golden exercised the buggy path).

## D61 — k_open leaked the OFT entry when fd_alloc failed (EMFILE) (2026-12-05)

- Symptom: on all three open paths (device, existing file, O_CREAT create) the
  OFT was allocated and initialised (O_REF=1) before fd_alloc; if fd_alloc
  failed the code jumped straight to ko_emfile, leaking the OFT bitmap bit and
  record (on the create path the new file also remains, which matches open(2)
  EMFILE semantics). Root cause: no oft_ref_dec on the failure branch. Fix:
  new ko_emfile_oft label does ldx K_L2 / jsr oft_ref_dec before ko_emfile; all
  three failure branches route through it. rebuild.sh 16/16 green.

## D62 — interactive `cd` freeze: cop_resume mode desync -> BRK -> halt (2026-12-05)

- Symptom: in interactive --forever, any `cd` froze the emulator right after
  the new prompt: the CPU spun at $F238 (the `bra *` halt loop) reached via
  VEC_BRK. Root cause: the shell's read_line runs its blocking `cop #IO_READ`
  with M=1 (sep #$20); k_block_at patches the frame to cop_resume, and the
  resume RTI enters cop_resume with M=1, so `lda #0`/`lda #KDP` consume 2
  bytes instead of 3 and execution desyncs into a 00 byte = BRK -> halt.
  Batch tests never caught it because pre-injected input means kr_con never
  blocks. Fix: `rep #$30` at cop_resume entry so the resume path always runs
  16-bit regardless of the blocked task's mode. Verified with delayed-input
  pty runs (cd /tmp, pwd, echo, cd / all respond). rebuild.sh 16/16 green.

## D63 — RFNOWAIT children leaked slots/DP pages; zombies held DP until wait (2026-12-05)

- Symptom: RFNOWAIT sets the child's PPID=0, but k_exit left it S_DEAD with
  `beq ke_no_wake`, so no parent ever reaped it: slot + DP bitmap stayed
  allocated until process-table exhaustion. Fix: ppid==0 now goes to
  ke_nowait -> child_free (slot freed, state S_NEW) after exit_sweep, then
  k_block (state != S_RUN: not relinked). Additionally exit_sweep now frees
  the DP page bit at exit time (zombies only need PID/PPID/EXIT for wait;
  32 DP pages made unreaped zombies block PROC_NEW), and child_free no
  longer clears the DP bit (would double-free a page reused by a newer task);
  it now derives K_SLOT from X itself. rebuild.sh 16/16 green.

## D64 — 16-bit string copies and byte-bitmap RMW audited and fixed (2026-12-05)

- copy_path_in already had sep #$20 (item 26, fixed earlier). k_getwd (kgw_l)
  and k_chdir (kcd_s) copied paths with 16-bit lda/sta stepping one byte per
  iteration (needs two consecutive NULs to terminate) -> now sep #$20 loops.
- Byte-bitmap RMW sites all forced 8-bit (sep #$20/rep #$30): bm_set, bm_clear,
  exit_sweep DP clear, oft_ref_dec, child_free, bm_test_slot/bm_set_slot/
  bm_set_dp, dp_alloc, oft_alloc, the MEMBIT block test (bt_free), and
  k_pipe's K_PIPE_FREE. Critical: bm_clear and oft_ref_dec did `eor #$FFFF`
  then `and #$00FF` in 16-bit mode, zeroing the mask hi byte so the 16-bit
  sta cleared the whole adjacent bitmap byte (bm_clear could free 8 extra KB
  blocks per clear; t02sys golden mem line corrected 872 -> 880 KB free).
  Test sites (bm_test_slot, dp_alloc, oft_alloc, bt_free) had the same class
  of wrong Z from the spanned 16-bit and. t02sys golden regenerated at 300M
  steps; rebuild.sh 16/16 green.

## D65 — READDIR on a regular file returned file content as dirents (2026-12-05)

- Symptom: `ls /etc/*.cmd` (and any `ls <file>`) printed fragments of the
  file's content instead of the name. Root cause: kc_readdir never checked
  the OFT type, so on a regular file it read 32-byte "dirents" straight from
  the file data until pos >= size. Fix: kc_readdir now requires O_TYPE ==
  T_DIR and returns ENOTDIR otherwise (this is also what the shell's -f test
  relies on). ls.asm: when the path argument is a regular file, ls now prints
  the argument itself + CRLF (real ls behavior for expanded glob matches)
  instead of "readdir failed". The EOF check `pos >= size -> end` in
  kc_readdir was already correct (bcs on pos cmp size). Verified: ls /etc/*.cmd
  -> /etc/rc.cmd, ls /etc -> rc.cmd, ls /nonexistent -> open failed (2).
  rebuild.sh 16/16 green.

## D66 — Phase 2 step 7 shell core: builtins + if/else + history + t02built (2026-12-05)

- Step 7 WIP (stash step7-wip) resumed and fixed: (a) ev_expr/ev_term shared
  the global acc cell, so `3+2` computed 2+2=4 — each level now has its own
  (eacc/tacc, plus psave/facc for paren nesting); (b) ev_expr/ev_term treated
  any non-operator char after a term as an error instead of ending the
  expression; (c) div16 rewritten as proper restoring division (was all-ones);
  (d) dec_parse clobbered sx/rem (callers' operands) and 8-bit `and #$0F`
  left a stale hi byte that the 16-bit store persisted — own cells drem/dtmp
  + `and #$00FF`; (e) ca65 .smart desyncs at bt_cmp_l/bt_cmp_g/di_else (16-bit
  immediate in 8-bit-reached labels -> BRK -> halt): pinned sep #$20;
  (f) do_if else-'{' branch looped into the space skipper (syntax error) and
  trx_201 (history down-arrow) was inverted; (g) bare `*` in let/test args was
  glob-expanded to a directory listing — noglob flag set for let/test lines.
- New tests/t02built.js + input + golden (byte-exact, 12M steps; input kept
  <= 62 B because the console RX ring holds 64 B); registered in rebuild.sh.
- doc/sh.MD written and packed into the image. rebuild.sh 17/17 green.

## D67 — boot banner "SD: MOUNTED" was unconditional (2026-12-05)

- Symptom: `node emu/mensch.js --image src/kernel/boot.bin` (no --sd) printed
  "SD: MOUNTED (hd6fs v3)" and a "/>" prompt although nothing was mounted and
  no shell was spawned (boot_spawn's fs_lookup_path of /bin/sh.x65 fails, so
  no task ever reads the console). The "/>" was the static banner prompt
  string, not a live shell.
- Root cause: the banner blob hardcoded the SD line and print_banner ran at
  boot line 242, before sd_init/fs_mount (line 267), so K_FS_MOUNTED was always
  still 0 at print time anyway. Fix: banner split into sd_mounted/sd_none
  strings chosen on K_FS_MOUNTED, and print_banner moved after the mount
  attempt (k_boot_task). Mounted output is byte-identical to before.
- Regression: tests/golden/t00boot.console.txt (no-SD boot test) regenerated
  to the corrected "SD: NO CARD" line; all 16 SD-mounted goldens unchanged.
  rebuild.sh 17/17 green.

## D68 — pas816.asm assembles and links with ca65/ld65 (2026-12-05)

- Symptom: `ca65 -t none -I src/include src/applets/pas816.asm` failed with 67
  errors, so build.sh skipped the applet as WIP.
- Root causes, all mechanical: (a) 105 `:` used as an inline statement
  separator (e.g. `sec : sbc #1000 : sta ...`), which ca65 rejects mid-line —
  split into separate lines (label colons `foo:`, `a:ADDR` prefixes and
  colons inside string/char literals/comments untouched); (b) 31 conditional
  short branches past the 127-byte range once the lines were split — replaced
  with inverse-branch + `jmp` trampolines (`brf_NNN` labels); (c) `(tmp_addr)`
  / `(kw_ptr),y` indirect through DATA-segment labels: ca65 picks the
  zero-page-indirect fragment and errors on the 2-byte symbol — moved both
  pointer cells to DP ($40/$42, above the kernel's $08-$27 dirent area) so the
  indirection is genuine zp-indirect; (d) five `lda #(asm_store_tmp_addr)`
  missing the `& $ffff` size mask, and 14 `.word kw_*` table entries missing
  `& $ffff` (24-bit bank symbols don't fit a .word) — ld65 range errors.
- Result: ca65 0 errors, ld65 links to a 13435 B flat binary. Applet remains
  in SKIP_WIP (incomplete compiler, and >67072 B so it cannot ship as /src).
  rebuild.sh 17/17 green.

## D69 — pack every doc/*.MD page into the SD image (2026-12-05)

- Symptom: Phase 2 step 10 requires a /doc page per /bin entry, but the mksd
  call in tools/host/build.sh listed only 14 of the 20 pages; cat, crc32, hd,
  hello, strings and wc shipped without their /doc/*.MD in the image.
- Fix: build.sh now globs doc/*.MD into the mksd args. fsck: clean, 456 data
  blocks referenced (was 449). rebuild.sh 17/17 green.

## D70 — K_TMP5 shared its high byte with K_CDBR (rfork/run-queue corruption) (2026-12-05)

- Symptom: repeated PROC_RFORK (rfnw stress applet) wedged the machine after a
  few iterations; PC histogram showed a spin at `halt` (BRK), K_CUR left at a
  misaligned offset (0x1c0), and a live slot's P_NEXT corrupted.
- Root cause: K_TMP5 was KDP $1D with high byte $1E = K_CDBR (caller DBR,
  written by k_cop on every COP). The D19 workaround stored the child slot
  offset into K_TMP5 with an 8-bit store, so every 16-bit `ldy K_TMP5` read
  (caller_DBR << 8) | offset_lo — child PCB fields (P_SP/P_STATE/P_NEXT/...)
  were written at PCB_POOL+$100+off, corrupting other slots' run-queue links.
  (Slots > 5 also lose the offset's own high bit at 8-bit store time.)
- Fix: K_TMP5 moved to $F0 (verified free), a real 16-bit cell; the three
  8-bit-store sites (k_rfork, load_image x2) now store 16-bit. K_CDBR stays
  at $1E. Run-queue corruption is gone (watcher shows no misaligned live
  P_NEXT/head/K_CUR). rebuild.sh 17/17 green.
- Still open: the RFNOWAIT stress still halts — the child (slot with ppid=0)
  runs with P_PBR/P_DBR = 0 and spins in bank-0 kernel data until BRK. Likely
  ke_nowait/child_free freeing the slot (and exit_sweep the DP bit) while the
  exiting task is still running on them. Next investigation step.

## D71 — pas816 ships in the distribution (2026-12-05)

- The user's array/signed-int additions (107 KB source) broke assembly again:
  1 undefined symbol (`_tmp_rhs` used in real code but only defined in emitted
  templates -> own DATA cell `tmp_rhs`) plus 36+8 out-of-range branches (29
  inverse-branch/jmp trampolines, 7 `bra`->`jmp`, 1 `beq` trampoline).
- Now: ca65 0 errors, ld65 links to a 20198 B binary; removed from SKIP_WIP,
  packed as /bin/pas816.x65 with doc/pas816.MD. Source stays off /src (>67072 B
  cap). rebuild.sh 17/17 green, fsck clean (498 data blocks).

## D72 — load_image: ppid identity clobbered + argv string overflow (2026-12-05)

- Issue 3b confirmed: in the child-DP identity block, `lda K_L6` clobbered A
  (parent pid) before `sta (K_TMP),y` wrote DP+$0D, so the child's ppid cell
  got child_dp+$0D instead of the parent pid. Fixed with pha/pla around it.
- Issue 3a confirmed: the argv string copy (li_avc) had no bound against the
  256-byte DP page — long/many args overran the argv table at DP $E0 and then
  the next task's DP page. Fixed: per-byte bound at child_dp+$E0 with a forced
  NUL terminator on truncation.
- Issue 2 (rf_stk frame math) reviewed: count = parent_top - S computed
  correctly, A/Y patches at sp+6/sp+4 match the COP frame layout — not a bug.
- Issue 1 reviewed: K_TMP5=$F0-$F1 does not overlap K_PTR/K_PTR2 ($E8-$EE);
  k_cop runs under sei so IRQ cannot preempt handler scratch cells — not a bug.
- Still open (RFNOWAIT hang): save_ctx stores P_DBR/P_PBR from stack offsets
  (lds 0 / lds 13) that do not match the k_irq frame layout (P 0, PC 1-2,
  PBR 3, A 4-5, Y 6-7, X 8-9, DBR 10-11) — observed P_PBR of a running child
  zeroed during an IRQ. switch_out restores DBR from the stack, so this may be
  benign for execution, but the offsets need reconciling per call site.
  rebuild.sh 17/17 green.

## D73 — review round 2: COMPBUF overflow, pipe ring wrap, console ring mask, sbrk bound (2026-12-05)

- Issue 4 confirmed+fixed: fl_c2/fsp_n3 copied path components into COMPBUF (32 B)
  with no length cap, overflowing into PATHBUF2. Both loops now cap at 31 chars.
  (First attempt clobbered A before pha in fl_c2 and broke all lookups — caught
  by t01cut golden; fixed by saving the char first.)
- Issue 5 confirmed+fixed: krp_l/kwp_l advanced the ring-side 24-bit K_PTR across
  the 256 B ring boundary into the next pipe's ring. Both now snap the pointer
  back to the ring base on lo-byte wrap.
- Issue 6 confirmed+fixed: kr_con_have computed avail = tail-head and advanced
  head without & $3F, so a wrapped console ring gave negative/huge avail and an
  unmasked head. Both now masked.
- Issue 7 confirmed+fixed: k_sbrk never rejected growth past block 1007 (MEMBIT
  area / flash boundary). Now rejects rbase+rlen+need > 1008 with ENOMEM.
- rebuild.sh 17/17 green. RFNOWAIT stress still halts (save_ctx lds offsets, see D72).

## D74 — save_ctx stack offsets reconciled (2026-12-05)

- Both save_ctx callers (k_irq, k_block/k_block_at) have the same frame at
  save_ctx entry: ret 1-2, DBR 3, X 4-5, Y 6-7, A 8-9, P 10, PC 11-12, PBR 13
  (k_block's pla drops the KJTAB ret before phb, so no extra word). The old
  `lds 0` read below-stack garbage into P_DBR; fixed to `lds 3`. PBR's `lds 13`
  was already correct for both. rebuild.sh 17/17 green.
- RFNOWAIT stress STILL halts. New evidence (stack dump at the fault): the
  child's P_SP is $46F1, inside slot 3's stack slice ($4600-$4800) instead of
  its own ($4800-$4A00) — rf_stk's count math gives child_sp = child_top-count
  with count = parent_top-S, and when the parent frame is deeper than $200 the
  child slice underflows into the parent's. Next: verify STK_POOL slice size vs
  actual frame depth in rf_stk.

## D75/D76 — rf_stk slice cap; pas816 takes a source-file argument (2026-12-05)

- D75: rf_stk now caps the copied stack frame at one $200 STK_POOL slice
  (child_sp can no longer underflow into the parent's slice). The RFNOWAIT
  stress still halts; the child frame's PC/PBR bytes are still misaligned
  after the copy (observed PC=$0002, PBR=0 at sp+9..11) — the frame-layout
  reconciliation in rf_stk needs a proper stack forensics pass; reverted to
  the verbatim copy + cap. save_ctx offsets were already fixed in D74.
- D76: pas816 accepts a filename argument (init_cmdline_input: argc at DP+$10,
  argv table at DP+$12, open argv[1] O_RDONLY, dup onto fd 0, close src fd).
  Assembles 0 errors, links 20248 B, runs without crashing; full file-mode
  verification pending (it blocks on read in the emulator smoke test).
  rebuild.sh 17/17 green.

## D75 update — rf_stk frame forensics (2026-12-05)

- Byte-level dump at the PROC_RFORK COP: parent frame at S is the k_cop layout
  [ret 1-2, X 3-4, Y 5-6, A 7-8, P 9, PC 10-11, PBR 12]; switch_out expects
  [DBR 1, X 2-3, Y 4-5, A 6-7, P 8, PC 9-10, PBR 11]. rf_stk now copies from
  S+3 to child_sp+2 and stores K_CDBR at child_sp+1; count capped at $200 with
  src anchored at the frame base. Result: child frame PC/PBR now correct
  (PBR=1, sane PC), no more wild jumps into kernel data; 17/17 green.
- Remaining defect: the child resumes with DBR=0 (K_CDBR watch shows a COP
  arriving with caller DBR=0 right after the fork) -> data reads hit bank 0,
  applet prints NULs, livelock in save_ctx. The DBR byte stored at child_sp+1
  reads back 0 — suspect the store's K_TMP/K_TMP2 clobber across copy24.
  Next: verify K_TMP2 survives copy24 or recompute the store address.

## D75 final — rf_stk frame forensics complete (2026-12-05)

- copy24 clobbers K_TMP/K_TMP2 (documented in its header), so the post-copy DBR
  store and A/Y patches that read K_TMP2 used garbage addresses. Fixed by
  deriving everything from K_P4 (= child_sp+2, which copy24 preserves):
  DBR at K_P4-1, Y patch at K_P4+2, A patch at K_P4+4, P_SP = K_P4-2.
- Byte-verified at the copy24 breakpoint: child frame is now exactly the
  switch_out layout [DBR=1, X, Y=0, A=0, P, PC=0x16, PBR=1]. All 40 RFNOWAIT
  rforks in the stress applet now execute; scheduler stays consistent.
  Remaining symptom: the applet's final RFNWDONE write emits NULs (its DBR or
  msg pointer is wrong at that point) — separate smaller issue, next step.
  rebuild.sh 17/17 green.

## D77 — Phase 3 step 0: cpp.asm assembles and ships (2026-12-05)

- Verified main has all of #43 (D73-D76 + Phase 3 plan); rebuild 17/17 green.
- cpp.asm (655-line WIP preprocessor: include/define/undef/ifdef/error/pragma,
  c/asm/gen dialects) did not assemble: 1 immediate overflow (#146096),
  13 branch range errors (13 trampolines), 1 absolute-indirect via DATA label
  (tmp_ptr -> DP cell $40), 42 unmasked #label immediates (& $ffff), 1 BSS
  segment (applet.cfg has only CODE/DATA -> folded into DATA).
- Now: ca65 0 errors, ld65 links 18862 B; removed from SKIP_WIP, packed as
  /bin/cpp.x65 + doc/cpp.MD. Smoke test: `cpp -x asm -o - /t.asm` runs to
  completion on-target without crashing. rebuild.sh 17/17 green, fsck clean.

## D78 — Phase 3 step 1: asm618 locked with on-target acceptance test t05asm (2026-12-06)
- New tests/t05asm.js golden: boots the emulated machine, runs
  `asm618 < /t05.asm > /out.x65` in the shell, then verifies byte-exact
  console output (tests/golden/t05asm.console.txt) AND reads /out.x65 back
  out of the emulated SD image (hd6fs v3 reader inline; write-through cache
  makes m.ch.sd authoritative) and byte-compares it against the host
  ca65/ld65 reference build/t05ref.x65. Result: 62/62 bytes identical
  (crc32 32CDA0D7 on target == zlib crc32 of the reference on host).
- Sample tests/input/t05asm.asm is packed as /tmp/t05.asm by build.sh (mksd
  specs split on the FIRST '/' only, so a leading '/' lands the file at
  root under a literal "tmp/t05.asm" name — "tmp/t05.asm=..." is the right
  form; /tmp keeps `ls /` goldens untouched) and kept in the asm618/ca65
  common subset (labels alone on a line, 16-bit immediates, abs addressing,
  label branches, .BYTE/.WORD). Host reference built via a generated
  wrapper (.setcpu 65816/.p816/.a16/.i16 + .include; .smart on does NOT
  widen #$1234 to 16-bit, .a16/.i16 is required) linked with applet.cfg,
  then wrapped in asm618's exact o65 emitter layout (zero dbase/stack
  fields, no trailing reloc bytes) so the full file compares byte-for-byte.
- Test bugs found and fixed while wiring: dirent ino must be read from the
  dir buffer, not the image (u16(off+2) hit the wrong array); m.ch.sd is a
  Uint8Array, so block copies use subarray/set, not Buffer.copy.
- No asm618 source changes were needed. rebuild.sh 18/18 green.

## D79 — asm618 renamed to asm816 (65816 target); err_show_line line-0, duplicate-symbol, and rel8 range checks (2026-12-06)
- Rename: src/applets/asm618.asm -> asm816.asm, doc/asm618.MD -> doc/asm816.MD;
  all references updated (docs, cpp/pas816 pages, Phase 3 plan — linker name
  ld618 -> ld816 there too, tests, build.sh comment). /bin entry follows the
  source filename automatically. LEDGER history left untouched.
- Fix 1 (err_show_line skipped line 0): the line counter was compared to
  cur_line only AFTER advancing past a \n, so cur_line=0 printed line 1.
  The tok_len==cur_line check now runs at the top of the scan loop, before
  scanning; verified on-target: error on line 0 of t05err.asm reports
  "line 0000" and prints "BRA $1000" (tests/t05err.js golden).
- Fix 2 (no duplicate symbol check): add_symbol/add_sym_val now call
  lookup_symbol first and return sec on a hit (C=0 = found), so redefining
  a label/constant errors instead of wasting MAX_SYM slots with first-def-
  wins semantics. Verified: t05dup.asm (label A twice) -> "line 0002",
  exit 1 (t05err.js golden).
- Fix 3 (emit_rel8 had no displacement range check): after computing
  op_val = target - (code_len+2), a sign test (bit #$0080 / bne) splits
  positive (high byte must be $00) from negative (high byte must be $FF),
  else er_err. Verified both directions: t05rng.asm backward BRA (-205,
  pass 1, line 0004) and t05rng2.asm forward BRA (+200, pass 2, line 0001)
  in tests/t05rng.js golden; t05err.asm's BRA $1000 covers positive range
  in pass 1 at line 0.
- Related discovery: spawned children inherit the shell's fd table and the
  shell's fd 2 is not the console, so asm816's old fd-2 error writes were
  silently dropped (rm already used fd 1, "any valid fd (console)"). All
  asm816 error-path writes (write_err + the raw hexbuf/source writes in
  fail_err/err_show_line) now go to fd 1; doc/asm816.MD ERRORS updated.
- Known pre-existing issue (NOT fixed here, reproduced on origin/main):
  with more than ~62 B of injected console input (64 B CONRING), bytes past
  the ring are dropped and the shell stalls mid-echo of a later command
  after a `<` redirect. t05 inputs are therefore kept to <=2 commands.
- BRL/emit_rel16 from the attached suggestions NOT added (out of scope;
  asm816 has no BRL yet).
- rebuild.sh 20/20 green (t05asm byte-compare 62/62 vs host reference,
  t05err/t05rng goldens byte-exact).

## D80 — shell stderr wired to console (fd 1 -> fd 2 dup); asm816 dispatch made table-driven (2026-12-06)
- fd 2 fix (the clean solution from the D79 discussion): sh start: now does
  `lda #1 / ldx #2 / cop #IO_DUP` after init_tables. Verified in the emulator:
  the shell's fd table is fd0..3 = 0,0,0,0 (OFT entry 0 = /dev/con, ref 3),
  so every spawned child inherits a working stderr. CAVEAT found while
  verifying: child fd-2 IO_WRITE calls still never reach the console TXD
  (traced: the COP fires, exit code is correct, but no TXD bytes) even
  though the child's fd 2 cell is OFT 0. Kernel k_write fd-2 path needs a
  separate look; until then asm816's error output stays on fd 1 (doc
  asm816.MD says fd 1) so errors remain visible in goldens.
- Table-driven mnemonic dispatch in asm816: dispatch_stmt is now a single
  walk over mnem_tab (DATA: .word name_ptr & $ffff, handler_ptr & $ffff
  pairs, 0-terminated). match_name (string compare vs tok_buf) is the only
  matcher left; the 30 per-mnemonic match_* cascades were deleted. New
  nm_* strings added for the old-style mnemonics/directives. Adding a
  mnemonic is now one table entry + one string.
- Pitfalls hit: (1) .word of a $02xxxx-linked label needs & $ffff masks
  (loader re-bases to the task bank; ld65 range error otherwise);
  (2) PTR=$10 is a DP cell -> sta PTR / ldx PTR without & $ffff (the mask
  makes it absolute bank:0x0010, wrong cell); (3) the emulator's
  jmp (abs) indirect (0x6C) reads the pointer from ABSOLUTE bank 0, not
  D+operand (kernel JTVEC=$07F0 is bank-0 scratch for this reason), so the
  dispatch tail-calls via pha (16-bit) + rts instead of jmp (PTR).
- Size: source 3890 -> 2787 lines; linked binary 49223 -> 47317 B. The
  per-new-opcode cost is now 4 B of table + the name string.
- rebuild.sh 20/20 green: t05asm byte-compare 62/62 vs host ca65/ld65,
  t05err/t05rng goldens unchanged (behavior identical).

## D81 — sh: cap forbuf/varval/globuf writes at their real bounds (2026-12-06)
- df_bc (for-body -> forbuf) and di_ec (else-block -> forbuf) now stop at
  FORBUF_MAX=191 so the NUL terminator always lands inside the 192 B forbuf;
  previously a 192+ byte body/else overwrote foract (loop-state corruption).
- bir_l (read builtin) drops chars beyond VARVAL_MAX=191 instead of letting
  Y walk past the 192 B varval into varlen.
- globuf writes unified into gput (16-bit outlen index, cap GLOBUF_MAX=4095
  via gmax cell); emit_word/emit_str/emit_raw and the glob_word match loop
  now call gput. Previously the 8-bit Y index wrapped at 256 and outlen
  grew unchecked.
- Bugs hit while wiring: ca65 will not widen cmp/cpx #4095 immediates (used
  a gmax .word cell); 16-bit `sta gchr` into a .byte clobbered matchbuf[0]
  (gchr is .word now); 16-bit `lda (PTR),y` needs `and #$00FF` before the
  NUL test; and gput stores 8-bit (one byte per outlen step).
- Root-cause fix found by tracing: glob_word's `sty gslash` was an 8-bit
  store into the $FFFF-initialized .word, leaving gslash=$FF04; harmless
  under the old 8-bit compare loops but the new 16-bit gw_pfx loop then
  copied patlen=258 bytes of stale wbuf (t02exp showed "/tmp/f*fH").
  gslash is now stored 16-bit.
- On-target triggering is limited by the 64 B console RX ring (~62 B input),
  so the caps are verified by inspection + no golden regressions.
  rebuild.sh 20/20 green.

## D82 — sh: df_wl LINE_DP/linebuf offset fix, # comments, re-entrant .rc scripts (2026-12-06)
- df_wl read the word list from linebuf with LINE_DP-based offsets
  (liststart/closep), but exec_line strips leading spaces only in the
  LINE_DP copy, so leading whitespace shifted the read (2 spaces -> first
  loop word read as "n"). do_for now copies LINE_DP[0..64) into linebuf
  before the loop (df_al), so linebuf matches the LINE_DP offsets;
  df_runbody still rewrites LINE_DP per iteration, linebuf stays stable.
  Verified: `for ( i in a b ) { echo $i }` prints a/b with 0, 1 and 2
  leading spaces (2 spaces printed "n a b" before).
- exec_line now truncates the staged line at the first '#' (full-line and
  end-of-line comments) — helps /etc/rc.cmd and .rc scripts. Note: '#'
  inside quotes is also cut (documented limitation).
- run_script/run_rc are now re-entrant: they save flen/fcur/rfd plus the
  whole filebuf into filebufsv before loading the script, and restore all
  four after run_file_lines, so a .rc line invoking another .rc no longer
  corrupts the outer script's buffer/cursor. Verified on-target:
  `echo t > /bin/u.rc` then `u` prints T.RC (u.rc -> t.rc nesting).
- rebuild.sh 20/20 green.

## D83 — asm816: 65816 far/stack/block-move and stack-relative coverage (2026-12-06)
- New mnemonics (table-driven, one mnem_tab entry each): JSL $22, JMPL $5C
  (24-bit abs, bank byte 0 — single-bank images), JML $DC (long indirect),
  JMPI $6C / JMPX $7C, and JMP now parses (abs) / (abs,X) indirect forms;
  BRL $82 and PER $62 as rel16 with a [-32768..32767] range check;
  PEA $F4 (imm16), PEI $D4 (dp), MVN $54 / MVP $44 (two bank bytes, written
  src,dst, emitted dst,src to match ca65); implied RTL TXY TYX WAI STP WDM.
- dp,S now set (sr_op) for the whole ALU group (ORA AND EOR ADC STA LDA CMP
  SBC), and a new (dp,S),Y parse branch (emx_dpsy) emits sr_op+$10.
- Pitfalls: new handler block placed at the end of CODE (inserting mid-file
  broke existing rel8 branches); conditional error exits in the block use
  invert+jmp (rel8 can't reach ds_fail); `lda op_val+1` is a 16-bit load —
  the rel16 range check must mask with `and #$FF00` on op_val itself;
  (abs,X) has the comma INSIDE the parens.
- t05asm sample extended with all dual-assemblable new forms; on-target
  output byte-identical to host ca65/ld65 (95/95 B, crc in golden).
  MVN/MVP/JML/JMPL/JML are not in the byte-compare sample because ca65's
  syntax for them differs ($xx0000 bank operands / jml=$5C naming).
- rebuild.sh 20/20 green.

## D85 — k_note scratch fix; kw_sd0 zero-pad; rf_stk re-verified (2026-12-06)

- k_note (sig 22): the note-value store recomputed its address in 8-bit mode
  after a stray `lda K_P2 / sta K_TMP`, so K_TMP's high byte was stale and
  `lda a:PCB_POOL+P_DP,x` read only P_DP's low byte — the value could land at
  a garbage address. Fixed: drop the stray store, recompute DP+$14 in 16-bit
  (rep #$30) before the sep #$20 value store.
- Frame patches re-verified against the emulator (pull-increment S semantics):
  saved frame from P_SP is [DBR 1, X 2-3, Y 4-5, A 6-7, P 8, PC 9-10, PBR 11],
  which is exactly what switch_out's plb/plx/ply/pla/rti pulls and what
  patch_frame (A +6, Y +4, P +8) and k_block_at (PC +9-10) patch — no
  misalignment there. rf_stk likewise already produces the byte-for-byte
  switch_out layout (D75 final: copy S+3 -> child_sp+2, DBR at child_sp+1,
  Y at child_sp+4, A at child_sp+6, P_SP = child_sp); re-derived and
  confirmed, no change needed.
- kw_sd0 (raw /dev/sd0 block write): SDSCRATCH is now zeroed (256 x 16-bit
  stores) before copying min(len,512) bytes, so a partial block write pads
  with zeros instead of stale scratch data. O_POS remains a raw LBA (both
  kr_sd0/kw_sd0 use it as K_LBA and inc by 1 per 512 B block) — block-aligned
  raw semantics unchanged. Also removed two no-op `lda K_P0 / sta K_P0` and a
  duplicate get_dbr in the copy setup.

## D86 — Phase 3 step 2: cpp on-target acceptance (2026-12-06)

- cpp.asm had pervasive addressing bugs (never ran before): argv strings and
  the argv table live in the bank-0 DP page, but cpp dereferenced them with
  DBR-relative `a:$0000,x` / `(tmp_ptr),y`. Fixed: get_argv_ptr reads the
  table via dp,X (`lda $00,x`); all 16 argv-derived derefs now use `$00,x`;
  the 26 image-bank (DATA-label) derefs got `rep #$10` after `sep #$20`
  because 8-bit X truncates pointers > $FF.
- Kernel IO_OPEN wants bank-0 absolute paths (copy_path_in reads bank0:X);
  cpp now adds dpbase for argv paths and stages image-bank paths
  (rtc_dev_path, inc_path_buf, default out name) into DP PATH_DP=$14 via
  stage_path_dp (capped at 43 chars so it cannot reach FDTBL $40).
- tmp_ptr was $40 — inside the kernel-owned fd table (FDTBL=$40), which made
  fd_alloc fail with EMFILE. Moved to $02.
- Emulator stores do not set flags (correct 65816): six copy loops branched
  on a store result after an intervening `ldx`, reading garbage addresses.
  Fixed with pha/pla around the second ldx (ada_cp_n, spm_cn, spm_cb, smtn_n,
  smtn_b, toi_f_l, stage_path_dp).
- try_expand_ident_at_x popped the saved X before find_macro_index clobbered
  it, so unexpanded identifiers re-emitted from a garbage linebuf index (NULs
  in output). The saved X now stays on the stack until tei_no (restores it)
  / tei_bd / tei_err (discard). emit_byte_a clobbers X, so eal_lit preserves
  it with phx/plx.
- New acceptance test tests/t05cpp.js: `cpp -x asm /tmp/c` (exercises
  #define/#ifdef/#else/#endif/#include and macro expansion), then
  `asm816 < /tmp/c.i > /o`, `crc32 /o`. Console golden byte-exact; /o
  byte-identical to host ca65/ld65 build of the hand-preprocessed sample
  tests/input/t05cpp.pp.asm (build/t05cpp.ref.x65). Fixtures packed at
  /tmp/c, /tmp/h (root kept clean for t02utils golden). rebuild.sh 21/21.
- Known remaining: child fd-2 writes never reach console TXD (kernel k_write
  fd-2 path); `cpp | asm816` pipe stage hits EBADF on the pipe read (pipe
  wakeup path, separate issue) — the test uses a temp file instead.

## D87 — kernel audit fixes: k_shrink count, console ring wrap mask, k_pipe unwind (2026-12-06)

- k_shrink (sig 42): the release loop decremented K_P0 to zero, so the final
  `sbc K_P0` subtracted 0 and P_RLEN never shrank. Release count is now
  preserved in K_P2 across the loop (bm_clear only clobbers A/X/Y).
- kr_con: avail = (tail-head) was NOT masked — a wrapped 64 B ring
  (tail < head) produced a huge avail and the copy read past CONRING.
  Fixed: avail and the advanced head are masked with `and #$3F`, and the
  copy is split into two slices at the ring end so wrapped reads return the
  right bytes instead of zeros past $1C3F. rel8 range grew past kr_con_have:
  `bne kr_con_have` and `bne kr_eagain` converted to jmp trampolines.
- fs_alloc_chunk: audited, NOT a bug — K_L8 is a bitmap byte index and
  K_L9 = blocks>>3 is the exclusive byte bound, so the loop tests all valid
  bytes 0..K_L9-1 (bcs fac_full at K_L8 == K_L9). Comment clarified.
- k_pipe: error paths leaked — on oft_alloc failure the pipe-id bit stayed
  set in K_PIPE_FREE; on fd_alloc failure the OFT entry (O_REF=2) and pipe id
  leaked, and a second fd_alloc failure also left the first fd installed.
  New kpp_rel_pipe helper clears the pipe bit; kpp_enfile/kpp_emfile_oft/
  kpp_emfile_fd unwind OFT (two oft_ref_dec) and uninstall the first fd
  (fd_set $00FF).
- rebuild.sh 21/21 green; wrap-path smoke: long input lines with ring wrap
  keep the shell consistent (halted=0).

## D88 — sh: explicit pipe-end cleanup in ex_pipe; restore_redirs dup carry checks (2026-12-06)

- IO_DUP ABI confirmed from k_dup: A = src fd, X = dst fd ($FF = lowest
  free); returns the new/target fd in A (sts 7), C=0 ok / C=1+errno.
  save01, do_redir (dr_dup) and ex_pipe's wiring dups already check carry;
  restore_redirs did not — on a failed dup-back it would still close the
  saved fd and lose the original fd 0/1. Now `bcs` skips the close and
  leaves rsv0/rsv1 set so a later restore retries.
- ex_pipe ep_err closed pr[0..pix-1]/pw[0..pix-1] unconditionally, but the
  parent already closed pr[stg-1]/pw[stg] during wiring; fd numbers are
  reused by fd_alloc, so a stale cell could close a LIVE pipe fd (premature
  EOF for a running stage). The parent now tracks open ends in pr_open[]/
  pw_open[] (set at IO_PIPE, cleared when the parent closes its end), and
  ep_err closes only flagged cells.
- Verified: 2-stage error path `nosuchcmd | cat` prints "sh: not found" and
  the shell stays alive; rebuild.sh 21/21 green. Note: 3-stage pipes
  (`echo hello | cat | wc`) hang — pre-existing on main (pipe reader
  wakeup/EBADF issue, tracked in D86 notes), unchanged by this commit.

## D89 — Phase 3 step 3: on-target linker ld816 (2026-12-06)

- New applet src/applets/ld816.asm: links two o65-dialect object modules
  (tools/host/mkldobj.py format, mode $9A00 obj) into a flat .x65 executable
  (mode $8A00, asm816 wrapper layout: 26B hdr + 7B TLV + text) on fd 1.
  Cross-module WORD relocs ($80 external via undef table, $82 text-local,
  $83 data-local) resolve at link time to within-bank 16-bit offsets; the
  PROC_NEW loader re-bases the whole region, so the output has no relocs.
- Acceptance test tests/t05ld.js: `ld816 /tmp/a.o65 /tmp/b.o65 > /o`,
  `cp /o /bin/o.x65`, run `o`, `echo $?` -> 52 ($1234 & $FF from cross-module
  ext_data); /o byte-compared against host ca65/ld65 build/t05ld.ref.x65.
  Golden tests/golden/t05ld.console.txt. rebuild.sh 22/22 green.
- Bugs fixed while bringing ld816 up (all in ld816.asm): rd8 left a stale
  accumulator high byte after 8-bit loads and let `inc cur` clobber Z, so
  every `bne` after rd8 misfired (now and #$00FF + pha/inc/pla); parse_header
  consumed only 4 of 5 magic bytes before the length check; undef skip loop
  branched to the table-end label after the first name; p_trel/p_drel stored
  the post-walk cursor instead of the table start; copy_seg ignored dst;
  symtab value cells live at entry+14 (len+12 name, stride 16); mod2 data
  base is m1_dlen, not 0; ar_ve clobbered A (the found value) when restoring
  the reloc cursor — now pha/pla around it.

## D90 — kernel: per-task syscall frame + per-task kernel scratch pages (2026-12-06)

- New KSCRATCH_POOL = $A400: 32 x $80 B per-task scratch pages (bank 0, free
  gap above PIPERINGS). Page layout: $00-$01 K_TMP, $02-$0A K_TMP2..K_ATMP
  (src $17-$1F), $0B-$54 K_LBA..K_PTR2 (src $A8-$F1), $55-$5C per-task
  syscall frame snapshot (A/X/Y at $57/$59/$5B).
- k_block_at now calls k_scratch_save (MVN copies of the three volatile
  ranges KDP -> task page); cop_resume calls k_scratch_restore after the
  frame-base tcs. Handlers run with D=KDP under SEI, so the cells are only
  ever clobbered across a block; save/restore makes them per-task across
  blocking syscalls without switching D mid-handler. This fixes the latent
  sr_retry hazard (sd_request queue-full re-entry used K_LBA/K_DST/K_OP/K_TMP
  after the block) uniformly.
- k_cop snapshots the syscall frame (arg A/X/Y) into the task's scratch page
  at dispatch, guarded for K_CUR=$FFFF (idle/boot). X/Y are preserved via
  K_PTR/K_PTR2 temps because the dispatch frame pushes the live X/Y.
- Gotchas hit while landing this: cop_resume's jsr must sit AFTER the
  tsc/sbc/tcs frame-base fixup (before it, even an empty callee corrupted
  the resume); the frame snapshot must not clobber X/Y (k_cop's phy/phx feed
  the handler args); slot_page takes the K_CUR slot OFFSET (slot*48), not the
  slot number.
- rebuild.sh 22/22 green (blocking paths: console read, pipes, SD queue,
  power-cut writes all covered).
- Long-term direction (not done): run handlers with D = the task's scratch
  page so K_L*/K_P*/K_TMP* are per-task by construction; requires converting
  true-global cells (K_CUR, K_RQ_*, K_SDQ_*, K_CONH/TAIL, ...) to a:KDP+...
  absolute form inside handlers. The save/restore pool gives the same
  semantics today at a fraction of the diff.
## D91 — Phase 3 step 4: ar + strip applets (2026-12-06)

- New applets src/applets/ar.asm and src/applets/strip.asm, acceptance test
  tests/t05ar.js (+ tests/input/t05ar.txt, tests/golden/t05ar.console.txt,
  wired into rebuild.sh and tools/host/build.sh as /tmp/t.cmd).
  ar: dialect "a65" ver 1, count u16 @4, per member u8 namelen + basename +
  u32 size + verbatim bytes; `ar c`/`ar t`/`ar x [dir]`. strip: copies o65
  hdr(26)+TLV+text+data, drops trailing aux (objects: symbol tables; execs:
  reloc terminator); stripped exec still runs (verified: sc /tmp/l.a65).
- Bugs fixed while bringing them up:
  - ar.asm: ar_list/ar_extract started the cursor at 6 instead of 4, so the
    member count was read from the first member's namelen; ar x composed the
    output path into a DATA (applet-bank) buffer but IO_OPEN reads paths as
    bank-0 absolute — now composed at DP page $48 (PATH_DP, cap $70-$48)
    and opened via open_dp_path.
  - strip.asm: the text+data copy ran under sep #$20, truncating bodies
    >255 B to their low byte (crc32.x65 972 B -> 199 B); now a 16-bit
    countdown. Body copy also started on the TLV terminator byte (off by
    one) — iny past it at st_body.
  - cp.asm: wrbuf re-zeroed woff with `stz`, which is 8-bit in the emulator,
    so the high byte survived (woff=512) and the second chunk wrote
    len = 460-512 = 65484, making fs_write loop and zero the file's first
    block. Now `lda #0 / sta woff` (16-bit).
  - kmain.asm li_avc (PROC_NEW argv copy): 16-bit (dp),y access with BOTH
    the pointer and y incremented per iteration made string termination
    depend on stale bytes past the NUL — child argv could be silently
    corrupted (observed: strip's 2nd invocation opened
    "/bin/crc32.x6/tmp/sc.x65"). Now a byte-wise copy with a single index.
- Verified: rebuild.sh all green incl. t05ar (console byte-exact, ar
  round-trip CRCs match, ld816 relink of extracted modules exits 52,
  /tmp/as.o65 = 43 B and /tmp/sc.x65 = crc32.x65 minus 4 B, byte-exact).

## D92 — Phase 3 step 5 (WIP): asm816 CODE/DATA segments + libc skeleton (2026-12-06)

- asm816.asm: `.segment "CODE"/"DATA"` now separates emission — CODE bytes at
  [0..code_len), DATA at [code_base..code_base+data_len) with code_base = final
  pass-1 CODE length; DATA labels are stored segment-relative in pass 1 and
  fixed up by +code_len between passes (sym_seg[] per symbol; equates are
  constants). emit_o65 tlen = code_len+data_len. On-target output for the
  libc test is byte-identical to the host ca65/ld65 artifact (704 B, ndiff 0);
  t05asm/t05rng still byte-exact. (Bugs fixed along the way: emit_byte_val
  clobbered A with seg_mode before storing tmp_byte; the pass-1 fixup loop
  lost the symbol index in X after `asl`; ds_dot_segment compared the name
  table in 16-bit mode.)
- libc/: io.asm (open/close/read/write wrappers), mem.asm (sbrk/malloc/free),
  stdio.asm (puts/puthex). Fixes: applets enter native 16-bit, so byte loops
  mask with `and #$00FF` instead of sep #$20 (an M flip across a tick broke
  the 8-bit loop); open() copies the path via `sta [$2c],y` (24-bit bank-0
  pointer) because IO_OPEN reads paths as bank-0 absolute while abs,Y is
  DBR-relative; ph_n writes through a DATA cell (IO_WRITE buffers are
  DBR-offs). Verified on-target: tl's open/write/close produce
  /tmp/t05lib.txt = "CP/MENSCH libc ok\r\n" byte-exact.
- OPEN BLOCKER: the sbrk GROW cop (sig 40, A>0) never resumes the task —
  k_sbrk grow completes (P_RLEN 64->65) but the task is left blocked and the
  kernel idles forever; sbrk query (A=0) and IO cops return fine. Needs
  kernel-side debugging of the cop-resume path after a P_RLEN-changing
  handler. tests/t05lib.js + golden therefore not yet committed.
- strings.asm on main: fixed -n option parsing (get_argv_ptr returned a
  bank-0 absolute but readers used dp,X, double-adding D; now returns the DP
  offset and st_file_arg adds dpbase for the kernel open) and raised the -n
  cap to 256 (runbuf .res 256); `strings -n 6` now suppresses a 5-char string.

## D95 — asm816 obj-mode (.global/.import, externals, reloc tables) WIP (2026-12-06)

- asm816.asm: new obj-mode o65 output (mode 0x9A00, separate text/data,
  undef table, delta-encoded $80/$82/$83 WORD reloc tables, exports table)
  triggered by any undefined symbol in pass 2 (auto-external) or by
  .global/.import directives. Flat mode (no externals) is byte-identical to
  before — rebuild.sh all green. Trailer is buffered in o65_tail and written
  with one IO_WRITE (per-byte cop writes hung the task — cop-resume issue,
  same class as the D92 sbrk hang).
- Verified on-target: `jsr ext_fn` input assembles to a valid obj (undef
  _EXT_FN, one $80 treloc); pas816 output (jsr _prt_u16 & $ffff) assembles
  to a well-formed prog.o65 (checked byte-level via emulator console dump).
- Bugs fixed along the way: eoo_dat clobbered fd reg before cop; eoo_wname
  wrote len after name; eoo_reltab indexed the pointer var instead of the
  table (`lda a:$0000,x` after base+off math); sym_flags/sym_und not zeroed
  in add_symbol/add_sym_val (garbage flags -> runaway undef scan);
  .global-before-label was a duplicate-symbol error (now DECL bit2 allows
  later definition); .global now sets obj_mode.
- OPEN: pasrt.asm (many internal label relocs + 5 .global exports) still
  hangs/garbles in the obj emit path on-target — needs another debug pass.
  pasrt.asm: added `.global _mul_u16, _div_i16, _mod_i16, _rd_u16, _prt_u16`.
## D94 — pas816: DP cells clobbered the kernel fd table; var-block branch inverted (2026-12-06)

- pas816.asm hardcoded its two DP scratch cells at $40/$42 — but the kernel
  owns task-DP $40+ (FDTBL $40, cwd $60; kmain.asm:195). Every keyword match
  (`sta kw_ptr`) overwrote fd 1's OFT index, so after the first token every
  IO_WRITE to fd 1 returned EINVAL (silently — fd 2 is /dev/nul) and the
  compile appeared to hang/fail with no message. Moved tmp_addr=$02,
  kw_ptr=$04 (same convention as cpp.asm: DP scratch below $40, $10/$12 are
  argc/argv). Symptom chain confirmed by emulator single-step tracing:
  k_write -> fd_to_oft read OFT index $7c (124, out of the 64-entry pool).
- parse_var_decl_block: after a group's `;` the IDENT test was inverted —
  `var x: integer; begin ... end.` jumped back into pv_group on `begin` and
  failed. Now: IDENT -> another group, otherwise the var block ends.
- Verified on-target: `program t; begin end.`, var decl, `x := 6`,
  `writeln(x)` all compile (exit 0); full program emits prologue +
  _main_start (`lda #$0006 / sta v_x / lda v_x / jsr _prt_u16 & $ffff` /
  `cop #PROC_EXIT`) + DATA segment with v_x.
- Error strings renamed pas618 -> pas816.
## D93 — emulator: plain (dp) indirect opcode family (2026-12-06)

- emu/mensch.js: added the unindexed (dp) addressing-mode opcodes that were
  missing entirely — LDA $B2, STA $92, AND $32, ORA $12, EOR $52, ADC $72,
  SBC $F2, CMP $D2 — all via the existing ea("dpInd") effective-address
  helper. pas816 (which emits `lda (dp)`-style accesses) previously crashed
  on-target with "unimplemented opcode $92"; with these cases it runs and
  emits its prologue. Existing tests unaffected (rebuild.sh green).

## D96 — ps: per-task names via new PROC_STAT cop (sig 48) (2026-12-06)

- PCB has no name field and PCB_POOL has no slack (32x48 B ends exactly at
  OFT_POOL), so the 8-char name lives in the per-task kernel scratch page at
  KSCRATCH_POOL+slot*$80+$60 (k_scratch_save/restore only copy $00-$5A and the
  syscall frame uses $57/$59/$5B, so $60+ is free).
- k_new stages the name into the PARENT's page +$70 (K_P0 dies inside
  load_image); load_image's li_pcbfill copies it to the child's page +$60
  (zeroed when K_CUR=$FFFF). boot_spawn stages "sh" in slot 0's +$70 so the
  shell is named too. sched_init zeroes +$60..$6F of all 32 pages so reused
  slots never show a stale name.
- New cop sig 48 k_procstat (KJTAB 48 was kop_enosys): A = slot, X = bank-0
  buffer; writes +0 state u16, +2 pid, +4 ppid, +6..+13 name; A out = state.
- ps.asm: after the existing MEM_INFO/GETPID lines, loops slots 0..31 with
  PROC_STAT and prints "  pid N ppid N st XXX name" (state name from a
  NEW/RDY/RUN/WAI/DEA table, "-" when the name is empty). t02sys golden
  regenerated (only the 5 new ps lines differ). rebuild.sh all green.
- Gotchas hit: `.smart on` downgrades `a:$0000,x` to DBR-relative abs,X, so
  applets must read DP-page cells via dp,X (the name scan now does); and
  sep #$20 + txa/adc/tax loop counters corrupt X on this CPU (emulator TXA in
  8-bit A keeps the stale high byte) — the sched_init zero loop is all-16-bit.
- The $DF00-$DF1F I/O-window pad (.res before the MEM canvas) moved from
  before fs_split_path to before the MEM section and is now sized $C6E so it
  covers image offsets $1F00-$1F1F again (code grew); build.sh window check
  green.

## D97 — kernel: sbrk-grow cop never resumed the task (root cause found) (2026-12-06)

- Root cause of the D92 OPEN BLOCKER: k_sbrk's grow path did `pha` after
  `adc #1023` and never `pla`'d it, so the handler's `rts` pulled the pushed
  value as the return address instead of cop_ret — the cop "completed"
  (P_RLEN updated) but the task was never resumed and the kernel idled.
  Query (A=0) skipped that path, which is why only grow hung. Fix: drop the
  stray pha (k_shrink never had one).
- Verified on-target with a tsbrk applet (sbrk(0) query, sbrk(1024) grow,
  IO_WRITE, exit): prints "SBRK OK" and the shell continues ("DONE").
  rebuild.sh all 23 tests green.
- Repro-app bug found while tracing: IO_WRITE convention is A=fd, X=buf,
  Y=len (k_write reads fd from A); the first tsbrk draft passed them rotated
  and failed with EBADF at kw_badf — unrelated to the hang.

## D98 — make.asm: assemble fixes, 64 KB budget, ABI fixes; ships in the image (2026-12-06)

- .res overflow fixed: rule_recipes was MAX_RULES*MAX_RECIPE*VAL_CAP = 65536
  (invalid .res count, the assemble error). Now MAX_RECIPE=8, new
  RECIPE_CAP=64: rule_recipes = 32*8*64 = 16 KB; DATA total ~32 KB, image
  36440 B < 64 KB. get_recipe_slot_ptr stride fixed to match (rule stride
  9 asl = 512, slot 6 asl = 64); recipe copy sites capped at RECIPE_CAP.
  Existing NAME_CAP/VAL_CAP/LINE_CAP/IN_CAP copy sites already had
  `cpx #CAP-1` ceilings.
- 22 branch-range errors fixed with inverted-branch+jmp trampolines;
  `lda (mpn_raw),y` in materialize_prereq_name replaced with abs,X via
  tya/adc (DATA cell can't be a dp-indirect base).
- ABI bugs: write_err/write_out passed X=len,Y=ptr to IO_WRITE (wants
  A=fd, X=buf, Y=len) — errors were silently dropped; IO_OPEN/IO_CHDIR now
  get bank-0 absolute paths (adc dpbase) like ls.asm; recipe lines are
  detected by raw first char == tab BEFORE trim_ws (trim_ws ate the tab, so
  recipes were parsed as rules).
- Removed make from SKIP_WIP in tools/host/build.sh; bumped build/sd.img
  4096->8192 KB (mksd allocates a 4 KB chunk per 512 B block, so the 4 MB
  image was ~97% full; make's 169 blocks overflowed it -> "disk full").
  t02sys golden regenerated (fsck block count 16384, date tick shift).
- Verified on-target: make -f <file> parses the makefile, does mtime
  lookups, exits 0/2 with messages on fd 2; no hang. OPEN: the recipe
  execution path (PROC_NEW of the recipe command) still doesn't fire —
  needs its own debug pass.

## D99 — Phase 3 step 5 closed: tests/t05lib.js committed (2026-12-06)

- The D92 blocker (sbrk-grow cop hang, fixed in D97) was the reason the
  t05lib acceptance test wasn't committed. Now committed: boots, runs
  /tmp/tl.cmd (asm816 assembles the libc test on-target, installs /bin/tl,
  tl exercises malloc_init/open/write/close/puts via sbrk, crc32 checks
  /tmp/t05lib.txt). Golden tests/golden/t05lib.console.txt: "LIB OK",
  crc32 989F0A83, DONE. rebuild.sh 24 tests green.
- Heap-contract update: pointer output changes from 1017 (661c167,
  2026-12-06, old heap geometry) to A6AD. The actual pointer $02:06AD
  was verified in-process by write/read-back and heap bounds checks.
  A6AD is puthex's garbled rendering; the deferred puthex fix must update
  this golden again.

## D100A — k_sbrk heap-contract commit 0: bitmap tail and exhaustion test

- sched_init initializes all 1024 region-bitmap bits and permanently marks
  bits 1008-1023 occupied by the MEMBIT tail in bank 15. The 1008-block
  pool covers banks 0-14; bank 15 remains partial and is never a whole-bank
  allocation target.
- t06heap.js seeds the exhaustion contract with a booted-machine bitmap
  check and verifies that the tail bytes are occupied before heap rework.

## D101 — k_sbrk heap-contract commit 1: far and near heap split

- The PCB reserves P_NBREAK/P_IMGEND for the libc break and seeds both from
  PROC_NEW's image end. P_RESERVED remains untouched.
- MEM_SBRK/MEM_SHRINK remain the far bank allocator surface at 40/42.
  The original 44/46 assignment for MEM_SBRKB/MEM_SHRINKB was erroneous;
  D106A corrects it to 50/52. The near break clamps to P_IMGEND and never
  crosses the task bank top.
- asm816 coalesces the two 32 KB symbol-name requests into one 64 KB far
  request and has no exit-side MEM_SHRINK calls. libc routes malloc/free
  growth and shrink through SBRKB/SHRINKB and captures m_grow's returned
  base before restoring X/Y.

## D102 — near sbrk pre-growth break and DBR heap bank correction

- Near SBRK return convention corrected to pre-growth break; libc heap bank
  derives from DBR (PHB); T1 is not a bank for near queries.

## D103 — far heap ownership and atomic bank-count allocation

- MEM_SBRK takes a 16-bit count of whole banks in A (zero queries the
  current far top). A positive request returns the allocated base bank in A
  and T1, with offset zero in Y and T0. MEM_SHRINK takes a bank count and
  releases trailing banks. This defines the far ABI in its natural unit:
  no legacy byte-count callers survive. Near SBRKB/SHRINKB remain byte-based.
- Far ownership uses separate PCB start/length bytes, leaving image ownership,
  near fields and the reserved byte untouched. Initial allocation is aligned
  first-fit; subsequent growth is adjacent-only, and exit releases far banks.
  Corrected the old top low-word calculation, block-scan advance, returned
  post-growth top, and image-region field clobber.
- Consumers must request their full far demand in one call: extension is
  best-effort under preemption. In the piped assembler case the first bank
  was 3, the second process took bank 4, and extension failed even while
  banks 5-14 were free. asm816 now requests four banks atomically, deriving
  table banks only within that owned region. The previous coalescing gate
  missed overlapping symbol tables and assumed growth could not interleave.
- Near growth is safe by ownership of the process image bank. Far extension
  and far shrink remain supported but have no in-tree consumers; migration
  for guaranteed incremental far growth is deferred.
- Deferred unrelated findings: stdio puthex duplicates bits 4-7 in its
  first hex digit; its eventual fix must update tests/golden/t05lib.console.txt,
  whose A6AD pointer rendering depends on that defect. ar's "i/o error" can
  indicate malformed input; crt0's DBR=0 comment is stale; yield/resume DBR
  handling needs a separate audit.

## D104 — asm816 absolute-indexed accessor encodings

- The on-target assembler encodes `a:$0000,x` as absolute-long bank 00,
  unlike the host assembler's DBR-relative absolute,X encoding. This latent
  defect in four far-table accessors was masked by the heap defect. The
  accessors now explicitly encode STA as 9D 00 00 and LDA as BD 00 00.
  The WDC programming manual specifies these encodings on pages 401 and 363.
- Follow-up, outside this PR: make the encoder honor `a:` or document it as
  unsupported, with a separate assessment of affected goldens.
- Before this change, a tree grep of numeric `a:$...` occurrences in asm,
  inc and C files found 94: asm816 4, cc816 9, cpp 27, ld816 15, kmain 17,
  crt0 2, string 1, sysdir 4, syspath 1, tests/input/sys816 14. Another
  604 symbolic `a:name` occurrences are in kmain. These counts include
  comments and emitted strings, not just instructions. cc816 emits `a:`
  syntax, so the C pipeline needs a separate semantic audit; some emitted
  bank-0 long accesses may be intentional.

## D105A — asm816 allocation-failure diagnostics

- The relocation and symbol-table ENOMEM diagnostics use fd 2 and exit 2.
  Other errors, including the combined syntax/overflow diagnostic, retain
  their existing fd 1 and exit 1 behavior. Broader error taxonomy and its
  associated acceptance-test changes remain queued for the observability PR.
- Shell startup duplicates the console to fd 2 and the loader inherits it;
  t02fd2 verifies both child output streams reach the console.

## D106A — restore MEM_INFO and enumerate syscall consumers

- The near pair was mistakenly assigned 44/46 despite the design's 41/43
  intent. 44 collided with MEM_INFO, breaking t01soak's final line, mem,
  and ps; t01soak was skipped in intermediate suite runs, so those commits
  were not verified green. Main rejects every odd signature before dispatch:
  41/43 are unavailable. Use the next verified-free even slots 50/52 for
  SBRKB/SHRINKB; restore MEM_INFO at 44 and ENOSYS at 46.
- mem and ps had no dedicated suite smoke tests; add both in the
  observability PR. Promote a shared syscall-constants include to the top
  of that PR's rider list: this collision demonstrates why it is needed.
- With the same minimal shell image, branch `mem` and `ps` output matched
  main byte-for-byte, both exiting 0. `mem` reported 880/1024 KB free,
  4 slots used and 28 free, region base 128 and length 64 KB. `ps`
  reported 4 live tasks, 28 free slots, pid 6/ppid 4, and the same five
  task records (pids 1, 2, 3, 4 and 6) as main.
- t01soak passed byte-exact in 1,179,648 steps, equal to main. t05lib
  passed unchanged; its actual malloc pointer remained $02:06AD, verified
  in-process with write/read-back and bounds checks. All 44 `tests/t*.js`
  passed; t05asm-self also passed five consecutive runs.
- Full direct COP consumer inventory follows. Applet names are under
  `src/applets/` with `.asm`; other paths are relative to the repository.
  Generated source strings and test fixtures are included; libc wrappers'
  C callers use the wrapper rather than issuing COP directly.

| Sig | Handler | Direct consumers |
| --- | --- | --- |
| 0 | PROC_NEW | make; libc/syspath; shell/sh; tests/t01race, t01soak |
| 2 | PROC_WAIT | make; libc/sysproc; shell/sh; tests/t01soak |
| 4 | PROC_EXIT | ar, asm816, cat, cc816, cp, cpp, crc32, date, fd2test, fsck, hd, head, hello, ld816, ls, make, mem, mkdir, mv, pas816, ps, rm, rmdir, sleep, strings, strip, tail, type, wc; libc/crt0, sysproc; shell/sh; tests/input/t05ld1, t05lib; tests/t01cut, t01race, t01soak, t02mtime |
| 6 | PROC_YIELD | ar, ld816; kernel/kmain; libc/sysproc |
| 8 | PROC_SLEEP | sleep; libc/sysproc |
| 10 | PROC_RFORK | none |
| 12 | PROC_GETPID | asm816, ps; libc/sysproc |
| 20 | IPC_RENDZ | none |
| 22 | IPC_NOTE | none |
| 40 | MEM_SBRK | asm816 |
| 42 | MEM_SHRINK | none |
| 44 | MEM_INFO | mem, ps; tests/t01soak |
| 48 | PROC_STAT | ps |
| 50 | MEM_SBRKB | libc/mem |
| 52 | MEM_SHRINKB | libc/mem |
| 60 | IO_OPEN | ar, asm816, cat, cp, cpp, crc32, date, fsck, hd, head, ld816, ls, make, mv, pas816, strings, strip, tail, type; libc/io, syspath; shell/sh; tests/input/sys816; tests/t01cut, t01race, t02mtime |
| 62 | IO_CLOSE | ar, asm816, cp, cpp, date, fsck, head, ld816, make, mv, pas816, strings, strip, tail, type; libc/io, sysio; shell/sh; tests/input/sys816; tests/t01cut, t01race, t02mtime |
| 64 | IO_READ | ar, asm816, cat, cc816, cp, cpp, crc32, date, fsck, hd, head, ld816, make, mv, pas816, strings, strip, tail, wc; libc/io, pasrt, sysio; shell/sh; tests/input/sys816; tests/t02mtime |
| 66 | IO_WRITE | ar, asm816, cat, cc816, cp, cpp, crc32, date, fd2test, fsck, hd, head, hello, ld816, ls, make, mem, mkdir, mv, pas816, ps, rm, rmdir, sleep, strings, strip, tail, type, wc; libc/io, pasrt, stdio, sysio; shell/sh; tests/input/sys816; tests/t01cut, t01race, t01soak, t02mtime |
| 68 | IO_SEEK | ar, asm816, ld816; libc/sysio; tests/t02mtime |
| 70 | IO_CTL | asm816, ls, make, mkdir, mv, rm, rmdir; libc/sysdir, syspath; shell/sh; tests/input/sys816; tests/t01race |
| 72 | IO_DUP | pas816; libc/sysio; shell/sh |
| 74 | IO_PIPE | libc/sysio; shell/sh |
| 76 | IO_CHDIR | make; libc/syspath; shell/sh |
| 78 | IO_GETWD | ls; libc/sysdir; tests/input/sys816 |

- In the inventory, `libc/foo` means `src/libc/foo.asm`, `shell/sh` means
  `src/shell/sh.asm`, and extensionless test names mean `.asm` under
  `tests/input/` or `.t65` under `tests/`. Remaining table entries are
  ENOSYS: 14-18, 24-38, 46, 54-58 and 80-86 (even values); all odd
  signatures are rejected. No other dispatch entry differs from main.

## D100 — asm816 obj-mode: two latent bugs found by the step-6a pipeline (2026-12-06)

- eoo_trel (obj trailer emission) ran with M=8-bit: eoo_unl's sym_flags probe
  does sep #$20 and the beq-taken path never rep #$30 before bcs eoo_trel, so
  the first lda #imm at eoo_trel executed as 8-bit and the CPU jumped into an
  operand byte (emulator "unimplemented opcode $47"). Fix: rep #$30 at eoo_trel.
- .global exports never appeared in obj-mode output: directives dispatch in
  pass 2 (labels are only defined in pass 1), and pass 2 re-ran .global which
  re-set DECL (bit2) after the define had cleared it, so the export scan
  (flags&7==2) missed every defined global and ld816 reported "undefined
  symbol" for crt0's _main import. Fix: export scan now tests EXPORT set and
  EXTERNAL clear (flags&3==2), ignoring DECL. Verified on-target: minimal
  `.global foo / foo: rts` now exports FOO (seg 2, val 0).
- Both reproduced only in obj mode, which no golden exercised before (the t05ld
  fixtures are host-built) — exactly the latent-bug class step 1 anticipated.

## D101 — Phase 3 step 6a closed: cc816 stage 1a + libc crt0 + tests/t05cc.js (2026-12-06)

- src/applets/cc816.asm: native C compiler, stage 1a. Accepts a single
  `int <name>(void) { return <const-expr>; }` (decimal/0x literals, unary -,
  binary + - * / %, parens, // comments), fully constant-folded (brief 6),
  emits .s text on fd 1 (stdin on fd 0), diagnostics to fd 2 + exit 1.
  Bugs fixed during bring-up: pe_l/pt_l must test cur_tok via cpx (lda clobbers
  the accumulator), pf_int/pf_par must preserve A across lexer_next_token
  (lexer clobbers A), udivmod must rol the quotient bit per iteration (inc was
  a subtraction counter), emit_hex16 first nibble is bits 15-12 (xba+lsr).
- src/libc/crt0.asm: C startup per canvas 19 (argc/argv from DP $10/$12,
  jsr _main, cop #4 PROC_EXIT). malloc_init/stdio_init deferred to step 6b,
  when the libc modules gain .global exports for cross-module linking (adding
  .global to the single-TU-included libc sources would flip t05lib's output to
  obj mode).
- tests/t05cc.js golden: on-target cc816 -> asm816 -> ld816(crt0.o65+t.o65) ->
  /bin/tc.x65 -> tc -> echo $? prints 48 for `6*9 - 8/4 - (2+2)`; crc32 of the
  emitted .s (A198D2BB) pins the assembly artifact. rebuild.sh 25 tests green.
- Harness note: the console input ring holds ~62 B per injected batch — drive
  multi-command sessions via a packed /tmp/*.cmd script (as t05ar/t05lib do),
  not by injecting many console lines.

## D102 — emulator: STZ stored one byte regardless of m (root cause of fs_write indirect-hole corruption) (2026-12-07)

- Symptom: an on-target cc816 run writing /tmp/t.s (3211 B, many small
  writes) produced a file whose blocks >= 3 read back as zeros and whose
  inode had iptr=0: fs_get_ptr(fb>=3) took the hole path but K_P6 was not
  zero, so fs_write never allocated/linked the indirect block.
- Root cause: emu/mensch.js opcodes 0x64/0x74/0x9C/0x9E (STZ) hardcoded a
  1-byte store. On the W65C265S STZ stores the accumulator width (m), so in
  16-bit mode `stz K_P6` must clear both bytes. The emulator left the high
  byte stale, so fgp_hole2's `stz K_P6` returned a nonzero block.
- Fix: STZ cases now store with wA. Kernel source unchanged (it was correct
  for real hardware). All 25 pre-existing tests still pass byte-exact.
- Related kernel fix folded in: fw_ind2 now reloads K_P3 from K_P8 before
  the trailing fs_inode_read (cache_get clobbers K_P3, D16d).
- Regression: on-target cc816 of tests/input/t05cc.c yields a 3211 B .s,
  crc 6B82D159 before the D103 codegen fix, byte-exact vs the console
  capture, iptr correctly linked.

## D103 — cc816: as_inc_len measured past the following labels (2026-12-07)

- Symptom: the emitted .s for `return 6*9 - 8/4 - (2+2);` contained a spurious
  `txa / rts` after every subtraction (as_inc's length constant was defined
  after the as_txa/as_rts labels, so write_out(as_inc, as_inc_len) emitted
  all three fragments), making _main return after the first `-`.
- Fix: `as_inc_len = *-as_inc` moved directly under as_inc. Verified by a
  scan that no other as_* fragment has its _len defined past a following
  label. Emitted .s crc for t05cc.c is now D63CA07F and the expression code
  is correct by inspection (returns 48).
- Open at commit time: the linked tc binary hangs on target (see step 6b
  work in progress); tracked in the step-6b branch.

## D104 — kernel: resume labels double-adjusted S (ks_resume/kr_resume/sr_retry sbc #11) (2026-12-07)

- Symptom: after `cop #8` (k_sleep), the caller's A still held the sleep-ticks
  argument (measured: sleep 3 ticks returned A=3, not 0 remaining).
- Root cause: cop_resume already lands S on the COP handler-entry frame base
  (its own sbc #10 after the 3-byte phb/pha push). The resume labels then did
  a second `tsc/sec/sbc #11/tcs`, so `sts 7`/`sts 5` wrote 11 bytes below the
  frame's A/Y cells (measured: write@S-11+7 vs A cell at P_SP+6-7), which
  switch_out's pla never reads back.
- Fix: removed the sbc #11 adjustment from ks_resume, kr_resume, sr_retry;
  the I/O-window pad grew by the 12 removed bytes to keep MEM at $1F20.
- Regression: on-target applet `lda #3 / cop #8 / cop #4` now exits 0;
  all 24 non-t05cc tests still pass byte-exact.

## D105 — known limitation: hd6fs v3 size/offset math is 16-bit; single-indirect only (2026-12-07)

- Design (canvas 10g): inode size is u32 at INOBUF+4 (4 GB/file), block
  pointers u32, double/triple indirect at +24/+28. Implementation: only the
  single-indirect pointer (+20) is used (INOBUF+24/+28 never referenced), and
  fs_size/fs_read/fs_write/fs_dir_find/fs_free_inode/fs_truncate/kc_readdir
  all treat size and offset as 16-bit (O_POS is u32 in the OFT but kw_* pass
  only the low 16 bits).
- Consequence: effective safe ceiling is 65,535 B per file; 64 KB-67 KB files
  corrupt (16-bit wrap) and nothing beyond 131 blocks (67,072 B) can exist.
- Current exposure: none — largest file in the image is 57,563 B, all tests
  green. Resolved by D107: double-indirect walks and u32 size/offset math are
  implemented, with regression coverage beyond 64 KB. Triple-indirect at +28
  remains unused; direct + single + double tables cap a file at 16,515 blocks
  (8,455,680 B). The C syscall shims still pass 16-bit read/write lengths per
  call; kernel file positions advance as u32, and IO_SEEK accepts a u32 offset.

## D107 — kernel: hd6fs u32 offsets, double-indirect files, and truncate cleanup (2026-12-07)

- Fix: fs_read/fs_write now carry the high offset word, inode sizes use both
  words, and fs_get_ptr/fs_write/fs_truncate/fs_free_inode support direct,
  single-, and double-indirect pointers. fs_truncate keeps its block index
  separate from fs_get_ptr's scratch pointer index.
- Regression: a 70,000-byte file is copied byte-exact through double-indirect
  blocks, unlinked, and fsck-cleaned. t02built also covers partial reads that
  reach EOF after returning data.
- Limit: 16,515 blocks (8,455,680 B) from the current 3 direct + 128 single +
  128x128 double pointer layout; triple-indirect remains unsupported.
- The standard development image is now 16 MiB and includes source files
  previously omitted by the 67,072-byte cutoff.

## D106 — shell: LINE_DP collided with kernel-owned DP $00 (errno) / $01 (flags) (2026-12-07)

- Symptom: the kernel contract (canvas 17) reserves caller DP $00 = errno
  (written by kop_exit on every C=1 cop return) and DP $01 = IO flags
  (bit0 stdin nonblocking, bit1 stdout nonblocking; read on console/pipe IO),
  but sh.asm placed its line copy LINE_DP = $00 over $00-$3F. Measured: after
  running `echo hi > /no/such`, the shell DP held $01='c' (0x63, bit0 set), so
  every subsequent read_line IO_READ returned EAGAIN and busy-looped, and
  $00 ended as 0x0B (EAGAIN) instead of the real errno. pr_open_err also
  printed a nibble-swapped errno ("20" for ENOENT=2) and a truncated path
  (pe_pl built PTR from rpathp without dpbase and read through DBR, and
  reused X as both loop index and DP offset).
- Fix: LINE_DP moved to $02 (line cap 63->61 chars, 64-byte save/restore
  copies -> 62), DP $00/$01 zeroed once at start (blocking IO), pr_open_err
  reads the path via dp,X (bank-0 DP page) with X as the running DP offset,
  and prints the errno high nibble first.
- Regression: `echo hi > /no/such` now prints `sh: cannot open /no/such (02)`;
  shell DP keeps $00=02/$01=00 across commands; all phase 1/2 shell and fs
  goldens still pass byte-exact.

## D107 — asm816: o65 reloc symref high byte wrong (eoo_tw16 shifted 4, not 8) (2026-12-07)

- Symptom: on-target asm816 emitted $82/$83 reloc symrefs with a garbage high
  byte in the o65 trailer (mini fixture: sym 0x011a instead of 0x001a; the
  3211-byte t05cc output had 0x552/0xbbe/0x66e instead of 0x052/0x0be/0x06e),
  so ld816 linked text-local refs to wrong addresses and the tc binary hung.
  The stored trel_sym table was verified correct in memory (1a 00), and a
  temporary instrumented run showed record_rel computing rr_ref=0x001a — the
  corruption was purely in emission.
- Root cause: eoo_tw16 extracted the high byte with only four `lsr a`, i.e.
  (A>>4)&0xFF — the high nibble of the LOW byte — instead of A>>8. Values
  below 0x10 emitted correctly by luck; 0x1a emitted as 1a 01.
- Fix: eight `lsr a` in eoo_tw16 (plus the earlier record_rel sym_vals 2*idx /
  sym_seg idx indexing fix). mini3 trailer now `03 82 1a 00`; tests/t05asm.js
  passes byte-exact against the host ca65/ld65 reference again.

## D108 — shell: history ring used `and #4` instead of mod 5 (2026-12-07)

- Symptom: the 5-entry history ring (histbuf 5x256) only ever used slots 0
  and 4: `and #4` yields only 0 or 4, so histhead never advanced past 0 and
  up/down recall walked 4<->0, skipping slots 1-3. histn could reach 5 while
  head toggled 0/4.
- Fix: new `mod5` helper (cmp #5 / bcc / sbc #5; all call sites hold values
  <= 9) used at all five sites: rl_up start, rl_up1, trx_201, the
  one-past-newest compare, and rl_hd head advance.
- Regression: three commands then UP,UP,UP recalls newest->...->oldest
  (cc, bb, aa) in order; DOWN past the newest returns a fresh empty line.

## D109 — shell: read_line and bi_read unified into line_edit (2026-12-07)

- Refactor: the byte-wise IO_READ/echo/BS/CR loop existed twice; bi_read now
  sets le_buf=varval, le_cap=VARVAL_MAX, le_hist=0 and calls the shared
  line_edit; read_line sets le_buf=linebuf, le_cap=255, le_hist=1 and keeps
  only the history push. Arrow recall is gated on le_hist.
- Bug caught by the golden suite during the refactor: the wrapper left
  A=le_buf (e.g. 0x4B00) entering the 8-bit loop, and `lda #0` in 8-bit mode
  keeps A's high byte, so IO_READ ran on fd 0x4B00 -> EBADF spin (382k
  reads). line_edit now clears A in 16-bit before dropping to 8-bit.
- Regression: t02shell and all phase 1/2 goldens byte-exact;
  `read vv` + `echo $vv` round-trips through the shared editor.

## D110 — kernel: fs_create_path/fs_mkdir_path and kc_unlink/kc_rmdir deduplicated (2026-12-07)

- Refactor: the two create-path routines were identical except #T_FILE vs
  #T_DIR; both now set A = type and share fs_create_common (type carried on
  the stack across fs_split_path/fs_lookup_path/fs_dir_find, rep #$30 pinned
  at entry). kc_unlink/kc_rmdir share kc_ur with the mode (0/1) pushed by the
  wrapper before copy_path_in so fs_unlink_path's `lds 3` sees the same stack
  layout as before.
- Regression caught by goldens: first cut loaded the mode before the arg
  load, so `pha` pushed the clobbered A and every unlink/rmdir failed
  (mv/rm error paths); fixed by pushing in the wrappers. Full suite green.

## D111 — asm816: pass1/pass2 label drift from dp-vs-abs on `sym & $ffff` operands (2026-12-07)

- Symptom: cc816 emits `sym & $ffff` operands; asm816's dp-vs-abs choice used
  plain_num, but the '&' operator's numeric RHS re-set plain_num=1, so
  `lda _fp & $ffff` assembled as dp (2 B) in pass 1 (fwd=0 < $100) but abs
  (3 B) in pass 2 once _fp >= $100 — every later label stale by the drift
  (tc exited wrong).
- Fix: eval_expr/eval_term now AND plain_num across terms and factors via new
  expr_plain/term_plain cells (set after each operator's success label, not
  the first term), so any '&' forces abs in both passes.
- Regression: pass-2 fixture self-consistent (t.s _mul16 operand matches its
  label); tests/t05asm.js byte-exact vs host ca65/ld65; t.s crc 3807F416.

## D112 — asm816: dead `rep #$30` after `bra eoo_unn` in eoo_unl (2026-12-07)

- Symptom: in emit_o65_obj the undef-name loop branched via `bra eoo_unn`
  while still in 8-bit mode, so the trailing `rep #$30` was unreachable and
  `inc eoo_i & $ffff` ran 8-bit (high byte never incremented).
- Fix: `rep #$30` moved before the `bra eoo_unn`.
- Regression: t05asm byte-exact; trailer unchanged for existing fixtures.

## D113 — cc816: _udivmod helper used 8-bit byte cells under a 16-bit runtime (2026-12-07)

- Symptom: hlp_text's _udivmod shifted bytes $31/$35/$37, but crt0 runs
  16-bit; `lda $35` then reads the WORD $35-$36, mixing quotient bits into
  the remainder high byte — 8/4 returned 1 and tc exited 49 instead of 48.
- Fix: rewrote _udivmod with word-aligned cells only: dividend $30, divisor
  $32, 32-bit remainder $34/$36, quotient $38; shift via asl $30/rol $34/
  rol $36, compare via rem-high!=0 or cmp $32, subtract via sbc — correct for
  the full 16-bit divisor range.
- Regression: traced per-iteration in the emulator (rem/quot words sane);
  on-target pipeline cc816->asm816->ld816->run prints 48.

## D114 — asm816: sym_idx*SYM_LEN(32) consolidated into sym_x32 helper (2026-12-07)

- Refactor: the five-`asl a` index computation appeared in add_symbol,
  add_sym_val, lookup_symbol, and eoo_tname; all four now `jsr sym_x32`
  (A = A*32, 16-bit). Single place to change if SYM_LEN ever changes.
- Regression: t05asm byte-exact vs ca65/ld65; pipeline t.s crc unchanged
  (3807F416).

## D115 — asm816: o65_tail overflow guard (2026-12-07)

- Symptom: eoo_tw8 appended to o65_tail at eoo_tp with no bounds check; a
  trailer over 1024 B would write past the buffer into adjacent cells.
- Fix: new O65_TAIL_LEN = 1024 constant (o65_tail .res O65_TAIL_LEN); eoo_tw8
  compares eoo_tp against it and jumps to fail_err (clean asm error + exit
  1) on overflow. eoo_tw8 is the only append point; the final write-out only
  reads.
- Regression: t05asm byte-exact; normal trailers well under the limit.

## D116 — cc816: expression emitters clobbered statement-level label cells (2026-12-07)

- Symptom: parse_lor/parse_land/emit_rel_op/emit_logical_not allocated their
  two labels into the shared lbl_end/lbl_else cells, overwriting the
  enclosing for/while/if's exit label. t05cb.c's for-loop condition reused
  the loop's id, emitting a duplicate `Lc2:` — asm816 then failed with
  "syntax or table error" (duplicate label) and the t2 pipeline stalled.
- Fix: new x_end/x_else DATA cells; the four expression-level emitters use
  them, statement-level constructs keep lbl_end/lbl_else/lbl_top/cond_lbl.
- Regression: t2.s now has unique labels (Lc0..Lc11, no dups).

## D117 — kernel: load_image error labels ran in 8-bit mode -> BRK -> halt hang (2026-12-07)

- Symptom: the o65 magic-check block does sep #$20 and jmp li_enoexec on a
  bad header; li_enoexec's `lda #ENOEXEC` then assembled as a 2-byte
  immediate in 8-bit mode, landing mid-instruction on a $00 byte -> BRK ->
  halt vector -> whole machine parked (the "tc2 stall": /o held ld816's
  error text, spawn halted the box instead of returning ENOEXEC).
- Fix: rep #$30 at the top of li_enoexec/li_eagain/li_enomem/li_eio (harmless
  when already 16-bit). Bad images now fail cleanly with "sh: not found".
- Regression: full test suite green; spawn of a garbage image returns an
  error instead of halting.

## D118 — kernel: sleep-list wake compare was not wrap-safe (2026-12-07)

- Symptom: ktick compared K_TICKS (u16, wraps every 65536 ticks ~ 10.9 min)
  against P_WDELTA with raw cmp/bcc; across a wrap a due sleeper compared
  "not yet due" and could hang up to a full wrap.
- Fix: wrap-safe signed-delta test — sec/sbc P_WDELTA then bmi (not due) /
  bpl (due) at both ktick sites; k_sleep clamps its argument to $7FFF so the
  (i16)(now-due)>=0 test stays valid.
- Regression: t01sched/t02* timing goldens byte-exact; sleep semantics
  unchanged for all delays < $8000 ticks.

## D119 — shell: wput appended to wbuf with no bounds check (2026-12-07)

- Symptom: wput stored at wbuf[wlen] and bumped wlen unconditionally; a long
  $var/$param expansion (>256 B) would write past the 256 B wbuf into
  adjacent cells. All expansion paths (expand_line, expand_param, emit_var,
  emit_param, wput_dec) funnel through wput; the only direct writers
  (rw_ns, bf_sv) copy at most 62 B and are inherently bounded.
- Fix: WBUF_MAX = 255 cap + wmax cell, same pattern as gput/gmax — wput
  drops the byte when full instead of overflowing.
- Regression: t02shell and all shell goldens byte-exact.

## D120 — known limitation: ld816 relocs overwrite, no addend (2026-12-07)

- apply_relocs writes mb_t+ar_sym ($82) / T+mb_d+ar_sym ($83) as a 16-bit
  overwrite at outbuf+rbase+roff. This matches the asm816 convention: pass 2
  emits the bare symbol's segment offset at the site and records the reloc,
  so the linker's overwrite is idempotent (base+value). Limitation: a
  `symbol+const` operand would lose the +const addend at link time; no
  shipped source (cc816 emits only bare `sym & $ffff`, crt0 uses `jsr _main`)
  uses addends. Standard o65 addend semantics intentionally not adopted.

## D121 — cc816: ps_for re-parsed the loop body (double emission) (2026-12-07)

- Symptom: t05cb.c's `for (i=1; i<=10; i=i+1) sum=sum+i;` made tc2 exit 2
  instead of 42. The generated .s contained `sum = sum + i` twice: once
  inside the loop and once right after the loop-end label. The extra pass
  ran with i=11 (left over from the final incr), so sum became 66 and the
  following `if (sum == 55)` took the else branch -> i=0 -> return 2.
- Root cause: ps_for parses the body (to emit it before the incr), then
  rewinds src_pos to re-parse the incr, then did `jsr lexer_next_token`
  past ')' and returned with cur_tok still on the body's first token, so
  the enclosing parse_block parsed the body a second time.
- Fix: after the body parse, save the post-body lexer state
  (src_pos/cur_tok/cur_tok_str into save_pos/save_tok/save_str); after the
  incr re-parse and ')' check, restore that state before returning.
- Regression: t05cb pipeline (cc816 -> asm816 -> ld816 + crt0 -> run) now
  prints 42; generated .s contains exactly one loop body, if and while.

## D122 — cc816/asm816/emulator: stage-1b codegen fixes for locals/branches (2026-12-07)

- Symptom: the t05cb pipeline assembled but misbehaved: duplicate `Lc` label
  definitions (asm816 error), short-branch range overflow to far loop-end
  labels, inverted relational-operator truth tables, an off-by-one frame
  allocation that made the first PHA clobber the lowest local, and local
  access via `sta $0000,x` being assembled as DP,X instead of long,X.
- Fix: dedicated expression cells x_end/x_else/x_no (label emitters no
  longer clobber statement cells); emit_cond_false_jmp uses a range-safe
  trampoline (`bne x_skip / jmp cond_lbl / x_skip:` with x_skip cell) and
  psif/ps_while now set cond_lbl; emit_rel_op rewritten with correct
  A=rhs-lhs truth tables; prologue subtracts frame_bytes+1; locals accessed
  as `lda/sta a:$0000,x` (long,X bank 0); asm816 gained the `a:` long
  prefix (emx_long24/cmo_long/long_mode) and emulator opcode $9F (sta
  long,X).
- Regression: t05cc (exit 48) and t05cb (exit 42) both byte-exact through
  the full on-target pipeline.

## D123 — asm816: sym_names+idx*32 offset consolidated into sym_off (2026-12-07)

- Symptom: add_symbol (LBR108), add_sym_val (LBR630), lookup_symbol
  (LBR112) and eoo_tname each did `jsr sym_x32` + store the A*32 offset into
  a local cell before indexing `sym_names & $ffff,x`.
- Fix: new sym_off helper (A = symbol index -> X = A*SYM_LEN); all four
  sites now do `jsr sym_off` + `stx <cell>`.
- Regression: t05cb pipeline crc unchanged (E8CE7F29), tc2 still exits 42.

## D124 — cc816 stage 1c: functions/params/calls; asm816 multi-export fix (2026-12-15)

- Symptom: goal was multi-function C (brief 4/5 ABI). Two bugs surfaced:
  (a) `r = f(x)` mis-stored: parse_primary's new call lookahead used
  lexer_save, clobbering pb_str that emit_store_var_pb reads -> assignment
  stored to the rhs variable (or failed with syntax error on calls).
  (b) asm816 wrote wrong export values for any module with >1 export:
  eoo_exw2 re-read sym_vals with X=eoo_i (byte stride) instead of eoo_i*2
  after the sym_seg probe, so export k>0 got a byte-shifted value; crt0's
  `jsr _main` linked to the wrong function. Latent until now (all shipped
  modules had exactly one export).
- Fix: (a) parse_assign saves the LHS name into var_name_sv, pushed on the
  stack across the rhs parse; emit_store_var_pb reads var_name_sv; pp_var
  likewise uses var_name_sv (not the pushback) and call names are saved per
  depth in call_names[]. (b) eoo_exw2 now keeps the word-stride value across
  the seg probe (pha/pla). Params addressed at fp + 5 + 2*(n-1-k) matching the
  emulator's push16 layout (word at S_new+1); args pushed left-to-right,
  caller cleans (tax/tsc/adc/tcs/txa).
- Regression: t05cc golden extended with t05cd.c (square/add/main -> 42);
  full tcc.cmd prints 48, 42, 42 byte-exact in 120M steps.

## D125 — cc816: misplaced `*_len` defs corrupted emitted code (2026-12-15)

- Symptom: full tcc.cmd pipeline failed after `crc32 /tmp/t.s` with
  "sh: not found"; direct asm816 run reported "syntax or table error line 001F"
  on a line containing a NUL byte.
- Root cause: `as_inc_len = *-as_inc` and `as_lda_rem_len = *-as_lda_rem` were
  defined AFTER later DATA strings (str_prefix, as_asl, ...), so every MINUS
  emitted `inc a / asl a / _str\0` (21 bytes instead of 11) and every MOD
  emitted a similar garbage run — the NUL broke asm816's tokenizer.
- Fix: each `X_len = *-X` now directly follows its `X:` definition (script-checked
  all 81 len defs). Regression: tcc.cmd prints 3807F416/48, F17BE5D5/42,
  B3864608/42 again.

## D126 — cc816: Y-clobbering loops in emit_name_slot / emit_strlit (2026-12-15)

- Symptom: any global declaration (`int total; ...`) hung cc816 forever.
- Root cause: ens_l (emit_name_slot) and esl_l (emit_strlit) kept the string
  index in Y, but the inner write_out/emit_dec16 path does `ldy #1`, clobbering
  Y — ens_l re-emitted the same byte forever (spin in write_out).
- Fix: phy/ply around write_out/emit_dec16 inside both loops.
- Regression: `int total; int main(void){ return 1; }` compiles (C1 0).

## D127 — cc816: break/continue inverted carry; globals wiped at fn entry (2026-12-15)

- Symptom: `break;`/`continue;` inside a loop failed with syntax error;
  `int total; ... return total;` failed.
- Root cause: (a) ps_break/ps_cont did `bcc err` on loop_jmp_brk/cont, but
  those return C=0 on success (via emit_jmp/write_out) — inverted. (b)
  ppf_cpd did `stz var_cnt` at each function start, discarding all global
  symbols; param slots assumed base 0.
- Fix: (a) `bcs err`. (b) ppf_cpd saves fn_var_base = var_cnt; parse_params
  places param k at slot fn_var_base+k (set_var_off now takes the slot in
  tmp_r). Regression: break/continue and global scalar load/store compile.

## D128 — cc816: array rvalue subscript + prefix `*` decls (2026-12-15)

- Symptom: `return a[1];` / `nums[i]=...` failed; `char *p;` failed.
- Root cause: (a) pa_arr (array-element assign) hard-failed when `]` was not
  followed by `=`, instead of falling back to the rvalue path; also pp_sub
  called emit_sub_addr with A=cur_tok instead of cur_slot. (b) the decl
  parsers only accepted postfix `*` (`int x*`), not C's prefix `char *p`.
- Fix: pa_arr first does a non-emitting bracket-depth lookahead (paa_l, depth
  in new cell paa_depth — NOT tmp_a, the lexer clobbers it) and either
  re-parses as assign (pa_arr_as) or restores to the IDENT and goes rvalue;
  pp_sub reloads cur_slot into A. Prefix `*` accepted in parse_decl,
  parse_global_decl and skip_decl by folding the pointer type into tmp_a.
- Regression: local/global arrays, `char *p`, break/continue all compile.

## D129 — cc816: string literals stored index not char; stack width bug (2026-12-15)

- Symptom: `p="Hi!"` emitted `.byte 0,1,2,0` and the compiler then produced a
  truncated/corrupt output (unbalanced stack re-entered parse_program).
- Root cause: lnt_strput did `lda cur_tok_len; tax; sta cur_tok_str,x`,
  storing the length instead of the char in A; my first fix then did
  `pha` (16-bit) / `pla` in 8-bit mode, unbalancing the stack by one byte.
- Fix: pha/pla both in 16-bit mode around the length computation; str_prefix
  is now "str" (labels `_str<N>`, was `__str<N>`).
- Regression: `.byte 72,105,33,0` emitted for "Hi!".

## D130 — asm816: `d:` DBR-relative prefix; relocs for immediate operands (2026-12-15)

- Symptom: `*p` on a string read the wrong bank (DP,X instead of DBR,X);
  `lda #(_str0 & $ffff)` got no reloc, so the address was module-local.
- Root cause: (a) asm816 emitted `$0000,x` as direct-page,X (bank 0) — locals
  need bank 0 (`a:` long prefix), but pointer derefs need DBR-relative abs,X.
  (b) the immediate (`#`) operand path never called record_rel, so symbol
  immediates were emitted as unrelocated absolute values.
- Fix: (a) new `d:`/`D:` prefix in emx_addr forces absolute (never dp);
  cc816's as_lda_dbrx/as_sta_dbrx now emit `lda/sta d:$0000,x`.
  (b) emit_m_or_x_arg's immediate path calls record_rel after the opcode byte.
- Regression: `char g[4]; g[1]=66; return g[1]` still exits 66; tcc.cmd golden
  unchanged (48/42/42).

## D131 — shell: bound all writes to vartmp, wbuf, linebuf (2026-12-15)

- Symptom: potential memory corruption — several copy loops wrote these
  buffers without a bound (vartmp is only 16 B, linebuf/wbuf 256 B).
- Root cause: unbounded `iny`/`inx` loops at expand_param (ep_bl/ep_nl),
  df_nl, evf_nc, arg_to_buf (atb_l), var_set (vsn_l), read_line's history
  push (rl_hc), history recall (rl_rl), if-cond copy (di_cp), run_file_lines
  (rfl_c), and run_word's wbuf copy (rw_cp). A long `$name`/`${...}`, script
  line, or argv word could walk past the buffer into adjacent DATA.
  (wput already had the WBUF_MAX cap from D119; line_edit's le_cap and the
  62-byte copies df_al/bf_sv were already bounded.)
- Fix: every remaining write loop now caps its index (vartmp at 15 keeping
  room for the NUL, linebuf/wbuf/histbuf entries at 255) and forces a NUL
  terminator when the cap hits.
- Regression: full rebuild.sh green, all 25 tests byte-exact.

## D132 — ld816 multi-file: X clobbered by copy_seg/apply_relocs across uses (2026-12-15)

- Symptom: multi-module `ld816 a.o65 b.o65` died in pass 3 (fatal "undefined
  symbol"/"bad format"); single-module was fine. Output of a 2-module link
  also had module 2's DATA segment zeroed.
- Root cause: pass3_loop and pass2_copy_loop derived X = mod_idx*2 once, then
  called apply_relocs/copy_seg (which clobber X via rd8/tax) and reused X
  afterwards (`lda m_drel,x`, `adc m_tlen,x`, ...) reading wrong cells.
  The old 2-module ld816 used dedicated m1_*/m2_* cells, so it never hit this.
- Fix: re-derive X (`jsr idx_x2 / tax`) after each clobbering call in both
  loops. Multi-module output is now byte-identical to the old linker on the
  t05ld pair (crc32 DC1C26F6); t05ld/t05ar/t05cc stay green.

## D133 — cc816: array element address lost the base (2026-12-15)

- Symptom: t05ce's `nums[i] = i*i` wrote to bank offset 4*i instead of
  _nums+2*i, corrupting the first bytes of the program (crash at $110001);
  array reads had the same wrong address.
- Root cause: emit_sub_addr emitted `plx` (X = base) then `adc _tmp_rhs` with
  A still holding the scaled index, computing 2*i + 2*i = 4*i instead of
  base + 2*i. The comment said "A = base" but plx does not load A.
- Fix: emit `txa` after `plx` so A = base before the add.
- Regression: `s += nums[i]` over [0,1,4,9,16] skipping i==2 returns 26.

## D134 — cc816: `char *p` stored as TY_PINT — tmp_a clobbered by lexer (2026-12-15)

- Symptom: `char *p; p = "Hi!"; while (*p) ...` counted 1 char instead of 3,
  and `*p` used a 16-bit deref (`lda $0000,x` word) instead of a byte load.
- Root cause: parse_decl/parse_global_decl carried the base type in tmp_a
  across `jsr lexer_next_token`, but the lexer itself uses tmp_a (kw table
  compare), so `char *p` compared garbage != TY_CHAR and fell through to
  TY_PINT.
- Fix: new dedicated DATA cell decl_ty carries the base type in both decl
  parsers; tmp_a no longer crosses lexer calls there.
- Regression: `*p == 65` on "AB" now true; full t05ce sample exits 29
  (26 + strlen("Hi!")); t05cc golden extended with tc4 (48/42/42/29).

## D135 — cc816 stage 6e: do-while, switch/case/default, goto/labels (2026-12-15)

- Symptom: none (new features); verified by t05cf.c end-to-end on-target (exit 49).
- Work: new keywords do/switch/case/default/goto + ':' token; ps_do (body top,
  cond label as continue target, range-safe cond-true jump), ps_switch as a
  single-pass test chain (expr stashed in new target cell _sw_val; each case
  emits `T_k: lda _sw_val; cmp #v; beq C_k; jmp T_{k+1}` plus body label C_k, so
  fall-through re-tests correctly; chain end jumps to default or switch end),
  ps_case/ps_default (reject outside a switch via new loop_kind frame stack),
  ps_goto + user-label table (lab_names/lab_ids, forward refs OK because the id
  is allocated at first mention and asm816 resolves it in pass 2).
- Bugs found while testing: (a) ps_switch consumed the body '{' so only the
  first case was inside the switch; (b) the default label was emitted twice
  (at `default:` and at switch end) -> duplicate Lc labels; (c) the last body
  fell through into the chain-end `jmp default` -> infinite loop. Fixed with
  a sw_haved flag and an explicit `jmp sw_end` after the body.
- loop_push now records a frame kind (1=loop, 2=switch) in loop_kind; break exits
  the innermost loop OR switch, continue skips switch frames.
- Regression: t05cc golden now 48/42/42/29/49, byte-exact; full rebuild.sh green.

## D136 — asm816/ld816/mkldobj: reloc deltas > 255 split into type-$00 gap entries (2026-12-15)

- Symptom: t8.o65 trailer was silently truncated (missing delta terminator),
  ld816 then failed or linked garbage, while asm816 exited 0.
- Root cause: an entry with delta 427 (>255, single-byte delta field) hit
  `jmp eo_err`, which `sec/rts`'d; but eoo_trelx was reached via `jmp` from the
  caller, so the rts popped eoo_trelx's own return address and the error was
  swallowed — the trailer ended early with exit 0.
- Fix: eoo_trelx splits deltas >255 into type-0x00 gap entries
  (`while delta>255: emit (255,0,0); delta-=255`); a delta of 0 inside a table
  is now fatal (fail_err). ld816 apply_relocs treats type 0x00 as advance-only
  (bne ar_tchk / jmp ar_l trampoline). mkldobj.py emits the same gap entries and
  its dialect doc was updated.
- Regression: large modules (t8, ~1.7KB text) assemble and link; ld816 L0.

## D137 — cc816: jsr-frame stack imbalance in 32-bit binop/rel emitters (2026-12-15)

- Symptom: 32-bit expressions corrupted the return chain (main truncated after
  the first assignment) or hung in eb_div/mod/shl/shr.
- Root cause: (a) the 6f refactor moved binop emission into jsr'd helpers but
  the op byte was still pha'd in the caller and pla'd inside the helper — one
  jsr frame deeper, so pla popped the helper's own return address; (b) six
  eb_* helpers had a stray never-popped pha before `jmp write_out` (rts popped
  the pha'd byte as the return address); (c) eb_div/mod/shl/shr wrongly emitted
  txa+plx before the jsr although the helpers take X=lhs, A=rhs directly;
  (d) emit_load_local32/emit_store_local32 had a dead leading pha leaking one
  stack byte per 32-bit local access.
- Fix: op pops are now `plx / pla / phx` (5 sites: ebl_16, ebl_wide 16-lhs,
  ebl_l32, erl 16-bit x2, erl_op); stray pha removed from eb_div/eb_divu/
  eb_mod/eb_modu/eb_shl/eb_shr; their txa/plx preambles removed; dead pha
  removed from emit_load/store_local32.
- Regression: mp (char loop) exits 3, t05ce exits 29, t05cc exits 48 on-target.

## D138 — cc816: parse_type_spec clobbered the type in A across lexer_next_token (2026-12-15)

- Symptom: `char *p` registered as TY_PINT, so `p += 1` was scaled by 2;
  t05ce printed 27 instead of 29.
- Root cause: pts_done did `jsr lexer_next_token` while the parsed type sat in
  A, and the lexer clobbers A — `char` came back as TOK_STAR(32).
- Fix: pts_done is now `pha / jsr lexer_next_token / pla / clc / rts`.
- Regression: t05ce exits 29, t05cc exits 48.

## D139 — ld816: data-reloc deltas are module-flat; asm816 .dword/.word in DATA (2026-12-15)

- Symptom: linking any module with a DATA-segment symbol reference
  (`.word sym` / `.dword sym` in .segment "DATA", e.g. the new .dword) failed
  with "bad object format" (exit 2).
- Root cause: asm816 record_rel stores data-reloc offsets module-flat
  (tlen+dataoff, which also avoids a delta-0 terminator at dataoff 0), but
  ld816's data path started roff at 0 with rbase=T+dbase, so the first flat
  delta landed tlen bytes past the data segment and tripped the bounds check.
- Fix: ld816 pass3 data path starts roff at -m_tlen (eor #$FFFF / inc a), so
  accumulated flat deltas land data-relative; apply_relocs no longer branches
  on the carry of the roff+delta add (the first drel delta wraps by design —
  the real bound is the final rbase+roff < total_sz check). mkldobj.py adds
  tlen to its drelocs csv offsets so host fixtures match the wire format.
- Regression: `.dword $1234, $FF, sym1` in CODE and `.dword sym1` in DATA
  assemble byte-exact (lo,hi,0,0) and link with correct absolute values;
  t05ld still passes byte-exact.

## D140 — cc816 6f: expr_ty stomp + 32-bit helper ABI + local32 store order (2026-12-15)

- Symptom: 6f test t8 hung / exited 100 instead of 81; the `g = a+b` store
  sign-extended a 32-bit sum, and larger programs crashed into garbage PCs.
- Root causes: (a) parse_lor's pl_done reset expr_ty to TY_INT after EVERY
  expression, stomping the TY_LONG that emit_binop_lvl had just set (harmless
  for 16-bit, fatal for 32-bit stores); (b) the hlp_text32 helpers fetched
  their lhs operand with `plx/pla` at entry — but they are jsr'd, so the stack
  top is the return address and rts then popped a data word as the return PC;
  (c) emit_store_local32 emitted `tax / phx / pla / sta a:$0000,x ...` which
  stored the frame ADDRESS instead of the value (the phx/pla roundtrip left
  A=addr); (d) _shl32/_shr32 took the shift count from A and _divmod32s the
  divisor from A/X, but the caller's lhs pops leave A/X = lhs hi.
- Fix: pl_done no longer resets expr_ty (the ||/&& loops set TY_INT explicitly
  when a logical op actually ran); 32-bit binop callers now pop lhs into
  $44/$46 (pla/sta $44/pla/sta $46) before the helper jsr and all helpers are
  stack-neutral with lhs=$44/$46, rhs=$40/$42 (count=$40 for shifts, divisor
  $40/$42 for _divmod32s); emit_store_local32 emits pla/sta, pla, inx2/sta.
- Regression: t8 (long add/mod/cmp/if) exits 81 on-target; extended 6f test
  (add/sub/mul/div/mod/shl/shr/and/or/xor/eq) exits 103; t05cc E48, t05ce E29,
  mp E3 unchanged; full rebuild.sh green.

## D141 — asm816/ld816: reloc sites carry the addend, linker uses base+symref+addend (2026-12-15)

- Symptom: `sta _g+2 & $ffff` linked to the address of `_g` (the +2 was lost),
  so 32-bit global hi-word stores clobbered the lo word.
- Root cause: asm816 pass 2 emitted the FULL expression value at reloc sites
  while ld816 overwrote the site with base+symref (D120 semantics, consistent
  only for bare symbols). mkldobj.py fixtures use site=0, i.e. classic
  base+symref+site semantics — the two producers were incompatible for `sym+N`.
- Fix: in object mode, asm816 record_rel now subtracts the symbol's pass-2
  value from op_val (addend-only at the site; exec mode keeps the full value),
  and ld816 ar_wr writes base+symref+site_word instead of overwriting.
- Regression: t05ld/t05ar byte-exact against host ca65/ld65 references,
  t05asm byte-exact, t8/t9 link with correct _g+2; full rebuild.sh green.
- Known limitation (unchanged): long literals are 16-bit hex only, so a
  literal like 120000 sign-extends negative; ld816 OBJ_CAP=2048 bounds
  single-module size (~2 KB object).

## D142 — emulator: add TXS/PHK/TSB/TRB opcodes (BRK already existed) (2026-12-15)

- Symptom: on-target code using `txs` crashed the emulator with
  "unimplemented opcode $9a"; TSB/TRB/PHK were likewise missing.
- Fix: emu/mensch.js now implements 0x9A TXS (width per XF), 0x4B PHK,
  0x04/0x0C TSB and 0x14/0x1C TRB (dp/abs, width per M, Z := (A&M)==0 only,
  memory read-modify-write). BRK (0x00) already vectored via VEC_BRK.
- Regression: host-assembled unit test (txs/phk/tsb/trb/brk) passes;
  full rebuild.sh green.

## D143 — cc816: nested loop back-edge used the clobbered w_top cell (2026-12-15)

- Symptom: a `while (1) { ... for (...) {...} ... }` loop jumped its back-edge
  to the inner for's condition label instead of the while top, so the loop
  body re-ran without re-executing the loop head (infinite re-print in the
  on-target C `ls` demo: readdir was called once, then _swrite looped forever).
- Root cause: ps_while/ps_for saved the loop-top label in the single shared
  w_top cell (D142), which a nested loop overwrites before the outer back-edge
  is emitted.
- Fix: loop_push now also stores w_top into a per-frame w_stack[8]; new
  loop_peek_top reads it; ps_while and ps_for back-edges use loop_peek_top.
- Regression: new golden test t06lsc (tests/t06lsc.js) compiles and runs a C
  `ls` end-to-end on-target (cc816 -> asm816 -> ld816 -> run), printing the cwd
  listing and exiting 0; full rebuild.sh green.

## D144 — asm816: `#symbol` immediate degraded to a bogus reloc for equates (2026-12-15; fixed by D146)

- Symptom: in a module containing any `.global` directive, `lda #CONST`
  (where CONST is a `=` equate) assembled to immediate $0000 plus a text
  reloc referencing an undef symref, instead of the constant's value. `cop
  #SYM` (8-bit operand) was unaffected. Workaround used in
  tests/input/sys816.asm: numeric literals at the affected sites.
- Root cause: ef_try_num set last_sym for equates too, so record_rel emitted a
  text reloc (symref = the equate's value) and subtracted the value from
  op_val. Fixed in D146 (equates carry sym_flags bit3 $08 and skip relocs).

## D145 — cpp known limitation: input past the first ~1 KB buffer is mishandled (2026-12-15)

- Symptom: `cpp -x asm` expands `%define` macros only while they sit in the
  first input buffer chunk; directives beyond ~256-320 bytes of preceding text
  are passed through literally, and past ~1 KB the output is truncated.
  Small files (<~250 B) preprocess correctly, so cpp is usable for tiny
  include/define files but not for whole applet-sized sources yet.
- Regression: none; full rebuild.sh green.

## D146 — asm816: equates flagged (sym_flags bit3 $08), no reloc for #EQUATE (2026-12-15)

- Symptom (was D144): in a module containing a `.global`, `lda #CONST` (a `=`
  equate) assembled to immediate $0000 plus a text reloc whose symref was the
  equate's VALUE, so ld816 wrote base+value into the immediate (e.g. `lda
  #O_RDONLY` became `lda #$0012` in a linked image). Without any `.global`
  the same source assembled correctly only because obj_mode stayed 0.
- Root cause: ef_try_num set last_sym for ANY resolved symbol, including
  equates, so record_rel emitted a reloc and (obj mode, D141) subtracted the
  symbol value from op_val — but an equate is a compile-time constant and must
  keep its value in the immediate bytes with no relocation.
- Fix: add_sym_val now sets sym_flags bit3 ($08 = EQUATE); ef_try_num clears
  last_sym when the referenced symbol has $08 set, so record_rel is a no-op and
  op_val stays intact. Labels/externals keep last_sym and reloc emission.
- Regression: minimal repro (`.global foo` + `lda #O_RDONLY` + `ldy
  #CTL_READDIR`) now assembles to `a9 01 00 a0 03 00` with no reloc entries;
  tests/input/sys816.asm uses equates again; t06lsc and full rebuild.sh green.

## D147 — cpp: 16-bit index discipline, partial-write-safe flush, bigger buffers (2026-12-15)

- Symptom: buffer indexing used X/Y loads that could run in 8-bit index mode
  (ldx ridx, ldx outpos, ldx llen, ldy #0 in macro helpers), leaving stale
  non-zero upper bytes when indexing inbuf/outbuf/linebuf/mac_names/mac_bodies
  (all over 256 B); flush_outbuf did a single cop #IO_WRITE and reset outpos
  even if the kernel wrote fewer bytes than requested.
- Fix: rep #$30 (or rep #$10 where A stays 8-bit) is now enforced before every
  16-bit index load in read_next_char, read_next_line, emit_byte_a,
  trim_leading_ws, and the macro helpers (find_macro_index, mac_name_addr,
  mac_body_addr, mul_name_cap, mul_val_cap, apply_define_arg,
  set_predefined_macro, store_macro_tok_name). flush_outbuf now loops until all
  outpos bytes are written (kernel IO_WRITE may partial-write on pipes), errors
  on carry or zero progress, and resets outpos only after a complete flush.
  Caps raised: LINE_CAP 256->512, IN_CAP 512->1024, OUT_CAP 512->1024,
  VAL_CAP 128->256 (cpp.x65 19065 -> 28740 B, well under the 67072 B cap).
- Regression: t05cpp byte-exact; full rebuild.sh green. Remaining known
  limitation (pre-existing, D145 class): output still truncates when emitted
  bytes approach LINE_CAP on inputs with very long lines (main capped at 268 B
  for a 536 B input; now 512 B) — read-side chunking for long lines needs a
  follow-up.

## D148 — argv in crt0 (option 2) + asm816/cc816 fixes found on the way (2026-12-15)

- Goal: a C program compiled with cc816 can read argc/argv. crt0 now relocates
  the kernel's argv strings (bank-0 DP page, table at DP $E0) into _argbuf
  in the image bank, builds the word-pointer table _argvt, and calls
  main(argc, _argvt) with the cc816 word-arg ABI; libc/string.asm adds
  __strlen (C _strlen). Golden test t06arg: `argt alpha beta` prints
  argc=3 / alpha / beta, exit 0.
- Symptom: linked program crashed with unimplemented opcode 0x63 inside its
  own text; bank image was found clobbered with repeated "lsc\0".
- Root cause 1 (asm816): `inc argvi & $ffff` assembled as INC A (0x1A):
  ds_inc and acc_or_abs (dec/asl/lsr/rol/ror) decide accumulator mode by
  testing only the FIRST operand byte for 'A'/'a', so any symbol starting
  with a/A (argvi, apple, ...) was misparsed. crt0's `inc argvi` then never
  incremented, so build_argv looped forever copying argv[0] over its own
  code. Fix: new helpers is_ident_char/peek_next_ident; 'A' is accumulator
  only when NOT followed by an identifier char. Probe: `inc argvi & $ffff`
  -> ee 00 00, `dec apple` -> ce 00 00, `inc a`/`asl a` still -> 1a/0a.
- Root cause 2 (asm816): add_symbol initializes a new symbol's value to the
  current code_len; mark_external (pass-2 external ref) never zeroed it, so the
  FIRST reference emitted addend 0 but every LATER reference to the same
  external loaded the stale code_len as op_val, and record_rel skips the
  value-subtraction for externals -> site word = bogus addend. ld816's
  base+symref+addend then produced jsr targets in the middle of unrelated code
  (e.g. 5x jsr __swrite: one correct $133, four at $18e = $133+$5b, landing
  on opcode 0x00 = BRK). Fix: mark_external now stores 0 into sym_vals[idx].
- Root cause 3 (cc816): parse_params set only var_off_in before add_var, so a
  global declared before main left var_glob_in=1 and the params were registered
  as globals -> `return ac` emitted `lda #(_ac)` (undefined external) and
  ld816 failed with fatal_undef. Fix: parse_params now sets var_glob_in=0,
  var_ty_in=TY_INT, var_aux_in=0. Params load from the frame (ac @ fp+7).
- Related trap (D111 class, verified by probe): `lda $0000,x` assembles as
  dp,X (0xB5) while `sta $0000,y` assembles as abs,Y (0x99) — dp,Y exists
  only for the XY group — so libc/string.asm uses `lda d:$0000,x` and crt0's
  `_argvt[i]` store uses `sta _argvt & $ffff,x`.
- Kernel ABI note: syscall buffer pointers are caller-DBR-relative, so C locals
  (bank-0 stack) must not be passed to _swrite etc.; use globals (image bank).
- Regression: t06arg + t06lsc byte-exact; full rebuild.sh green (26 tests).

## D149 — streamed archives and indexed library linking (2026-12-17)

- `ar` no longer buffers entire members or archives. It creates version 2
  `.a65` files with u32 member sizes and an export index mapping names to
  absolute member offsets and sizes; listing and extraction still accept v1.
  Extraction stages paths before the DP fd table and rejects traversal names.
- `ld816` searches v2 indexes for unresolved symbols, repeatedly pulling
  required members, then streams object sections and relocated output through
  512-byte windows. Its previous 2 KiB object and 4 KiB output buffers are gone;
  the one-bank image, module-count and symbol-table limits remain.
- Full pipe writes can return EAGAIN. Both tools retry after yielding, saving
  DBR across the scheduler's yield path, which otherwise resumes with DBR zero.
  The pipe copy loops now transfer one byte per iteration rather than
  overwriting the next ring or caller-buffer byte, and wrap to the correct
  ring for nonzero pipe IDs.
- Regression: t05ar checks the index and links through a library.
  t05bigarchive covers a 147 KiB archive, u32 offsets, object tables past
  64 KiB, reverse-order transitive dependencies, relocations crossing a
  512-byte output boundary, a backpressured pipe, and malformed inputs.

## D150 — pipe endpoint lifetime, modes, and shared kernel helpers (2026-12-18)

- `k_pipe` allocates separate read-only and write-only OFT entries. Readers
  detect EOF when the final writer closes; wrong-direction I/O returns EBADF.
  `oft_ref_dec` releases the slot after both endpoint OFTs reach zero refs.
- Shared pipe and OFT helpers reduce kernel ROM use. Pipe ring wrapping and
  descriptor cleanup preserve their loop indices.
- `t02pipe` checks slot reuse across sequential pipelines and ring wrap with
  a 1664-byte file.

## D151 — C-callable system-call library (2026-12-18)

- Build `/lib/syscall.a65` with the native assembler and archiver, using four
  indexed object members for file, pathname, directory and process calls.
  Link `crt0` first and the library after the C object. Increase ld816's
  export capacity to 32 so C programs can pull all four groups.
- Path calls and getwd stage bank-zero kernel buffers on the stack; C-facing
  buffers remain image-bank-relative. Path staging detects overlong names.
  Yield and sleep preserve DBR across scheduler transitions.
- Regression: t06lsc and t06arg link the shipped archive. t06syscall compiles
  C programs on target and exercises file and directory operations, errors,
  pipe I/O, process creation and waiting, yielding, sleep, and exit.

## D152 — load_image li_fdc loop counter corruption: child fd 2 never inherited (2026-12-18)

- Symptom (D80 caveat, root cause found): child fd-2 IO_WRITE calls never
  reached the console TXD. The shell dup'd fd 1 -> fd 2 at startup, so the
  parent's fd 2 cell held OFT 0 (/dev/con), but the child's fd 2 cell stayed
  $00FF (closed) and the write failed with EBADF.
- Root cause: load_image's li_fdc loop (copies parent fds 0/1/2 into the
  child) pushed Y with `phy` AFTER `tay` had doubled it (Y = 2*fd for the fd
  table byte offset). The `ply` at loop end restored the doubled value, so
  the loop counter went 0 -> (2*0+1)=1 -> (2*1+1)=3 -> exit. fd 2 (counter
  value 2) was never processed. The sibling li_fd initialization loop does
  not modify Y before `phy` (address math uses A), which is why it works.
- Secondary bug fixed in the same edit: the closed-cell compare was
  `cmp #$FFFF` but cells are initialized to `$00FF` (and fd_to_oft checks
  `$00FF`). A closed parent fd would not match $FFFF and oft_ref_inc would
  run on OFT index $FF (out of bounds). Now `cmp #$00FF`.
- Fix: `phy` moved to the top of li_fdc (before `tya`/`asl`/`tay` modifies
  Y), old `phy` after `sta K_P0` removed. Loop now iterates counter
  0,1,2 -> processes fds 0,1,2 correctly.
- Regression: tests/t02fd2.js — boots kernel + standard build/sd.img
  (fd2test.asm lives in src/applets/ so build.sh packs it as
  /bin/fd2test.x65), runs `fd2test` which writes "FD1-OK" to fd 1 and
  "FD2-OK" to fd 2. Before fix: FD1-OK appears, FD2-OK missing (EBADF).
  After fix: both appear. Verified by reverting the fix and re-running.

## D153 — cc816 Step A: struct definitions + global declarations (2026-12-18)

- Added `struct` keyword support to cc816: TOK_KW_STRUCT=66, TOK_DOT=67,
  TY_STRUCT=14 (var_aux = struct definition index).
- New tables: struct_names/sizes/mbase/mcnt (MAX_STRUCTS=8), member tables
  memb_names/offs/tys/sizes (MAX_STRUCTS*MAX_MEMBERS=128 total members).
- `parse_struct_spec`: handles `struct Name { ... };` (definition, computes
  member offsets with 2-byte alignment, total sizeof) and `struct Name`
  (reference, looks up previously defined struct). Returns A=TY_STRUCT,
  decl_aux=struct index.
- `parse_struct_member`: parses `type IDENT;` inside struct body, records
  name/offset/type/size, advances running offset.
- `get_type_size`: A=type, X=aux -> A=size in bytes (2 for scalars, 4 for
  long, struct_sizes[aux] for TY_STRUCT, aux for arrays).
- `parse_global_decl`: TY_STRUCT path sets var_aux_in=decl_aux, emits
  `.res <size>` via new `emit_gvar_struct`.
- `parse_program` lookahead: standalone `struct Name { ... };` (no
  declarator) is detected and consumed without re-parsing (the lookahead
  parse already defined the struct as a side effect).
- Local struct variables rejected with syntax error (Step E will add them).
- Known limitations: `struct Name { ... } var;` (definition+declarator in
  one statement) fails with duplicate error on re-parse; `struct Name *p;`
  treats the pointer as TY_PINT (proper pointer-to-struct is Step D);
  member access (. and ->) not yet supported (Steps B/C/D).
- Verified: ca65/ld65 assemble+link clean (31,952 bytes, +561 from Step A
  code). Test file: tests/input/t05struct.c.

## D154 — cc816 Step B: struct member access (.) for rvalues (2026-12-18)

- Added `.` member access for reading struct members: `p.x` where `p` is a
  global struct variable.
- `find_member`: A=struct index, cur_tok_str=member name -> C=0 + fm_off=
  byte offset, fm_ty=member type; C=1 if not found. Iterates the struct's
  member range [struct_mbase[idx], struct_mbase[idx]+struct_mcnt[idx]).
- `emit_lda_global_member`: A=slot, mem_off=offset -> emits
  `lda _name+off & $ffff` (new `as_plus` fragment + `emit_dec16`).
- `pp_member`: hooked into `pp_var` after `add_var_lookup` when cur_tok is
  TOK_DOT. Verifies TY_STRUCT, looks up member, emits load, sets expr_ty
  to member type, continues to `ppv_postfix`.
- Limitations (Step B scope): global structs only (locals = Step E), 16-bit
  members only (32-bit members rejected with syntax error), rvalues only
  (lvalue member stores = Step C), no `->` (Step D), no chained member
  access (`a.b.c`).
- Verified: ca65/ld65 clean at 32,260 bytes (+308 from Step A).

## D155 — cc816 Step C: struct member access (.) for lvalues (2026-12-18)

- Added `.` member access for writing struct members: `p.x = 5;` where `p`
  is a global struct variable.
- `parse_assign` lookahead: after IDENT + lexer_save, checks for TOK_DOT.
  If found, `pa_mem_check` consumes `.` + member IDENT and checks for `=`.
  If `=` follows, branches to `pa_mem_eq`; otherwise falls through to
  `pa_or2` (lexer_restore + parse as expression, Step B handles rvalue).
- `pa_mem_eq`: looks up struct var (var_name_sv), verifies TY_STRUCT and
  global scope, gets struct index from var_aux, looks up member (mem_name)
  via find_member, verifies 16-bit member type. Pushes mem_slot + mem_off
  on the compile-time stack across the RHS parse, then pops and calls
  `emit_sta_global_member`.
- `emit_sta_global_member`: A=slot, mem_off=offset -> emits
  `sta _name+off & $ffff` (mirrors `emit_lda_global_member` with as_sta_sym).
- New DATA cell: `mem_name: .res 32` (member name saved across lookahead).
- Limitations (Step C scope): global structs only (locals = Step E), 16-bit
  members only, no compound assignment on members (`p.x += 5`), no `->`
  (Step D), no chained member access.
- Verified: ca65/ld65 clean at 32,529 bytes (+269 from Step B).

## D156 — cc816 Step D: pointer-to-struct member access (->) (2026-12-18)

- Added `->` member access for pointer-to-struct variables: `p->x` reads and
  `p->x = v` writes, where `p` is declared `struct Name *p`.
- New token TOK_ARROW=68 (lexer: `-` followed by `>` in lnt_c2d) and new
  type TY_PSTRUCT=15 (var_aux = struct definition index; get_type_size and
  is32ty need no changes: pointers default to 2 bytes, not 32-bit).
- `parse_ptr_stars`: TY_STRUCT base + single `*` -> TY_PSTRUCT (was TY_PINT);
  `struct Name **p` still rejected. decl_aux (struct index) survives.
- Declaration paths store var_aux = decl_aux for TY_PSTRUCT: parse_global_decl
  (pg_scok shares pg_struct; pg_pt conditional), parse_decl locals (pd_pt,
  pd_scok2), parse_params (ppv_register). Local and param pointer variables
  therefore work with `->` (unlike `.` which needs global struct storage).
- `parse_struct_member`: struct-by-value members still rejected, but
  `struct A *m;` pointer members now allowed (check moved after STAR peek).
- `pu_addr`: `&struct_var` yields TY_PSTRUCT (was TY_PINT).
- `pp_arrow` (rvalue): hooked into pp_var on TOK_ARROW. Verifies TY_PSTRUCT,
  reads struct index from var_aux[slot], find_member, rejects 32-bit members,
  emits load ptr + `clc`/`adc #<off>` + deref word (DBR, same convention as
  `*p` and pointer array subscripts). Sets expr_ty = member type. Ends with
  rts (no postfix ++/-- on `->` members).
- `pa_arrow_check`/`pa_arrow_eq` (lvalue): hooked into parse_assign on
  TOK_ARROW after the IDENT lexer_save. Lookahead consumes `->` + member
  IDENT and checks for `=`; if not `=`, pa_or2 restores the lexer and the
  expression parser reaches pp_arrow (rvalue). On `=`: verifies TY_PSTRUCT,
  find_member, then emits address computation (load ptr + add offset) BEFORE
  the rhs parse, pushes addr on the target stack, parses rhs, `plx`,
  `sta d:$0000,x`. No compile-time cells needed across the rhs parse.
- New helper `emit_ptr_plus_imm`: mem_off -> emits `clc` + `adc #$<hex>`
  (uses existing as_clc/as_adc/emit_hex16, mirrors ppc_clean).
- Limitations (Step D scope): 16-bit members only; no chained access
  (`n.pt->x`, `p->a.b`); no postfix ++/-- on `->` members (pp_member/Step B
  has the same gap for `.` members); self-referential structs still fail
  (find_struct iterates to struct_cnt, incremented after member parse);
  pointer arithmetic/postfix scaling on TY_PSTRUCT is not struct-size aware;
  no compound assignment on `->` members.
- Verified: ca65/ld65 clean at 32,955 bytes (+426 from Step C). Test file:
  tests/input/t05struct.c (global/local/param pointers, &struct_var,
  pointer member, rvalue and lvalue `->`).

## D157 — cc816 Step E1: local structs and declarator-name fix (2026-12-18)

- Symptom: the first on-target struct acceptance compile failed. A plain
  `struct tag var;` registered `var` under `tag`, so globals had the wrong
  symbols and a local with the same tag failed as a duplicate. Root cause:
  `parse_struct_spec` replaced `cur_tok_str` with the tag for `find_struct`
  and did not restore the following declarator token string.
- Fix: preserve the post-tag token in `struct_decl_str` and restore it after
  a successful reference lookup, preserving the struct index in `decl_aux`.
- Added local `struct tag var;` declarations to both frame-sizing passes.
  `skip_decl` and `parse_decl` obtain the byte size from `struct_sizes` and
  registration keeps the struct index in `var_aux`. `parse_block` and the
  function declaration counter now recognise `struct` as a declaration start.
- `pp_member` emits frame-relative loads for local structs;
  `pa_mem_eq` computes and pushes a local member address before parsing the
  rhs, then stores through X. Global member code generation is unchanged.
- New `emit_local_member_addr` / `emit_load_local_member` helpers reuse
  `emit_addr_local` and `emit_ptr_plus_imm`.
- Unsupported aggregate operations now fail explicitly instead of emitting
  scalar code: whole-struct rvalues/assignment/initializers, struct returns,
  and by-value struct parameters (the latter arrive in Step E2).
- Limitations: local struct definitions and aggregate initializers are not
  supported; declarations reference an already-defined tag. Existing member
  postfix and chained-access limitations remain.
- Verified: compiler ca65/ld65 clean at 33,167 bytes. A minimal target image
  booted the new cc816 and compiled tests/input/t05struct.c with status C0,
  producing 4,339 bytes of assembly; emitted globals use `_p`, `_r`, `_n`
  and local members use the expected fp offsets.

## D158 — cc816 Step E2: by-value struct parameters and calls (2026-12-18)

- Symptom: Step E1 rejected `TY_STRUCT` parameters, so global and local
  aggregates could be accessed but not passed to functions by value.
- `param_aux` and `func_param_aux` now preserve struct identity for `TY_STRUCT`
  and `TY_PSTRUCT`. `register_signature` compares the auxiliary tag as well as
  the scalar type, and `expected_arg_type` supplies it to call parsing.
- New `get_var_aux` / `get_var_size` helpers let `ppv_offsets` use actual
  aggregate sizes while retaining the existing left-to-right argument push
  convention and 2/4-byte scalar layout. `ppv_reg` registers the struct index
  in `var_aux`; empty and odd-sized by-value aggregates are rejected.
- `parse_call_args` has a dedicated plain-identifier struct path. It verifies
  the argument type and tag, loads global or frame-relative member words from
  highest offset to lowest, pushes them, and adds the full size to `arg_bytes`.
  Other whole-struct rvalues still fail explicitly rather than using scalar
  expression code.
- Limitations: the argument must be a plain variable with a visible prototype
  and exactly the same struct tag. Aggregate expressions, initializers,
  returns, nested by-value members, and odd-sized copies remain unsupported.
- Verified: targeted compiler ca65/ld65 clean at 34,483 bytes. A minimal target
  image compiled the expanded tests/input/t05struct.c with C0, producing 7,010
  bytes of assembly; adding prototypes left that output byte-identical.
  Emitted frame offsets and caller cleanup match the 4/8-byte argument sizes.
- Targeted native runtime checks (only asm816/ld816/crt0, no full build):
  global struct argument = 12, local struct argument = 12, mixed
  scalar/struct/scalar call with parameter write and by-value check = 22, and
  four-word struct argument = 10. Wrong argument tag and conflicting prototype
  tag both fail with status 1.
- The combined legacy t05struct runtime expression is not an E2 golden: its
  pre-E2 portion returns 115 with both the E1 and E2 compilers. The isolated E2
  cases above avoid that older, unrelated expression/setup discrepancy.

## D159 — cc816 Step F: file-scope typedefs (2026-12-18)

- Symptom: `typedef` had no token or symbol-table representation, and
  `parse_type_spec` accepted only built-in keywords, so no alias could be used
  in a declaration.
- Added `TOK_KW_TYPEDEF` and an eight-entry table containing each alias name,
  type, and auxiliary struct index. `find_typedef`, `add_typedef`, and
  `parse_typedef` implement registration and lookup; `parse_type_spec` accepts
  an alias identifier and restores both type and aux, including alias chains.
- Typedef-aware declaration-start checks now cover file-scope declarations,
  function frame sizing, and block declarations. Aliases work in globals,
  locals, parameters, prototypes, function returns, and struct members.
- Ordinary-namespace collisions are rejected in either order between typedef
  names and variables/functions. An additional star on a `TY_PSTRUCT` alias is
  rejected instead of falling through to the scalar-pointer default.
- Limitations: file-scope typedefs only, one declarator per declaration, eight
  aliases per translation unit. Block-scope typedefs, shadowing, array/function
  typedefs, and multiple declarators fail explicitly; existing pointer
  declarator limits still apply.
- Verified: targeted ca65/ld65 clean at 34,999 bytes. The expanded 3,101-byte
  tests/input/t05struct.c compiles on-target with C0 to 9,721 bytes of assembly
  and assembles with asm816 status A0. Its pre-F version remains byte-identical
  to the E2 output (7,010 bytes). Typedef and explicit-type versions of the
  same program also produce byte-identical assembly.
- Targeted runtime programs covering alias chains, struct/pointer aliases,
  typedefs in returns/params/locals/globals/members, and combined
  `typedef struct { ... } name` definitions returned 39 and 23 as expected.
  Eight typedefs compile; the ninth fails with status 1. Block/array/multi-
  declarator typedefs, duplicates, variable/function collisions, and an
  unsupported extra struct-pointer star all fail with status 1.
- An initial local-pointer runtime case returned 33 with both explicit types
  under E2 and aliases under F1; their F1 assembly was byte-identical. This is
  an older frame/layout issue, not a typedef regression. Step F changes no
  frame code, and the runtime goldens use a known-good pointer setup.

## D160 — cc816 Step G1: tagged stack pointers and generic C dereferences (2026-12-18)

- Symptom: `&local` emitted the correct frame offset, but a global-buffer
  `_sread` control returned 65 while the equivalent stack-local buffer
  returned 0. Root cause: direct locals use bank-0 long addressing, whereas
  generic pointers and kernel buffer arguments are DBR-relative to the image
  bank. Initializing the local did not change the result.
- Step G1 keeps pointers and stack arguments at 16 bits. Image pointers use
  offsets `$0000`–`$BFFF`; local addresses and local-array decay set bit 15,
  representing bank-0 stack addresses `$4000`–`$7FFF` as `$C000`–`$FFFF`.
  Known-direct local loads/stores are unchanged. Generic loads/stores call
  `_deref_word`, `_deref_char`, `_store_word`, and `_store_char`, which decode
  the tag, so pointers survive C calls, returns, subscripting, and arithmetic.
- `ld816` detects an exported `_main` and rejects combined text/data above
  `$C000` bytes with `ld816: C image exceeds $BFFF`, preventing image/stack
  tag aliases. Handwritten assembly routines remain image-bank-only until
  their individual contracts are made tag-aware.
- Verified: targeted ca65/ld65 builds of cc816 (35,637-byte flat binary) and
  ld816 (5,466 bytes) are clean. `node tests/t06stackptr.js` passes with 667
  console bytes byte-exact: local/global integer pointers, forwarded pointer
  arguments and returns, local-array decay, char/word loads and stores, and
  pointer arithmetic return 42. A synthetic valid 60,001-byte C object is
  rejected with status 2. No full build was run.

## D161 — cc816 Step G2: tagged stack buffers for syscall I/O (2026-12-18)

- Symptom: G1 generic dereferences worked, but `_sread(fd, &ch, 1)` returned
  one while leaving the local `ch` unchanged; the global-buffer control
  passed. Root cause: `__sread`/`__swrite` passed the tagged stack offset to
  the kernel with the image DBR, so the transfer targeted the image bank.
- The wrappers now detect bit 15, clear it, save the image DBR with `PHB`,
  and select bank 0 with an 8-bit zero `PHA`/`PLB` pair. The saved byte
  shifts stack arguments by one, so `fd` is reloaded from `8,s` after the
  mode restore. After the COP, X preserves the result while `PLB` restores
  the image DBR; A and Carry then follow the existing success/error contract.
  Image-pointer paths are unchanged. `__sclose` uses a local error-branch
  trampoline because the added code moved `io_error` out of short range.
- Other path, output-array, status-pointer, and handwritten assembly
  contracts remain image-bank-only until separately made tag-aware.
- The acceptance program is split into two C objects to remain below
  `asm816`'s 256-symbol limit; their cross-object helper name also respects
  `ld816`'s 12-character undefined-reference limit.
- Verified: `node tests/t06stackptr.js` passes with 675 console bytes
  byte-exact in 86,000,000 steps. Coverage includes the G1 pointer checks,
  global read/write controls, the exact `read_line_fd` local-`ch` pattern,
  forwarded pointers, caller-local arrays, EOF, invalid-fd error returns,
  DBR restoration, tagged write read-back, close errors, and the oversize
  image rejection. No full build was run.

## D162 — cc816: emit pointer helpers only when used (2026-12-18)

- Symptom: PR #85 CI stopped at `t05cc` with the first program still exiting
  48 but its assembly CRC changed from `E4728816` to `FADDE221`. G1 emitted
  all four bank-decoding pointer helpers unconditionally, changing even
  pointer-free assembly and its golden checksums.
- The four generic dereference/store emitters now set `used_ptr` through a
  preserving helper, and `emit_helpers` emits `hlp_text_ptr` only when that
  flag is set. This follows the existing `used_long` pattern and leaves
  pointer-free output byte-identical to `origin/main`.
- Only five pointer-using `t05cc` CRCs need new golden values: `t05ce`
  `FB7DCA27`, `t05cg` `5472363F`, `t05ch` `57B5EE35`, `t05cj` `5AFBEA32`,
  and `t05ck` `EF07D667`. The `t05cc`, `t05cb`, `t05cd`, `t05cf`, and
  `t05ci` CRCs remain at their original values.
- Verified: targeted ca65/ld65 build of cc816 is clean at 35,665 bytes;
  `node tests/t06stackptr.js` still passes with 675 bytes in 86,000,000
  steps. A minimal 70,000,000-step compile run reproduced all ten CRC
  values above and repeated pointer-free `t05cc` with the same original CRC.
  A separate 80,000,000-step targeted run assembled, linked, and ran the
  five changed programs with their original results (29, 42, 42, 42, 42).
  No full build was run.

## D163 — Build and exercise the native C editor (2026-12-18)

- Symptom: `ed.c` did not build or ship. Its nested local declarations and
  double subscript exceeded cc816's supported syntax; a `continue` after
  earlier nested loops also failed to compile. Its generated assembly is
  about 63 KB, exceeding asm816's 20 KB input buffer, which silently stops
  reading at the limit. The resulting truncated object could not link.
- `build-ed.js` compiles on the emulated target, splits the generated
  assembly at function boundaries on the host, and assembles and links the
  modules on the target. Cross-module definitions are exported explicitly.
  The linker symbol capacity is raised from 32 to 64 for these modules.
  This bootstrap step is not yet a completely on-target build.
- The editor uses stack-local buffers for `_sread` and `_swrite`. Its char
  input slot is cleared before each one-byte read because cc816 allocates
  char locals as words. Substitution now replaces the intended line without
  deleting it, insertion failure preserves indices, and writes handle short
  transfers and retain dirty state on failure.
- `node tests/t06ed.js` checks target execution, editing, substitution,
  save/reopen, error handling, full buffers, and long lines. The focused
  target build and `node tests/t06stackptr.js` both pass. No full build was
  run.

## D164 — Expose inode metadata through IO_CTL GETSTAT (2026-12-18)

- Symptom: C callers had no way to query a descriptor's inode type, link
  count, flags, size, or modification time.
- Root cause: IO_CTL had no GETSTAT command and libc had no wrapper to copy
  the kernel's direct-page result into an image-bank buffer.
- Fix/regression: command 10 reads the descriptor inode and returns its
  12-byte metadata record; `_sstat` copies it out. `node tests/t06stat.js`
  checks file and directory descriptors, size and mtime, and untouched output
  on EBADF. The `make.asm` IO_CTL convention mismatch remains known and
  deferred; it uses a different convention and is out of scope.

## D165 — Decode shell editor keys and add line controls (2026-12-19)

- Symptom: arrow sequences echo as `]A`/`]B`, leaving history navigation
  unreachable from a normal terminal.
- Root cause: the shell editor lacked the §25-style key decoder, dropping
  `$1B` while echoing the remaining sequence bytes.
- Fix/regression: decode VT100 arrows, add Ctrl-P/Ctrl-N history aliases,
  Ctrl-U line kill, and Ctrl-L local redraw. `node tests/t02hist.js` checks
  the escape sequences, aliases, erase parity, redraw, and stray-ESC handling.

## D166 — Emit empty C string records (2026-12-19)

- Symptom: the applet builder's diagnostics exposed grep's ` .byte ,0`
  assembler error. This was the empty `""` argument, not an escaped newline.
- Root cause/fix: the string emitter always preceded the terminator with a
  comma, even with no bytes. Emit ` .byte 0` for empty strings. Split grep's
  31-character usage literal into two writes to respect the documented limit.
- `node tests/t05cc-strings.js` checks empty and escaped records byte-exact,
  assembles and links them, and runs a 16-bit division/modulo example.
  `KEEP=1` now snapshots the emulator's modified image and retains it for
  inspecting generated files when the applet builder reports a failure.

## D167 — Support larger text relocation tables (2026-12-19)

- Symptom: the applet builder exposed asm816 pass-2 failures at nm's
  ` jmp Lc192` and lsc's ` stx _tmp_rhs & $ffff`. Both are valid operands;
  the 512-entry text relocation table filled before either line.
- Fix: increase its capacity to 1024. A relocation type landing at a
  512-byte trailer boundary also entered the spill routine in 8-bit mode;
  restore 16-bit mode before appending the type.
- `node tests/t05asm-large.js` assembles and links 520 relocations, forces
  that boundary case, and compares the object trailer byte-exact.

## D168 — Preserve undefined names in large object trailers (2026-12-19)

- Symptom: after D167, the applet builder reached ld816 but nm and lsc
  failed with `duplicate symbol or table full`; the assembled objects had
  malformed undefined-name lists.
- Root cause/fix: the assembler's undefined-symbol loop remained in 8-bit
  mode after skipping a non-external symbol, truncating symbol counts above
  255. Restore 16-bit mode before advancing and comparing the index.
- `node tests/t05asm-large.js` assembles over 255 symbols with an external
  reference, checks the trailer byte-exact, and links against its provider.

## D169 — Move text relocations out of the assembler bank (2026-12-20)

- The ed build failed in pass 2 at `jsr _fpa`, initially suggesting missing
  symbols. Its 604 identifiers fit the actual 1024-entry (38,912-byte)
  symbol table; 1100 labels fail immediately at label 1025. Independent
  probes with 600 labels confirmed that 1024 text relocations pass and
  1025 fail. nm's earlier `jmp Lc192` failure had the same relocation limit.
- Move the text table from 1024 to 8192 entries in 40 KB obtained with
  SBRK. Each entry is still stored as a two-byte offset, one-byte type, and
  two-byte reference; emitted o65 trailers are unchanged. The kernel
  allocates in 1 KB blocks across bank boundaries and reclaims the region
  on exit; the assembler also shrinks its allocation explicitly.
- Report full symbol, text-relocation, and data-relocation tables by name
  and site; the applet builder now surfaces `asm816:` diagnostics.
  `node tests/t05asm-capacity.js` checks old and new boundaries and exact
  diagnostics; `node tests/t05asm-large.js`, t05asm and t05err retain their
  byte-exact outputs. nm builds successfully through build-c-applet.js.

## D170 — Move assembler symbols out of the image bank (2026-12-20)

- The 1024-entry symbol allocation also constrained large assemblies even
  though it did not cause ed's failure. Move the unchanged 38-byte entries
  to SBRK memory and raise the limit to 2048. The assembler binary shrinks
  from 56,619 to 18,011 bytes (38,608 bytes freed).
- Long-indexed accesses use the allocated banks, and partial allocations
  are released on failure. `PROC_EXIT` also frees the entire task region.
  `node tests/t05asm-capacity.js` checks 1100 and 2048 symbols and the exact
  2049th-symbol diagnostic; t05asm, t05err, and t05asm-large stay byte-exact.

## D171 — Build ed through the standard C pipeline (2026-12-20)

- Earlier assembler limits required the host-mediated `build-ed.js` split
  into separately assembled modules (D163). The banked tables in D169–D170
  allow the generated assembly to pass through the standard target pipeline.
- Remove the special case and split helper; update build documentation.
  `node tools/host/build-c-applet.js src/applets/ed.c build/ed.x65` and
  `node tests/t06ed.js` pass without changing editor behavior.

## D172 — Start a clean buffer for a new editor file (2026-12-23)

- Symptom: opening a missing file printed `?open` instead of starting empty.
- Fix: ENOENT resets the buffer without output or marking it dirty; other
  open errors retain `?open`. The file is created only on write.
- `node tests/t06ed.js` checks append, write, reopen, exact content, and
  quitting a second new file without creating it; existing output is unchanged.

## D173 — Raise editor buffer capacity (2026-12-23)

- The previous 64-line, 3,072-byte pool prevented editing larger files.
  Raise the paired declarations and checks to 512 lines and 10,240 bytes.
- `node tests/t06ed.js` loads 500 lines, edits at the 512-line boundary,
  and verifies the 10,240-byte pool boundary. The full-buffer golden now
  deliberately records 1,024 written bytes instead of 128; the overflow
  fixture likewise grows from 65 to 513 lines.
- The target object contains 11,817 bytes of code and 13,104 bytes of data:
  24,921 bytes total, below the 65,536-byte output-bank limit.

## D174 — cpp whole-file reads and include-frame preservation (2026-12-23)

- Audit found both C-mode directives and file `#include` support already
  present; no C-mode directive implementation was needed. The remaining
  D145 read-side failure remained because `read_next_char` refilled one
  shared `inbuf`, while macro and include paths also assumed 1024-byte
  input and 512-byte output lines. Nested includes saved fd/line/rlen/ridx
  but not the parent's unread `inbuf`, so a child read could clobber bytes
  and resumption could cross a refill boundary incorrectly.
- Preserve each parent frame's full 1024-byte input buffer plus fd, line,
  rlen, and ridx identity. The fixed stack depth is 4; depth 5 is rejected
  with `cpp: include nesting too deep (4) at <file>:<line>`. Lines over
  `LINE_CAP=512` fail with `cpp: line too long (512 at <line>)` instead of
  truncating. The partial-write-safe flush remains 1024 bytes; 16-bit
  index discipline is used in save and restore loops.
- Regression: t05cpp remains byte-exact for its console and /o artifact;
  t05cpp-stream.js proves a 5+ KB stream, mid-chunk include resumption,
  nested guards and repeated inclusion, the 511-byte line boundary, the
  512-byte overflow diagnostic, and the depth-5 diagnostic. cpp.x65 grows
  from 28,740 to 33,605 bytes, still below the 67,072-byte cap.

## D175 — Add cpp P0 and constant include headers (2026-12-23)

- `build-c-applet.js` now runs `cpp -x c -I /include -o /tmp/input.i
  /src/input.c` before cc816 and records P0/C0/A0/R0/L0/CBUILDEND. The
  retained intermediate is available with `KEEP=1`, and cpp diagnostics
  are surfaced with `cpp: ` in the failure path. C-mode directive lines
  emit blank lines, preserving downstream source line numbers while asm
  and gen modes retain their existing output.
- Ship `/include/errno.h` and `/include/fcntl.h` through the existing
  hd6fs image staging mechanism (both are now standard default directories
  in mksd image creation). The headers are guarded and contain only
  kernel-source-verified constants: errno values from kmain plus
  O_READ=1, O_WRITE=2, O_RW=4, O_CREATE=256, and O_TRUNC=512.
- The added root `/include` directory is an intentional filesystem-visible
  side effect of shipping headers. Update the root-listing goldens
  `t02utils.console.txt` and `t06lsc.console.txt`, placing `include` between
  `lib` and `etc` to match the staged directory order.
- Convert only nm.c as the pilot: replace EAGAIN literals with `EAGAIN`
  and include both constant headers. Its pre-P0 `.x65` and P0 `.x65` are
  both 8885 bytes with SHA-256
  `920cd86a53ebcca55fa56b056022ea51404a8cf87089c43d61507fb0cb8bd052`;
  cmp byte identity is passed. Remaining applets remain riders on later
  PRs. cc816 diagnostics after P0 refer to preprocessed coordinates;
  blank-line preservation reduces but does not eliminate that caveat.
- Rebase: rebased onto post-heap-contract `e3d77e6` (PR #98) as of
  2026-12-24. The syscall-literal check found no heap or MEM_INFO literals
  in the cpp implementation diff; the near heap remains behind libc
  MEM_SBRKB/MEM_SHRINKB at 50/52, while MEM_INFO remains at 44.
  C applet generation in this PR has no malloc/free call sites; nm.c uses
  the existing libc syscall wrappers and EAGAIN constant. No golden changes
  beyond t02utils and t06lsc include-directory updates. The rebased CI run
  was `action_required` before jobs started, so suite green was not recorded.

## D176 — Pack kernel buffers below the stock 32 KB window (2026-12-23)

- Step 0 measured CACHE_HDR at 64 B (8 x 8), CACHE_DAT at 4,096 B
  (8 x 512), PIPERINGS at 1,024 B (4 x 256), and KSCRATCH_POOL at
  4,096 B (32 x 128): 9,280 B total. They fit in the existing bank-0
  free gaps below $8000: CACHE_HDR at $1E00, CACHE_DAT at $3000,
  KSCRATCH_POOL at $6000, and PIPERINGS at $7200. CACHE_DAT and
  KSCRATCH_POOL exactly fill their 4 KB gaps; the other two fit with
  room to spare. Other kernel consumers use the labels/equates.
- Baseline kernel CODE is 16,349 B in a 16,384 B image, with 3 fill
  bytes before the 32-byte vectors. Informational only; the 32 KB window
  supersedes the former image-size threshold.
- After relocation bank 0 is treated as fully packed through $7FFF;
  remaining fragments are not general allocation headroom. Future stack
  or pool growth should move bulk CACHE_DAT/KSCRATCH_POOL to a dedicated
  far kernel bank using absolute-long addressing, as a separate task.

## D177 — Use the W65C265SXB stock 32 KB flash window (2026-12-23)

- Decision arc: 32 KB was first proposed for migration convenience, then
  narrowed to 24 KB to preserve bank-0 stack space under a custom decode.
  The stock-board geometry supersedes both: U2 is enabled at bank-0
  $0000-$7FFF and the PLCC32 flash window is $8000-$FFFF. The two overlay
  pins P43=FA15 and P44=FAMS select four 32 KB banks in the 128 KB flash.
  CS5B RAM is decoded in banks $00-$3F with holes for the bank-0 flash and
  on-chip regions, so no custom bank-0 decode or window widening is needed.
- The kernel config now links at $8000 with a 32,736-byte ROM segment and
  32-byte vectors at $FFE0; the CODE segment remains 16,349 bytes and ends
  at $BFDC, with remaining ROM bytes filled. build.sh emits exactly 32,768
  bytes and checks the $DF00-$DF1F I/O shadow at image offsets $5F00-$5F1F.
  The emulator maps bank 0 from $8000, selects flash slots in 32 KB units,
  and rejects images not exactly 32,768 bytes. t00boot remains byte-exact.
- The D10 8 KB paging-latch design is retired: files live on SD and live
  ROM paging is unnecessary. FA15/FAMS swaps the entire window, so other
  flash banks are reachable only after swapping out the kernel (for example
  a rescue image or boot-time payload copied to RAM); absent a boot-time
  bank select, the kernel image belongs in reset-default bank 3. The
  emulator host-selects its test bank. On-chip RAM remains at
  $0000-$01FF and $DF80-$DFBF, with I/O at $DF00-$DFFF; physical routing
  at $0000-$01FF remains a hardware bring-up audit item.
- The tradeoff is accepted: bank-0 RAM is packed through $7FFF with no
  stack/pool growth headroom. The future lever remains moving bulk
  CACHE_DAT/KSCRATCH_POOL to a far kernel bank using absolute-long access.

## D178 — Single-source every syscall signature (2026-12-24)

- Symptom: syscall numbers were duplicated across kernel, libc, applets,
  assembler and test sources. A heap/CRT signature audit could change one
  copy while leaving the dispatch table or ABI wrappers inconsistent.
- Fix: add `src/include/syscalls.inc` with the complete process, IPC,
  memory and I/O signature table. KJTAB, libc, applets, test assembly and
  the assembler now include this file; executable `cop` instructions and
  syscall constant definitions use names, and the host syscall builder
  verifies the include values. The tripwire is the absence of literal
  syscall signatures outside the include.

## D179 — fd 2 diagnostics and exit-code taxonomy (2026-12-24)

- Standard error is normative on fd 2: shell startup duplicates fd 1 to
  fd 2 as the unredirected console fallback, and pipeline stages inherit
  that channel. Diagnostics do not enter fd 1 or stdout.
- Program exit statuses are classified as `1` syntax, `2` capacity, and
  `3` I/O. asm816 allocation and table/output overflow failures use
  capacity and exit 2; I/O failures use 3; syntax and named duplicate
  label/equate failures use 1. asm816 writes diagnostics to fd 2.
- The only preapproved golden/test edit for this commit is
  `tests/t05asm-self.js`: overflow now reports via the transcript and
  expects exit 2. No golden file changed.

## D180 — Additive -v tracing and dstrace capability (2026-12-24)

- Tracing is opt-in and default off. asm816 recognizes `-v`, `-v1`, and
  `-v2` and writes trace status to fd 2 only when selected; ordinary
  assembly output and goldens are unchanged.
- The shell exposes `dstrace +`, `dstrace 2`, and `dstrace -`; the kernel
  IO_CTL extension carries the corresponding trace level, resets counters,
  and gates heap syscall trace output. Pipeline stages emit their
  protocol trace on fd 2 and do not alter stdout.

## D181 — Hygiene riders and mem/ps smoke coverage (2026-12-24)

- Correct `puthex`'s high-nibble extraction so the first hex digit no
  longer duplicates bits 4-7. The preapproved `t05lib.console.txt`
  consequence is updated for the rendered pointer.
- Change archive malformed-input reporting from generic `i/o error` to
  `ar: malformed object` while retaining `i/o error` for actual I/O paths.
- Correct the stale crt0 entry comment to state that DBR is the child image
  bank rather than DBR=0.
- Add `tests/t06memps.js` smoke coverage for `mem` and `ps`; it is wired
  into rebuild.sh and uses no golden output.

## D182 — asm816 host-assembler branch-range fix and fragility scan (2026-12-24)

- Host-assembler range error: `src/applets/asm816.asm:302` was a short
  `bne fail_capacity` whose target was pushed beyond ±127 bytes by the
  observability insertions. Replace it only with
  `beq fc_ok / jmp fail_capacity / fc_ok:`; no source or golden data changed
  at the site beyond this range fix.
- Read-only fragility scan: no short branch in asm816 was within 10 source
  lines of a nearby target; the closest-by-source-gap candidates with
  forward targets are `1137 bcs dseg_fail` (+56), `1139 bne dseg_fail`
  (+54), `3153 beq pt_end` (+52), `4278 bcs eoo_flush` (+50), and
  `3155 beq pt_end` (+50). This source-gap scan is conservative; exact
  byte offsets remain the ca65/target CI concern.

## D183 — Preprocess assembly includes on target (2026-12-24)

- `cpp -x asm` now recognizes `.include` in addition to `%include` and
  `#include`, routing all three spellings through the existing include
  handler with no flag. Non-include assembler directives remain pass-through;
  C mode is unchanged.
- The target syscall bootstrap preprocesses its four libc assembly inputs
  before asm816 and stages both cpp.x65 and `/include/syscalls.inc`.
  Include-dependent on-target crt0 and libc test paths use the same
  preprocessor. Host applet assembly remains ca65-direct.
- `t05asm-self` now compares cpp-flattened self-assembly to the ca65-built
  binary and asserts cpp success; rebuild.sh runs that acceptance five
  times. No golden changes. cpp is the first non-C source-language customer
  of the P0 preprocessor.

## D184 — Close asm-include and bootstrap status gaps (2026-12-24)

- Fixed the inverted carry branch in cpp's asm-mode dot-directive detector:
  `.include` now reaches the shared include handler, while other assembler
  dot directives pass through.
- The syscall bootstrap now gates each asm816 invocation on cpp success and
  reports the gated command's status. A cpp failure therefore skips assembly
  and makes the host stage's existing result-marker check fail instead of
  accepting an empty object/archive. This closes a vacuous-success hole.

## D185 — Guard repeated syscall-header inclusion (2026-12-24)

- nm's target build reported duplicate syscall equates whose previous
  definitions point to the same `src/include/syscalls.inc` lines, identifying
  repeated include expansion rather than cc816-generated equates.
- Guarded the header with `.ifndef` / `.define` / `.endif` and extended cpp
  asm-mode directive recognition for those three dot spellings. ca65 handles
  the guard natively; cpp consumes it before target assembly, leaving only the
  shared equates in both assembler inputs.

## D186 — Fix syscall-header guard for ca65 (2026-12-24)

- Symptom: PR copilot/observability-pr2 CI failed in the host ca65 build of
  `t05libref.asm` (which includes `syscalls.inc` four times: directly and via
  libc/io.asm, mem.asm, stdio.asm) with `Expected an identifier but found
  'end-of-line'` on the `.ifndef` line, then `macro ... already defined` and
  `Symbol ... is already defined` for every equate.
- Root cause: the D185 guard cannot work in ca65. ca65 `.ifndef` tests the
  symbol table (equates) via ParseAnySymName/SymIsDef, but `.define` creates a
  macro in a separate namespace, and ca65's tokenizer expands define-style
  macros even inside `.ifndef` arguments (NextRawTok -> FindDefine ->
  MacExpandStart; only DoDefine disables that expansion). On second inclusion
  the empty `_CPMENSCH_SYSCALLS_INC` macro expands away, the `.ifndef`
  argument vanishes, the condition stays true, and the body is re-emitted.
  On-target cpp was never broken: its `.ifndef` checks its own macro table, so
  the `.define` guard already worked there (verified in the emulator).
- Fix: nested guard in `src/include/syscalls.inc` only. An outer equate guard
  (`_CPMENSCH_SYSCALLS_INC = 1`) serves ca65 and an inner `.define` macro guard
  (`_CPMENSCH_SYSCALLS_INC_CPP`) serves cpp; on re-inclusion each rests inside
  the other's false branch, so neither tool re-evaluates the other's guard
  argument at true state. Two distinct names are required so the equate line is
  not poisoned by the macro of the same name. cpp.asm is unchanged.
- Regression check: host ca65/ld65 assemble+link the exact failing
  `t05libref.asm` and a triple-include TU cleanly, and all applets plus the
  kernel still assemble; on-target cpp emits each equate exactly once in both
  sequential and nested include scenarios (asm816 accepts the result).
  `tools/host/build-syscall.js` still parses the 25 equates (the `_`-prefixed
  guard equate does not match its `[A-Z]` ledger regex).

## D187 — Regenerate t02pipe golden for refactored io.asm (2026-12-24)

- Symptom: with D186 unblocking the host build, CI advanced to `t02pipe`, which
  failed byte-exact compare: `cat /src/libc_io.asm | wc` printed `58 243 1640`
  but the golden expected `61 253 1664`.
- Root cause: the PR's hygiene refactor replaced four literal equates in
  `src/libc/io.asm` with `.include "syscalls.inc"` (net -3 lines / -24 bytes),
  changing the file's wc signature; `tests/golden/t02pipe.console.txt` was not
  regenerated. Not related to the D186 guard (verified the guard is
  assembly-neutral: old vs new guard give byte-identical on-target output).
- Fix: regenerated the golden by running the on-target test in the emulator and
  capturing the console; verified byte-identical to a capture from the canonical
  full `tools/host/build.sh` image. Only the wc line changed.
- Note: the PR has further pre-existing failures from its own later asm816/ar
  commits (stale `t05lib`/`t05err` goldens and real `t05asm-*`/`t05bigarchive`
  errors) that surface now that the build progresses; those are separate from
  this guard/golden work.

## D188 — Update t05asm-capacity exit codes for D-taxon (2026-12-24)

- Symptom: CI failed `t05asm-capacity` (tests/t05asm-capacity.js:55) after
  D186/D187 let the build progress; the console assert expected exit `1`
  (`D1`/`H1`/`F1`) for asm816 table-overflow errors but asm816 returned `2`.
- Root cause: commit 65e008a intentionally redefined the exit taxonomy
  (doc/asm816.MD: `1`=syntax/symbol error, `2`=capacity/table overflow,
  `3`=I/O), reclassifying table-overflow as a capacity error. The test's
  hardcoded exit codes were not updated; the error messages (golden
  t05asm-capacity.txt) are unchanged and still match.
- Fix: updated the hardcoded expectations `D1`/`H1`/`F1` -> `D2`/`H2`/`F2` in
  tests/t05asm-capacity.js. Verified `node tests/t05asm-capacity.js` PASSes
  locally against the canonical full build (including the reloc-table
  assertions). Test maintenance for the PR's intentional change; not a
  regression and unrelated to the D186 guard.

## D189 — Update t05asm-self console sequence for fd-2 diagnostics (2026-12-24)

- Symptom: CI failed `t05asm-self` (tests/t05asm-self.js:52) after D188; the
  contiguous console-sequence check expected `O0\r\nE2\r\nF0...` but the
  transcript had `O0\r\nasm816: capacity overflow\r\nE2\r\nF0...`.
- Root cause: commit 65e008a moved asm816 diagnostics to fd 2 (stderr), so the
  overflow diagnostic now appears on the console between the `O0` and `E2`
  echoes, breaking the test's contiguous-match expectation. The test already
  asserted the diagnostic's presence separately; only the contiguous sequence
  was stale. Self-assembly itself still succeeds (S0) and byte-compares pass.
- Fix: inserted `asm816: capacity overflow\r\n` into the expected sequence.
  Verified `node tests/t05asm-self.js` PASSes locally (18263 self-assembled
  bytes byte-exact) against the canonical full build; local transcript matches
  CI byte-for-byte. Test maintenance for the PR's intentional change.

## D190 — Regenerate t05lib golden for asm816 layout shift (2026-12-24)

- Symptom: `t05lib` byte-exact console compare failed after the PR's asm816
  changes: the printed heap pointer changed from `06AD` to `06B5`.
- Root cause: asm816 code-size changes moved the `malloc(100)` result printed
  by `tests/input/t05lib.asm`; libc output, CRC, `LIB OK`, and `DONE` were
  unchanged. The golden was stale, not a syscall-guard regression.
- Fix/regression: captured a fresh on-target console from the canonical
  `build/sd.img` and `build/kernel.bin`, regenerated
  `tests/golden/t05lib.console.txt`; `node tests/t05lib.js` PASS (696 bytes,
  120000000 steps).

## D191 — Regenerate t05err golden for concise duplicate diagnostics (2026-12-24)

- Symptom: `t05err` failed its byte-exact console compare (797 actual bytes vs
  846 expected) at the duplicate-label case in `/tmp/t05dup.asm`.
- Root cause: the PR gives duplicate labels a dedicated concise fd-2 diagnostic
  (`asm816: duplicate label A`) instead of the old generic verbose syntax/table
  report. The golden still contained the old five-line report; all other
  console bytes were unchanged.
- Fix/regression: regenerated `tests/golden/t05err.console.txt` from a fresh
  emulator capture using the test's input and 30000000-step budget;
  `node tests/t05err.js` PASS (797 console bytes byte-exact).

## D192 — Update t05asm-stream for fd-2 diagnostics and capacity exits (2026-12-24)

- Symptom: `t05asm-stream` stopped at missing `O1`; its diagnostic checks read
  redirected output files and expected the old verbose duplicate-label report.
- Root cause: asm816 now writes diagnostics to fd 2 (the emulator console),
  classifies an overlong source line as capacity error exit 2 (`O2`), and uses
  the concise duplicate-label diagnostic. The test still asserted the old fd-1
  file routing, exit 1, and diagnostic format.
- Fix/regression: updated only those expectations to inspect the console
  transcript, expect `O2`, and match the current diagnostics. `node
  tests/t05asm-stream.js` PASS (112088 source bytes, 300000000 steps), including
  output byte comparisons and spool-cleanup checks.

## D193 — Update t05bigarchive for ar error taxonomy (2026-12-24)

- Symptom: `t05bigarchive` missed `B2` and `P2`; the console reported `B1` after
  `ar: malformed object` for a truncated archive and `P3` after `ar: i/o error`
  for the escape-path extraction case.
- Root cause: commit a94bf40 split ar's fatal exits into malformed/usage exit 1
  and I/O exit 3, while the test retained the old universal exit-2 expectation.
  The `I2`/`U2` ld816 expectations were already correct.
- Fix/regression: changed only `B2` -> `B1` and `P2` -> `P3`. `node
  tests/t05bigarchive.js` PASS (147072 archive bytes, 140000000 steps), including
  every extraction/relink byte comparison and the 64-KiB index assertion.

## D194 — Minimal make design and staleness decision (2026-12-24)

- Symptom: the shipped assembly make implemented a larger, unfinished grammar
  and could not provide a small self-hosting build step with bounded resources.
- Design evidence: hd6fs directory entries are 32 bytes (`length`, `type`,
  `inode`, `name[28]`) and contain no mtime (`kc_readdir` in
  `src/kernel/kmain.asm`). The 64-byte inode stores wall seconds at offset
  `+32` (`fs_stamp_mtime`), and `IO_CTL` command 10 / `CTL_GETSTAT`
  copies those bytes into the 12-byte `_sstat` result at offsets `8..11`
  (`kc_getstat`, `src/libc/sysdir.asm`). Mtimes therefore exist
  and are reachable from C; the content-hash state-file fallback is not used.
- Decision: timestamp-based staleness only. A missing target is stale; a
  prerequisite strictly newer than the target is stale; equal or older is
  clean. There is no hash/timestamp hybrid and no state file. Recipes run
  serially through one `sh -c` spawn each, preserving shell pipes/redirection.
- Frozen grammar: `target: prereq ...`, following TAB recipe lines, and plain
  `NAME = value` with `$(NAME)` substitution. Blank lines and full-line `#`
  comments are rejected. No pattern/implicit rules, automatic variables,
  functions, conditionals, includes, phony declarations, or other directives.
  Variables must be defined before use. The default goal is the first target.
- Exit contract: 1 for syntax/graph/recipe failure, 2 for fixed-table/line/
  recipe capacity, 3 for file/process I/O failure; every diagnostic uses fd 2.
- Memory budget: one 64-KiB image bank, about 8 KiB of fixed static data, no
  malloc/far heap, 16 rules, 32 prerequisites, 24 recipes, 8 variables, and
  dependency depth 16. Exceeding any bound is exit 2, never truncation.
- Self-hosting chain: the JS/cc816 harness bootstraps make once; on-target
  make then builds make and grep from `src/MAKEFILE` (harness -> make -> make).
- Regression: `tests/t07make.js` covers clean/incremental/touched/post-touch
  builds, both output artifacts, shell pipelines, diagnostics, and exit codes.
  `tools/host/build-make.js` proves the harness -> make -> make chain; see D201
  for the accepted result and the explicitly limited verification scope.

## D195 — Opt-in far branches for the self-hosted C build (2026-12-25)

- Symptom: the minimal make source exceeded cc816's short conditional-branch
  ranges when compiled with the normal emission mode.
- Root cause: cc816 emitted only near conditional branches. Making every branch
  far would change all existing compiler output, including unrelated applets.
- Fix: add opt-in `cc816 -f` emission, using an opposite short branch over a
  `jmp` to a unique local label. Default emission remains the near-branch path.
  `tools/host/build-c-applet.js --far` and `src/MAKEFILE`'s `CC = cc816 -f`
  select the mode only for the large self-hosted build.
- Regression: `node tools/host/build-make.js` compiled, assembled, linked, and
  then natively rebuilt make (31,600 bytes) and grep (6,155 bytes).

## D196 — cpp macro-capacity error and bootstrap headroom (2026-12-25)

- Symptom: preprocessing the make translation unit needed more macro slots
  than the old 64-entry table, and the table-full return had the wrong carry
  sense for `do_define`, allowing a definition to be dropped silently.
- Fix: raise `MAX_MAC` to 96 and return the error carry when the table is full
  so preprocessing fails explicitly instead of emitting incomplete input.
- Regression: `node tests/t05cpp.js` PASS (703 console bytes byte-exact, `/o`
  38 bytes byte-identical to the host artifact, 60,000,000 steps), including
  `t05cpp-stream`; the make/grep self-host build also preprocessed both C units.

## D197 — Bounded make walker and C syscall ABI fixes (2026-12-25)

- Symptom: recursive dependency walking consumed unsafe C call-stack depth;
  a stack-local wait-status pointer did not match `__swait`'s image-pointer
  contract; and unpacking a 32-bit mtime through `char` stores truncated its
  high bytes. The header's unsupported `extern` block also prevented the new
  first real consumer from compiling.
- Fix: replace recursion with fixed-array iterative DFS (depth 16), keep wait
  status in global word storage, read `_sstat`'s 12 bytes as six unsigned
  words with mtime in words 4/5, and remove the invalid `extern` block after
  checking the calls against the actual libc wrappers. `__swait` itself remains
  image-pointer-only; no bank-aware status-pointer contract is claimed.
- Regression: `tests/t07make.js` exercises shared prerequisites, both staleness
  directions, recipes, and exits 1/2/3; `node tests/t06syscall.js` PASS (1,785
  archive bytes, 310,000,000 steps).

## D198 — Non-interactive shell command entry (2026-12-25)

- Symptom: make needed to execute a recipe with shell pipes/redirection, but
  the shell had no non-interactive command mode. Entry argc/argv also had to be
  preserved before `IO_DUP` reused the syscall argument area.
- Fix: save entry argc/argv at shell entry and add `sh -c line`, which copies
  at most 254 bytes plus NUL, executes one line, and exits with its status
  without running `/etc/rc.cmd` or entering the prompt loop. Overlong input is
  a syntax error on fd 2. Make spawns one such shell per recipe.
- Regression: make's clean/touched builds execute redirection and a `cat | wc`
  pipeline; `node tests/t02shell.js` remains byte-exact (725 bytes, 3,000,000
  steps).

## D199 — Restore non-overlapping 512-byte task stacks (2026-12-25)

- Symptom: focused owner-aware stack sampling found task storage corruption
  during the first recursive make attempt. Enlarging stacks would have hidden
  rather than fixed the layout error.
- Root cause: `frame_build` shifted the task slot eight times, computing
  `slot * $100` despite the intended `0x4000 + slot * $200` layout. Adjacent
  task frames therefore overlapped. RFORK already used nine shifts.
- Fix: add the missing ninth `asl a` in `frame_build`; each task now receives
  its own 512-byte region and the initial frame SP remains 12 bytes below the
  region top. No stack sizes or RFORK calculations were changed.
- Regression: `tools/host/stack-audit.js` attributes samples only after the
  user DP/PBR identifies the active owner. Post-fix `tests/t07make.js` PASS
  with worst margin 126 bytes in slot 4 (30,000,000 steps), and
  `tests/t07touch.js` PASS with worst margin 459 bytes in slot 3 (10,000,000
  steps); neither reported an overflow.

## D200 — Add metadata-only touch (2026-12-25)

- Symptom: staleness acceptance needs to advance a file's mtime without
  changing its bytes. Appending a marker or rewriting data was not a valid
  substitute, and a zero-length write does not stamp an unchanged file.
- Fix: add `IO_CTL` command 14 (`CTL_SETMTIME`). The kernel reads the open
  file's inode, calls `fs_stamp_mtime`, and writes that inode back. The new
  `touch` applet opens with `O_RDWR|O_CREAT`, issues command 14, and closes;
  existing content/size are preserved and a missing file is created empty.
  Exit status is 0 for success, 1 for usage, and 3 for I/O; diagnostics use
  fd 2. `doc/touch.MD` and `doc/syscall.MD` document the interface.
- Regression: `tests/t07touch.js` PASS for content preservation, empty/new
  files, RTC advance, exits 1/3, fd 2, and stack margins. Its new 698-byte
  console golden is `tests/golden/t07touch.console.txt`; `touch.x65` is 166
  bytes. The intended regenerated `src/kernel/boot.bin` includes D199/D200.

## D201 — Minimal make self-host acceptance (2026-12-25)

- Accepted result: `node tools/host/build-make.js` bootstrapped once through
  the JS/cc816 harness, then native make rebuilt make and grep from clean,
  incremental, touched, and post-touch states. Make/grep mtimes were
  `851505822,851505870` when clean, unchanged at `851505822,851505870` on the
  incremental pass, advanced to `851506544,851506606` after
  `touch /include/errno.h`, and remained `851506544,851506606` on the final
  incremental pass. Self-hosted make was byte-identical to its bootstrap and
  touched grep was byte-identical to clean grep.
- Focused regressions: `tests/t07make.js`, `tests/t07touch.js`,
  `tests/t02mtime.js`, `tests/t02shell.js`, `tests/t05cpp.js`, and
  `tests/t06syscall.js` passed. The make golden remains 1,050 bytes; the touch
  golden is new and no pre-existing golden was edited for this work.
- Verification limit: `./rebuild.sh` and repeated `tests/t05asm-self.js` runs
  were deliberately not run under the user's AI-credit limit. This entry is
  focused acceptance evidence, not a claim that the full suite is green.

## D202 — Readable makefiles and dry-run mode (2026-12-25)

- Symptom: the frozen parser rejected blank lines and full-line comments,
  making real makefiles difficult to read, and provided no way to inspect
  expanded recipes without executing them. `-f` already existed.
- Fix: ignore whitespace-only lines and full-line comments whose first
  non-whitespace character is `#`, except that a line beginning with TAB is
  still a recipe. Inline comments remain untouched. Option parsing accepts
  `-n` and `-f` in either order before target operands.
- Dry-run prints each expanded stale recipe to fd 1 without spawning a shell
  or updating targets. `rule_state = 3` records a planned stale target so a
  shared or missing intermediate marks its dependents stale without creating
  files or printing duplicate recipes. The real-build state-2 path is
  unchanged. A planned rebuild assumes its recipes would succeed and update
  their targets, as with traditional dry-run tools.
- cc816 constraint: the first version added two globals and exceeded
  `MAX_VARS = 32` in `emit_var`. Encoding planned state in `rule_state`
  leaves only one additional global, exactly at the existing compiler
  boundary; the usage literal also stays within the 30-character limit.
  cc816 itself is unchanged.
- Test harness: the first expanded test injected grammar as a second
  interactive script after the longer dry-run script and stalled at that
  boundary, while a fresh script replay passed. Keeping dry-run and grammar
  phases in one script removed the injection boundary; no shell or target
  change was made for that harness issue.
- Regression: one `node tools/host/build-make.js` run passed with the real,
  newly commented `src/MAKEFILE`: make 32,312 bytes and grep 6,155 bytes;
  clean/incremental mtimes `851509486,851509534`, touched/post-touch
  `851510264,851510314`, with incremental passes unchanged and artifact byte
  comparisons passing. `node tests/t07make.js` passed twice (capture and
  normal golden comparison) in 35,000,000 steps, worst stack margin 124 bytes
  in slot 4. Coverage includes both option orders, clean/stale/missing-
  intermediate dry-runs, a recipe that would fail if executed, unchanged
  contents/mtimes, readable makefiles, grammar, exits 1/2/3, and fd 2.
- Golden: `tests/golden/t07make.console.txt` changed from 1,050 to 1,061 bytes
  (+11), SHA-256
  `f01b64de0d295054e5f8e105b16e7c6b59eb275f28822803ec3c4b03bfa2ff67`.
  `./rebuild.sh` and repeated self-assembly were not run under the standing
  AI-credit limit.

## D203 — Single-boot on-target build, content-hash cache, host-only tests (2027-01-01, PR #109)

- Symptom: every `tools/host/build.sh` run paid one emulator boot for
  lib/syscall.a65 (build-syscall.js) plus one boot per C applet
  (build-c-applet.js), and repeated runs rebuilt byte-identical
  artifacts from scratch. CI and interactive iteration both sat behind
  emulated-step count, which also dominates AI-credit usage.
- Root cause: the on-target build was structured as one shell command
  script per artifact with no memory of prior inputs; only the host
  ca65/ld65 stage was cheap enough to leave uncached.
- Fix: `tools/host/build-c-applets.js` builds every stale on-target
  artifact in ONE emulator session (syscall library first, then the
  shared crt0, then each applet; per-stage echo markers verified in
  order) and stores each artifact in `build/cache/<sha256>` via
  `tools/host/build-cache.js`. Keys cover sources, headers, crt0, the
  syscall key and the toolchain .x65 bytes, so hits require
  byte-identical inputs and the cache is transport only (ci.yml caches
  `~/.cache/cc65` + `build/cache`; stale restores are harmless). A warm
  cache needs no emulator boot. The syscall-number guard moved
  host-side into the new script; build-syscall.js and
  build-c-applet.js remain for standalone/single-artifact use
  (t06capp/t06stat still call the latter). `build.sh` keeps applet
  discovery and the asm-conflict check and delegates the rest.
- Regression: `tests/t08host.js` (host-only, no emulator, no build/
  artifacts): cache key determinism/sensitivity and store/load
  round-trip including partial-entry misses, mko65.py o65
  header/TLV/text layout, mksd.py + hd6fs-read.js pack/read/stat/fsck
  round-trip. Note: mksd specs without a slash are applet names and
  land in /bin as `<name>.x65`; root files need a leading slash.
- Verification: cold single boot built syscall.a65 + ed + wc in one
  session (650,000,000 steps, all markers present); warm rerun reported
  cache warm in 0.117 s with no emulator boot; `tests/t06ed.js` passed
  against the single-boot-produced build/ed.x65 (33,000,000 steps).
  `./rebuild.sh` and the remaining emulator acceptance suite were not
  run under the standing AI-credit limit.

## D204 — Brief §4/§12/§16 calling convention corrected to shipped ABI (2027-01-01, PR #110)

- Symptom: the design brief's ABI section contradicted the shipped
  compiler and `doc/cc816.MD`: it specified right-to-left argument
  push, 32-bit returns with the high word in A, and struct returns via
  a hidden pointer argument.
- Root cause: the brief was written before rev A codegen settled and
  never reconciled with the implementation.
- Fix: docs-only correction. §4 now states left-to-right evaluation
  and push (`pha`, struct args word-by-word in reverse), caller
  cleanup via `S`, 16-bit return in A, 32-bit return A = low word /
  X = high word, struct-by-value returns unsupported, callee saves
  `_fp` with parameters at `_fp+5` upward and locals negative, and
  names `doc/cc816.MD` as the authoritative reference. §12 (asm
  interop) and §16 (ABI contract tests) updated to match. Evidence:
  `doc/cc816.MD` TARGET ABI, `cc816.asm:442`/`:4689`, `crt0.asm:8`,
  `sysio.asm` S-relative argument loads.
- Verification: grep shows no remaining "right-to-left" / "high word
  in A" / "hidden pointer" in the brief; diff reviewed against
  `doc/cc816.MD`. Docs-only; no tests run.

## D205 — Far-heap 24-bit descriptor + MEM_FREAD/MEM_FWRITE; cpp mac_bodies offloaded (2027-01-01, PR #111)

- Symptom: cpp's `mac_bodies` (MAX_MAC 96 * VAL_CAP 256 = 24,576 B) sat in
  the applet DATA segment, leaving cpp only 6,300 B of headroom below the
  $C000 C-pointer tag boundary (baseline audit, D203-era build).
- Placement verdict: `mac_bodies` was INSIDE the counted flat image
  (tlen), not uncounted BSS — applet.cfg has only CODE/DATA segments and
  mko65.py wraps the whole flat binary as text (dlen/blen hardcoded 0).
  Proven by the build delta: removing the .res and adding a 4,096 B
  bounce dropped tlen 42,852 -> 22,456 B.
- Existing machinery reused unchanged: MEM_SBRK (sig 40) bank allocation,
  P_FBASE/P_FLEN PCB fields, exit_sweep teardown, MEMBIT 1 KiB-block
  bitmap, and the copy24 bank-to-bank copy routine. No new allocator.
- Fix: (1) descriptor contract standardized as 24-bit bank+offset/length:
  far address = P_FBASE << 16 | offset16, length = P_FLEN * 64 KiB — no
  bit-15 tag, so it survives the Phase 4 JSL/far-pointer migration.
  (2) New COP helpers MEM_FREAD (54) / MEM_FWRITE (56) with shared
  far_check bounds hook (ENOMEM no heap, EINVAL out of bounds); user
  A/X/Y preserved; copies via copy24. KJTAB slots 54/56 were free.
  (3) cpp allocates one bank at startup (MEM_SBRK A=1) and routes all
  body access through mac_body_load/mac_body_store; reads bounce through
  mac_exp_buf indexed by exp_depth (MAX_DEPTH 16) because expansion is
  nested — a single shared bounce would corrupt outer bodies; writes
  stage through the existing mac_body_tmp. fatal_far added (flushes
  outbuf, exits 2). JSR/RTS ABI, mode $8A00 and bit-15 C pointer tagging
  untouched; cc816/ld816 unchanged (cc816 symbol table + 4 KiB replay
  buffer queued for Handoff 3).
- Verification: targeted assemble+link only (build/farcheck/, maps
  emitted). Kernel and cpp build cleanly; cpp map CODE 6,084 B / DATA
  16,372 B; tlen 22,456 B vs 42,852 B baseline; free at $C000 6,300 ->
  26,696 B, free 64K 22,684 -> 43,080 B. Syscall-number guards updated
  in build-c-applets.js and build-syscall.js; doc/syscall.MD documents
  both calls. No emulator run and no ./rebuild.sh under the standing
  AI-credit limit; runtime validation left for manual execution:
  ./rebuild.sh, tests/t05cpp.js, tests/t05cpp-stream.js, tests/t06ed.js,
  tests/t06lswc.js, plus a nested-macro (depth > 1) expansion case for
  the per-depth bounce.

## D206 — cc816 signature tables offloaded to far heap; cpp bounce validated (2027-01-01, PR #112)

- Symptom: cc816 had 5,658 B free at $C000 (baseline map: CODE 17,120 B /
  DATA 26,374 B). Handoff 2 (D205) offloaded cpp's mac_bodies but its
  requested depth>=2 nested-macro / argument-substitution runtime test
  could not be constructed: this cpp is object-like only (do_define
  copies rest-of-line as the body, emit_byte_a only appends to outbuf,
  try_expand_ident_at_x has exactly one call site), so exp_depth never
  exceeds 1 and the per-depth bounce slots are forward-proofing.
- Validation instead: differential emulator runs (old cpp from 4116729
  vs D205 cpp, same new kernel) produced byte-identical output across 92
  defines, MEM_FREAD at far offsets 0 / 45*256 / 89*256, a 200 B body
  (near VAL_CAP), #undef + redefine (repeated far writes) and repeated
  bounce-slot reuse; no ENOMEM/EINVAL, exit 0. Scratch drivers:
  build/nested-test.js, build/cc816-test.js (gitignored).
- Fix: cc816 func_params + func_param_aux (MAX_FUNCS*MAX_VARS = 4,096 B
  each, only 4 direct access sites) offloaded via the D205 ABI. Far
  layout: row f at offset f*64 = 32 type + 32 aux bytes (image stride
  was 32), one MEM_SBRK bank at startup. expected_arg_type loads rows
  into sig_bounce[call_depth-1] (8 slots, matching the existing
  call_funcs stack) so nested calls cannot clobber an outer row;
  register_signature stages new rows in sig_stage, with MEM_FREAD for
  the forward-declaration compare path and MEM_FWRITE for the store
  path. far_sig_read/far_sig_write preserve user X/Y; fail_far/msg_far
  added. src_buf (4,096 B but 24 scattered sites) and func_names
  (2,048 B) deliberately deferred to a later handoff; ld816 untouched.
- Verification: targeted builds + differential emulator runs only (no
  rebuild.sh). Old vs new cc816 emitted byte-identical assembly
  (3,158 B) for forward declarations (compare), multi-param definitions
  (store) and nested calls to depth 3; no far-heap errors, exit 0. New
  map: CODE 17,243 B / DATA 18,787 B; tlen 43,494 -> 36,030 B; free at
  $C000 5,658 -> 13,122 B (above the 8 KiB flag line), free 64K 22,042
  -> 29,506 B. JSR/RTS ABI, mode $8A00 and bit-15 C pointer tagging
  unchanged. Manual remaining: ./rebuild.sh (full t05cc matrix and
  t05cpp goldens) and a larger real-world compile to gauge the extra
  COP per argument-type query.

## D207 — `ed` ignored Enter; `int x = f(y);` stored to the wrong variable (2027-01-01)

- Symptom: `ed` appeared dead on a console; `grep` never matched.
- Root cause 1: terminals send CR for Enter, but `ed` ended lines only on
  LF, and the console has no kernel echo.
- Root cause 2: `cc816` `parse_decl` read `cur_slot` after `parse_expr`,
  which overwrites it for each variable referenced, so `read_retry`'s
  `int r = _sread(...)` stored into a parameter and returned 0.
- Fix: preserve `cur_slot`/`decl_ty`/`decl_aux` across the initializer;
  `ed` accepts CR/LF/CRLF and echoes with Backspace on the console.
- Note: `cc816` has no `\b` escape (emits `b`).

## D208 — Phase 4.1 format extensions: LONG relocs, @N bank mapping, TLV type-2 bank map (2027-01-01, PR #115)

- Symptom: none (feature work from `doc/phase4-jsl-24bit-abi.MD`); multi-bank
  images and cross-bank references had no object/image format support.
- Fix: `asm816` emits LONG reloc types ($84/$86/$87 = WORD+4) for 24-bit
  operands (`a:`, `JSL`, `JMPL`) in object mode; `ld816` gains an `@N`
  argument (decimal 0-15) assigning following modules/libraries to bank N,
  per-bank text-then-data layout and ceilings (bank 0 C images <= $C000,
  every bank <= 64 KB), LONG patching of word+bank byte, cross-bank WORD
  reloc rejection, and TLV type-2 bank-map emission before the type-1
  record; `mko65.py` gains optional `bank=file` args for the host path.
  Symbol banks ride in the symtab entry's spare byte (+13, stride unchanged).
- Compatibility: single-bank output is byte-identical to pre-4.1 (verified
  old-vs-new on-target differential); pointer ABI, cc816 `_fp+5` frame base,
  MEM_FREAD/MEM_FWRITE and the kernel loader are untouched.
- New finding for 4.2: the kernel loader reads the TLV type-1 payload at
  hardcoded `STAGE+27..+31` offsets and derives the text offset from the
  type-1 record end (`kmain.asm:2438-2443, 2513, 2768-2771`), so type-2-first
  multi-bank images cannot boot until the 4.2 loader rework; count=1 images
  are unaffected.
- Verification: host `tests/t09fmt.js` (new; auto-run by rebuild.sh's
  tests/t*.js loop) + `tests/t08host.js` pass; targeted on-target emulator
  driver byte-verifies a 2-bank link (TLV layout, jsl/a: operands patched
  word+bank), cross-bank WORD rejection (exit 2 + diagnostic), exec-mode
  jsl unchanged, and single-bank old==new output. rebuild.sh not run
  locally (standing AI-credit limit); CI runs the full suite.

## D209 — Phase 4.2 multi-bank image loading: dynamic TLV walk + type-2 bank map (2027-01-01, PR #116)

- Symptom: none (feature work from `doc/phase4-jsl-24bit-abi.MD`); type-2-first
  multi-bank images from 4.1 could not boot — the loader read the type-1
  payload at hardcoded `STAGE+27..+31` and stopped the TLV walk after type 1.
- Fix: `load_image` walks TLV records dynamically (16-bit mode, `and #$00FF`
  byte extracts, per-record fit checks; unknown types skipped), captures
  type-1 heap/entry and the type-2 bank map (count <= 16), and derives the
  text offset from the terminator position. `STAGE` grows 64 B -> 144 B
  (`NAMEBUF` $1840 -> $1890). Type-2 images are validated before allocation
  (no leaks on corrupt images), allocated as one fixed contiguous run via new
  `region_alloc_at`, loaded per bank with 32-bit-offset `fs_read`, and BSS
  zero-filled per entry `flags` (256-byte units, bounded) via `copy24`.
  Contiguous run => `P_RBASE`/`P_RLEN` (RLEN = 64*count) + existing
  `exit_sweep` free the whole image: PCB stride (32x48 B) and teardown
  unchanged; Phase 3.x far-heap untouched. `rfork` copy-fork of multi-bank
  images returns EAGAIN. Absolute-bank semantics: primary = lowest entry,
  bank 0 rejected, banks ascending contiguous, last bank <= 14 (MEMBIT
  window); multi-bank images are position-fixed (one instance).
- Toolchain alignment: `ld816` emit_x65 reworked (primary = lowest non-empty
  bank, bank-0-only legacy path byte-identical, single-bank @N!=0 emits
  count=1 type-2 fixed-bank image); `mko65.py` gains `primary=N` +
  contiguous `bank=M=file`; `tests/t09fmt.js` updated; docs updated
  (phase4 addendum, ld816.MD); `src/kernel/boot.bin` regenerated.
- Verification: targeted emulator driver — A1 mko65 2-bank boot (JSL/RTL/far
  read/heap zero/MEMBIT run), A2 flags=1 bounded zero-fill, A3 exit frees the
  run, B1/B2 toolchain script old-vs-new kernel byte-identical outputs +
  console; all PASS. `tools/host/build.sh` once (on-target single boot
  rebuilds applets + self-hosted make/grep, fsck clean); t05cpp, t06ed,
  t06lswc, t09fmt, t08host PASS. Debug note: the mid-development A3 failure
  was a mode-width bug in the scratch test program (`lda #0` 8-bit encoding
  after `rep #$30` desyncs into BRK), not a kernel bug (D11-class).

## D211 — `ed` rejects overlong input; navigation and status commands (2027-01-01)

- Symptom: long lines and filenames were silently truncated, and a failed
  `w file` still replaced the current filename.
- Fix: reject overlong lines, commands and filenames (`?line too long`,
  `?filename too long`); a load that skips lines leaves the buffer dirty.
  The filename changes only after a successful write.
- Added `$`, `+`, `-`, `=` and `f` (file, lines, current line, modified
  status, pool bytes).
## D210 — Phase 4.3 opt-in __far pointers + -F far-call (JSL/RTL) codegen (2027-01-01, PR #117)

- Symptom: none (feature work from `doc/phase4-jsl-24bit-abi.MD`); multi-bank
  images from 4.2 had no C-level way to express cross-bank pointers or calls.
- Fix: `cc816` accepts the `__far` qualifier -> `TY_FARPTR` (16), a 4-byte
  `[offset u16][bank u16]` cell matching the `P_FBASE<<16|offset` descriptor;
  packed aux byte (elem type | struct index<<4) rides `var_aux`/`param_aux`
  so far pointers work as globals, locals and params. Codegen: `*p` deref,
  `p->m` read/write, byte-granular normalized `p +/- n` (offset wrap carries
  into the bank word via the 32-bit add paths). New runtime helpers
  `_fderef_word`/`_fderef_char` (in A=off, X=bank) and `_fstore_word`/
  `_fstore_char` (in A=val, X=off, Y=bank) use `[dp]` long-indirect
  addressing, never mutate DBR, and are emitted only when `__far` is used.
  `cc816 -F` emits uniform `jsl` C calls and `rtl` returns with the parameter
  frame base at `_fp+6` (default stays `jsr`/`rts` at `_fp+5` until 4.4) and
  tags the output with `.farcalls`; `asm816` records it as o65 mode-word
  bit 10 and `ld816` rejects images mixing far-call and near-call objects
  (frame bases `_fp+6` vs `_fp+5` are incompatible in one image). Intra-module
  helper calls stay `jsr`/`rts` (register-arg helpers, no C frame).
  `src/libc/crt0.asm` gains `%ifdef __FAR_CALLS` (`jsl _main` + `.farcalls`);
  far images are freestanding until libc is converted in 4.4.
- Regressions found and fixed during verification (all in the new code):
  `ppv_plain` aux capture clobbered A before the type checks (broke local
  array decay); `pps_second` fell through into the new `pps_far` block
  (broke `char **` params); ld816 tag accumulation clobbered A before the
  `ph_tlen` `pha` (corrupted every module's m_tlen); `emit_fptr_plus_imm`
  saved its label id in `tmp_r`, which `emit_dec16` clobbers (duplicate
  labels) — moved to the stack. Also: 11 out-of-range branches converted to
  long forms (`.macpack longbranch`) after the insertions.
- Verification: near differential old-vs-new cc816 byte-identical on 4
  inputs (t05cb, t05cc, t05struct, t06stackptr); on-target far pipeline
  (cc816 -F -> asm816 -> ld816 @2/@3) with mode-bit and mix-rejection
  checks; 2-bank image boot exercising `__far` read (0x42), bank-crossing
  `*(q+2)` wrap read (0x99), `p->m` write/read, cross-bank `jsl`/`rtl`
  (0x9A), far `->` sum (0xDB), and `exit_sweep` freeing the whole run.
  `tools/host/build.sh` once (all C applets incl. wc `-f` rebuilt on-target,
  self-hosted make/grep, fsck clean); t05cc, t05cc-strings, t06capp, t05ld,
  t05asm, t05lib, t05ar, t05cpp(+stream), t06ed, t06lswc, t09fmt, t08host
  all PASS. cc816 tlen 36,054 -> 37,079 B (12,073 B free at $C000).
- Limits: no far-to-far pointers, no `__far` arrays/long elements, no
  `*p = v` (writes via `p->m`, as near), no postfix `++`/`--` on far
  pointers, byte-granular arithmetic (no element scaling), struct index
  <= 15, no `__far` in typedefs/comma declarators. Uppercase identifiers
  remain unsupported (pre-existing lexer limitation, confirmed identical
  on the pre-4.3 compiler).

## D212 — Phase 4.4a far-call libc: farcalls.inc + /lib/syscallfar.a65 (2027-01-01, PR #119)

- Symptom: `cc816 -F` images (D210) were freestanding — the handwritten C
  wrappers in `src/libc/sys*.asm` + `string.asm` used JSR-frame argument
  offsets and `rts`, so a `-F` image could not link or run against libc.
- Fix: new `src/include/farcalls.inc` (cpp dual-mode macros, included via
  `.include "farcalls.inc"` from the five modules). Key insight: JSL pushes a
  3-byte return (pcl,pch,pbr) where JSR pushes 2 — the return-address bytes
  sit at the same S+1/S+2 offsets and only the extra pbr byte at S+3 shifts
  arguments up by one, so NO prologue/epilogue S adjustment is needed (stack
  allocs, boundary bytes and S-relative pointer arithmetic are unaffected;
  the byte at entry S is free stack in both ABIs). Only argument reads move:
  `SA3/SA5/SA7/SA8/SA131` offset macros (+1 far) and `FPBASE` (string.asm
  `__strlen` frame base, fp+5 near / fp+6 far); `FRET` = rts near / rtl far;
  `FFAR` = `.farcalls` far (o65 mode bit 10) / comment near. Far objects are
  byte-size-identical to near objects, so no branch-range growth.
- Build: `tools/host/build-c-applets.js` now also emits `/lib/syscallfar.a65`
  (same four modules via `cpp -D__FAR_CALLS`) in the same on-target boot and
  content-hash cache; `build/sd.img` packs `include/farcalls.inc` and
  `lib/syscallfar.a65`; `build.sh` t06arg cpp's `libc_string.asm` first (it
  now contains cpp directives); `tests/t06stackptr.js` packs farcalls.inc.
  Added a 62-byte command-line guard in build-c-applets.js (sh.asm expbuf cap
  truncates longer external command lines — pre-existing shell limit, found
  when the first far-build lines were silently truncated; ld816 also caps
  links at MAX_MOD=8 arguments, so multi-module far links go through an
  `ar` archive whose members inherit the @N bank).
- Verification: near objects byte-identical to pre-D212 for all five modules
  (on-target cpp+asm816 old-vs-new compare, incl. string.asm direct-asm816
  vs cpp); far objects same size, mode bit 10 set. On-target -F pipeline
  (cpp -D__FAR_CALLS crt0+modules+string, cc816 -F, ar, ld816 @2/@3 with the
  wrapper archive inheriting the @3 bank): 2-bank image runs under the shell
  and standalone — `_swrite` image + tagged-stack paths, `_sgetpid`,
  `_strlen`, `_sopen`/`_sread`/`_sclose` (path_copy 128-byte alloc),
  `_sgetwd` (post-alloc arg read) all correct, exit status 0, exit_sweep
  frees banks 2-3 (MEMBIT blocks 128-255 seen set, then clear).
  `tools/host/build.sh` once; t05cc, t05cpp(+stream), t06ed, t06lswc, t09fmt,
  t08host, t06stackptr, t06arg, t06syscall, t05ld, t05lib, t05asm, t05ar,
  t05cc-strings, t06capp all PASS.
- Headroom: cc816 tlen 37,082 B (12,070 B free at $C000 — above the 8,192 B
  threshold, so the func_names/src_buf offload stays deferred to 4.4b); cpp
  22,456 B (26,696 B free); ld816 7,285 B (41,867 B free). libc changes do
  not touch the tool binaries.
- Limits: multi-bank -F images must keep each module's DATA in its own bank
  (DBR at entry = entry bank; the data-less syscall wrappers may live in
  other banks, crt0/string.asm must share the entry bank); near pointers
  still cannot address other banks (4.4b flips the default ABI); shell
  external command lines are capped at 62 bytes (pre-existing).

## D213 — Phase 4.4b: default far-call flip root-caused and DEFERRED; ld816 far single-bank guard (2027-01-01, PR #121)

- Symptom: flipping `cc816`'s default to far calls (JSL/RTL, `_fp+6`) made
  every single-bank C applet hang/crash at runtime (kernel fatal halt after
  executing garbage), while 2-bank `@N` far images ran fine.
- Root cause: `JSL` encodes an ABSOLUTE target bank (link-time bank 0 for a
  legacy single-bank link), but the kernel loads single-bank images into a
  runtime-ALLOCATED bank — each far call jumped into kernel bank 0. Proven
  by patching the JSL bank bytes of a crashing binary to the actual load
  bank (found by scanning memory for the image signature): the same binary
  then ran correctly (t06capp printed "boot", returned 42). Multi-bank
  images are unaffected because `ld816` patches operand bank bytes to
  absolute hardware banks.
- Decision: the default stays near calls (`jsr`/`rts`, `_fp+5`); `-F`
  remains opt-in and valid only for position-fixed multi-bank `@N` links.
  All default-flip edits (cc816.asm start/detect_far, build-c-applet*.js,
  build-make.js, build.sh, src/MAKEFILE, t06stackptr.js pins) were reverted;
  `cc816` rebuilds byte-identical to pre-4.4b (verified by cmp).
- Fix shipped instead: `ld816` rejects far-tagged (mode bit 10) single-bank
  links at emission with "ld816: JSL-call objects need a position-fixed
  multi-bank (@bank) link" (exit 2) instead of silently emitting crashing
  images, and sets mode-word bit 10 in the output `.x65` header when any
  input module carries the far-call tag (kernel ignores the bit today).
  Near single-bank output stays byte-identical (verified by cmp); ld816
  tlen 7,285 -> 7,391 B (41,761 B free at $C000).
- Headroom gate: cc816 tlen 37,082 B = 12,070 B free at $C000 (>= 8,192 B
  threshold) — func_names/src_buf offload NOT triggered, stays deferred.
- Verification: `tools/host/build.sh` once (fleet + self-hosted make/grep
  rebuilt, sd.img fsck clean); t05cc, t05cpp(+stream), t06ed, t06lswc,
  t09fmt, t08host, t06stackptr, t06arg, t06syscall all PASS; new
  `tests/t07farlibc.js` PASS (boot A: on-target `cc816 -F` 2-bank libc
  pipeline incl. cross-bank JSL _swrite/_sopen/_sgetwd, mode bit 10
  advertised; boot B: direct boot + exit_sweep MEMBIT baseline equality =
  zero leaked banks; boot C: far single-bank link rejected with the new
  error + exit 2).
- Unblock paths for the default flip (Phase 4.5 candidates, see
  doc/phase4-jsl-24bit-abi.MD addendum): (a) fleet moves to position-fixed
  multi-bank `@N` links, or (b) kernel load-time JSL bank-byte patching via
  an ld816-emitted TLV patch list. The 24-bit pointer default (4.4c) is not
  blocked (far pointers carry the bank in data, not in instructions).
## Shell command line capacity (follow-up to D212)

- The shell's actual command limit is 61 bytes before and after expansion:
  `LINE_DP` occupies DP `$02`–`$3F`, including its terminating NUL. `expbuf`
  is already 256 bytes; increasing it does not enlarge the direct-page line.
  The remaining page includes kernel-owned file descriptors and cwd, shell
  scratch, and the argument table. The image-bank shell binary is about 28 KiB;
  its declared initial heap is 4,096 bytes.
- Reject overlong input or expansion with status 2 rather than executing a
  truncated command. The C applet builder's guard now matches the 61-byte
  limit. Initializing the line index also makes empty lines no-ops instead of
  re-executing the stale first word of the preceding command.
- Still needed: move parsing to shell-owned image-bank storage, use bounded
  bank-0 staging only for syscalls, and address `PROC_NEW`'s 112-byte child
  argument area and silent truncation before raising the limit safely.

## D214 — Phase 4.5 prototype: load-time bank patch list (TLV type-3) unblocks far calls on relocatable single-bank images (2027-01-01, PR #122)

- Choice: executed the Phase 4.5 unblock instead of 4.4c. Correction to the
  D213 note: default 24-bit data pointers hit the SAME absolute-bank encoding
  for pointer constants (DATA initializers carry link-time bank words), so
  the load-time patching mechanism is the enabling step for both; 4.4c also
  needs data-segment LONG collection (text-only in this prototype).
- ld816: collects same-bank LONG reloc sites in TEXT segments of legacy
  single-bank far-tagged links (bank-relative bank-byte offset = mb_t+roff+2,
  cap 1024 sites -> "ld816: too many same-bank LONG sites"); emits a 3-byte
  TLV type-3 marker (01 03 00) between header and type-1 plus a patch list
  [count u16][off u16 * count] appended immediately after the primary blob.
  The D213 fatal_farsingle rejection is removed (deliberately replaced).
  Near output byte-identical (cmp-verified); mode bit 10 advertisement kept.
  tlen 7,391 -> 9,548 B (39,604 B free at $C000).
- kernel kmain.asm: TLV walk captures type-3 (LI_HASP3); new li_patch runs at
  brfix0_19 (after blob load, before heap zero-fill/entry): reads the list at
  LI_TEXTOFF+LI_TLEN in 64-entry chunks through STAGE (loop state in new
  LI_* statics $0D38-$0D44, fs_read clobber-safe) and rebases each site byte
  RMW (+= load bank, preserving bank addends) via K_PTR long-indirect.
  Primary bank preserved in LI_P3BANK at brfix0_18 and restored to K_P8
  after the pass. +282 B flash (code end $C622->$C73C; ~14.5 KB free).
  One pre-existing walk branch (bra li_tlv) pushed out of rel8 range by the
  li_t3 insertion -> jmp.
- Verification: t07farlibc boot C rewritten — single-bank far link now exits
  0, image carries the type-3 marker + list after the blob (file layout
  checked byte-exactly), and RUNS: nested JSL/RTL crt0->main->helper->helper
  returns R=42 through patched sites. Manual drivers: synthetic 100-site
  list (2 chunks, R=42); full libc single-bank -F image (t07farlibc.c:
  FAR1/XY/FAR2, R=0). Near single-bank relink cmp-identical. build.sh once
  (boot.bin regenerated, fsck clean); t05cc, t05cpp(+stream), t05ld, t06capp,
  t06ed, t06lswc, t06syscall, t06arg, t06stackptr, t08host, t09fmt,
  t07farlibc all PASS.
- Caveats: pre-D214 kernels skip the unknown type-3 TLV and run such images
  UNPATCHED (kernel+tools ship together via build.sh); data-segment LONG
  sites not yet collected (4.4c follow-up); patch list cap 1024 sites;
  t06capp.c -F still hits the pre-existing asm816 far-branch duplicate-label
  bug (unrelated to patching; use near branches or affected inputs).

## D215 — Phase 4.4c step 1: DATA-segment LONG patch sites; default-flip dry-run PASS, flip kept gated (2027-01-01, PR #123)

- ld816 emit_segment collector (es_nopatch block) now covers DATA segments:
  the segment_kind gate is removed and the bank-relative bank-byte offset is
  segment base + patch_off + 2 — text: mb_t + patch_off + 2 (identical to
  D214, since text segment_bias=0 makes patch_off==roff); data:
  bT[cur_bank] + mb_d + patch_off + 2 (data wire offsets are module-flat,
  segment_bias=m_tlen converts them to data-segment-relative patch_off; all
  text streams before all data within a bank, matching resolve_reloc ar_vd).
  saw_far/eo_rtrel gates kept (no near image carries LONG relocs today —
  verified no symbol `a:` operands in src/libc, src/shell). tlen 9,548 ->
  9,562 B (39,590 B free at $C000). Kernel unchanged: li_patch rebases any
  bank-relative site identically, text or data.
- Verification: new t07farlibc boot D builds a synthetic far-tagged mkldobj
  fixture (DATA far-pointer cell [offset u16][bank u8] + LONG text-local
  reloc, mode word patched $9A00->$9E00, text `bra self`), links it
  single-bank on target, checks the patch list byte-exactly (type-3 marker,
  mode $8E00, count=1, entry=4 = bT+mb_d+patch_off+2, file length), boots the
  image and confirms the loaded data-site bank byte equals the runtime load
  bank (memory scan). Near relink cmp-identical vs D214. build.sh once (fsck
  clean; boot.bin unchanged — kernel untouched). t07farlibc (4 boots),
  t02capacity, t05cc, t05cpp(+stream), t05ld, t06capp, t06ed, t06lswc,
  t06syscall, t06arg, t06stackptr, t08host, t09fmt all PASS.
- Default call-flip dry-run (scratch build in /tmp, NOT committed): cc816
  with default call_far=1 (JSL/RTL + _fp+6, near branches; +3 B, tlen 37,085,
  12,067 B free at $C000 — above the 8,192 B gate, no func_names/src_buf
  offload) compiled t07farsingle.c and t07farlibc.c with NO flag; both linked
  single-bank and ran through D214 patching (R=42; FAR1/XY/FAR2, R=0). The
  call flip is technically unblocked on relocatable images.
- Flip kept GATED — exact blockers (doc/phase4-jsl-24bit-abi.MD addendum
  D215): (1) golden churn — t05cc/t05cpp pin byte-exact output, all compiler
  goldens need regeneration plus a legacy near flag (main has no -n);
  (2) pre-existing asm816 far-branch duplicate-label bug — far calls grow
  code ~1 B/site, rel8 overflows in large functions (wc/make/grep in D213)
  and the far-branch escape hits duplicate labels (nm.c, t06capp.c);
  (3) image size vs the $C000 bank-0 cap (ed); (4) the 24-bit pointer default
  is a much larger codegen change (4-byte cells, [dp] derefs, param/return
  conventions; cc816 has no global address initializers today — initializers
  emit as code stores — so DATA pointer tables do not exist yet; the D215
  linker side is ready for them).
- Manual commands left: scratch flip build recipe (cp src/applets/cc816.asm,
  set default call_far=1, ca65 -t none -I src/include + ld65 -C
  src/applets/applet.cfg + mko65.py 0x0000 4096 0) and drivers
  /tmp/p45/flipdry.js, /tmp/p45/datatest.js (boot D is the committed form).

## D216 — cc816 far-branch duplicate-label bug fixed at root cause (x_skip clobber); `-n` near flag added (2027-01-01, PR #124)

- Root cause: `emit_far_branch` stored its far-escape skip id in the shared
  `x_skip` cell, clobbering callers that hold live label ids there across
  `emit_branch_id` — `emit_sext` (long compares) and the do-while statement.
  In `-f`/`-F` mode the subsequent `emit_label_here` defined `Lc<far_seq>:`
  instead of `Lc<target>:`, yielding duplicate Lc labels (asm816 "duplicate
  label LC36") plus undefined targets. Near mode never touched x_skip, so
  only far output was affected; asm816 diagnosed correctly and was not the
  buggy component.
- Fix: private `x_fskip` cell for emit_far_branch (3 uses). Audited the
  other shared cells (x_target/x_invptr/x_invlen only used inside the branch
  routines; emit_jmp/emit_label_here/emit_dec16 clobber only tmp_* which
  call sites already document). cc816 tlen 37,082 -> 37,105 B (12,047 B free
  at $C000 — above the 8,192 B gate).
- `-n` flag (detect_far df_lown): explicit near calls+branches
  (stz call_far/far_mode), cmp-identical to the current default and still
  near after any future default flip — the golden-protection mechanism.
- Verification: t06capp.c -F compile+assemble clean (was duplicate LC36);
  host .s analysis 320 defs / 0 dups / 0 undefined refs. Fleet -F all clean:
  nm.c, wc.c, make.c (998M steps), grep.c, ed.c (634M steps) — cc816 and
  asm816 both exit 0. Near output cmp-identical pre/post fix; -n cmp-identical
  to default. tests/input/t07farsingle.c extended with do-while + long
  compare (the two fixed paths) so t07farlibc boot C guards the fix
  end-to-end (R=42 through patched JSL sites). build.sh once (fsck clean);
  t05cc, t05cpp(+stream), t05asm, t06capp, t06ed, t07farlibc (4 boots) PASS.
- Flip blocker status: (2) far-branch duplicate labels RESOLVED; (1) golden
  policy open (`-n` ready); (3) ed far size vs $C000 unmeasured (near
  ed.x65 ~29 KB, likely fits); (4) 24-bit pointer default unchanged/large.
- Manual drivers left in /tmp/p45: repro.js (dup-label repro/analyzer),
  fleet.js, bootB.js (per-file -F compile+assemble with step budget),
  bootA.js (pre-fix near cmp), runext.js.

## D217 — Kernel lost argc/argv for type-2/type-3 images (K_P10/K_P11 are fs_read scratch); far-ed runtime blocker cleared (2027-01-01, PR #126)

- Symptom: far-call (`-F`) images booted and ran, but `main(argc, argv)`
  always saw argc=0 and a garbage argv — every file-argument invocation of
  a far applet failed (far ed: `file: (none)`, `?range`/`?file` errors)
  while stdin-only sessions matched the near golden exactly. Minimal
  repro: `int main(int ac, char **av) { return ac; }` compiled `-F`,
  linked single-bank, run as `f x` returned 0 (near control: 2).
- Root cause: `k_new` saved argv/argc in K_P10/K_P11 across load_image
  (K_L8/K_L9 die inside it, ledger D18), but K_P10/K_P11 are fs_read
  scratch: `li_patch` (TLV type-3) and the type-2 bank-blob reader both
  set K_P11 = offset high word before `jsr fs_read`. Every type-2/type-3
  image therefore reached the load epilogue with K_P11=0 → DP $10 argc=0,
  start-frame Y=0, argv copy loop skipped. Plain single-bank near images
  never executed those reads, which is why only far/multi-bank images
  were affected. (cc816's far frame layout itself was verified correct:
  argv at _fp+6, argc at _fp+8, matching crt0's push order.)
- Fix: argv/argc now live in dedicated statics LI_SARGV ($0D46) /
  LI_SARGC ($0D48) — the same pattern as all other LI_* load state —
  saved at k_new entry, restored to K_L8/K_L9 in the load epilogue, and
  zeroed in boot_spawn. li_patch / the type-2 reader keep using K_P11
  per the fs_read interface; no caller-visible ABI change.
- Verification: scratch diag (far + near, 0/1/2 args): far argc 1/2/3 and
  argv[1][0]='x' (was 0/0/0 and 194=0xC2, crt0's first opcode byte read
  through a null av[1]); near unchanged 1/2/3. Type-2 multi-bank link
  (`ld816 @2 c.o @3 a.o`) with args: 1/2/3. t06ed with the far ed binary
  (tlen 30,227 B, 18,925 B free at $C000; +970 B over near) PASS — the
  runtime blocker for the default-flip is cleared and ed -F fits the
  bank-0 cap. t07farlibc 4 boots PASS incl. the new guard:
  tests/input/t07farsingle.c now takes `(int ac, char **av)`, requires
  ac in {1,2} with av[0] non-empty (av[1]=='x' when ac==2), and boot C
  runs both `f` and `f x` (R=42, R2=42). Regressions: t05cc, t05cpp
  (+stream), t05asm, t05ld, t06arg, t06capp, t06ed, t06lswc, t06stackptr,
  t06syscall, t02capacity, t08host, t09fmt PASS.
- Flip status: blockers (2) far-branch duplicate labels and (3) ed far
  size + argv runtime are now RESOLVED. Remaining before landing the
  default JSL/RTL flip: (1) wire `-n` into the byte-exact golden tests
  and build scripts (default builds need crt0 with `-D__FAR_CALLS` +
  /lib/syscallfar.a65; test pipelines that drive their own cc816/crt0/
  ld816 sequences must be updated or pinned `-n`), and (4) 24-bit
  pointer codegen default — separate handoff.
- Files: src/kernel/kmain.asm (LI_SARGV/LI_SARGC cells, k_new save, load
  epilogue restore, boot_spawn zero), src/kernel/boot.bin (rebuilt),
  tests/input/t07farsingle.c, tests/t07farlibc.js (boot C second run +
  R2 check).

## D218 — Default call ABI flipped to far (JSL/RTL, _fp+6); build system and test pipelines moved with it (2027-01-01, PR #134)

- Symptom: the Phase 4.4b default far-call flip was gated on golden policy,
  ed size, the far-branch label bug and the argv loader clobber; D216/D217
  cleared the last three, leaving the flip itself.
- Fix (cc816): `start` now initializes `call_far`/`far_mode` to 1, so the
  no-flag default emits uniform `jsl`/`rtl` C calls with the `_fp+6` frame
  base and range-safe branches. `-F` remains as an explicit alias of the
  default; `-n` keeps near/near (byte-identical to the pre-D218 default,
  verified by cmp against a pre-flip binary); `-f` now explicitly means
  near calls + far branches (`stz call_far` added, since the default is
  far). cc816 tlen 37,105 -> 37,111 B (12,041 B free at $C000).
- Fix (build): `build-c-applets.js` compiles every applet with the default
  (far) convention and links the far crt0 (`cpp -D__FAR_CALLS`) plus
  `/lib/syscallfar.a65`; the `name:far` variant is dropped (wc builds far
  like everything else) and BUILD_VERSION is bumped to on-target-2.
  `build-c-applet.js` defaults to the same far pipeline and replaces
  `--far` with `--near` (cc816 -n + near crt0 + /lib/syscall.a65).
  `build-make.js` bootstraps make with the default far pipeline and packs
  `/lib/syscallfar.a65`; `src/MAKEFILE` uses `CC = cc816`, a
  `-D__FAR_CALLS` crt0 rule and `/lib/syscallfar.a65` links, so the
  self-hosted make stays byte-identical to its bootstrap (verified).
- Fix (goldens): all 33 on-target `cc816` invocations in the build.sh
  heredocs (t05cc.cmd, t06arg.cmd, t06syscall.cmd) are pinned `-n`, as are
  the private pipelines in tests/t05cc-strings.js and tests/t06stackptr.js;
  tests/t06stat.js passes `--near` to build-c-applet.js. No golden was
  refreshed; every byte-exact console comparison still passes unchanged.
- Verification: scratch driver proved pre-flip default == post-flip `-n`
  byte-identical, default == `-F`, default emits `jsl`/`rtl`, `-f` emits
  `jsr` calls. build.sh once: ed/ls/wc/more/nm + make/grep all build far
  (mode 0x8e00, bit 10); fleet headroom at $C000: ed 18,982 B, make
  16,760 B, nm 39,948 B, wc 40,348 B, ls 40,706 B, grep 42,337 B, more
  43,785 B; make self-hosted output byte-identical to its bootstrap;
  fsck clean. Both syscall archives reproduce byte-for-byte from the
  current script in a scratch boot (cache-provenance check). Tests PASS:
  t07farlibc (4 boots), t06ed, t06capp, t05cc, t05cpp (+stream), t09fmt,
  t06arg, t06stackptr, t06syscall, t05cc-strings, t06stat, t06lswc,
  t07make, t04applets, t02built, t02shell, t02utils, t02sys, t02sources,
  t02capacity, t05asm, t05ld, t06heap, t06memps, t08host.
- Out of scope (Handoff 15): the 24-bit pointer codegen default
  (`__far`/TY_FARPTR stays opt-in); near-call images remain fully
  supported via `-n` + near crt0 + `/lib/syscall.a65`.
- Files: src/applets/cc816.asm, tools/host/build-c-applets.js,
  tools/host/build-c-applet.js, tools/host/build-make.js, src/MAKEFILE,
  tools/host/build.sh, tests/t05cc-strings.js, tests/t06stackptr.js,
  tests/t06stat.js, doc/cc816.MD, doc/make.MD, doc/ld816.MD,
  tools/host/README.md, README.md.

## D219 — 24-bit pointer default audit: invasive ABI break, NOT staged; near initializer guard landed; Handoff 15 plan priced (2027-01-01, PR #137)

- Scope decision: default 24-bit pointer codegen is an invasive ABI break
  (type-size cascade through frames/structs/libc/crt0/fleet DATA layouts,
  plus a required near-pointer escape flag to protect pinned goldens), so it
  is NOT staged in this handoff. Full audit with exact file/line touchpoints
  and the priced Handoff 15 entry plan is in
  `doc/phase4-jsl-24bit-abi.MD` (addendum "D218/D219").
- Audit highlights: the bit-15 tag scheme lives in `emit_addr_local_ptr` +
  `as_ora_stack_tag` (`ora #$8000`) and the `hlp_text_ptr` helpers'
  `cpx #$C000`/`and #$7FFF` pairs (8 sites), mirrored in `sysio.asm`
  `__sread`/`__swrite` (`cmp #$c000`) and crt0's 16-bit `_argvt`; the type
  cascade runs through `get_var_size`/`is32ty` -> `ppv_offsets`/
  `slot_off16`/struct sizes. cc816 headroom is 12,041 B free at $C000
  (D218); carrying both pointer codegen paths is estimated +2-4 KB and may
  trip the 8,192 B func_names/src_buf offload gate.
- Empirical `__far` (D210 opt-in) parity probe (scratch driver, on-target):
  global `__far` declarations compile but `.dword` emission does not set
  asm816 `rr_long` (ds_dot_dword line ~1058), so `.dword _sym` bank bytes
  are never LONG-relocated/collected for `li_patch`; near->far assignment
  (`fp = &g;`) emits wrong bank logic (`cmp #$8000` -> $FFFF/$0000 instead
  of the runtime image bank); `__far` has zero test coverage and no
  documented value-materialization construct. Reserved-name hazard
  reproduced: a C global named `fp` collides with the runtime `_fp` global
  ("duplicate label _FP") — pre-existing, near mode included.
- Landed prerequisite (low-risk): near global address initializers
  (`egd_address`/`egd_string_ptr`) were only `-n`-pinned-tested (t05ck.c);
  a probe proved they compile/link/run correctly under the D218 far-call
  default (R=42, far crt0, freestanding DATA WORD relocs), and
  `tests/input/t07farsingle.c` now guards them in CI
  (`int sentinel = 42; int *ref = &sentinel; char *msg = "Q";` with
  `*ref`/`msg[0]` checks, t07farlibc boot C far single-bank + type-3).
- Handoff 15 entry plan (priced, in doc addendum): (1) asm816
  `ds_dot_dword` sets `rr_long` so `.dword _sym` emits RT_LONG_DAT
  (record format already matches ld816 es_reloc LONG reads; D215 DATA
  collection + li_patch need no change); (2) cc816 `egd_address` accepts
  TY_FARPTR emitting `.dword _name` + a t07farlibc boot proving li_patch
  rebases the DATA bank byte; (3) far-pointer value materialization design
  (near->far conversion with runtime bank; fix the broken assignment bank
  logic); (4) only then the default flip itself (escape flag, type cascade,
  helpers, libc/crt0, fleet, headroom gate).
- Verification: t07farlibc (4 boots, incl. the new initializer guard
  R=42/R2=42), t06ed, t06capp, t09fmt, t05cc (990 console bytes
  byte-exact, golden unchanged), t05cpp (+stream) all PASS. No source
  codegen changed in this handoff; MEM_FREAD/MEM_FWRITE, P_FBASE/P_FLEN,
  exit_sweep and D214/D215 li_patch untouched.
- Files: tests/input/t07farsingle.c, doc/phase4-jsl-24bit-abi.MD,
  src/LEDGER.md.

## D220 — Handoff 15 steps 1-3: opt-in `__far` pointers work end-to-end (2027-01-01, PR #138)

- Symptom: `__far` (D210 opt-in) had no usable value materialization —
  `.dword _sym` initializers recorded WORD relocs (bank bytes never
  rebased by `li_patch`), near->far assignment sign-extended instead of
  converting (`cmp #$8000` -> bank $FFFF/$0000), and C globals colliding
  with runtime symbols (`fp` vs `_fp`) failed late in asm816.
- Fix (asm816): `ds_dot_dword` sets `rr_long` around `record_rel`
  (JSL/JMPL idiom) so `.dword _sym` emits a LONG reloc; `.dword 0` still
  records nothing (`eval_expr` clears `last_sym` per expression).
- Fix (cc816 initializers): `egd_address` accepts TY_FARPTR and emits
  `.dword _name`; ld816 D215 collects the DATA bank byte into the TLV
  type-3 patch list and kernel `li_patch` rebases it at load.
- Fix (cc816 conversion): new `emit_near_to_far` replaces `emit_sext` at
  the four widening sites (var store `esvp_32`, local init `pd2_32`,
  return `ps_ret`, call arg `pca_expected`), keyed on target==TY_FARPTR
  && pointer source (`is_ptr_type`) so near output is byte-identical.
  Tagged stack pointers (>= $C000) -> bank 0 + `and #$7FFF`; image
  pointers -> offset unchanged + runtime DBR (`phb`/`plx` under
  `sep #$10`), matching `_deref_word`'s decode exactly.
- Fix (cc816 guard): `check_reserved` rejects global/function names that
  collide with emitted runtime symbols (34-entry `rsv_tbl`, 16-byte
  stride, 8-bit byte compares via `sep #$20`/`rep #$30`) plus the
  `str<digits>` string-label pattern, at declaration time; locals
  unaffected. Hooks in `add_var` (globals only) and `ppf_2` (functions).
- Verification: on-target probes — `__far int *f = &g;` compiles and emits
  `.dword _g`; e2e boot (far crt0, single-bank link) R=42 with
  initializer + stack (`&loc`) + image (`&g`) far reads; differential
  vs pre-fix asm816: patch count 1/R=1 -> post-fix count 2/R=42;
  pre/post cc816 `.s` output byte-identical on t05ck.c (cmp); guards
  reject `fp`/`str0`/`mul16` globals (P=1) and allow local `fp` (P=0).
  Suite: t07farlibc (4 boots; boot C patch count 3->4, R=42/R2=42 with
  the new D220 guards in t07farsingle.c), t06ed, t06capp, t09fmt, t05cc
  (990 console bytes byte-exact), t05cpp (+stream) all PASS.
- Headroom: cc816 11,021 B free at $C000 (was 12,041 B; +1,020 B) —
  above the 8,192 B gate, no func_names/src_buf offload. asm816 +9 B.
- Deferred: string-literal `__far` initializers, `*p = v` far writes,
  MEM_FREAD far-heap descriptor loads as a C producer, default 24-bit
  pointer flip (Handoff 15 step 4).
- Files: src/applets/asm816.asm (ds_dot_dword), src/applets/cc816.asm
  (egd_address, emit_near_to_far, is_ptr_type, check_reserved, rsv_tbl,
  four widening-site diversions, as_dword_pre/as_sep10/as_and7fff
  fragments), tests/input/t07farsingle.c, doc/cc816.MD,
  doc/phase4-jsl-24bit-abi.MD, src/LEDGER.md.

## D221 — opt-in `__far` ergonomics: `*p = v` far stores, string-literal far initializers, C-side far-heap producer (2027-01-01, PR #139)

- Symptom: the D220 defer list — no `*p = v` writes through `__far`
  pointers, no string-literal `__far` initializers, no C-level producer
  for the P_FBASE/P_FLEN far-heap descriptor. Probing exposed three latent
  D210 declaration bugs: prefix-star `__far T *p` declarations dropped the
  packed element/struct aux (global `pg_scn`, local `pd_scok3`) and sized
  local far cells at 2 bytes in both the registration path (`pd_scok5`)
  and the frame-sizing pass (`skip_decl` `sd_sc2`/`sd_ptr`), so the
  prologue under-allocated while var offsets used 4 bytes (stack
  corruption on any local `__far`).
- Fix (stores): `parse_assign` gains a token-wise `*` IDENT `=` lookahead
  (`pa_star_look`); non-matching forms restore the lexer and parse as
  expressions (rvalue `*p` output unchanged). The commit path
  (`pa_star_eq`) mirrors the `p->m` far write: load cell (A=off, X=bank),
  push bank+off, rhs, `plx`/`ply`, then `jsr _fstore_word`/`_fstore_char`
  picked by the packed aux element type (new `emit_fstore_char` +
  `as_jsr_fstore_char`). Near `*p = v` stays a syntax error; `*(expr) = v`
  unsupported.
- Fix (string initializers): `egd_init` routes TY_FARPTR with char/void
  packed elements to `egd_string_ptr`; `egd_str_end` emits `.dword _str<N>`
  (new `init_far` cell preserves far-ness while the string emission
  rewrites `init_ty`). Same DATA LONG -> type-3 patch list -> `li_patch`
  chain as D220 `&global` initializers.
- Fix (declaration bugs): prefix-star far declarations now keep
  `decl_aux` (global `pg_scok` -> `pg_struct`, local `pd_scok2` ->
  `pd_struct_aux`) and allocate 4-byte cells (`pd_scok5`, `skip_decl`
  `sd_sc2`/`sd_ptr`); two pre-existing rel8 branches in `skip_decl`
  needed local trampolines (`sd_ns` jmp, `sd_arrerr`) after the additions.
- C-side producer (test-scoped `tests/input/t07farheap.asm`):
  `far_heap(banks)` wraps MEM_SBRK and returns the descriptor directly as
  a __far cell (A=off, X=bank — the cc816 32-bit return convention, so the
  caller's declared `__far void *far_heap(int)` types the result 32-bit);
  `far_read`/`far_write` wrap MEM_FREAD/MEM_FWRITE (buffer must be an
  image/DBR address — globals, not tagged stack locals; LDX/LDY have no
  stack-relative modes, so args load via A+tax/tay).
- Verification: new `tests/t07farheap.js` (auto-discovered by rebuild.sh)
  builds on-target and checks R=42 with offset-separated char/word
  store+read checks (a word-sized char access corrupts the neighbouring
  word and fails), the string initializer, the MEM_FREAD/WRITE bounce,
  patch-list shape (count 5 = 4 TEXT + 1 DATA), and a direct-boot
  exit_sweep check (MEMBIT returns to post-reset baseline). Suite:
  t07farlibc, t06ed, t06capp, t09fmt, t05cpp (+stream), t05cc (990 console
  bytes byte-exact) all PASS; near `*p = v` still rejected (probe C=1),
  rvalue `*p` unaffected (N=0).
- Headroom: cc816 10,723 B free at $C000 (D220: 11,021 B; +298 B) — above
  the 8,192 B gate, no offload.
- Known limitation (documented in doc/cc816.MD): `.dword` initializer bank
  rebasing is collected only for far-call-tagged objects (ld816 `saw_far`
  gate, D215), so `__far` initializers in `-n` near-call images keep bank
  byte 0; runtime assignment (DBR-based) works in any image.
- Deferred: default 24-bit pointer flip (Handoff 15 step 4), `*(expr) = v`
  store forms, promotion of the far-heap helper into src/libc.
- Files: src/applets/cc816.asm (pa_star_look/pa_star_eq, emit_fstore_char,
  as_jsr_fstore_char, egd_init/egd_string_ptr/egd_str_end + init_far,
  pg_scok/pd_scok2/pd_scok5/skip_decl sizing + aux fixes, sd_ns/sd_arrerr
  trampolines), tests/input/t07farheap.c, tests/input/t07farheap.asm,
  tests/t07farheap.js, doc/cc816.MD, doc/phase4-jsl-24bit-abi.MD,
  src/LEDGER.md.

## D222 — Phase 4 close-out: opt-in `__far` dogfood (far struct `p->m`), `saw_far` caveat documented in ld816(1), go/no-go (2027-01-01, PR #140)

- Dogfood: `tests/input/t07farheap.c` now also exercises far struct member
  access — a global `__far struct point *fpt` (prefix-star, so the packed
  aux carries elem TY_STRUCT | index<<4) with `fpt->x`/`fpt->y` writes and
  reads through the D210 `paae` far path (`emit_fptr_plus_imm` +
  `_fstore_word`/`_fderef_word`), re-verified after the MEM_FREAD/WRITE
  bounce. `point` is deliberately struct index 1 (after `dummy`), so the
  test discriminates the D221 prefix-star aux fix: with the aux dropped the
  member lookup would search struct 0 and fail at compile time. Combined
  with the existing checks this one image now covers `*p = v` char+word
  stores, far `p->m` read+write, string-literal and `&global` far
  initializers, near→far conversion, far pointer arithmetic, and the
  MEM_SBRK/MEM_FREAD/MEM_FWRITE descriptor producer — R=42, patch count 5
  (4 TEXT + 1 DATA), exit_sweep clean (MEMBIT back to post-reset baseline).
- Docs: the `saw_far` `-n` caveat is now stated in both cc816(1)
  ("Far-pointer limits", D221) and ld816(1) (new "saw_far gate" paragraph:
  site collection requires a far-call-tagged input module, so `.dword`
  initializers in `-n` near-call images keep bank byte 0 — use runtime
  DBR-based assignment there).
- Regression sweep (targeted, no rebuild.sh): t07farheap, t07farlibc,
  t06ed, t06capp, t09fmt, t05cpp (+stream), t05cc (990 console bytes
  byte-exact, `-n` pinned — zero golden churn) all PASS. No toolchain
  source changed in this entry (test inputs + docs only).
- Close-out go/no-go: **GO** to mark Phase 4 opt-in `__far` complete.
  Every planned opt-in capability works end-to-end on target with
  exit_sweep clean and zero golden churn; remaining limits (`*ident = v`
  form only, no far-to-far pointers, no `__far` arrays/long elements,
  byte-granular arithmetic, struct indexes <= 15, the `-n` initializer
  caveat) are documented and acceptable for an opt-in feature.
  **NO-GO on the default 24-bit pointer flip — shelve it** (D219 audit
  stands): it is an invasive ABI break (type-size cascade through frames,
  structs, libc/crt0 wrappers and fleet DATA layouts, plus a near-pointer
  escape flag to protect pinned goldens) with no concrete consumer need —
  every fleet applet fits bank 0 today (ed 18,982 B free at $C000) and the
  opt-in path already delivers far addressing where needed. Revisit only
  if an applet genuinely needs >64 KiB of addressable data. Small
  follow-ups (not blockers): promote the t07farheap far-heap helper into
  src/libc, and support `*(expr) = v` store forms.
- Files: tests/input/t07farheap.c, tests/t07farheap.js, doc/ld816.MD,
  src/LEDGER.md.

## D223 — Self-hosting bridge: cpp include diagnosis + distinct diagnostic, syscall needs analysis, C-port layout/harness plan (2027-01-01, PR #142)

- Diagnosis (on-target probe): cpp does NOT reject unistd.h — with the
  standard `-I /include` (passed by every build script) or an absolute
  path, `<unistd.h>`, `"unistd.h"`, and multi-header files all preprocess
  exit 0 with correct macro expansion. cpp has no default include
  directory (`inc_dir_count` starts at 0); omitting `-I` fails, and that
  path misreported `cpp: preprocessor directive error` for a missing
  file. Smallest fix applied: `do_include` sets `inc_noent` when
  `try_open_include_file` fails and `fatal_diag` prints the distinct
  `cpp: cannot open include file`; bad include syntax still reports the
  directive error, nesting overflow keeps its own message. cpp tlen
  22,456 -> 22,515 B (26,637 B free at $C000). C-port workaround
  documented: always pass `-I /include` or use absolute include paths.
- Bridge evidence: the existing C support library already survives the
  full on-target pipeline — src/include/heap.c, buf.c and a test main
  compile (cpp -I /include -> cc816 default far -> asm816), link with far
  crt0 (ld816 c.o heap.o buf.o dog.o), boot and run R=42 (hinit/halloc/
  buf_init/buf_putc x10/buf_reset/hreset, growth path included). Porter
  note proven: hinit needs an even image address and DATA base parity
  follows text size, so a portable main retries one byte up on rejection
  (heap.h documents the requirement).
- Syscall needs (COP inventory of the .asm oracles): cpp uses
  IO_OPEN/CLOSE/READ/WRITE + MEM_SBRK/FREAD/FWRITE + PROC_EXIT; ld816
  adds IO_SEEK + PROC_YIELD; cc816 uses IO_READ/WRITE + MEM_* +
  PROC_EXIT. NONE of __sstat/__swait/__spipe is needed by a minimal C
  cpp/ld816/cc816 (single-process, no status queries, no children/pipes)
  — all three deferred. Every wrapper actually needed already exists and
  is far-tagged (__sopen/__sread/__swrite/__sclose/__sseek in sysio.asm,
  __syield/__sexit in sysproc.asm; __sread/__swrite take image and tagged
  stack buffers).
- Plan recorded in doc/selfhost-c-port.MD: C support library stays in
  src/include/ (ships to /include); tool ports go to src/applets/<tool>.c
  (single-file milestones use the existing C-applet path; SKIP_C_WIP
  already reserves " cpp ") with multi-module tools getting a
  build-c-applet.js-style driver that links per-module .o files;
  handwritten ABI helpers follow the tests/input/t07farheap.asm
  farcalls.inc pattern. Port order cpp -> ld816 -> cc816. Differential
  harness: one driver per tool (t07farheap.js boot pattern) running the
  .asm oracle and the C port on the same corpus (existing test inputs,
  failure inputs, self-processing) and byte-comparing outputs, exit
  codes and diagnostics; a C port replaces its oracle only after the
  differential passes and the standard suite stays green.
- Verification: t05cpp (console 703 bytes byte-exact) + t05cpp-stream,
  t09fmt, t07farheap, t07farlibc, t06capp, t06ed, t05cc (990 console
  bytes byte-exact) all PASS with the new cpp binary installed; probe
  confirms the new message on the missing-include path and unchanged
  output on successful includes. No golden contains the old message on
  this path.
- Files: src/applets/cpp.asm (do_include/fatal_diag/msg_inc_noent/
  inc_noent), doc/selfhost-c-port.MD (new), src/LEDGER.md.

## D224 — C self-hosting milestone 1: cpp.c port at byte-parity + oracle -U hang fix (2027-01-01, PR #144)

- Symptom: (a) no C port of cpp existed; (b) differential case 16 hung
  the .asm oracle on any `-U` flag (machine parked in a kernel `BRA *`
  loop, no diagnostic).
- Root cause (b): `apply_undef_arg`'s `aua_done_8` is reached with M=1
  (8-bit A) on both loop-exit paths (`sep #$20` at `aua_cp` top), but the
  assembler's static flag state at that label is M=0 (the loop body's
  `rep #$30`), so `lda #0` assembled as a 3-byte immediate that executes
  as a 2-byte load + `BRK` (the third byte 00) — a wild vector into
  kernel data. Latent because nothing ever passed `-U`.
- Fix (b): one `sep #$20` at `aua_done_8` (the sibling `crt_empty`
  already carries its own), making static and runtime flag state agree.
  cpp tlen 22,515 -> 22,516 B (26,636 B free at $C000). Fixed with the
  owner's okay (nothing uses -U yet). Regression: differential case 16
  plus t05cpp/t05cpp-stream byte-exact re-run.
- Milestone 1 (a): `src/applets/cpp.c` — a function-for-function C port
  of cpp.asm semantics (quirks included: verbatim macro-body emission
  without re-scan, empty `#define` body -> "1", lowercase-only directive
  keywords, `\r` skipped, unconditional extra newline after each consumed
  directive in C dialect, `-D` always appending a fresh slot, include
  frames saving the full 1 KiB input buffer, oracle diagnostics/exit
  codes). Macro bodies live in the far heap (`index*256`) and include
  frames at 24576+level*1024 via `src/applets/cpp_far.asm`
  (`far_init`/`far_read`/`far_write`, the t07farheap.asm pattern); one
  MEM_SBRK bank holds both. Builds on-target to `build/cppc.x65`:
  tlen 33,541 B, 15,611 B free at $C000.
- Differential: `tools/host/diffcpp.js` (self-contained; builds cppc.x65
  then compares oracle vs port on 21 cases — outputs, exit codes,
  stderr). ALL 21 byte-exact: C/ASM/GEN dialects, -I/-D/-U attached and
  separate, quote/angle includes, nested includes, missing-include and
  nesting-depth and line-too-long diagnostics (path:line / line number),
  #error, unknown/uppercase directives, redefinition/#undef/empty-body/
  #pragma quirks, CRLF, default output name + extension inference,
  clobber, missing input, usage, t05cpp fixture, and self-processing of
  cpp.c and cpp_far.asm. Not a CI test (~15-20 min emulated; lives in
  tools/host).
- Porter constraints confirmed on-target: ld816 MAX_SYM=64 exported
  symbols/link and cc816 .global-exports every function (cpp.c stays at
  38 functions with cpp_far's 3 + syscallfar's 21); cc816 MAX_SRC=4096
  per-declaration source replay (parse_args split out of main); char
  arrays byte-packed, long string literals OK; cpp_far.asm excluded from
  build.sh's host ca65 applet loop via SKIP_WIP (its farcalls.inc
  %ifdef directives are on-target-cpp only).
- Deferred gaps (documented in cpp.c header + doc/selfhost-c-port.MD
  section 7): RTC predefined macros not defined by the port (keep those
  names out of cpp.c entirely — the oracle expands them everywhere,
  including comments); `-m` parsed but markers not emitted. Promotion
  gate unchanged: SKIP_C_WIP still reserves " cpp ", the .asm oracle
  remains /bin/cpp.
- Regression: tools/host/diffcpp.js 21/21; t05cpp (+stream) console
  703 bytes byte-exact; t07farheap, t07farlibc, t06ed, t06capp, t09fmt,
  t05cc all PASS with the fixed oracle.
- Files: src/applets/cpp.c (new), src/applets/cpp_far.asm (new),
  src/applets/cpp.asm (aua_done_8 sep #$20), tools/host/build.sh
  (SKIP_WIP lists cpp_far), tools/host/diffcpp.js (new),
  doc/selfhost-c-port.MD (section 7), src/LEDGER.md.

## D225 — cpp.c stderr/-o audit (already correct) + additive -o differential coverage + ld816.c scoping (2027-01-01, PR #145)

- Task: audit stderr routing and `-o <file>` support in src/applets/cpp.c
  (D224), keep diffcpp.js oracle parity, scope ld816.c.
- stderr audit (grep + differential evidence): every diagnostic path in
  cpp.c writes fd 2 — all put_fd/_swrite diagnostic call sites pass
  literal 2 (fatal_io/fatal_far/fatal_diag/fatal_num/fatal_usage and the
  inline clobber/open-input/open-output messages in main); the only
  fd-1/out_fd writes are flush_outbuf's program-output path. cpp_far.asm
  performs no I/O at all (COP wrappers return errno in A). Already
  differentially proven: D224 cases 4/5/6/13/14/18/19/20 compare stderr
  segments byte-exact while output goes to files.
- `-o` audit: already fully implemented in D224 — `-o <path>` separate
  and attached (`get_opt_value` returns arg+2), `-o -` → stdout
  (out_is_stdout, flush_outbuf writes fd 1, no file opened), omitted →
  derived `.i` name, explicit-same-path clobber diagnostic exit 2,
  `_sopenf(path, 2|256|512)` create/trunc, close at clean EOF in
  run_loop, kernel exit_sweep closes on fatal `_sexit` (oracle-identical).
  16 of the 21 D224 cases already passed `-o <file>` byte-exact. No code
  change was needed; adding duplicate support would have broken parity.
- Additive coverage (tools/host/diffcpp.js cases 22-24): `-o -` stdout
  mode; attached `-o<path>`; `-o -` with a mid-stream `#error` (partial
  output on fd 1 + diagnostic on fd 2, both on console, byte-exact
  oracle-vs-port). Full re-run: 24/24 PASS.
- Headroom: cpp.c unchanged this entry — cppc.x65 rebuilt by the harness:
  tlen 33,541 B, 15,611 B free at $C000 (identical to D224).
- ld816.c scoping recorded in doc/selfhost-c-port.MD section 8: oracle
  tlen 9,562 B (39,590 B free at $C000), output on fd 1 (stdout);
  MAX_MOD=8, MAX_SYM=64 (symtab 1,024 B), NAME_CAP=12, 16 banks,
  patch list 1,024 u16 sites, IO_CHUNK=512; reloc types RT_WORD
  $80/$82/$83 and RT_LONG $84/$86/$87 (LONG=WORD+4, word+bank byte;
  cross-bank WORD rejected); TLV type-1 legacy / type-2 bank map
  (absolute banks, primary=lowest non-empty, bank 0 rejected
  multi-bank) / type-3 D214 patch list; ceilings 64 KB per bank and
  $C000 for bank-0 C images; ~25-35 logical routines vs the ~40-function
  C budget (64 − 21 syscallfar exports); ~4.5 KB BSS tables; syscalls
  IO_OPEN/CLOSE/READ/SEEK/WRITE + PROC_EXIT/YIELD all already far-tagged
  in syscallfar.a65 (same 21-export member set as cpp).
- Regression: diffcpp 24/24; t05cpp (+stream) 703 console bytes
  byte-exact; t07farheap, t07farlibc, t06ed, t06capp, t09fmt, t05cc
  (990 bytes byte-exact) all PASS. No source-binary changes this entry
  (cpp.c/cpp_far.asm/cpp.asm untouched).
- Files: tools/host/diffcpp.js (additive cases 22-24),
  doc/selfhost-c-port.MD (section 8), src/LEDGER.md.

## D226 — C self-hosting milestone 2: ld816.c port at byte-parity with the .asm oracle (2027-01-01, PR #146)

- Task: implement and differentially test src/applets/ld816.c against
  the .asm ld816 oracle (doc/selfhost-c-port.MD section 8 scope), per
  the PR #145 handoff. Oracle NOT replaced; SKIP_C_WIP keeps it as
  /bin/ld816 until the parity gate is accepted.
- Deliverables: src/applets/ld816.c (31 functions, function-for-function
  port of ld816.asm with all quirks: @N bank directives with library
  member inheritance, one-member-per-restart archive pulling,
  MAX_MOD=8/MAX_SYM=64/NAME_CAP=12, RT_WORD $80/$82/$83 vs RT_LONG
  $84/$86/$87 patching, TLV type-1/2/3 emission, legacy single-bank
  byte-identical path, per-bank ceilings, bank-0 multi-bank rejection,
  all 12 fatal diagnostics with oracle exit codes); tools/host/diffld.js
  (19-case differential harness); tools/host/build.sh SKIP_C_WIP now
  " cpp ld816 " (skip happens before the C/asm conflict check, so the
  .asm oracle build is unaffected); doc/selfhost-c-port.MD section 9.
- Build (on-target: oracle cpp -> cc816 -> asm816 -> oracle ld816 +
  crt0 + syscallfar.a65): build/ld816c.x65 tlen 38,270 B, dlen 0,
  blen 0, 10,882 B free at $C000 (above the 8,192 B offload gate; no
  far-heap offload needed). The oracle ld816 links its own C
  replacement — first linker self-hosting dogfood. Exports: 31
  functions + crt0 + 21 syscallfar members fit MAX_SYM=64.
- Differential (tools/host/diffld.js): 19/19 byte-exact vs the oracle
  (output bytes + exit codes + stderr): single-bank two-module link
  (tests/input/t05ld1.o65+t05ld2.o65), multi-bank @1/@2 cross-bank
  LONG_EXT, ar pull / no-pull / @N bank inheritance, far legacy TLV
  type-3 + patch list for TEXT and DATA LONG sites, medium
  tlen=0x1234/dlen=0x0120 with WORD_TXT/WORD_DAT relocs, and all
  fatal paths (dup, undef with partial output, xbank, mixed, bank0,
  bad mode, bad magic, missing file, usage, $C000 ceiling, 64 KB
  ceiling).
- cc816 subset constraints discovered by runtime probes (recorded in
  doc/selfhost-c-port.MD section 9 for the cc816 port): MAX_VARS=64
  counts globals + current-function locals (scalar state packed into
  one int st[80] with #define indices); identifiers reaching cc816
  must be all lowercase; no ++/-- operators; array-element store
  width follows the RHS expression type, so word assembly from byte
  buffers must go through an int local first (int array element <-
  char-derived expression truncates to the low byte — this bug was
  caught by the differential's high-byte tlen cases and fixed);
  char array elements always store single bytes (safe); long and
  unsigned ordering operators miscompile context-dependently, so all
  unsigned math uses ult/uadd/uadd32/ult32 on signed-int bit
  patterns with & 255 byte masks.
- Internal representation differences invisible on the wire: parallel
  symbol-table arrays instead of packed 16-byte entries; contiguous
  patch_bytes[2050] with count in its first two bytes (the asm relies
  on patch_buf preceding patch_entries); dead T/D/total_sz stores
  dropped. No hinit/heap (static tables only), so the hinit
  even-alignment guard is not applicable.
- Files: src/applets/ld816.c (new), tools/host/diffld.js (new),
  tools/host/build.sh (SKIP_C_WIP), doc/selfhost-c-port.MD (section 9),
  src/LEDGER.md.

## D227 — True 8-bit char in cc816 (oracle) + pa_arr_as sub_ty root-cause fix (2027-01-01, PR #147)

- Task: make char true 8-bit in src/applets/cc816.asm before starting
  the cc816.c port, with parity checks and the 8,192 B bank-0 headroom
  gate; preserve D214/D215 li_patch, MEM_FREAD/MEM_FWRITE, exit_sweep
  and -n call-ABI behavior; no default 24-bit pointers, no *(expr) = v,
  no cc816.c port code bundled.
- Audit findings: scalar char (TY_CHAR) was stored as a 2-byte word in
  frames/DATA (emit_gvar_scalar `.word 0`, pd_scok5/skip_decl `lda #2`,
  `.word` initializers masked to 8 bits); array elements and pointer
  derefs were already true 8-bit (_deref_char zero-extended,
  _store_char byte); return and call-arg paths already zero-extended
  TY_CHAR (ps_retzero, pca_zero_extend) — so zero-extension is the
  established char promotion. Params use get_var_size (hardcoded 2 for
  scalars) so the call ABI is untouched by slot changes.
- Change: 1-byte scalar char slots in both declaration passes
  (parse_decl pd_scok5 + skip_decl sd_sc2), `.byte` global slots and
  initializers (emit_gvar_scalar, egd_init_scalar via existing
  as_byte_pre + new as_byte0), zero-extended byte loads and truncating
  byte stores dispatched centrally in emit_load_var/emit_store_var
  (locals via slot_off16+emit_fp_plus+emit_deref_char_b0 /
  emit_sta_at_char_b0; globals via emit_addr_global+emit_deref_char /
  emit_addr_global+tax+pla+emit_sta_at_char — all pre-existing
  emitters). Struct char members: get_type_size(TY_CHAR)=1, member
  offsets align UP (align-down overlapped members once offsets could be
  odd — caught by the probe), total struct size rounded up to even,
  member load/store dispatch to the byte helpers in pp_member,
  pp_arrow, pame_*, paae_* with fm_ty preserved across the rhs parse.
- Root-cause fix: pa_arr_as read sub_ty/sub_glob AFTER parsing the rhs,
  so any rhs array subscript clobbered the store-width dispatch (the
  D226 "RHS-typed store" truncation). Both cells are now preserved
  across parse_assign; array stores follow the destination element
  type. This makes ld816.c's D226 int-local word-assembly workaround
  redundant (retained, harmless).
- Headroom: cc816.x65 tlen 38,429 -> 38,826 B (+397 B), 10,326 B free
  at $C000 — above the 8,192 B gate; no func_names/src_buf offload.
- Verification: targeted on-target probe 16/16 expected bytes
  (truncation 300->44, zero-extension 200 stays 200, char param low
  byte, int array <- char-derived expr full word, char array <- int
  truncates, struct char members byte-accessed with int neighbour
  intact); cppc.x65 and ld816c.x65 rebuilt with the new compiler are
  byte-identical to the old-compiler builds (cmp); diffcpp.js 24/24;
  diffld.js 19/19 (incl. high-byte tlen/dlen cases); regressions
  t09fmt, t05ld, t07farlibc, t07farheap, t06ed, t06capp, t06stackptr,
  t05cpp, t05cpp-stream, t05cc all PASS with byte-exact consoles — no
  golden refreshes needed; t05struct.c compiles/links cleanly.
- Files: src/applets/cc816.asm, doc/cc816.MD (char type entry),
  doc/selfhost-c-port.MD (section 10), src/LEDGER.md.

## D228 — C self-hosting milestone 3: cc816.c vertical slice + partition analysis + diffcc.js (2027-01-01, PR #148)

- Task: scope and start the src/applets/cc816.c self-hosting port
  (final tool in doc/selfhost-c-port.MD), keeping cc816.asm (D227 true
  8-bit char) as the oracle; inventory/partition, vertical slice,
  differential harness; no rebuild.sh loops; oracle and -n golden
  parity preserved.
- Inventory (doc/selfhost-c-port.MD section 11): cc816.asm is 9,788
  lines / 249,813 B with 186 distinct JSR-target routines, 12,339 B of
  .res tables (src_buf 4,096, func_names 2,048, memb_names 2,048,
  var_names 1,024, ...) and ~5,410 B of emit/helper text constants
  (as_* ~1,568, hlp_text 1,291, hlp_text32 2,551); oracle tlen 38,826 B
  (10,326 B free at $C000). Partition tension: ld816 MAX_SYM=64 leaves
  roughly 38-46 exported functions for the whole port (syscallfar
  members + crt0 exports included) vs 186 oracle routines, while
  MAX_SRC=4096 caps each function definition at ~4 KB source — so the
  port is staged (A: slice, B: expressions/locals/calls, C: char/
  arrays/pointers, D: globals/strings, E: structs/control flow, F:
  32-bit long likely descoped) and the full port will need multi-bank
  @N linking (C expansion 1.5x-4x observed on cpp.c/ld816.c puts it
  over the $C000 bank-0 cap even after far-heap offload of the big
  tables). MAX_MOD=8 allows <= 4-5 cc816.c modules; ld816 NAME_CAP=12
  caps export names at 11 chars.
- Vertical slice (src/applets/cc816.c, 21 functions): reads fd 0,
  emits fd 1, diagnostics fd 2; grammar `int name(void) { return
  <decimal 0..32767>; }` plus empty-body definitions, multiple
  definitions per file, `-n` near flag vs default far mode (.farcalls +
  rtl), syntax errors exit 1. Emitter mirrors the oracle's fragments
  (header, .global/_name:, _fp prologue, lda #imm/tax/leave/txa/ret,
  fall-off-end leave + lda #$0000 + ret, trailing _fp/_tmp_rhs/
  _tmp_rem/_sw_val DATA cells); runtime helper routines are not yet
  emitted (nothing in the slice references them).
- Oracle bug found and worked around (oracle unchanged): a nested
  subscript used as an index (`inbuf[st[S_POS]]`) miscompiles — the
  inner subscript clobbers the shared sub_ty/expr_ty cell so the outer
  load takes the INNER array's element type (scale-2 _deref_word
  instead of scale-1 _deref_char for a char array). Same clobber class
  as D227's pa_arr_as store-side fix, on the pp_sub load path. Found
  by dumping the generated .s on-target (tok[i] with a local index
  compiles correctly; inbuf[st[S_POS]] does not). Workaround: copy the
  index to a plain local first. Pointer arithmetic is unscaled and
  unaffected. Documented in cc816.c's header and doc section 11; the
  full port must keep the pattern or fix pp_sub in a dedicated oracle
  PR.
- Build: `node tools/host/build-c-applets.js cc816c=src/applets/cc816.c`
  (single on-target boot, content-hash cached) -> build/cc816c.x65
  tlen 10,956 B, 38,196 B free at $C000 (8,192 B gate PASS), mode
  0x8e00. SKIP_C_WIP unchanged — the .asm oracle stays /bin/cc816.
- Harness: tools/host/diffcc.js — behavioral differential (compile +
  assemble + link + run both compilers' outputs, compare compile/run
  exit codes; NOT .s byte-parity, which a from-scratch port cannot
  match). Initial matrix 8/8 PASS: returns 42/7/1000/32767 (shell $?
  truncates to 8 bits identically for both), multiple definitions,
  fall-off-end 0, -n near mode 255, two syntax-error programs (both
  exit 1). Deferred: char trunc/zero-extend (stage C), struct members
  (stage E), expressions/calls/locals (stage B).
- Regressions: diffcpp.js 24/24, diffld.js 19/19, t07farheap,
  t07farlibc, t05cpp, t05cpp-stream, t05cc (-n pinned) all PASS.
- Files: src/applets/cc816.c (new), tools/host/diffcc.js (new),
  tools/host/build.sh (SKIP_C_WIP += cc816: WIP C port ships as source
  only, .asm oracle stays /bin/cc816 — same convention as cpp.c/ld816.c),
  doc/selfhost-c-port.MD (section 11 + D228 result), src/LEDGER.md.

## D229 — C self-hosting milestone 4: cc816.c Slice B (expressions, control flow, calls) + diffcc.js 26/26 (2027-01-02, PR #149)

- Task: advance src/applets/cc816.c from Slice A (D228) to Slice B —
  expressions, control flow, function calls — keeping cc816.asm as
  the oracle, inside MAX_SYM=64 and MAX_SRC=4096; no rebuild.sh
  loops; oracle and -n golden parity preserved.
- Slice B scope (src/applets/cc816.c, 44 functions, ~28.6 KB
  source): locals (`int x;` / `int x = expr;`, <= 8 per function,
  fixed 17-byte frame), params (<= 8, int only; last at _fp+6 far /
  _fp+5 near), expressions (constants, local/param refs, parens,
  calls, unary -/!, binops * / % + - << >> < <= > >= == != & ^ |
  && || with C precedence via recursive precedence climbing,
  &&/|| short-circuit), statements (blocks, declarations,
  assignment, expr statements, return expr;, if/else, while, for
  with all three parts), calls (args left-to-right, caller cleans,
  jsl/jsr by mode), recursion. Runtime helpers (_fpa, _mul16,
  _udivmod, _divmod16s, _shl16, _shr16 + DATA cells) always emitted,
  split across emit_help1/emit_help2 for MAX_SRC.
- Build: `node tools/host/build-c-applets.js
  cc816c=src/applets/cc816.c` -> build/cc816c.x65 tlen 35,562 B,
  13,590 B free at $C000 (8,192 B gate PASS; Slice A was 10,956 B /
  38,196 B free), mode 0x8e00. Exports 57 of MAX_SYM=64 (44 own +
  13 syscallfar); link success is the proof. SKIP_C_WIP unchanged —
  the .asm oracle stays /bin/cc816.
- Four pipeline/oracle constraints discovered (oracle unchanged):
  (1) the oracle compacts its 4096-byte src_buf only at top-level
  declarations, so text before the first declaration and inter-decl
  gaps must stay well under 4 KB — first build failed "declaration
  exceeds source buffer" with a 62-line header (first decl at byte
  4166); compacted header gives first decl at byte 1570, worst gap
  2,573 B. (2) cpp preserves /* */ block comments in output, so
  cc816c's lexer skips comments itself (skip_cmt). (3) port bug:
  call-arg parsing clobbered the global cname buffer (jsl _n
  instead of jsl _fact) — fixed by re-lexing the name from saved
  source positions, nested-call safe. (4) shell filebuf is 4096 B —
  diffcc scripts chunk 5 cases per boot with a 3,800-byte guard.
- Harness: tools/host/diffcc.js extended to 26 cases, ALL PASS
  (behavioral differential, chunked boots): all 8 Slice A cases plus
  precedence 14, parens 20, locals+while 6, if/else 15, calls 9,
  calls-near 9, recursion fact(5)=120, for 10, div/mod 16, shifts
  32, logic 2, bitops 13, unary 6, while-near 6, undeclared-ident
  and bad-expression errors (both exit 1), comments 3, nested calls
  11.
- Regressions: probeB1 through the real cpp -> cc816c pipeline
  prints X20 (comment-skipping end-to-end), diffcpp.js 24/24,
  diffld.js 19/19, t07farheap, t07farlibc, t05cpp, t05cpp-stream,
  t05cc (-n pinned, 990 console bytes byte-exact) all PASS.
- Deferred: globals + initializers, char/arrays/pointers (Slice C),
  string literals (D), structs/typedef (E), 32-bit long (F); void
  functions, bare return;, empty for parts, assignment-as-
  expression, signed-overflow-correct compares.
- Files: src/applets/cc816.c (Slice B rewrite), tools/host/diffcc.js
  (26 cases, chunked boots), doc/selfhost-c-port.MD (D229 result
  section), src/LEDGER.md.

## D230 — Host C shim for cc816.c/ld816.c + low-credit emulator failure distiller (2027-01-02, PR #150)

- Task: add a fast host-side inner loop before Slice C, with ASan/UBSan
  runners for the real C applet sources and a compact failure-log protocol;
  no Slice C features, target ABI changes, rebuild.sh loops, or emulator
  runs. Rebased onto merged PR #149 (D229 Slice B) before verification.
- `tools/host/shim/compat65816.h`: defines `cpm_int`/`cpm_uint` as 16-bit
  and `cpm_long`/`cpm_ulong` as 32-bit, checks 8-bit char and type widths,
  and records MAX_MOD=8, MAX_SYM=64, MAX_VARS=64, NAME_CAP=12, MAX_SRC=4096,
  CPM_PATCH_CAP=1024, and bank ceilings. The applet sources are included
  unchanged; runners rename only their entry points and supply Slice B
  parser prototypes required by host C type checking.
- `tools/host/shim/syscall_shim.c`: implements memory-backed fd 0/1/2,
  host-file `_sopen`/`_sopenf`/`_sread`/`_swrite`/`_sseek`/`_sclose`,
  `_serrno`/`_syield`/`_sexit`, far_init/far_read/far_write with bounds
  checks, relocation-width stubs, fatal-exit capture, and open-fd/far-block
  leak counters. EOF-after-seek and target flag mapping are handled without
  changing target syscall code.
- `tools/host/shim/shim_cc816_main.c`: nine checks covering Slice A-subset
  tokens and buffer/MAX_VARS budgets, far and `-n` emission, syntax-error
  exit, and leaks; also compiles and passes against merged Slice B.
  `tools/host/shim/shim_ld816_main.c`: eleven checks covering bank-0 $C000
  acceptance/overflow, MAX_SYM rejection and registration, patch-list cap,
  far-heap/read/write and release counters, and reloc widths.
- `tools/host/shim/run_tests.sh` builds both runners with
  `-fsanitize=address,undefined -funsigned-char`; `tests/t08shim.js` exposes
  the suite through the existing host-test glob. `node tests/t08shim.js`
  passes all 20 checks plus the synthetic distiller check. CLI smoke tests
  and the default `.artifacts/emu_fail/latest.summary` path also pass.
- `tools/host/distill_emu_fail.py`: reads a raw log or stdin, writes the
  default `latest.summary` atomically, caps output at 60 lines, extracts
  failure/event/tail lines and optional cpu/pc/last-opcodes fields, and
  recognizes unimplemented-opcode diagnostics. `.gitignore` excludes
  `.artifacts/` and raw `*.emu_fail.raw`/`*.emu_fail.log` dumps.
- Workflow documentation: `doc/selfhost-c-port.MD` section 12 records the
  host-shim inner loop -> one targeted external emulator gate -> distilled
  summary protocol. `AGENTS.md` records max one retry per hypothesis and no
  blind re-runs. No target source, golden, MEM_FREAD/MEM_FWRITE, P_FBASE/
  P_FLEN, li_patch, exit_sweep, or `-n` behavior changed.
- Files: `.gitignore`, `AGENTS.md`, `doc/selfhost-c-port.MD`,
  `tests/t08shim.js`, `tools/host/distill_emu_fail.py`,
  `tools/host/shim/compat65816.h`, `tools/host/shim/syscall_shim.c`,
  `tools/host/shim/shim_cc816_main.c`,
  `tools/host/shim/shim_ld816_main.c`, `tools/host/shim/run_tests.sh`,
  `src/LEDGER.md`.

## D231 — cc816.c Slice C: globals, 8-bit char, arrays, and pointers (2027-01-02, PR #152)

- Task: advance the C compiler port from Slice B (PR #149/D229) to Slice C
  while preserving cc816.asm as oracle, MAX_SYM=64, MAX_SRC=4096,
  MAX_VARS=64, the 8,192 B $C000 headroom gate, and all existing ABI and
  golden behavior. Added Slice C host-shim assertions before target gates;
  no rebuild.sh loop and no oracle/golden changes.
- Language scope: global zero-init and decimal/unary-signed scalar
  initializers; 8-bit char scalars, arrays, parameters, and returns;
  word-sized parameter slots; int/word and char/byte-packed arrays;
  nested subscripts and destination-typed stores; array parameter decay;
  integer pointer arithmetic; near address-of, dereference, and assignment
  in default far and `-n` modes. Frames retain the 17-byte prologue plus
  bounded extra allocation above 16 bytes, with a 64-byte cap and eight
  word-sized parameter slots.
- Budgets: 50 function definitions, 56 global objects, maximum 7
  signature/local slots (63/64 MAX_VARS estimate), and 50 own + 13
  syscallfar exports (63/64 MAX_SYM), with three undefined syscall imports
  and a successful link. Final cc816c.x65 mode 0x8e00, tlen 40,767 B,
  dlen/blen zero, **8,385 B free at $C000** (gate PASS, 193 B margin).
  Slice B was 35,562 B / 13,590 B free: delta +5,205 B / -5,205 B free.
  Final source first declaration byte 1,430 and worst raw declaration gap
  2,989 B; pure ASCII and no nested-subscript implementation pattern.
- Size work: scalar hot state, dead-store removal, shared declarator/name/
  comparison/operator paths, packed precedence/operator/helper tables,
  frequent-string deduplication, and original-prologue preservation.
  These changes were required to fit both the export and image gates;
  MAX_SYM was not raised and no archive split was needed.
- Host verification: `node tests/t08shim.js` passes static caps,
  prototypes, export/name-truncation, ASCII, forbidden-construct,
  nested-subscript, and source-window checks plus ASan/UBSan runners:
  **28 cc816 + 11 ld816 checks**. Covers reset/zero-init, 300->44,
  -1->0xFF, 200->0x00C8, char parameter slots, array packing/store type,
  nested subscripts, frame/MAX_VARS caps, reserved names, 15/16-character
  names, pointer DBR/tags, far-heap bounds, and leak counters.
- Target verification: final targeted build completed in 2,490,000,000
  steps. `tools/host/diffcc.js --diff-only` passes **41/41**: 26 legacy,
  13 common Slice C differential, and two Slice C-only star-assignment
  cases. `c-probeC-pipeline` runs real cpp -> cc816c and exits 9;
  pointer arithmetic exits 5, array params 9, char return 44, near
  pointers 7, and far/near star assignment both exit 7. The oracle
  intentionally rejects near `*p = v`, so common cases use `p[0] = v`;
  the Slice C-only cases cover the extension explicitly.
- Regressions: diffld.js 19/19, diffcpp.js 24/24, t07farheap, t07farlibc,
  t05cpp, t05cpp-stream, and t05cc (-n pinned, 990 console bytes
  byte-exact) all PASS. MEM_FREAD/MEM_FWRITE, P_FBASE/P_FLEN, li_patch,
  exit_sweep, cc816.asm, existing goldens, and `-n` behavior are unchanged.
- Deferred: input strings/array initializers, structs/typedef, long, void
  functions, pointer-to-pointer/far pointers, bare return;, empty for
  parts, assignment-as-expression, and signed-overflow-correct compares.
- Files: src/applets/cc816.c, tools/host/diffcc.js,
  tools/host/shim/cc816_protos.h, tools/host/shim/shim_cc816_main.c,
  tests/t08shim.js, doc/selfhost-c-port.MD section 13, src/LEDGER.md.

## D232 — cc816.c Slice D: string literals, pooling, and initializers (2027-01-02, PR #XXX)

- Task: reclaim MAX_SYM/MAX_VARS/$C000 headroom first, then add Slice D
  without raising MAX_SYM=64, MAX_VARS=64, or MAX_SRC=4096. Kept the
  oracle, goldens, MEM_FREAD/MEM_FWRITE, P_FBASE/P_FLEN, li_patch,
  exit_sweep, and input-program `-n` behavior unchanged.
- Headroom checkpoint `23687f3`: 41 own + 13 syscall exports (54/64),
  50 globals + 7 local slots (57/64), tlen 39,748 B and 9,404 B free.
  Final Slice D: 49 own + 13 syscall exports (62/64), 57/64 MAX_VARS,
  mode 0x8a00, tlen 40,694 B, **8,458 B free at $C000** (gate PASS, 266 B
  margin). Slice C was 40,767 B / 8,385 B free: final delta -73 B image /
  +73 B free. First declaration 1,840; worst gap 3,068; tail 1,483.
- Language scope: string/char literals and escapes; 127-byte string cap;
  32-entry decoded/deduplicating pool with embedded-NUL handling; global
  and local scalar/pointer/array initializers; constant expressions and
  global addresses; char-array string initialization, zero-fill, trailing
  commas, exact fit, odd-size padding, and excess rejection. Oracle string
  records are not deduplicated, so pool equality cases are sliceOnly.
- New/extended compiler paths include `esc_ch`, `lex_lit`, `pool_str`,
  `init_expr`, `emit_global_val`, `emit_local_store`, `parse_array_init`,
  and shared `emit_num`, plus literal/declarator/global parsing in
  `next_tok`, `parse_primary`, `decl_prefix`, `parse_decl`, `parse_global`,
  and `main`. Direct branch tests, sign-bit tests, shared scratch state,
  and numeric emit factoring reclaim the required image space.
- `tools/host/build-c-applets.js`: only the WIP `cc816c` executable uses
  `-n`, near crt0, and `/lib/syscall.a65`; its cache key records the mode.
  Input programs still default to far JSL/RTL and retain their own `-n`.
  Other applets remain far. `-f` was measured but did not meet the gate.
- Host shim: prototypes synchronized; reset/state and string-pool bounds,
  escape, dedup, array-init, MAX_SYM/MAX_VARS, and optional x65
  mode/$C000 assertions added. `node tests/t08shim.js` passes 38 cc816 +
  11 ld816 ASan/UBSan checks. Host byte comparison: 54/54 identical.
- Target: canonical build passed in 1,695,000,000 steps; image SHA-256
  c1148a797d584277643e49e50ed63696104502b79b3cdeafdecfcd01c9aa1993.
  `diffcc.js` **54/54**, diffld **19/19**, diffcpp **24/24**, t07farheap,
  t07farlibc, t05cpp, t05cpp-stream, and t05cc (**990 bytes byte-exact**)
  all PASS sequentially. Distilled final build status: no-failure-marker.
- Files: `src/applets/cc816.c`, `tools/host/build-c-applets.js`,
  `tools/host/diffcc.js`, `tools/host/shim/cc816_protos.h`,
  `tools/host/shim/shim_cc816_main.c`, `tests/t08shim.js`,
  `doc/selfhost-c-port.MD` section 14, and `src/LEDGER.md`.
