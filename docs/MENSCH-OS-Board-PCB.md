# MENSCH-OS Board — PCB Draft (rev A)

A single-board computer around the **W65C265S** for a preemptive-multitasking 65816 OS:

- 1 MB linear SRAM (2 × AS6C4008), no banking
- SD mass storage via a **CH376S module** (parallel bus, memory-mapped)
- Paged flash at the top of bank 0 for the OS image and vectors
- Monitor-compatible bring-up, then full OS takeover

## 1. Block diagram

```mermaid
flowchart TD
  subgraph CPU["W65C265S (U1, 100-lead QFP)"]
    core["65816 core, native mode"]
    bcr["BCR bus control"]
  end
  ram1["U2: AS6C4008 512Kx8\nlow 512K ($000000-$07FFFF)"]
  ram2["U3: AS6C4008 512Kx8\nhigh 512K ($080000-$0FFFFF)"]
  flash["U4: 39SF010A 128Kx8\nOS image + vectors ($E000-$FFFF, paged)"]
  ch376["CH376S module\nSD card file host"]
  glue["U6: 74HC139 + U7: 74HC00\nglue / decode"]
  ser["UART0 console header\n(TXD0/RXD0, 5 V USB-serial)"]
  x1["Y1: 32.768 kHz (CLK)"]
  x2["Y2: 3.6864 MHz (FCLK)"]
  rst["RC reset + button (RESB)"]
  gpio["GPIO headers\nP4x/P5x/P6x/P7x spare pins"]
  core -->|"A0-A23, D0-D7, RWB, PHI2"| ram1
  core -->|"A0-A23, D0-D7, RWB, PHI2"| ram2
  core -->|"A0-A16, D0-D7, RWB, PHI2"| flash
  core -->|"A0-A4, D0-D7, RD/WR, INT#"| ch376
  core --> glue
  glue -->|CS ram / CS flash / CS ch376| ram1
  glue --> ram2
  glue --> flash
  glue --> ch376
  core --> ser
  core --> x1
  core --> x2
  rst --> core
  ch376 -->|INT# -> P56| gpio
  core --> gpio
```

## 2. Memory map

| Region | Size | Device | Select |
| --- | --- | --- | --- |
| $000000-$00DFFF | 56 KB | SRAM (bank 0: kernel, stacks, DP pages) | CS5B + glue (bank-0 low) |
| $00E000-$00FFFF | 8 KB | Flash OS page 0 (kernel image + vectors) | CS4B, FA15=0 |
| $00E000-$00FFFF | 8 KB | Flash OS pages 1-3 (spare kernel pages) | CS4B, FA15/FA16 select |
| $00DF00-$00DF07 | 8 B | Internal I/O registers (BCR0=0) | internal |
| $00DF10-$00DF11 | 2 B | CH376S: $DF10 data, $DF11 command | CS0B + A4 (BCR0=1) |
| $000000-$0FFFFF | 1 MB | Linear SRAM, banks 0-15 | CS5B |
| $400000-$BFFFFF | 8 MB | Expansion header (unpopulated, CS6B) | CS6B |
| $C00000-$FFFFFF | 4 MB | Expansion header (unpopulated, CS7B) | CS7B |

The 1 MB sits on **CS5B**, not CS6B, deliberately: the 65816 stack pointer and direct page always live in bank 0, so bank 0 must contain RAM. CS5B covers $000000-$3FFFFF, which includes bank 0 low memory; internal decodes (512 B SRAM at $0000-$01FF, I/O at $DF00) shadow the bus inside the chip, per the memory map in the datasheet. **Verify at bring-up that internal decodes take priority over CS5B external reads**; if not, a solder jumper on U6 lets you move the RAM array to CS6B ($400000) and add a separate 32K × 8 (footprint U8, AS6C256) at bank 0 low via the same decode.

## 3. Glue logic (U6 74HC139, U7 74HC00)

PHI2 = 3.6864 MHz, cycle 271 ns; AS6C4008 (55 ns) needs no wait states. CH376S parallel-bus minimum pulse widths are satisfied at this clock.

| Signal | Equation | Notes |
| --- | --- | --- |
| RAM_CS (U2) | NAND(CS5B, A19) | A19=0 half |
| RAM_CS (U3) | NAND(CS5B, NOT A19) | A19=1 half, via 139 half |
| RAM_OE | RWB | reads valid while PHI2 high |
| RAM_WE | NAND(PHI2, RWB) | writes only during PHI2 high |
| ROM_CS | NAND(CS4B, PHI2) | flash enable |
| CH_CS | NAND(CS0B, A4, PHI2) | active at $DF10-$DF1F |
| CH_RD | NAND(CH_CS, RWB) | CH376 RD# |
| CH_WR | NAND(CH_CS, NOT RWB) | CH376 WR# |
| FA15 | P43 | flash A15 (page bit 0, same as SXB) |
| FA16 | P45 | flash A16 (page bit 1, optional) |

One 74HC139 (dual 2-to-4) covers the two RAM halves and the CH_RD/CH_WR pair; one 74HC00 covers the two NAND terms. Everything else is straight wiring.

## 4. CH376S interface (parallel mode)

| CH376S pin | Net |
| --- | --- |
| D0-D7 | CPU D0-D7 |
| A0 | CPU A0 (0 = data port $DF10, 1 = command $DF11) |
| CS# | CH_CS |
| RD# | CH_RD |
| WR# | CH_WR |
| INT# | P56 (falling-edge interrupt, IRQAT-vectored) |
| ACT# | LED + 470 R to VCC |
| VCC | 5 V |
| V3 / SD socket | 3.3 V per module (module LDO feeds SD socket) |

INT# on P56 uses the edge-interrupt block so SD completions interrupt the kernel without polling; keep a solder-jumper alternative to P41/IRQB (bussable) if you later want the CH376 to share the main IRQ chain.

## 5. Clocks, reset, power

- **Y1**: 32.768 kHz crystal on CLK pins + 2 × 12.5 pF + 10 M feedback (per datasheet; the monitor requires it for ToD/baud autodetect).
- **Y2**: 3.6864 MHz crystal on FCLK pins + 2 × 22 pF. (Board runs at 3.6864 MHz; FCLK up to 6.144 MHz is socketable later.)
- **Reset**: 10 k pull-up on RESB, 100 nF + pushbutton to ground, ~10 ms RC.
- **BE/RUN**: jumper to VDD (bus enabled after reset, per SXB practice).
- **Power**: 5 V via USB-C or barrel jack, 500 mA polyfuse, 10 µF bulk + 100 nF at every VCC pin, solid ground pour.
- **Decoupling rule**: one 100 nF per SRAM and per QFP corner, directly at pins.

## 6. Connectors

| Ref | Purpose |
| --- | --- |
| J1 | Console: TXD0, RXD0, GND, 5 V (to USB-serial adapter; the OS boot console) |
| J2 | CH376S module (2 × 8, 2.54 mm, matching the common module pinout) |
| J3 | Spare GPIO: P4x, P5x, P6x, P7x free pins, incl. P57, P42-P47 |
| J4 | Expansion bus: A0-A23, D0-D7, CS6B, CS7B, RWB, PHI2 (future RAM/peripherals) |
| J5 | ICSP-style header for in-circuit flash reprogramming (39SF010A to a TL866/EEPROM programmer via 74HC244 isolation or just socket the flash) |

Socketing U4 (32-pin PLCC or DIP socket) means the OS image is programmed off-board, which sidesteps in-system flash tooling for rev A.

## 7. Layout notes

- 100-lead QFP-100 fanout: 4-layer preferred (signal, GND, 2.5 V/5 V plane, signal). Two-layer works at 3.7 MHz if you keep the bus short (< 5 cm U1 to U2/U3) and pour GND under it.
- Keep Y1 (32 kHz) far from the bus; its traces are high-impedance.
- CH376S module header near the board edge; SD cable stubs stay off the CPU bus entirely (the CH376 buffers it, which is exactly why it was chosen over a bare SPI SD socket).
- Series 33 R terminators (DIP arrays) on D0-D7 to the CH376 header are cheap insurance against module wire stubs.
- Test points: PHI2, RWB, CS5B, CS4B, CS0B, RESB, P56, and one per SRAM CS. These make first bring-up scoping trivial.

## 8. BOM (rev A)

| Ref | Part | Package | Qty |
| --- | --- | --- | --- |
| U1 | W65C265S | QFP-100 | 1 |
| U2, U3 | AS6C4008 (512K × 8, 55 ns) | TSOP-II-32 (or SOJ-32) | 2 |
| U4 | 39SF010A (128K × 8 flash) | PLCC-32 + socket | 1 |
| U6 | 74HC139 | SOIC-14 | 1 |
| U7 | 74HC00 | SOIC-14 | 1 |
| U8 | AS6C256 footprint (bank-0 fallback, DNP) | SOJ-28 | 1 |
| Y1 | 32.768 kHz crystal | HC49/SM | 1 |
| Y2 | 3.6864 MHz crystal | HC49/SM | 1 |
| J2 | CH376S module header | 2 × 8 pin header | 1 |
| — | SD card module (CH376S, SD socket variant) | module | 1 |
| — | 100 nF, 10 µF, 22 pF, 12.5 pF, 10 k, 470 R | — | per above |
| — | USB-C or DC barrel jack, polyfuse 500 mA | — | 1 |
| — | Pushbutton, test points, pin headers | — | lot |

## 9. Boot and OS bring-up flow

1. **Monitor mode**: board ships with flash page 0 empty except vectors pointing at a small trampoline; internal monitor ROM still owns $E000-$FFFF until the BCR bit deselecting internal ROM is confirmed (datasheet §2.6). Bring-up plan A: use the internal monitor over UART0 to read/write external RAM and exercise the CH376 via POKE loops, before any OS exists.
2. **RAM test from the monitor**: fill/sweep $000000-$0FFFFF, confirm CS5B shadowing behavior against internal RAM/I/O.
3. **CH376 exercise**: issue CMD_DISK_MOUNT / DIR from monitor macros; confirm INT# on P56 and read $DF10/$DF11 sequencing on the scope.
4. **OS image**: assemble the kernel (per the COP-syscall ABI) with vectors at $00FFE0-$00FFFF, burn to flash page 0.
5. **Takeover**: set the BCR bit(s) so CS4B external flash owns bank-0 vectors; reset vectors now land in your OS. The monitor remains reachable by jumper for re-flashing sessions.
6. **Scheduler**: timer IRQ (one of the eight 16-bit timers) drives the round-robin tick; per-task direct pages come out of bank-0 RAM; task stacks in bank 0; task heaps anywhere in the 1 MB via the DBR.

## 10. Kernel process control block (48 B, pool at $0300)

Slot index (u8) selects the PCB; the **pid (u16) is the task's identity across slot reuse**. Pids are monotonic: a recycled slot always gets a fresh pid, so a stale pid held by a `wait`ing parent or a pipe can never silently match a new task. On the 65816 a 16-bit compare is one instruction, so the u16 costs nothing.

| Offset | Field | Size | Notes |
| --- | --- | --- | --- |
| +$00 | state | 1 B | NEW / READY / RUN / WAIT / DEAD |
| +$01 | pid | 2 B | u16, monotonic counter, never reused until wrap |
| +$03 | ppid | 2 B | u16, for `wait` |
| +$05 | dp | 2 B | the task's direct-page value (bank-0 page) |
| +$07 | dbr | 1 B | the task's data bank register |
| +$08 | pbr | 1 B | the task's program bank register |
| +$09 | sp | 2 B | bank-0 stack pointer; task stack holds the RTI frame + A/X/Y |
| +$0B | wchan | 2 B | wait channel: pipe id / SD event / timer id |
| +$0D | exit_status | 2 B | harvested by `wait` |
| +$0F | quantum | 2 B | preemption credit |
| +$11 | next | 2 B | run-queue link (slot index) |
| +$13 | prev | 2 B | run-queue link (slot index) |
| +$15 | fd_head | 2 B | first FD entry in the task's direct page |
| +$17 | name[8] | 8 B | for `ps`; $FF-padded, like the rfs_find scan |
| +$1F | rsv | 1 B | reserved |
| +$20 | cwd | 2 B | **current working directory: u16 directory-inode number (§10g)** — the kernel-side truth for relative-path resolution; PROC_NEW copies the parent's cwd into the child (a script's `cd` changes its own copy only, so the interactive shell is never stranded) |
| +$22 | rsv | 14 B | reserved (48 B total = $30) |

Key design split: **A/X/Y and PC/P do not live in the PCB.** They ride on the task's own stack — the hardware pushes PBR/PC/P on IRQ or `COP` entry, the prologue pushes A/X/Y beside them, and `RTI` plus `PLX/PLY/PLA` restore them bit-exact. The PCB carries only registers with no stack home: DP, DBR, PBR, SP.

### Bank-0 allocation for the PCB scheme

| Range | Use |
| --- | --- |
| $0000-$01FF | Internal chip SRAM/I/O (shadows the bus; not ours) |
| $0200-$02FF | Kernel statics, syscall cells |
| $0300-$08FF | PCB pool, 32 × 48 B |
| $2000-$3FFF | Direct-page pool, 32 × 256 B (DP is always bank 0) |
| $4000-$7FFF | Task stacks, $200 per task |
| rest of bank 0 | Kernel code/data; task heaps go anywhere in the 1 MB via DBR |

### Context switch (timer IRQ / COP entry)

```asm
        ; Hardware pushed PBR, PC, P on the TASK's stack.
        ; The pushed P holds the task's M/X size flags - unknown to us.
        REP #$30           ; force A/X 16-bit or PHA pushes only one byte
        PHA                ; full 16-bit A (B included)
        PHY
        PHX
        ; switch DP to the kernel page; pull user DP/DBR/PBR from the
        ; task stack frame and store into CUR_PCB+5/+7/+8, then SP to +$09
        JSR rq_next        ; round-robin over READY links
        ; load DP from PCB+5 (TCD), DBR from +$07, PBR from +$08
        LDA PCB_sp,X
        TCS                ; stack = task stack, RTI frame on top
        PLX
        PLY
        PLA
        RTI                ; PC, PBR, P (incl. original M/X bits) restored
```

Discipline rules (the fix-ledger class of bug):

- Establish the kernel DP **before** touching any cells, and save the user DP first — the register you are about to overwrite is the one you need.
- `REP #$30` must be the first stack-modifying instruction in every interrupt/syscall entry; without it an IRQ landing during 8-bit-mode code corrupts the frame silently.
- `wait`/pipe-ownership checks compare pids, never slot indexes.

### Process syscalls

Numbering: **PROC_ calls start at 0**, IPC at 10, MEM reserved at 20-39, IO at 40+ (full table in §10d). **PROC_NEW = 0 (`COP #$00`)**, **PROC_WAIT = 1 (`COP #$01`)**, **PROC_EXIT = 2 (`COP #$02`)**, **PROC_YIELD = 3**, **PROC_SLEEP = 4**, **PROC_RFORK = 5**, **PROC_GETPID = 6**. ABI per the general contract: args in A/X/Y (pointers are DBR-relative offsets), result in A, C = 1 on error, errno in the caller's direct page.

#### PROC_GETPID (6) — current task identity

- Returns A = own pid, Y = ppid. Never fails.
- Cheap (no switch), but important: it is the sanctioned way to learn one's identity before IPC (rendezvous tags are often pid-derived) and after RFORK, where pid is the only reliable "who am I" — slot numbers and DP pages are kernel bookkeeping, not identity.

#### IPC_RENDZ (10) — rendezvous exchange

Plan 9-style synchronous rendezvous. **A = tag, X = value.** The caller blocks until another task calls IPC_RENDZ with the *same* tag; each side returns with the *other* side's value: A = peer value, Y = peer pid, C = 0. Kernel: hash the tag into the wchan namespace (wchan = tag | WCHAN_RENDZ_BASE); first caller blocks, second wakes the first, both values are exchanged through the two PCBs' warg fields and both tasks resume. With no peer, the call blocks indefinitely (documented; a timeout variant can reuse the sleep delta list later).

#### IPC_NOTE (11) — asynchronous notification

- A = target pid, X = 16-bit note value. Returns C = 0 delivered, C = 1 + ESRCH if no such (live) pid.
- The note is stored in the target's DP note cell and its pending flag set; if the target is blocked in SLEEP/WAIT/rendezvous, it is woken early (this is the early-wake mechanism PROC_SLEEP's return contract reserved: A = ticks remaining). On wakeup the task reads its DP cell to see why. Notes are the seed of a signal facility; a NOTE_KILL value convention (kill/terminate) can be layered later without a new syscall.

#### PROC_NEW (0) — spawn an image

- A = offset of the 8-char image name in the caller's data bank (DBR:A)
- X = offset of the argv table (DBR:X), Y = argc
- Returns A = pid, C = 0; C = 1 with errno EAGAIN (no slot/DP page/stack) or ENOENT (bad image)

Kernel: allocate slot + DP page + stack slice; copy the image from the OS program store (RAM disk / flash page) into the child's bank; build the child's start frame at its stack top (PBR/PC/P then A=0/X=argv/Y=argc as a full RTI frame, so `RTI` enters the child exactly as if it had been switched to); fill PCB with a fresh pid, ppid = caller, DBR/PBR from the image header; link onto the run queue.

```asm
        ; entry: COP frame on caller stack; user A/X/Y pushed by prologue
k_new:  JSR slot_alloc         ; returns X = free slot, C=1 if none
        BCS eno_again
        JSR dp_alloc           ; DP page for the child
        BCS eno_again
        JSR stk_alloc
        BCS eno_again
        JSR img_find           ; resolve DBR:A name in program store
        BCS eno_noent          ; C=1 -> errno = ENOENT, return
        JSR img_copy           ; copy into child's bank, set child DBR/PBR
        JSR pcb_fill           ; pid = next_pid++ (u16), ppid = caller pid
        JSR frame_build        ; child stack: P, PC, PBR, then A/X/Y args
        LDA PCB_pid,X          ; result: A = child pid
        CLC
        RTS
eno_again: LDA #EAGAIN / SEC ...
eno_noent: LDA #ENOENT / SEC ...
```

#### PROC_WAIT (1) — reap a child

- A = pid to wait (0 = any child)
- Returns A = reaped pid, Y = exit status, C = 0; C = 1 with ECHILD (no matching child)

Kernel: scan for a DEAD child with matching pid (0 matches any). Found: harvest exit status into Y, free its PCB/DP/stack, return its pid. Not found but children exist: set state = WAIT, wchan = requested pid, save context, switch away — the exiting child's EXIT path performs the wakeup. Not found and no children: return ECHILD.

```asm
k_wait: LDA SCARG0            ; requested pid (0 = any)
        JSR child_scan        ; X = matching DEAD child slot
        BCS w_no_dead
        LDY PCB_exit,X
        LDA PCB_pid,X         ; reaped pid
        JSR child_free        ; free PCB, DP page, stack slice
        CLC
        RTS
w_no_dead:
        JSR child_exists      ; any child at all (dead or alive)?
        BCC w_echild
        LDA SCARG0            ; no dead child yet: block
        STA PCB_wchan,CSR     ; wchan = pid (0 = any-child wakeup)
        LDA #S_WAIT
        STA PCB_state,CSR
        JMP k_yield           ; save context, switch away; wakeup
                              ; re-enters k_wait and rescans
w_echild: LDA #ECHILD / SEC ...
```

#### PROC_EXIT (2) — terminate the caller

- A = exit status. Never returns to the caller.

Kernel: store status into the PCB, mark DEAD; wake the parent if it is blocked in WAIT with wchan = this pid or wchan = 0; free DP page and stack slice; remove from run queue; switch away. The PCB slot stays allocated until the parent's WAIT harvests it (zombie state), so the parent can always read the exit status.

```asm
k_exit: STA PCB_exit,CSR      ; CSR = current slot, DP is kernel page
        LDA #S_DEAD
        STA PCB_state,CSR
        JSR rq_unlink         ; take caller off the run queue
        JSR wake_parent       ; if parent PCB state = WAIT and
                              ; (parent wchan = 0 or = this pid):
                              ; set parent state = READY, link onto rq
        JSR dp_free           ; free DP page (CSR still valid - do not
        JSR stk_free          ;  let these clobber CSR; save it first)
        JMP k_yield_noreturn  ; never returns; slot freed by WAIT
```

Ledger-rule footnotes: `wake_parent` runs before the frees so the parent's rescan sees a consistent DEAD entry; the frees must not clobber the current-slot register (the `free8` clobbers-X bug); EXIT never returns, so unlike NEW/WAIT it must not restore the caller frame.

#### PROC_YIELD (3) — voluntary reschedule

- No arguments, never fails, returns when the task is next scheduled.
- Implementation: unlink self from the run-queue head, link at the tail (so round-robin fairness holds), save context, switch. Identical path to the timer-tick rotation, just entered via `COP #$1A` instead of the timer IRQ.

```asm
k_yield:                     ; COP frame on stack, A/X/Y pushed
        JSR rq_unlink_head    ; self (RUN) -> off the queue
        JSR rq_link_tail      ; back on at the tail, state = READY
        JMP k_switch          ; save context, run next READY task
```

Policy choice at build time: reset the yielding task's quantum (friendly yield) or leave it (spin detection). Rev A resets the quantum, matching the HD6303 scheduler's behavior.

#### PROC_SLEEP (4) — block for N ticks

- A = sleep duration in scheduler ticks (100 Hz -> 1 tick = 10 ms; u16 gives max ~655 s ≈ 10.9 min; longer waits chain or use a seconds-based variant). A = 0 is a plain yield.
- Returns when the deadline expires, or early if a signal-like wakeup arrives. C = 0, A = remaining ticks (0 = full sleep) if an early-wake mechanism is ever added.

Kernel: a **delta-list sleep queue** serviced by the same tick that drives preemption — no second timer required. Each sleeper stores its delta to the *next* sleeper, so the tick handler decrements one head counter and wakes the queue in O(1) per tick:

```asm
k_sleep: LDA SCARG0
        BEQ k_yield           ; sleep(0) == yield
        STA PCB_wdelta,CSR
        JSR sq_insert         ; sorted by cumulative deadline, storing the
                              ; delta to the PREVIOUS sleeper's deadline
        LDA #S_WAIT
        STA PCB_state,CSR
        LDA #WCHAN_SLEEP
        STA PCB_wchan,CSR
        JMP k_switch

ktick:  ; timer IRQ at 100 Hz, before rq rotation
        DEC SQ_head_delta
        BNE no_wake
w_loop:  JSR sq_pop           ; head expired: X = slot
        LDA #S_READY
        STA PCB_state,X
        JSR rq_link_tail,X
        LDA SQ_head_delta     ; next sleeper now due? cascade
        BEQ w_loop
no_wake: JMP k_rotate         ; normal round-robin rotation
```

Ledger note: `sq_insert` must handle an empty queue (becomes head, delta untouched) and a new head (its old head delta is split: head = old_head - new_delta, new node takes new_delta) — the off-by-one class of bug; write both cases' tests first.

### Timer plan (which timer drives what)

| Source | Used for | Rationale |
| --- | --- | --- |
| One 16-bit timer, IRQ at 100 Hz | Preemption tick + sleep delta list + uptime counter | One vector, one interrupt source, all timing decisions in one handler; matches the HD6303 OCF1/TICKCYC design |
| ToD clock | Wall-clock timestamps only (log lines, uptime, fs mtimes) | Second-resolution, runs in low-power modes, but too coarse for scheduling; do not couple sleep semantics to it |
| Remaining 7 timers | Free for drivers (e.g. CH376 timeouts, UART baud autodetect) | The priority interrupt controller gives each its own vector, so driver timers never share the tick handler |

Using one timer for both preemption and sleep wakeups is deliberate: it makes `sleep` granularity identical to quantum granularity, keeps the tick handler single-path, and avoids the classic two-timer drift where a sleeper wakes between the preemption tick and the sleep tick. If sub-10 ms sleeps ever matter, the upgrade is a one-shot second timer armed for the head of the delta list, not a second periodic service.

#### PROC_RFORK (5) — replicate the calling task

The last syscall of the PROC group. `COP #$05`, Plan 9-style **flags word in Y** (A remains reserved):

| Flag | Value | Meaning (default when bit clear in parentheses) |
| --- | --- | --- |
| RFMEM | $0001 | Share the parent's bank: child gets the same DBR/PBR (a thread). (Default: full bank copy, true fork.) |
| RFCFDG | $0002 | Child starts with an **empty fd table**. (Default: child inherits a copy of the parent's fd descriptors.) |
| RFNOWAIT | $0004 | Child is owned by init (ppid = 0): on exit it is **auto-reaped, no zombie**, and the parent can never `wait` for it. (Default: ppid = caller, zombie until WAIT.) |

Unknown bits → C = 1, errno EINVAL. So `LDY #0; COP #$05` is plain UNIX fork.

**Memory:** without an MMU there is no copy-on-write. RFMEM is the cheap thread mode (256 B DP copy + stack slice, bank refcounted so the first EXIT doesn't free memory the other side still uses). Default (fork) allocates a fresh bank and memcpys the parent's bank into it; at ~100+ µs/KB at 3.6864 MHz a 64 KB bank costs roughly 10-20 ms of CPU — acceptable on a 100 Hz system. The tick may preempt mid-copy; the half-copied bank is invisible until the child's queue link, so no lock is needed.

**File descriptors:** the fd table lives in the task's direct page, so `dp_copy` inherits it automatically in every mode. But inheritance is *of descriptors, not of positions*: each fd cell is an index into the kernel-wide open-file table (OFT), which `pcb_copy`/`dp_copy` refcounts. Parent and child therefore **share the file position** per descriptor (standard fork semantics, same as dup) — opening, seeking in the child moves the parent's position too. RFCFDG must zero the child's fd cells *and* drop the refcounts `dp_copy` just took, or the OFT entries leak.

Calling/return convention: C = 0 in *both* returns; **parent gets A = child pid, child gets A = 0 and Y = 0** (Y is the flags input, so the patcher also zeroes the child's saved Y). Errno EAGAIN if no slot/DP page/stack/bank; EINVAL on unknown flag bits.

```asm
RFMEM    = $0001
RFCFDG   = $0002
RFNOWAIT = $0004

k_rfork:
        LDA SCARG2            ; Y = flags word
        AND #~(RFMEM|RFCFDG|RFNOWAIT)
        BNE rf_inval          ; unknown bits -> EINVAL
        STA RFK_FLAGS         ; (save the original flags, not the mask)
        BIT #RFMEM
        BNE rf_share
        JSR bank_alloc        ; default fork: fresh bank for the child
        BCS rf_again
        JSR bank_copy         ; memcpy parent DBR region -> new bank
        BRA rf_common
rf_share:
        JSR bank_ref          ; RFMEM: refcount parent's DBR bank
rf_common:
        JSR slot_alloc        ; X = child slot
        BCS rf_again
        JSR dp_alloc          ; fresh DP page
        BCS rf_again
        JSR stk_alloc
        BCS rf_again
        ; --- clone PCB + DP ---
        JSR pcb_copy          ; copy 48 B from CSR; fresh pid = next_pid++;
                              ; ppid = caller pid
        JSR dp_copy           ; child's DP image = parent's (fd table
                              ; included - see flags handling below)
        ; --- flags ---
        LDA RFK_FLAGS
        BIT #RFCFDG
        BEQ rf_fdok
        JSR fd_table_clear,X  ; zero child's fd cells AND drop the OFT
                              ; refcounts dp_copy just took (leak rule)
rf_fdok:
        BIT #RFNOWAIT
        BEQ rf_wnok
        STZ PCB_ppid,X        ; ppid 0 = owned by init/idle slot
rf_wnok:
        ; --- copy the caller's stack frame ---
        ; depth = STACK_BASE - (SP saved in frame); copy [SP, BASE)
        JSR stk_frame_copy    ; child stack gets the same COP frame +
                              ; A/X/Y + PBR/PC/P, byte-for-byte
        ; --- patch the child's return registers ---
        ; saved A in the child's frame becomes 0, saved Y becomes 0
        ; (Y = flags input, so the child must not see the parent's)
        JSR frame_patch0,X
        ; parent's DBR (or new bank) is the child's DBR; PBR likewise
        LDA #QUANTUM_TICKS
        STA PCB_quantum,X     ; child enters the rotation fresh
        LDA #S_READY
        STA PCB_state,X
        JSR rq_link_tail,X
        LDA PCB_pid,X         ; parent's return: A = child pid
        CLC
        RTS
rf_inval: LDA #EINVAL / SEC ...
rf_again: LDA #EAGAIN / SEC ...
```

Ledger rules specific to RFORK:

- **Patch the child's frame before linking it onto the queue.** The queue link is the point of no return; a child enqueued with the parent's return value is a bug you only see on the second dispatch.
- **The COPY-mode bank copy runs with the parent still RUN.** The child is invisible until `rq_link_tail`, so no lock is needed — but the copy must not use kernel DP cells the tick handler also touches (no banking the memcpy loop state in cells; keep it in registers).
- **Both sides EXIT through the normal path.** SHARE-mode banks are refcounted; the first EXIT decrements, the last frees. Same discipline for COPY-mode if the child later RFORKs.
- **Child never inherits waiters/sleepers:** wchan, quantum and run-queue links come from `pcb_copy` reset to defaults, not the parent's live values.
- **RFCFDG ordering:** `fd_table_clear` runs *after* `dp_copy` (which took the OFT refcounts) — zeroing the cells without dropping the refcounts leaks OFT entries on every RFCFDG fork.
- **RFNOWAIT touches PROC_EXIT:** the EXIT path gains one branch — `if PCB_ppid == 0: skip zombie state, free immediately` (and skip `wake_parent`, which would find no waiter anyway). Without it, RFNOWAIT children become permanent zombies, since by definition no task can ever `wait` for them.
- **The child's saved Y is patched to 0:** Y is now a real input (flags), so `frame_patch0` must clear A *and* Y in the child's frame; a child that reads Y after fork must see 0, not the parent's flags.

See §10d for the complete syscall table: PROC 0-12, IPC 20-22, MEM 40-44, IO 60-74, all even signatures, all on the same COP ABI (§15).

### The scheduler: round-robin, 100 Hz, quanta in ticks

**Model.** The run queue is a circular list of READY PCB slots. One task is RUN (its slot is off the queue). Each PCB carries a 16-bit `quantum` counted in scheduler ticks (1 tick = 10 ms). The tick handler decrements the RUN task's quantum; at zero it rotates: RUN goes to the queue tail, the queue head becomes RUN with a fresh quantum. Blocking (WAIT) removes a task from rotation immediately; unblocking re-enters it at the tail with a fresh quantum (a task that just waited for I/O should not be preempted a tick later).

**Constants.** `QUANTUM_TICKS = 5` (50 ms per rotation, 32 tasks -> worst-case dispatch latency ~1.6 s with all tasks CPU-bound; lower it or add priorities later if that matters), `TICK_HZ = 100`.

**Policy table.**

| Event | Action on quantum |
| --- | --- |
| Timer tick | quantum-- ; at 0: rotate |
| PROC_YIELD | rotate, self gets a *fresh* quantum (polite yield) |
| Block (WAIT, sleep, pipe read) | leaves rotation; fresh quantum on wakeup |
| PROC_EXIT | slot leaves rotation entirely (zombie until WAIT) |
| New task (PROC_NEW) | enters at queue tail with fresh quantum |

#### Initialization

```asm
        ; Called once from the OS reset path, before the first task runs.
        ; Uses kernel DP; vectors already point at k_irq from flash page 0.
sched_init:
        ; 1. Clear the PCB pool and free lists
        LDA #$00
        LDX #0
si_clr: STA PCB_state,X        ; every slot NEW/unused
        INX
        CPX #32*48
        BNE si_clr
        JSR pool_init          ; slot/DP/stack free lists
        JSR rq_init            ; run queue: empty, RQ_HEAD = RQ_TAIL = 0

        ; 2. Create the idle task in slot 0 (pid 0)
        LDX #$0000
        LDA #S_READY
        STA PCB_state,X
        STZ PCB_pid,X          ; pid 0
        STZ PCB_pbr,X          ; code in bank 0 kernel image
        LDA #idle_task
        STA PCB_entry,X        ; (start-frame build reuses frame_build)
        LDA #$3F00             ; its DP page: last page of the DP pool
        STA PCB_dp,X
        JSR frame_build,X      ; build its RTI frame on its stack slice
        JSR rq_link_tail,X

        ; 3. Arm the 100 Hz tick (timer 0, periodic, IRQ enabled)
        LDA #TICK_HZ
        JSR timer0_period      ; configures TCSR/OCR for 100 Hz + IRQ enable
        ; (interrupt-enable register: timer 0 unmasked, all else masked
        ;  until each driver registers)

        ; 4. Idle task is READY; it becomes RUN via the first k_switch
        STZ RQ_CUR            ; no current task yet
        JMP k_switch          ; dispatch idle task; the OS is live

idle_task:
        WAI                    ; sleep until any interrupt (tick/CH376)
        BRA idle_task          ; loop; never exits, never blocks the logic
```

#### The tick handler and rotation

```asm
        ; IRQ entry: hardware pushed PBR, PC, P; prologue (REP #$30,
        ; PHA/PHY/PHX) done by k_irq_stub before dispatching by source.
ktick:  ; --- sleep delta list (from the PROC_SLEEP section) ---
        DEC SQ_head_delta
        BNE kt2
w_loop: JSR sq_pop            ; X = expired sleeper slot
        LDA #S_READY
        STA PCB_state,X
        LDA #QUANTUM_TICKS    ; woken tasks get a fresh quantum
        STA PCB_quantum,X
        JSR rq_link_tail,X
        LDA SQ_head_delta
        BEQ w_loop            ; cascade while due
kt2:    ; --- quantum accounting for the RUN task ---
        DEC PCB_quantum,CSR
        BEQ kt_rotate
        RTI_ish: RTS          ; same tick, keep running (stub returns via
                              ; the shared epilogue: PLX/PLY/PLA/RTI)
kt_rotate:
        JSR rq_unlink_head    ; RUN slot off... (it was never on the queue;
                              ;  rotation = RUN -> tail, head -> RUN)
        LDA #S_READY
        STA PCB_state,CSR
        LDA #QUANTUM_TICKS    ; self re-enters with a fresh quantum
        STA PCB_quantum,CSR
        JSR rq_link_tail      ; at the tail
        JMP k_switch          ; dispatch the new head (below)
```

#### The dispatcher (shared by tick, COP syscalls, and IRQ wakeups)

```asm
k_switch:                     ; entry: A/X/Y + frame of the OLD task on
                              ; its own stack; DP already = kernel page
        LDX RQ_HEAD
        BEQ ks_idle           ; 0 = queue empty marker
        LDA PCB_dp,X
        TCD                   ; adopt the task's DP
        LDA PCB_dbr,X
        PHA / PLB             ; its data bank
        LDA PCB_pbr,X
        PHA / PLK             ; its program bank (K = PBR)
        STX RQ_CUR
        LDA #S_RUN
        STA PCB_state,X
        LDA PCB_sp,X
        TCS                   ; its stack: RTI frame on top
        PLX
        PLY
        PLA
        RTI                   ; enter the task bit-exact
ks_idle:
        ; queue empty but idle task always exists, so this is a "cannot
        ; happen" guard: if reached, log and halt in a debug state.
        JMP k_halt_bug
```

**Why the idle task matters:** with pid 0 permanently READY and executing `WAI`, the dispatcher always has a legal task, the tick handler always decrements a quantum (idle's, harmlessly), and the CPU sleeps between interrupts instead of spinning, which also makes the CH376 INT# wake path naturally cheap.

**Ledger rules carried over:** `rq_link_tail` and `rq_unlink_head` must both save/restore X internally (the free8-clobbers-X class of bug, and `rq_link_tail,X` passes the slot in X by register on top of DP-relative access: pick one convention per routine and document it); the tick handler must never touch DP before the prologue set it; quantum accounting happens *after* sleep-queue service so a task woken and immediately rotated in the same tick still gets its fresh quantum exactly once.

### Open file table (OFT) — 64 entries, pool at $0900

The per-process fd table (in each task's direct page) holds only indices into a kernel-wide OFT. Entry layout (12 B, free-list-linked like the PCB pool):

| Offset | Field | Notes |
| +$00 | refcount | number of fd cells (any process) pointing here; last drop frees |
| +$01 | type | FILE / DEVICE / PIPE — dispatches read/write |
| +$02 | mode | RO / WO / RW |
| +$03 | position | u32 file offset; **shared by all pointing fds** |
| +$07 | inode/dev | u16 hd6fs inode # for FILE/DIR; device id (driver ops table index) for DEVICE; pipe buffer id for PIPE |
| +$09 | flags | append, nonblocking, peer-closed |
| +$0B | free-link | next free slot when refcount = 0 |

#### Type dispatch (everything-is-a-file)

`+$01 type` is the dispatch key: FILE, DIR, DEVICE, PIPE. The kernel never branches on a path — only on the OFT type after `open` resolves the name.

| Type | read | write | seek | position means |
| --- | --- | --- | --- | --- |
| FILE | fs block read (u32 offset) | fs block write | yes | file offset |
| DIR | EISDIR | EISDIR | no | dirent cursor (REWINDDIR/READDIR advance it; independent per OFT entry, so two directory listings don't interfere) |
| DEVICE | driver handler | driver handler | per driver | per driver (console byte count, disk block #) |
| PIPE | dequeue, block on empty | enqueue, block on full | ESPIPE | ring-buffer index |

The `/dev` namespace is served by the device filesystem: opening `/dev/con`, `/dev/sd0`, `/dev/nul` produces OFT entries of type DEVICE whose `inode/dev` field indexes the driver ops table — same open/read/write/ctl API as files, driver behavior underneath (canonical short names per §10j). The fs driver itself binds to the `/dev/sd0` DEVICE entry at boot, so the block layer is just another client of the same mechanism. `nul` (read EOF, write discard), `zero`, and `rtc` (ToD readout) are trivial one-entry driver tables; `rtc` is the supported way user code reads wall-clock timestamps.

Sizing rationale: the OFT counts *opens*, not descriptors — inherited fds (fork without RFCFDG, dup) all share one entry, so 32 processes × 3 fds can sit on 2 entries if the console was opened once at boot and inherited. The real consumers are independent opens: 2 per pipe, 1 per redirected file, 1-3 per file-manipulating applet. With 32 tasks and shell pipelines, 32 entries would be tight; **64 entries = 768 B at $0900-$0BFF** leaves headroom. Exhaustion returns ENFILE.

Sharing rules (the ABI-visible consequences):

- `dup` / fork-inherited fds: same OFT entry, refcount++, **positions shared**.
- `open` (even of the same file): new OFT entry, position 0, independent position.
- `IO_PIPE`: one PIPE entry, refcount 2; refcount reaching 0 from one side is the peer-closed event that wakes a blocked reader via wchan.

#### fd referencing: the per-process fd table in the direct page

Each task's fd table is a fixed 16-cell array in its own direct page:

| DP offset | Cell | Contents |
| --- | --- | --- |
| DP+$40 | fd 0 (stdin) | OFT index, or $FF if closed |
| DP+$42 | fd 1 (stdout) | OFT index, or $FF if closed |
| DP+$44 | fd 2 (stderr) | OFT index, or $FF if closed |
| DP+$46-$5E | fds 3-15 | OFT index, or $FF if closed |

Rules:

- **fd number = cell index.** An fd is not a pointer, not a handle struct, just `(DP + $40 + 2*fd) -> OFT index` (u8, since the OFT has 64 entries). One instruction to deref: `LDX #fd / LDA (FDTBL,X)` with FDTBL = $40 in the kernel's view of the page.
- **$FF = closed.** Matches the rfs $FF-padding convention, so `dup`/`close`/`RFORK` all test with one CMP. All 16 cells start $FF; `open` takes the lowest free cell; numbers are never reused while a lower cell is free (lowest-free allocation, like UNIX).
- **Max 16 fds per process.** The u16 pid/OFT/pipe ids elsewhere are unaffected; 16 cells = 32 bytes of the 256-byte DP page. If ever tight, the table widens to 32 cells and only FDTBL-based code notices — the fd *number* is the ABI, the cell width is not.
- **What RFORK does to these cells:** default copies them (descriptor inheritance) and refcounts each OFT entry they point to; RFCFDG zeroes the cells *and drops those refcounts*. `fd_table_clear` (see PROC_RFORK) therefore iterates all 16 cells, not just 0-2.
- **Kernel-side fd access during a syscall:** the syscall layer resolves `fd -> OFT` once, validates it is not $FF, then works on the OFT index for the rest of the call. A cell that goes $FF mid-syscall (impossible: syscalls are atomic w.r.t. the caller) is a non-concern; a *closed-then-reused* fd number in another process is fine because the cell holds the OFT index, and indices are never reused until their refcount hits zero.

## 10a. Arithmetic runtime library (MUL/DIV/MOD)

The 65816 has no hardware multiply or divide, so generated C/Pascal code calls these leaf routines. Conventions: 16-bit registers throughout (`REP #$30`), **all temporaries on the stack** (reentrant, no DP cells, no global state — the ledger rule), errors via C flag + errno like the kernel ABI.

| Routine | In | Out | Cycles (approx) |
| --- | --- | --- | --- |
| `mul16` | X = m, Y = n | A:X = 32-bit product (A = high) | ~700 (190 µs) |
| `divmod16` | A:X = dividend (hi:lo), Y = divisor | A = quotient, X = remainder | ~800 (220 µs) |
| `mul16s` / `divmod16s` | same, signed | same; remainder takes dividend sign | wrapper + above |

### mul16 — unsigned 16 × 16 → 32 (shift-left MSB-first)

```asm
mul16:  PHX             ; 6,S: m
        PHY             ; 4,S: n
        LDA #$0000
        PHA             ; 2,S: product high
        PHA             ; 0,S: product low
        LDX #$0010      ; 16 iterations
m_loop: ASL 0,S         ; product <<= 1 (low word)
        ROL 2,S         ;           ... (high word)
        ASL 6,S         ; m <<= 1, MSB -> C  (tests bit 16-k at iteration k)
        BCC m_skip
        LDA 0,S         ; product += n (32-bit add)
        CLC
        ADC 4,S
        STA 0,S
        LDA 2,S
        ADC #$0000
        STA 2,S
m_skip: DEX
        BNE m_loop
        LDA 2,S         ; A = product high
        LDX 0,S         ; X = product low
        PLA / PLA / PLA / PLA     ; drop frame
        RTS
```

Correctness note: per iteration the product is shifted *before* the conditional add; m's bit i fires at iteration 16-i, so the added n is left-shifted the remaining iterations. This was checked by hand for m=1 and m=2 — the classic off-by-one here is the same species as the `sq_insert` delta bug, so keep those tests.

### divmod16 — unsigned 32/16 → 16 + 16 (restoring division)

Quotient bits accumulate in the dividend's low slot (its LSB is always 0 after the shift, so `INC` sets a 1-bit); remainder lives in its own stack slot and is shifted left with `ROL`.

```asm
divmod16:
        CPY #$0000
        BEQ dv_zero     ; divide by zero -> EDOM
        PHY             ; 4,S: divisor
        PHA             ; 2,S: dividend high
        PHX             ; 0,S: dividend low
        PHA             ; -2,S: ... offsets shift; simplest to allocate rem
        ; (frame below uses: 0,S = rem, 2,S = lo, 4,S = hi, 6,S = divisor
        ;  after pushing in order: divisor, hi, lo, rem-0)
        ; --- overflow check: hi(dividend) >= divisor -> quotient > 16 bits
        SEC
        LDA 4,S
        SBC 6,S
        BCC dv_ok
        JMP dv_range    ; ERANGE
dv_ok:  LDX #$0010      ; 16 iterations
d_loop: ASL 2,S         ; lo <<= 1, MSB -> C
        ROL 4,S         ; hi = (hi<<1) | C, MSB -> C  (dividend bit out)
        ROL 0,S         ; rem = (rem<<1) | C
        SEC
        LDA 0,S
        SBC 6,S         ; trial subtract
        BCC d_skip      ; rem < divisor: quotient bit 0
        STA 0,S         ; rem -= divisor
        INC 2,S         ; quotient bit 1 (LSB known 0)
d_skip: DEX
        BNE d_loop
        LDA 2,S         ; A = quotient
        LDX 0,S         ; X = remainder
        PLA / PLA / PLA / PLA     ; drop frame (4 slots incl. rem)
        RTS
dv_zero: LDA #EDOM / SEC / RTS
dv_range: LDA #ERANGE / SEC / RTS
```

The frame-comment matters: with rem pushed last it sits at 0,S, so the slot offsets differ from the push-order listing; a cleaner rev A implementation pushes in the order rem/lo/hi/divisor explicitly with `LDA #0 / PHA` first so offsets match the listing verbatim. The published version must do that — assembling it with wrong offsets is silent corruption, the io[11]-vs-io[$11] class of bug.

### Signed wrappers

```asm
mul16s: PHP?            ; sign = (m<0) xor (n<0)
        ; negate inputs to positive (EOR #$FFFF / INC), remember sign in a
        ; stack flag, JSR mul16, then if sign: negate 32-bit A:X
        ; (neg32: EOR #$FFFF / INC on low; high: EOR #$FFFF / ADC #$0000)
divmod16s:
        ; signs of dividend and divisor recorded; abs() both; JSR divmod16
        ; quotient negated if signs differ; remainder keeps DIVIDEND sign
```

Semantics note: with truncating division, C's `%` and Pascal's `mod` agree — the remainder always takes the sign of the dividend (`a = (a/b)*b + a%b` holds exactly). Document this in the compiler's reference manual; the one-line check `(‑7)/2 = ‑3 rem ‑1` should be a unit test.

### Calling from generated code

- The code generator emits `JSR mul16`-family calls with args per the table; results in A:X match the C/pascal ABI of `int` = 16 bits. 32-bit ints (long): same loops run 32 iterations over three stack slots; not sketched but a mechanical extension.
- Constant folding first: `x*4`, `x/8` etc. fold to shift sequences and never call these — the slow path is only for non-power-of-two, variable operands.
- Reentrancy: safe to call from any task at any time; uses ~8-10 bytes of caller stack. No DP cells touched, so no interaction with kernel DP switching.
- Speed budget: ~200 µs per multiply or divide at 3.6864 MHz — negligible for an applet, noticeable in a numeric loop, and a compile run won't feel it. Generated `DIV` by a variable is the single most expensive C operation on this machine; worth mentioning in the compiler's optimization notes.

## 10b. Executable format: o65, extensions, and loader validation

**Convention:** `.o65` = object files (compiler/linker inputs, `mode.obj = 1`), `.x65` = linked executables (`mode.obj = 0`). The linker is the only component that flips the `obj` bit, so `.x65` on disk implies `obj = 0`. **The loader never trusts the filename** — the mode word is the contract.

### o65 header (v1.3, 16-bit size mode), 26 bytes

| Off | Len | Field | Notes |
| --- | --- | --- | --- |
| $00 | 2 | $01, $00 | non-C64 marker |
| $02 | 3 | "o65" ($6F,$36,$35) | magic |
| $05 | 1 | version | 0 |
| $06 | 2 | mode word | see below |
| $08 | 2 | tbase | text origin |
| $0A | 2 | tlen | text length |
| $0C | 2 | dbase | data origin |
| $0E | 2 | dlen | data length |
| $10 | 2 | bbase | bss origin |
| $12 | 2 | blen | bss length |
| $14 | 2 | zbase | direct-page segment origin |
| $16 | 2 | zlen | its length |
| $18 | 2 | stack | minimum stack size (feeds `stk_alloc`) |

Then a TLV option list (len, type, data; $00 terminates; type 0 filename, 1 OS header, 2 assembler, 3 author, 4 date), then text, data, undefined-references, relocation tables per segment, exported globals.

Mode word bits relevant to this OS:

| Bit | Meaning | OS policy |
| --- | --- | --- |
| 15 | CPU: 1 = 65816 | **required = 1** |
| 14 | pagewise relocation allowed | optional; if set, HIGH entries omit low byte |
| 12 | obj (1 = object file) | **required = 0** for executables |
| 11 | simple (dbase = tbase+tlen, bbase = dbase+dlen) | **required = 1** — one-block load, single relocation base |
| 9 | bsszero (loader must zero bss) | **required = 1** — C/Pascal need zeroed globals |
| 7-4 | CPU2 subtype (0101 = 65816 emulation mode) | native-mode = 0000; reject emulation-mode images unless kernel supports them |
| 1-0 | alignment | byte or word; both fine |

All unused bits must be zero; an unknown mode bit means **reject (ENOEXEC)**, never ignore — the format's forward-compatibility contract.

### Relocation types used by the loader

WORD $80 (16-bit fixup), HIGH $40, LOW $20, **SEGADR $c0** (3-byte address for 24-bit long addressing), **SEG $a0** (segment byte only). Segment IDs: 0 undefined, 1 absolute, 2 text, 3 data, 4 bss, 5 direct-page segment. Entries are delta-encoded from the previous fixup (255-escape for gaps); a zero offset byte ends each table.

Undefined references in an *executable* are legal (late binding): every unresolved symbol must resolve against the kernel's export table (the syscall jump table) at load time, else ENOEXEC. This is how binaries reference kernel syscalls without baking kernel addresses into the image.

### PROC_NEW loader validation sequence

```asm
ld_check:
        ; 1. magic: $01,$00,"o65"
        LDA img+$00 / CMP #$01 / BNE ld_enoexec
        LDA img+$01 / CMP #$00 / BNE ld_enoexec
        LDA img+$02 / CMP #$6F / BNE ld_enoexec  ; ... "65" likewise
        ; 2. mode word: obj=0, simple=1, bsszero=1, CPU=65816,
        ;    no unknown bits
        LDA img+$06
        TAX                      ; keep mode for later tests
        AND #$00FF? -> test bits:
        BIT #$1000               ; obj bit set?
        BNE ld_notexec           ; it's a .o65 object -> ENOEXEC
        BIT #$0800               ; simple
        BEQ ld_enoexec
        BIT #$0200               ; bsszero
        BEQ ld_enoexec
        BIT #$0E00?              ; (mask reserved bits 10-13 etc.)
        ; 3. CPU bit 15 must be 1 (65816); CPU2 subtype accepted
        ; 4. stack field: max(stack, MIN_STK) feeds stk_alloc
        ; 5. zbase/zlen must fall in the task's DP page range
        ; 6. walk both relocation tables applying base delta; resolve
        ;    undefined refs against the kernel export list (ENOEXEC on miss)
```

Simplified pseudo-tests above; the assembled rev A version masks each tested bit explicitly rather than mixing decimal/hex immediate values (the io[11] ledger rule applies to mode-word bit positions too).

### Why o65 fits this board

No bank switching: the 1 MB is linear, so `SEGADR` handles 24-bit references directly and the direct-page segment covers DP-relative data. The stack-size field feeds `stk_alloc`, `simple` mode makes the load one block move (MVN), and late binding patches the syscall jump table per task. Host-side, xa65 and cc65 already speak o65, so the cross toolchain comes for free.

## 10c. Native assembler requirements

Runs as an ordinary OS task; all I/O through the fd layer (source from SD or pipe, object/listing written back through the same syscall ABI). Emits **.o65 objects** for the linker (a linker is then mostly concatenation + one relocation pass, given the `simple` layout policy).

### Functional checklist

| Component | Requirement | Notes vs. the 6303 assembler |
| --- | --- | --- |
| Parser | Two-pass, line-oriented (label, mnemonic, operand) | Same architecture as asm6303.js; same tokenizer shape |
| Opcode table | ~244 opcodes, ~25 addressing modes, a few KB of tables | 6303 had ~100 opcodes |
| Length model | Per-instruction length depends on addressing mode AND M/X state | New: mode-dependent sizes (see M/X discipline below) |
| Symbols | name → u24 address, segment-qualified (text/data/bss/zpage) | 24-bit now; labels serialize as hex strings (the kernel.lst.json parseInt lesson) |
| Expression eval | constants, labels, + - * /, `<`/`>` byte extraction | `<`/`>` drive LOW/HIGH relocation types |
| Directives | .text/.data/.bss/.zpage, ORG per segment, REP/SEP-aware state, .word/.byte/.asc, listing on/off | .zpage = the direct-page segment |
| Output | .o65 object: header (mode.obj=1, CPU=65816), segments, undefined-ref list, relocation tables (WORD/HIGH/LOW/SEGADR/SEG) | Fixups recorded, not resolved, for cross-segment refs |
| Listing | address + bytes + source line + symbol dump | The native debugging tool of last resort; keep it |

### M/X flag discipline (assembler and code convention)

The same mnemonic encodes differently depending on the M (accumulator) and X (index) size flags in P. **The assembler must track REP/SEP state and size operands accordingly** — and warn when a length depends on an inferred flag state that a branch could make stale (a state machine across basic-block boundaries; conservative fallback: require the state at label scope, warn otherwise).

**How to switch:**

```asm
        SEP #$20        ; M: A becomes 8-bit  (B is the hidden high byte)
        REP #$20        ; M: A is 16-bit again
        SEP #$10        ; X: X/Y become 8-bit
        REP #$30        ; both 16-bit - the kernel/ABI standard state
```

**Why switch at all (the code conventions this OS adopts):**

- **ABI standard state is `REP #$30`** (A and X/Y both 16-bit). Every syscall entry, every ISR prologue, every library routine runs in this state; only leaf procedures with a documented reason may deviate.
- **8-bit A for byte work:** string/char processing, sd-buffer bytes, flag twiddling — one-byte operands save a byte of code and a cycle per instruction, and avoid masking (`AND #$00FF`) that 16-bit handling would need.
- **16-bit X/Y for real indexing:** anything that walks arrays > 256 bytes (symbol table, relocation lists, stack slices) needs 16-bit index registers; with X 8-bit, `LDA (ptr),Y` wraps at page boundaries.
- **The hidden-B trap:** with M 8-bit, B (the high half of the A pair) is *preserved but invisible*; code that does `LDA #0` then switches to 16-bit later sees C = B:A with B stale. The convention: any routine that changes M must REP #$30 before returning (or PHP/PLP around the deviation), so callers never inherit an unexpected mode — same class as the IRQ prologue rule.

**Assembler-enforced rules:**

- Emit the state's effect on `LDA #imm` operand length (2 vs 3 bytes) correctly in pass 1, or all subsequent addresses are wrong — the length model is *the* pass-1 correctness item.
- Flag any label reached by branches with inconsistent M/X state (its instructions may assemble two ways depending on entry path).
- The generated code section of this document's kernel snippets (ktick, divmod16, ...) is standard-state `REP #$30`; the assembler listing should show mode context per line to make review possible.

### Effort/size estimate

Image ~12-20 KB (tables dominate), symbol table in the 1 MB heap, source streamed via fd. Assembly speed is I/O-bound: a few-KB source takes seconds, not minutes. As a first-class OS process it doubles as the pipeline test case (editor pipe → assembler → linker → PROC_NEW), which exercises pipes, fd inheritance, and .x65 loading end to end.

## 10d. Complete syscall table

COP signature byte is the syscall number. **Even-only:** the signature is the byte offset into the word-aligned dispatch table (even sig = offset 2k), so no ASL is needed in dispatch, and every odd signature is ENOSYS by definition (free validation). Signature layout: PROC 0-18, IPC 20-38, MEM 40-58, IO 60-78, all even.

| # | Call | Signature (A/X/Y) | Returns | Blocking |
| --- | --- | --- | --- | --- |
| 0 | PROC_NEW | A = name (DBR off), X = argv, Y = argc | A = pid | no |
| 2 | PROC_WAIT | A = pid (0 = any) | A = reaped pid, Y = exit status | yes, until a child dies |
| 4 | PROC_EXIT | A = exit status | never returns | — |
| 6 | PROC_YIELD | — | — | cooperative, returns on next dispatch |
| 8 | PROC_SLEEP | A = ticks (10 ms; 0 = yield) | A = ticks remaining (notes wake early) | yes |
| 10 | PROC_RFORK | Y = flags (RFMEM/RFCFDG/RFNOWAIT) | parent A = child pid, child A = 0 | no |
| 12 | PROC_GETPID | — | A = pid, Y = ppid | no |
| 14-18 | reserved (PROC) | | | |
| 20 | IPC_RENDZ | A = tag, X = value | A = peer value, Y = peer pid | yes, until matching tag |
| 22 | IPC_NOTE | A = target pid, X = note value | C = 0 delivered / ESRCH | no |
| 24-38 | reserved (IPC) | | | |
| 40 | MEM_SBRK | A = bytes (0 = query) | Y = old top, C = 1 ENOMEM | no |
| 42 | MEM_SHRINK | A = bytes to release | C = 0 / ENOMEM | no |
| 44 | MEM_INFO | X = buffer (DBR off) | region/bitmap summary | no |
| 46-58 | reserved (MEM_*) | | | |
| 60 | IO_OPEN | X = path (DBR off), A = flags | A = fd | no |
| 62 | IO_CLOSE | A = fd | C = 0 | no |
| 64 | IO_READ | A = fd, X = buf, Y = len | A = bytes read (0 = EOF) | yes if pipe/console empty and blocking |
| 66 | IO_WRITE | A = fd, X = buf, Y = len | A = bytes written | yes if pipe full |
| 68 | IO_SEEK | A = fd, X:Y = 32-bit offset | C = 0 / ESPIPE | no |
| 70 | IO_CTL | A = fd, Y = command (+args via DP cells) | per command (GETDEV/REWINDDIR/READDIR/MKDIR/RMDIR/UNLINK/RENAME/GETBLKSIZE/GETSIZE/DEVCTL) | no |
| 72 | IO_DUP | A = fd, X = target fd, or $FF = lowest free | A = new fd | no |
| 74 | IO_PIPE | — | A = read fd, Y = write fd | no |
| 76 | IO_CHDIR | X = path (DBR off) | C = 0 / ENOENT/ENOTDIR | no |
| 78 | IO_GETWD | X = buffer (DBR off, 127 B) | A = inode, path copied to buffer | no |
| 80-254 | unassigned; kernel rejects with ENOSYS | | | |
| odd | any odd signature | | ENOSYS by definition (parity check in dispatch) | |

Notes: the hd6fs v2 IO layer's internal calls map 1:1 onto 60-74; IO_CTL keeps its command-number scheme inside call 70. Errno is always the caller's DP cell, C = 1 on error.

### Advisory: calls likely still missing

Documented candidates, deliberately *not* assigned numbers yet (assign when implemented, in their group's reserved range):

- **PROC_KILL** (candidate 14): terminate another pid by note/authority — IPC_NOTE plus a NOTE_KILL convention covers the mechanism, but a real kill needs parent/authority checks and reap semantics; don't improvise it inside IPC.
- **PROC_GETPPID** (candidate 16): GETPID already returns it in Y, so only needed if a separate call is cleaner.
- **PROC_ALARM** (candidate 24): timed note delivery (a sleep that ends in a note instead of a wakeup) — natural delta-list reuse.
- **IO_DUP2** (candidate 76): **eliminated by design** — IO_DUP (72) is unified instead: X = explicit target gives DUP2 semantics (close-then-point, `2>&1` and shell redirection), X = $FF gives classic lowest-free DUP (fcntl F_DUPFD semantics). $FF cannot collide with a real fd (cells are 0-15). Edge rule: target already pointing at the same OFT entry is a defined no-op (no double-close, no double refcount decrement). A separate "find free fd" call is unnecessary: the fd table is in the caller's own DP (DP+$40-$5E), and the find runs inside the same syscall where the dup lands, so there is no TOCTOU window.
- **MEM_SBRK / MEM_SHRINK / MEM_INFO**: **assigned 40-44** — see §10e; the memory model (heap ships with the image, libraries manage bytes) means these three are sufficient.
- **SYS_TIME** (unassigned): convenience read of the ToD wall clock without opening /dev/rtc; arguably redundant given everything-is-a-file, but user code will want the short form.
- **IO_FCNTL-style nonblocking toggle**: currently IO_CTL DEVCTL 16+ territory; keep it there rather than adding a call.

## 10e. Memory management model

**Kernel allocates regions, libraries manage bytes.** The kernel never runs a general-purpose allocator for user memory; it allocates exactly: kernel statics and fixed pools (PCB/OFT/DP/stack, §10), and **task images**.

### Task-image allocation

- Images load as one contiguous block (o65 `simple` layout makes text+data+bss contiguous), allocated from a **1 KB-granularity first-fit bitmap** over the task RAM window above bank 0: 1024 blocks → 128 B of static bitmap.
- The heap is part of the image: the applet declares a heap size via an o65 OS-header option (type 1, OS-specific data); PROC_NEW sizes the region text+data+bss+heap.
- Image refcounting: RFMEM children share the parent's image, counted; the *last* EXIT frees the bitmap blocks.
- No compaction (running tasks cannot be relocated), so fragmentation is accepted; with ≤ 32 tasks and 8-64 KB images, first-fit is sufficient and auditable (BM8-bitmap philosophy).

### What is left to the application/libc

malloc/free/realloc, stdio buffers, argv handling: all inside the task's own region, managed by the compiler runtime at full speed with zero syscalls. Isolation is automatic — a task's worst heap bug corrupts only its own region. Kernel-side there is *no kernel heap at all*: kernel objects come from the static pools.

### MEM syscalls (40-44, see §10d)

- **MEM_SBRK (40):** extend own region by A bytes (A = 0 queries the top). Best-effort: fails ENOMEM if the neighbor block is taken, since no compaction exists.
- **MEM_SHRINK (42):** release heap tail.
- **MEM_INFO (44):** copy a region/bitmap summary to the caller's buffer — powers `mem`/`ps` without magic addresses.
### malloc reference implementation (libc, 65816)

First-fit free list over the task heap. All heap pointers are **DBR-off offsets into the heap bank** (§17 discipline: malloc owns the DBR swap for its whole body). Block header, 4 bytes at even addresses: `+0 size (u16, bytes incl. header)`, `+2 next (u16, $0000 = list end)`. Temps live in libc DP area A (§17 $20-$3F); the routine is single-entry and not reentrant (fine: one console task calls it at a time; reentrancy arrives only with threaded RFMEM tasks, and then the fix is a zero-page semaphore around scan-and-carve).

```asm
; ============ malloc (libc reference, 65816) ======================
; in:  A = bytes
; out: A = DBR-off pointer, C = 0;  or C = 1 with errno = ENOMEM
; DP temps: HEAPB $20, FREEL $22, NEED $24, PREV $26, NEWK $28,
;           NXTMP $2A, REMSZ $2C, KEEP $2E
; header: +0 u16 size (incl 4-B hdr) | +2 u16 next ($0000 = end)

malloc: PHB / PHX / PHY
        SEP #$20
        LDA HEAPB / PHA / PLB          ; DBR = heap bank for this routine
        REP #$30
        INC A / AND #$FFFE             ; even size
        CMP #8 / BCS m1 / LDA #8       ; minimum block
m1:     CLC / ADC #4 / STA NEED        ; payload + header
        LDX FREEL                      ; X = first free candidate
        LDA #0 / STA PREV              ; $0000 = head sentinel
m_scan: BEQ m_grow                     ; list exhausted -> sbrk
        LDA 0,X                        ; candidate size
        CMP NEED / BCC m_next          ; too small -> advance
        SEC / SBC NEED / STA REMSZ    ; remainder if split
        CMP #8 / BCS m_split           ; split if remainder >= 8
        BRA m_take                     ; else absorb slack, take whole

m_next: STX PREV                       ; prev = candidate
        LDX 2,X                        ; candidate = next
        BRA m_scan

m_take: STX KEEP                       ; KEEP = block being taken
        LDA 2,X / STA NXTMP            ; its next
        LDX PREV / BEQ m_t0
        LDA NXTMP / STA 2,X            ; prev.next = taken.next
        BRA m_t1
m_t0:   LDA NXTMP / STA FREEL          ; head = taken.next
m_t1:   LDX KEEP
        LDA 0,X / STA NEED             ; whole size (slack absorbed)
        TXA / CLC / ADC #4 / BRA m_done

m_split: TXA / CLC / ADC NEED / STA NEWK       ; tail block address
        LDA 2,X / STA NXTMP            ; candidate's next
        LDA REMSZ / PHA
        LDX NEWK
        PLA / STA 0,X                  ; tail.size = remainder
        LDA NXTMP / STA 2,X            ; tail.next = candidate's next
        LDA NEWK / PHA                 ; --- relink: PREV or head -> tail
        LDX PREV / BEQ m_s0
        PLA / STA 2,X                  ; prev.next = tail
        BRA m_s1
m_s0:   PLA / STA FREEL                ; head = tail
m_s1:   LDA NEWK / SEC / SBC NEED / TAX ; X = block start again
        LDA NEED / STA 0,X             ; shrink block size to NEED
        TXA / CLC / ADC #4 / BRA m_done

m_grow: LDA NEED
        COP #40                        ; MEM_SBRK: Y = old top, C=1 ENOMEM
        BCS m_err
        PHA / PHX                      ; sbrk may clobber X per §10d
        TYA / TAX                      ; X = new block at old top
        LDA NEED / STA 0,X
        LDA #0 / STA 2,X               ; next = 0 (not on free list)
        PLX / PLA
        TXA / CLC / ADC #4 / BRA m_done

m_err:  LDA #0                         ; ptr = 0, C = 1, errno set by sbrk
m_done: PLY / PLX / PLB / RTS
```

Notes: `free()` (not shown) pushes a block at the head, coalesces with the physically-adjacent tail block when the header sizes say they touch, and calls MEM_SHRINK when the last block reaches the heap top. The take-path KEEP temp exists because the candidate must survive the PREV relink — a real bug class, caught by tracing the listing register-by-register. `_malloc_init` (from crt0, §19) sets HEAPB from MEM_SBRK(0)'s bank result and FREEL = $0000.
m_done: PLY / PLX / PLB / RTS
```

## 10f. SD interleaving: block cache + request queue

The CH376S is a single-context device: one command stream over its 2-byte port, one INT line (P56), few internal file contexts. Three mechanisms serialize access, one per level:

1. **Syscall fast path:** reads/writes served from the block cache (or pipes) never touch the chip and never block.
2. **Block cache (the interleaving absorber):** kernel-owned LRU cache, 32-64 KB in the task RAM window. All IO resolves to 512-byte block numbers (hd6fs v2's 32-bit block arithmetic). The cache is **shared by all tasks and write-through**: a block written by one task is immediately visible to any other. Two tasks on the same file = separate OFT entries with separate positions + shared cached blocks, so no coherence protocol and no per-process buffers exist.
3. **SD request queue (cache misses):** on a miss the driver enqueues `{sector, dest, owner slot}` into a FIFO; the requesting task goes WAIT on `wchan = WCHAN_SD` (same machinery as PROC_SLEEP); the scheduler runs everyone else. The P56 completion interrupt pops the next request, starts it, and wakes its owner. **One in-flight hardware op at a time; completions wake tasks; everyone else keeps computing.**

The CH376 is used purely as a *block device* (`/dev/sd0`, DEVICE OFT entry): FAT/bitmap walking stays in software (the existing hd6fs v2 driver), so the only shared hardware state is one sector in flight.

### Request queue structure (kernel statics)

| Cell | Meaning |
| --- | --- |
| SDQ_HEAD / SDQ_TAIL | FIFO indices into a fixed 8-entry ring |
| SDQ_BUSY | chip-in-flight flag (set on dequeue, cleared in ISR) |
| SDQ_n | per-entry: sector (u32), dest ptr, owner slot, op (read/write) |

ISR (`INT# on P56`): store completed sector via MVN to dest (if dest = kernel staging, copy from staging), clear SDQ_BUSY, set owner state = READY + rq_link_tail, dequeue next request if any.

### Ordering rules (where FIFO order is load-bearing)

- **Metadata transactions:** fs bitmap and directory updates are read-modify-write cycles on shared blocks. The driver enqueues a metadata transaction's block ops as *consecutive* queue entries, so no other task's block op lands between the read and write of the same bitmap sector. Two concurrent PROC_NEW-created files racing for bitmap blocks is the designated ledger-style test for this rule.
- **Fairness:** the queue is arrival-ordered; a task hammering misses adds latency for all. Fix if ever needed: a per-task pending-request cap, not priorities.
- **Blocking cost:** each sector op is hundreds of µs to a few ms; on the 100 Hz system a cache miss costs one scheduler round-trip, not a stall — the tick preempts normally throughout.

## 10g. hd6fs v3: inode filesystem (growth-capable, files ≫ RAM)

Block size 512 B (one SD sector, 1:1 with §10f queue entries). **u32 block numbers throughout** (kernel X:Y pair arithmetic, 2 TB addressable); no 16-bit block fields. File size is unrelated to RAM by construction: the kernel materializes one block at a time through the cache.

### Inode — 64 bytes (8 per block)

| Off | Size | Field |
| --- | --- | --- |
| 0 | 2 | type/mode (dir/file/device, rwx) |
| 2 | 1 | nlink |
| 3 | 1 | flags (append, immutable) |
| 4 | 4 | size in bytes (u32 → 4 GB/file) |
| 8 | 12 | 3 direct block pointers (u32) |
| 20 | 4 | single-indirect pointer |
| 24 | 4 | double-indirect pointer |
| 28 | 4 | triple-indirect pointer |
| 32 | 4 | **mtime** — u32 epoch seconds (§24), set on every write/creat/rename; `make` (Phase 3) is the primary consumer |
| 36 | 28 | reserved for growth (intended: ctime, atime, uid/gid, checksum) — zero in v3, never repurposed without a version bump |

The 32→64 B growth (16→8 inodes per block) was forced by mtime and is the design working as intended: v3 was declared growth-capable from the first sketch, and the reserved tail makes the *next* extension a fill-in rather than a format revision. Metadata cost: 128 B/file — irrelevant. mkfs does not exist yet (§14 item 13 was resolved before any code, exactly the cheap moment the item named).

Capacity ladder: 3 direct = 1.5 KB; single +128 blocks = 64 KB; double +16K blocks = 8 MB; **triple +2M blocks = 1 GB per file**. Indirect walks = up to three cached block reads. Block pointer 0 = the null sentinel: unwritten blocks are holes, reads return a cache-synthesized zero block (no SD traffic), growth and sparse files are free; file block numbers are off by one (classic UFS trick).

### Directory — a file of 32-byte dirents

`len(1), type(1), ino(2), name[28]`. u16 inodes: 65 536 max × 32 B = 2 MB of table worst case; the table size is a mkfs parameter (default 1024 inodes = 32 KB), not a format limit.

### Superblock — sector 1 (copy in the last sector)

magic, version, block size, fs block count (u32), bitmap start, inode table start/count (u32), first data block, dirty flag. All counts u32 so mkfs sizes to the card; format never revisits them.

### Free-space bitmap — 4 KB allocation granularity

8 blocks per bit: an 8 GB card → 256 KB bitmap, edited *through the block cache* using the §10f metadata-transaction rule (bitmap bit set/clear = read-modify-write of a bitmap block, queued consecutively). Chunk-aligned allocation keeps growing files contiguous-ish (fewer CH376 round-trips). Bit-number → (block, bit-in-block) split is the only new 32-bit arithmetic.

### Consistency (no journal, 1980s-grade crash safety)

Metadata writes enqueue consecutively per §10f; superblock dirty flag cleared last on quiesce; `fsck` applet walks inodes vs bitmap. Non-goal: online inode-table growth (a future superblock version, not a v3 driver feature).

### Driver cost

A few KB: three nested cache reads for indirect walks, the bitmap split, dirent scan. The OFT type-dispatch table (§10a) is unchanged; hd6fs v3 plugs in behind IO_OPEN/READ/WRITE/SEEK/CTL with DIR type now backed by real directory inodes.

## 10h. Sample CH376S SD driver (65816, block mode)

Integrates the §10f queue: the cache-miss path calls `sd_request`; the P56 interrupt handler runs the CH376 state machine. **Constants are from the WCH CH376S datasheet as commonly used — verify each against the datasheet and the 6303 emulator work before commit (ledger rule: unverified port constants are silent corruption).** The chip is used purely as a block device; LBA u32s live in DP cell pairs (X:Y convention).

```asm
        ; ---- port addresses: CH376 /CS decode, A0 = data(0)/cmd(1) ----
CH_DATA = $D0000         ; data port (8-bit)
CH_CMD  = $D0001         ; command port; READ returns interrupt status
                         ; and auto-clears INT#

        ; ---- CH376 command set (verify) ----
CMD_CHECK_EXIST   = $06   ; arg $AA -> test data echo $55? (arg -> not)
CMD_SET_USB_MODE  = $15   ; arg = 6: SD-card host mode (verify code)
CMD_GET_STATUS     = $22
CMD_RD_USB_DATA0  = $27   ; read interrupt data block
CMD_WR_REQ_DATA   = $2D   ; request to write data block
CMD_DISK_CONNECT  = $30
CMD_DISK_MOUNT    = $31
CMD_DISK_READ     = $32   ; args: LBA (u32, low byte first)
CMD_DISK_WRITE    = $33

        ; ---- interrupt status values (verify) ----
USB_INT_SUCCESS     = $51
USB_INT_DISK_READ   = $1D   ; one block ready to read
USB_INT_DISK_WRITE  = $1E   ; chip ready for block data
USB_INT_DISK_ERR    = $92?  ; reserved value: see datasheet; treat
                            ; unknown status as error

        ; ---- queue entry (§10f): SECT0/1 (u32 LBA), DSTP (u24 dest),
        ;      OP (0=read,1=write), OWNER slot ----

; ================= init (called at boot, polling is OK here) ======
sd_init:
        REP #$30
        ; 1. check chip alive: CHECK_EXIST sends test byte, expects
        ;    complement echo via status; simplest: SET_USB_MODE retry
        LDA #CMD_SET_USB_MODE / STA CH_CMD
        LDA #$0006 / STA CH_CMD          ; SD host mode (verify)
        JSR sd_poll
        CMP #USB_INT_SUCCESS / BNE sd_init_fail
        ; 2. DISK_CONNECT: SD card present?
        LDA #CMD_DISK_CONNECT / STA CH_CMD
        JSR sd_poll
        CMP #USB_INT_SUCCESS / BNE sd_init_fail
        ; 3. DISK_MOUNT: mount the card, chip ready for block I/O
        LDA #CMD_DISK_MOUNT / STA CH_CMD
        JSR sd_poll
        CMP #USB_INT_SUCCESS / BNE sd_init_fail
        ; 4. init queue state: SDQ_BUSY=0, head=tail
        STZ SDQ_BUSY / STZ SDQ_HEAD / STZ SDQ_TAIL
        RTS
sd_init_fail:
        SEC / RTS                        ; C=1: no SD at boot; OS
                                         ; continues without fs

sd_poll:                                 ; boot-time wait: poll status
        LDA CH_CMD                       ; read status (clears INT)
        CMP #USB_INT_SUCCESS
        BNE sd_poll
        RTS

; ================= request entry (cache-miss path) =================
; sd_request: DP cells: RQ_LBA0/1 (u32), RQ_DST (u24), RQ_OP, RQ_OWNER
; caller (fs driver) has already put itself in WAIT on WCHAN_SD
sd_request:
        LDX SDQ_TAIL
        LDA RQ_LBA0 / STA SDQ_LBA0,X
        LDA RQ_LBA1 / STA SDQ_LBA1,X
        LDA RQ_DST   / STA SDQ_DST,X
        LDA RQ_OP    / STA SDQ_OP,X
        LDA RQ_OWNER / STA SDQ_OWNR,X
        INX / INX? -> next ring slot (entry stride documented at
        ;  queue definition; 8 entries)
        STX SDQ_TAIL
        LDA SDQ_BUSY
        BNE sr_queued                    ; chip busy: ISR will start it
        JMP sd_start                     ; start immediately
sr_queued:
        RTS

; ================= start one request ================================
; X = head entry
sd_start:
        LDA #CMD_DISK_READ
        BIT SDQ_OP,X? -> test write bit:
        LDA SDQ_OP,X
        BEQ ss_read
        LDA #CMD_DISK_WRITE
ss_read: STA CH_CMD
        LDA SDQ_LBA0,X / STA CH_CMD      ; LBA u32, low byte first:
        LDA SDQ_LBA0,X / XBA?            ; each STA CH_CMD sends one
                                         ; byte (port is 8-bit); in
                                         ; 16-bit A mode the port
                                         ; latches A low byte only —
                                         ; explicit byte extraction:
        ; (rev A: SEP #$20 for arg bytes, then REP #$30)
        SEP #$20
        LDA SDQ_LBA0,X      / STA CH_CMD
        LDA SDQ_LBA0+1,X    / STA CH_CMD
        LDA SDQ_LBA1,X      / STA CH_CMD
        LDA SDQ_LBA1+1,X    / STA CH_CMD
        REP #$30
        LDA #$01 / STA SDQ_BUSY          ; in flight; rest is ISR work
        RTS

; ================= P56 interrupt service ==========================
; called from k_irq dispatcher; DP = kernel page, REP #$30 assumed
sd_isr:
        LDA CH_CMD                       ; status, auto-clear INT#
        CMP #USB_INT_DISK_READ
        BEQ si_blockrd
        CMP #USB_INT_DISK_WRITE
        BEQ si_blockwr
        CMP #USB_INT_SUCCESS
        BEQ si_done
        BRA si_error                     ; unknown: disk error path
si_blockrd:                              ; one 512 B block ready
        LDA #CMD_RD_USB_DATA0 / STA CH_CMD
        SEP #$20
        LDA CH_DATA                      ; length byte (usually 64:
        ;  the chip hands the block over in up-to-64-byte bursts —
        ;  loop bursts until 512 bytes moved; see caveat below)
        STA BLKCNT
        LDY #$0000
sbr_loop:
        LDA CH_DATA
        LDX SDQ_HEAD
        STA (SDQ_DST,X),Y? -> per-burst: STA (dstptr),Y / INY
        DEC BLKCNT
        BNE sbr_loop
        REP #$30
        LDA #CMD_DISK_RD_GO? ($55 per datasheet) / STA CH_CMD
        RTS                              ; next INT# continues
si_blockwr:
        LDA #CMD_WR_REQ_DATA / STA CH_CMD
        SEP #$20
        LDA #$40 / STA CH_DATA           ; length byte (burst size)
        LDY #$0000
sbw_loop:
        LDX SDQ_HEAD
        LDA (SDQ_SRC,X),Y
        STA CH_DATA
        INY
        CPY #$0040
        BNE sbw_loop
        REP #$30
        LDA #CMD_DISK_WR_GO? ($56) / STA CH_CMD
        RTS
si_done:                                 ; whole request complete
        JSR sd_complete                   ; wake owner, pop queue,
        RTS                               ; start next if queued
si_error:
        LDA #EIO / STA ERRNO,OWNERDP     ; owner sees C=1/EIO
        JSR sd_complete_err
        RTS

; ================= completion ======================================
sd_complete:
        LDX SDQ_HEAD
        LDA SDQ_OWNR,X
        TAY                              ; Y = owner slot
        LDA #S_READY / STA PCB_state,Y
        LDA #QUANTUM_TICKS / STA PCB_quantum,Y
        JSR rq_link_tail,Y
        ; pop head, clear busy, start next
        (advance SDQ_HEAD modulo 8)
        STZ SDQ_BUSY
        LDA SDQ_HEAD / CMP SDQ_TAIL / BEQ sc_idle
        JMP sd_start
sc_idle: RTS
```

### Implementation caveats (read before coding)

1. **Burst size vs block size:** the CH376 hands DISK_READ data over in bursts (commonly 64 bytes per RD_USB_DATA0 cycle, per datasheet); the sketch shows one burst — the real loop repeats `status → RD_USB_DATA0 → 64 bytes → RD_GO` **8 times per 512 B block**, with the byte counter in DP, not the sketch's single pass. Same for writes.
2. **8-bit port, 16-bit kernel:** every CH376 port access is 8-bit. The sketch brackets arg/data transfers with `SEP #$20`/`REP #$30` per the §10c M/X discipline (leaf deviation, restored before return).
3. **Two-deep state machine:** between `sd_start` and `si_done` the driver owns no task context — all state (block counter, destination) lives in the queue entry and DP cells, because the ISR may be entered with any task current. This is the same discipline as the tick handler.
4. **`sd_poll` at boot only:** polling status in a loop is acceptable before the scheduler runs; after that, *all* completions arrive via P56 INT#. No busy-wait in the runtime path — the §10f WAIT-on-queue contract depends on it.
5. **Constants flagged `verify`** are exactly the io[11]/io[$11] class: single-source them from the datasheet into one include file, never retype them.

## 10i. UART0 console driver (65816)

The W65C265S on-chip UART0 is the console: `/dev/con` is an OFT DEVICE entry (§10a type dispatch) whose driver ops are the routines below. Interrupt-driven both directions, ring-buffered, no kernel-side line discipline (the shell owns editing — the kernel sees raw bytes).

```asm
        ; ---- UART0 registers: on-chip IO space, addresses and bit
        ;      layouts from the W65C265S datasheet §IO (VERIFY each;
        ;      single-source into one include, never retype) ----
U0_CSR  = $00DF01      ; CSRA: baud rate select + mode bits
U0_TXD  = $00DF03      ; transmit holding register
U0_RXD  = $00DF05      ; receive data register
U0_STS  = $00DF07      ; status: TX empty / RX ready / error bits
U0_IER  = $00DF09      ; interrupt enable (RX, TX)

        ; ---- rings in kernel bank-0 statics ----
RXRING  = $xxxx         ; 128 bytes
RXH / RXT = ...         ; head/tail indices (u8)
TXRING  = $xxxx         ; 128 bytes
TXH / TXT = ...
BAUD    = CSR_9600_8N1  ; CSR select value for 9600 8N1 (3.6864 MHz
                        ; clock gives all standard rates; VERIFY code)

; ============ init: called by k_main before the banner ============
uart0_init:
        REP #$30
        LDA #BAUD        ; 8N1, baud divisor select
        STA U0_CSR
        LDA #RX_INT_EN   ; enable RX interrupt only; TX int is
        STA U0_IER       ; enabled on-demand when the ring fills
        STZ RXH / STZ RXT / STZ TXH / STZ TXT
        RTS

; ============ OFT DEVICE dispatch targets ========================
; uart0_read: A = fd, X = buf (DBR off), Y = len -> A = bytes
; blocks on WCHAN_CONS_RD while the RX ring is empty
uart0_read:
        PHP / SEP #$20   ; byte work; restore before return (§10c)
u_r0:   JSR rx_pop       ; C=1 + byte in 8-bit A if available
        BCS u_r1
        STA (RDBUF),Y    ; store to caller buffer (8-bit store via
        INY              ; 8-bit X = position, 16-bit Y = len)
        CPY RQLEN / BNE u_r0
        REP #$30 / RTS   ; A = count, C = 0
u_r1:   ; ring empty: if nothing read yet, block; else return count
        CPY #$0000 / BNE u_r2
        JSR block_cons_rd      ; WAIT on WCHAN_CONS_RD
        JMP u_r0
u_r2:   REP #$30 / RTS   ; partial count, C = 0

; uart0_write: A = fd, X = buf, Y = len -> A = bytes written
; mirrored: pull bytes into the TX ring; block on WCHAN_CONS_WR
; only if the TX ring is full; kick the first byte straight into
; the THR when it is empty (so short lines never wait an IRQ).

; ============ ISR (UART0 IRQ vector) ============================
uart0_isr:
        REP #$30
        LDA U0_STS
        BIT #RX_READY    ; receive ready?
        BEQ ui_tx
        SEP #$20
        LDA U0_RXD       ; read clears RX-ready
        TAX              ; X = byte (8-bit)
        JSR rx_push      ; push to ring; if full: DROP the byte and
        REP #$30         ; bump RXDROP (see notes)
        JSR wake_cons_readers   ; if any task on WCHAN_CONS_RD
ui_tx:  LDA U0_STS
        BIT #TX_EMPTY
        BEQ ui_done
        JSR tx_pop       ; C=1 + byte in 8-bit A
        BCS ui_got
        STZ TXIEN        ; ring drained: disable TX-empty interrupt
        BRA ui_done
ui_got: STA U0_TXD
        JSR wake_cons_writers   ; freed ring space, if any waiter
ui_done: RTS

; ============ ring primitives (8-bit A data, indices in DP) =====
; rx_push: X=byte; RXH advances mod 128; full = drop + RXDROP++
; rx_pop:  byte in 8-bit A, C=1; C=0 if empty
; tx_push / tx_pop: mirrored; tx_push also raises TXIEN + kick
```

### Notes and caveats

1. **Verify-first rule applies to the register block**: U0_* addresses, CSR baud codes, STS/IER bit masks come from the W65C265S datasheet IO chapter; like the CH376 constants (§10h), single-sourced in one include, never retyped. The 265S UART register file interleaves through IO space (odd/even stride) — the offsets above are placeholders until the datasheet numbers land.
2. **The console never blocks the ISR.** If the RX ring is full (no reader consuming 128 bytes), the newest byte is *dropped* and counted in RXDROP — deliberate, so interrupt latency stays bounded. Dropping the *oldest* instead would lose sync on VT100 escape sequences, which are position-sensitive.
3. **TX blocking is the only blocking path** and it blocks the *task*, not the kernel (WAIT on WCHAN_CONS_WR when the TX ring is full). At 9600 baud a 128-byte ring drains in ~130 ms, so a full-screen `ls` waits a couple of ring turns — fine on this machine.
4. **Boot output polls**: before the scheduler runs, the banner path (§11) checks TX_EMPTY in a loop instead of taking interrupts — same pattern as `sd_poll` in §10h; busy-waiting is legal only pre-scheduler.
5. **No line discipline in the kernel**: echo, backspace, and line assembly live in the shell, reading raw stdin. The driver stays an honest DEVICE with no modes, which is also why the editor applet gets single-keystroke input for free.
6. **Second UART**: same driver with U1_* names, own rings, WCHAN_CONS1_RD/WR. A second console is then just `/dev/con1` with its own OFT DEVICE entry — no kernel changes beyond the second IRQ source.

## 10j. Device naming: short canonical names

CP/M-heritage short names, one **canonical name per device** (no aliases — `con` is *the* console name, not also `tty` or `aux`; two names for one thing is how NUL/NULL bugs happen in scripts). Names live in a **kernel-resident static device table** that the device filesystem enumerates: each row = 6-char name, driver ops index, unit, flags. `open("/dev/con")` walks the same table through the DEVICE dispatch — the names below are the only spelling, shell and applets included.

| Name | Device | Backed by | read / write / ctl semantics |
| --- | --- | --- | --- |
| `con` | console (UART0, §10i) | uart0 driver | raw byte stream / VT100 output / DEVCTL flush |
| `con1` | second console (UART1) | uart1 driver (same code, U1_*) | same as `con` |
| `sd0` | raw SD block device | CH376S via §10f queue | 512 B blocks at `position` = block #; the fs driver's own handle at boot |
| `rtc` | wall-clock time-of-day | ToD counter | read = timestamp, write = set clock (root authority), the supported way user code reads wall-clock time |
| `nul` | null device | one-entry table | read = 0/EOF, write = discard, seek = ok |
| `zero` | zero source | one-entry table | read = zero-filled, write = discard |
| `joy0` | joystick port 0 | YM2149 PSG I/O port A (§18; polled, no IRQ) | read = 2-byte position/buttons snapshot; write = EINVAL |
| `joy1` | joystick port 1 | YM2149 PSG I/O port B (§18) | same |

Rules:

- **6-char limit, lowercase** in the kernel table (compare cost, strcmp style of the 8.3 name code); the shell may accept upper case by folding.
- **`position` carries per-device meaning** (§10a dispatch table already defines this): `con` = byte count, `sd0` = block number, `rtc`/`joy` = snapshot counter. No magic reuses.
- **No drive letters anywhere.** Paths are the only spelling: files open as `/boot/applets/foo` etc., mounts appear as directories (the fs root `/`, the SD mounted at it at boot; a second card would mount as `/sd1`). The CP/M homage stops at the wordmark and the short device names — not at CP/M's device-as-file ambiguity.
- New devices register by adding a row to the static table plus a driver ops table — the mechanism from §10a unchanged; nothing about naming needs a new syscall.
- Superseded spellings in earlier sections (`/dev/console`, `/dev/sd/data`, `/dev/time`, `/dev/console1`) all normalize to the canonical names above (`/dev/con`, `/dev/sd0`, `/dev/rtc`, `/dev/con1`).

## 10k. Directory hierarchy (single-user)

```text
/
├── boot/      kernel image, banner string, boot config; never written at runtime
├── bin/       all .x65 executables; the shell's PATH
├── lib/       .o65 objects and libraries (libc, math), the linker's input dir
├── etc/       rc.cmd (boot script), device table notes, system config
├── dev/       synthesized by the kernel from the §10j table; not stored on SD
├── src/       all sources: src/kernel, src/shell, src/applets, src/lib, src/tools
├── doc/       manuals, the exported design document, README files
├── tmp/       scratch; cleared at boot (documented, not surprising)
├── home/      the user's files — no username layer below (single user, no logins)
└── mnt/       mount points only: mnt/sd1 for a second card, mnt/usb later
```

Design rules:

- **Ten directories, fixed, documented.** Rev A does not create the tree at boot if absent — `mkfs`/installer writes it, and `boot` complains loudly (but continues) if `/bin/sh.x65` is missing.
- **No `/usr` split, no `/var`, no `/opt`** — those exist for multi-user/multi-vendor machines. This is a single-user system; every "why is it here" answer is one sentence.
- **`/home` has no username below it.** No logins, no permissions, no `~` expansion needed; the shell starts in `/home`.
- **`/dev` is not on the SD card**: the kernel synthesizes it from the §10j device table at every boot, so device names and code can't drift apart.
- **`/mnt` exists even in rev A** with nothing mounted, so multi-card support later adds a mount, not a directory.
- **PATH = `/bin` only**, set by the shell; building from `/src` writes into `/bin` via the assembler→linker pipeline (§10c).
- No hidden/dot files: the shell has no per-user config worth hiding, config lives in `/etc/rc.cmd`.
- Names lowercase, ≤ 8 chars (fits the dirent name field with room); the hierarchy is shallow enough that no path exceeds the 128-byte kernel path buffer.

## 10l. Processing files larger than RAM (windowed access pattern)

The kernel needs **nothing new** — IO_SEEK with u32 offsets, IO_READ at arbitrary positions, and the block cache (§10f) already provide random access into multi-GB files. The pattern lives in the library: a **sliding window** maps a W-byte region of the file into a fixed buffer, and every access first checks "is my position inside the window?" — if not, flush (if dirty), seek, reload. File size is then bounded only by the u32 offset field (4 GB), never by RAM.

```c
/* windowed file access - the library core (C shape shown; the
   inner byte loop is worth hand-tuned 65816 asm in libc) */
#define W 16384          /* window: 16 KB = 32 blocks; power of 2 */

int   wfd;              /* file descriptor (from IO_OPEN) */
long  wbase;            /* file offset of wbuf[0] */
int   wfill;            /* valid bytes in wbuf (short at EOF) */
int   wdirty;           /* wbuf modified since load */
long  wpos;             /* current logical position */
char  wbuf[W];

/* bring wpos inside the window; flush first if dirty */
w_ensure()
{
    if (wpos >= wbase && wpos < wbase + wfill)
        return;                         /* hit: no syscalls at all */
    if (wdirty) {
        seek(wfd, wbase);               /* IO_SEEK: u32 offset */
        write(wfd, wbuf, wfill);        /* flush the old window */
        wdirty = 0;
    }
    wbase = wpos & ~(long)(W - 1);      /* align down to window */
    seek(wfd, wbase);
    wfill = read(wfd, wbuf, W);         /* short read at EOF is ok */
}

wgetc()                                 /* byte at wpos, advance */
{
    w_ensure();
    if (wpos - wbase >= wfill)
        return -1;                      /* EOF */
    return wbuf[wpos++ - wbase];
}

wputc(c)                                /* byte at wpos, advance */
{
    w_ensure();
    wbuf[wpos - wbase] = c;
    wdirty = 1;
    wpos++;
    if (wpos - wbase > wfill)
        wfill = wpos - wbase;           /* file grew inside window */
}
```

**Why this is cheap on this OS:** a window reload is one IO_SEEK plus W bytes read — and because §10g blocks are 512 B and the reads are W-aligned (a power of two of blocks), the fs serves most of the window from the §10f block cache. The write-through cache means a flushed window is instantly visible to any other task reading the same file, with no coherence work in the applet.

### Users of the pattern

- **Compiler:** does *not* need a window — it streams. The lexer reads via wgetc-like buffering through a 512 B-4 KB stdio buffer, pass 1 collects symbols, then `seek(fd, 0)` restarts the stream for pass 2 code emission. Source files many MB cost a few KB of buffer. (The window API degenerates to streaming when W is small — same code.)
- **Editor:** the window *is* the visible page. A 16 KB window holds several screens of text; scrolling near the window edge slides it. For line addressing, a **sparse line index**: record the file offset of every 32nd line while scanning (u32 entries; 100 KB of index covers a 3 MB file), so `goto line N` seeks near the target and rescans ≤ 32 lines. Edits inside the window are just wdirty bytes; *insertions/deletions* that overflow the window edge are handled by a small change log appended to the end of the file plus a copy-down on save (the classic poke-through save), keeping the in-memory footprint constant.
- **cp / cat / wc:** pure streaming; they never even set wpos backwards, so the window never reloads and they run at sequential read speed.
- **Database applets:** fixed record size R that divides W means every record is fully inside some window — records never straddle window edges — so a windowed B-tree or hash file over a multi-GB file needs no special case.

### Constraints to respect

- W must be a power of two (the align-down mask) and a multiple of 512 (block cache friendliness).
- wpos is long (u32): the 4 GB ceiling comes from the file format (§10g), not from this code; keep every intermediate as long, never int — the io[$11] bug class applies to 32-bit offsets too (X:Y pair discipline).
- One window per file descriptor; an applet needing two positions in one huge file uses two fds on the same file (independent OFT entries — §10a), not two windows on one fd.

Console banner, VT100-safe pure ASCII, 76 columns (80-col screen, 2-space margin), five rows. The slash is the logo's tall forward slash between CP and MENSCH. Rendered inverse-video (or with SGR colors) for the amber-on-brown palette:

```text
  _____   ____        /   __  __   _____    _   _     ____    _____   _   _
 / ____| |  _ \      /   |  \/  | |  ___|  | \ | |   / ___|  / ____| | | | |
 | |     | |_) |    /    | |\/| | | |_     |  \| |   \___ \  | |     | |_| |
 | |___  |  __/    /     | |  | | | |___   | |\  |    ___) | | |___  |  _  |
 \_____| |_|     /       |_|  |_| |_____|  |_| \_|   |____/  \_____| |_| |_|
```

Color rendition of the layered three-tone logo: every letter banded mustard (top) / golden amber (middle) / burnt orange (bottom) on deep brown, matching the approved print version. The bands are hard-edged stripe layers (gradient with hard stops), not a smooth blend:

```svg
<svg xmlns="http://www.w3.org/2000/svg" width="720" height="220" viewBox="0 0 720 220">
  <defs>
    <linearGradient id="band" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#E3B23C"/>
      <stop offset="0.33" stop-color="#E3B23C"/>
      <stop offset="0.34" stop-color="#D98E2B"/>
      <stop offset="0.66" stop-color="#D98E2B"/>
      <stop offset="0.67" stop-color="#B85C2A"/>
      <stop offset="1" stop-color="#B85C2A"/>
    </linearGradient>
  </defs>
  <rect width="720" height="220" fill="#2B1A0F"/>
  <g font-family="Georgia, 'Times New Roman', serif" font-weight="bold" font-size="72" fill="url(#band)" text-anchor="middle">
    <text x="100" y="120">CP</text>
    <text x="185" y="120" font-size="90">/</text>
    <text x="415" y="120">MENSCH</text>
  </g>
  <text x="360" y="170" fill="#E8DCC0" font-family="Helvetica, Arial, sans-serif" font-size="16" text-anchor="middle" letter-spacing="3">MICROCOMPUTER DISK OPERATING SYSTEM</text>
</svg>
```

Palette (single source of record): mustard `#E3B23C` (top band), golden amber `#D98E2B` (middle band), burnt orange `#B85C2A` (bottom band), cream `#E8DCC0` (tagline), deep brown `#2B1A0F` (ground). VT100 console mapping: top band → SGR 33, middle → SGR 33 bold, bottom → SGR 33 on SGR 43 brown.

Followed by the sign-on block:

```text
    CP/MENSCH REV A -- MICROCOMPUTER DISK OPERATING SYSTEM
    65816 @ 3.6864 MHZ   1 MB RAM   64 TASKS   100 HZ TICK
    SD: MOUNTED (hd6fs v3)
    />
```

Implementation notes:

- Stored in flash as one string with embedded newlines; the console driver prints it after VT100 init, before PROC_NEW spawns the shell.
- Color: VT100 SGR has no orange; the honest mapping of the three-tone logo (mustard / golden amber / burnt orange) is **SGR 33 (yellow), SGR 33 bold, and SGR 33 on a brown background via SGR 43**, or simply inverse-video `ESC[7m` on the whole banner. Rev A: plain monochrome; the color variant is a one-string change.
- The prompt is the current working directory: `/>` at the root (no drive letters — §10j). The shell prints `cd` targets the same way, so the prompt is a live path indicator, not decoration.

## 12. Known risks / open items

- **BCR internal-ROM deselect**: the exact BCR bit that disables the internal monitor ROM (or puts it in ICE mode) must be confirmed from datasheet §2.6 before layout freeze; it decides whether flash page 0 can own vectors at reset. The jumper on BE/RUN plus socketed flash makes either outcome survivable.
- **CS5B shadowing**: internal 512 B SRAM / I/O vs external CS5B priority, to be measured at bring-up; fallback decode for U8 is on the board.
- **CH376S module variants**: some have a USB-A socket only; order the SD-socket variant, or use a USB card reader (works, slightly slower enumerations).
- **Second UART**: J1 could host UART1 alongside UART0 for a second console; left as an option on J3.

## 13. Software distribution roadmap

Target: a complete CP/Mensch distribution — system software, native development environment, utilities, productivity applications, one consistent colored text UI, and documentation — delivered in six phases. Each phase ends with a working system (never a big-bang merge), and each exit criterion is testable on the emulator first, then on hardware.

### Phase 0 — Bring-up (host + board)

- JS emulator extended to 65816 native mode, 1 MB map, CH376 + UART0 models (reuse the 6303 emulator architecture and its patch-ledger discipline).
- Boot: vectors → kernel init → `uart0_init` → banner (§11) → idle loop. Exit criterion: banner on emulator, then on real hardware, `/>` prompt from a hand-built shell stub.

### Phase 1 — Kernel core (§10d syscall groups, all on COP ABI)

- Scheduler/tick (100 Hz), PROC 0-12, IPC 20-22 (rendezvous + notes), memory regions (§10e), OFT + fd layer with type dispatch (§10a), pipes.
- Drivers: UART0 (§10i), CH376S block (§10f/10h), block cache.
- hd6fs v3 (§10g) + mkfs; §10k tree written by mkfs.
- Exit criterion: two tasks race file creation (the §10f designated test); PROC_NEW/EXIT/WAIT soak test; fsck clean after a simulated power cut mid-write.

### Phase 2 — Shell and base utilities

- Shell: raw line editor, PATH=/bin, redirection and pipelines via IO_DUP ($FF and explicit forms), `/`-prompt.
- Base set: ls, cat, cp, rm, mv, mkdir, cd, pwd, ps, mem (MEM_INFO), fsck, date (rtc), echo, type.
- Exit criterion: `cat big.txt | wc` where big.txt ≫ RAM (§10l streaming in action); a script of commands in rc.cmd runs at boot.

### Phase 3 — Native development environment (self-hosting milestone)

- Assembler (§10c, .o65 output), **preprocessor** (C-style `#include/#define/#ifdef`, **shared by the assembler and both compilers**: `.asm` files pass through it too, so the §26b per-chip include files are single-sourced once and consumed by asm, C, and Pascal alike — the verify-inventory discipline enforced by the toolchain, not by habit), linker (o65 `simple` layout + base relocation), the loader path end-to-end (editor → pipe → assembler → linker → .x65 → PROC_NEW).
- **Library tools**: `ar` (librarian: .o65 modules + symbol index into a `.a65` archive; the linker searches archives — this is what makes §13a/§22's one-function-per-module granularity practical), archive listing/extract mode (`ar t`/`ar x`), **`strip`** (drops the o65 symbol-table aux; the §10b loader ignores it, so stripped images run identically — smaller .x65 for the shipped card).
- **make**: dependency engine over §24 file mtimes, shell command lines, include-file dependency scanning for C/Pascal/asm. *Requires the §14 item 13 mtime change in hd6fs (design pending there).*
- **Debugger (`xdb`)**: on-target symbolic debugger — BRK vector (§15/§18; native mode gives BRK its own vector, separate from COP) for breakpoints, tick-based single-step, symbol tables from an o65 extension; reads the target's memory by setting DBR to the target bank (§17 discipline — the debugger is the sanctioned DBR-swapping app).
- **Profiler (`xprof`)**: sampling — the tick ISR already saves each interrupted PC; kernel adds one u16 PC-histogram cell per task (advisory candidate, §10d), `xprof` dumps per-task hotspots. Zero new scheduling machinery.
- **Lint**: `clint`/`plint` = check-only passes of the respective compilers (prototype mismatches, unused, missing returns); no separate tool to write, one flag each.
- **Hex/objdump tools**: `hd` (hexdump utility, Phase 2), `od65` — o65 objdump: header fields, segment map, relocation records, symbol table. The binary-inspection counterpart of §10b's loader validation.
- libc: syscall wrappers, stdio (buffered, windowed access §10l), malloc over the task heap (§10e listing).
- **C compiler (§20: the system language) + crt0** (§19). System tools are written in C from here on.
- **Exit criterion: the assembler assembles itself on the target** (the classic bootstrap test). From here the toolchain never crosses back to the host except for emergencies.

### Phase 4 — Productivity applications

- **Pascal compiler + prt0 (§20: the productivity language)** — ships first in this phase; productivity apps are written in Pascal from here on.
- **The productivity suite** (all Pascal, all cui.lib, all §10l windowed file access):
  - **Database, the dBase-shaped trio**: *designer* (schema/table editor), *engine* (indexed record store over §10l windows; fixed R divides W per §10l), and *language* (query applet). One shared file format, designed once in this phase.
  - **Spreadsheet**: formula engine over the §22 f32 module; own file format; recalc = chunked work loop per §13a (cancelable).
  - **Word processor**: editor core + §10l windowing + print output through the spooler.
  - **Kermit-style comms package**: file transfer (Kermit protocol over con1/UART1), plus **terminal emulation** (the same VT100 set cui emits — a terminal that speaks its own dialect).
- **File commander** (Norton/Volkov style): two-pane browser, one keystroke per action (§13a menu discipline), §10l windowed directory views, Enter = execute / viewer, integrates `print` and the archive utility.
- **IDE** — the toolchain workbench: editor with error-jump, drives assembler → linker → (later) Pascal/C via PROC_NEW + pipes (the §10f pipeline pattern end-to-end), single-keystroke build-and-run. The showcase application for IPC.
- Full-screen editor, calc, find/grep, hexdump, more (pager), joytest, todo/notes.
- **Interpreters (§20): a small Scheme and a BBC-BASIC-style dialect** — userspace applets under cui.lib.
- **Background services**: print spooler (fed by a `print` command, drained by the comms package or future parallel port — the phase's designated rendezvous/notes consumer) and, optional, a `.ymt` music player for the YM2149.
- **Two games**: a **roguelike** (Omega-style: turn-based, procedural levels over §10l windowed files, LFSR dungeon generation — the big one, in C) and a **board or card game** (reversi/chess or solitaire, in Pascal — the YM2149 + joystick consumer).
- Exit criterion: each applet survives the standard soak (100 Hz preemption under load, fs writes concurrent); the database's index survives a simulated power cut (fsck clean).

### Phase 5 — Distribution, UI standard, documentation

- **CUI standard (applies from Phase 2, enforced here):** one shared library (`cui.lib`) fixing the palette (the §11 SGR mapping: mustard → SGR 33, amber → SGR 33 bold, orange → SGR 33+43, **alert green → SGR 32** — the one deliberate off-palette color, added because the three-tone palette is entirely warm and cannot signal urgency; green is the classic terminal accent and contrasts against the brown ground where red would read muddy), the layout (80×25: title line, body, status line), the line editor (the shell's, shared), one error format `PROG: message (errno)`, and `tool -h` help everywhere. Apps may be monochrome-capable (CUI degrades to plain text when the console is dumb).
- **Documentation:** /doc gets a manual chapter per tool, plus the exported design document (this canvas), a quickstart card, and `man`-style reader built on the pager. Rule: no binary ships without its doc page.
- **Doc format: Markdown subset + `man` renderer.** Pages are `*.MD` files in /doc; `man <tool>` opens `/doc/<tool>.MD` and renders live. **Bounded subset, on record** (§22/§25 bloat-defense discipline): `#`/`##` headings (inverse-video bar lines), paragraphs, `-` bullets, fenced ``` code blocks (indented, plain), `*emphasis*` (bold). **Excluded:** tables, links, images, nested structure. Rationale: the subset renders on the CUI contract (headings = bar rows), degrades to readable plain text on a dumb terminal (the markers are visible but harmless — MD's founding property), and the renderer stays a few hundred lines instead of a parser project. `man` = subset renderer over the `more` pager; `man -r` shows raw.
- **Distribution format:** mkfs + installer script builds the §10k tree and copies `/boot`, `/bin`, `/lib`, `/doc`; a golden card image is the release artifact; version stamp (REV A/B) in the boot sign-on and in every doc header.
- Exit criterion: a clean card boots to a working, documented, self-hosting system with no host computer attached.

### 13a. cui.lib specification

What goes in besides the palette — and the rules that keep applications small.

#### The screen contract (80×25, one standard for every full-screen app)

```text
row 1:  TITLE BAR   inverse video: "app name" left, "CP/MENSCH REV A" right
rows 2-24: BODY     owned entirely by the application
row 25: STATUS LINE context hint or last message; errors in orange
```

- **Menu bar:** yes, top — the title bar doubles as the command bar in the Turbo-Pascal style: single-key hotkeys rendered as `F File  E Edit  R Run  Q Quit`, one keypress dispatch, no drop-downs. Drop-down menus need lightbar redraws at 9600 baud (~80 ms per line) and mouse/lightbar VT100 negotiation this console won't have; single-key dispatch redraws *nothing*.
- **Status line at the bottom:** WordStar-style context hints (`^S left  ^D right  ^Q quit`), reused by every app so muscle memory transfers.
- The library **never touches the body** except through explicit cui_clear/cui_write calls — an app's body model stays its own.

#### Structure: three thin layers

1. **L0 vt** — escape/SGR emission only: palette constants, cui_goto, cui_clear(x,y,w,h), inverse on/off. ~0.5 KB.
2. **L1 cui** — screen contract + input: cui_bar, cui_status, cui_error, cui_menu, cui_edit, cui_key, cui_confirm. ~2 KB.
3. **L2 helpers** — optional app-shaped conveniences: cui_meter (progress), cui_browser (file picker over /bin or a dir), cui_about. ~1 KB, apps that don't call them don't link them.

Total ≈ 3-4 KB; the library uses **statics only, no malloc** (heap stays app-owned), and assumes the single console (one fd = the app's stdout).

#### Function set

```c
/* L1: screen contract */
cui_bar(appname);        /* draw title/command bar, cache its text */
cui_status(fmt);         /* bottom line; caches, emits only on change */
cui_error(errno);        /* "PROG: message (errno)" in orange, status line */
cui_alert(msg);         /* status line in ALERT GREEN (SGR 32): confirmations, */
                        /* completion, "saved OK" — success/attention, not errors */
cui_menu(defs);          /* defs = "F:File E:Edit Q:Quit" -> wait for
                            one key in the set, return the letter */
/* L1: input */
cui_key();               /* one raw keypress (ESC sequences decoded:
                            arrows/F-keys -> single byte codes) */
cui_edit(x,y,w,buf,len); /* the shared line editor (shell uses this too:
                            echo, backspace, insert toggle) */
cui_confirm(msg);        /* y/n on the status line */
/* L0/L1: body ops (explicit, never automatic) */
cui_clear(x,y,w,h); cui_write(x,y,fmt);
/* L2: optional */
cui_meter(cur,total); cui_browser(dir,buf); cui_about();
```

#### The five anti-bloat rules

1. **Batched emission:** all cui output lands in a 512 B buffer, flushed once per app input-loop iteration. A status update is then one ~80 ms line, never a cascade — at 9600 baud this is the difference between snappy and unusable.
2. **Change-cached chrome:** the bar and status line are cached; identical writes emit nothing.
3. **One function per link module:** cui is shipped as one .o65 per function, so the linker pulls in only what the app calls — the §10c linker is the anti-bloat mechanism; the library never polices itself.
4. **Everything optional except the contract:** an app can use nothing but cui_error and still conform. Monochrome/dumb consoles degrade because emission is plain text + SGR (a dumb terminal ignores SGR).
5. **The editor is shared, not embedded:** cui_edit *is* the shell's line editor (§10i kept line discipline in userland — this is it), so the shell and every applet get identical editing behavior from one code path.

#### Event loop and yield points

cui does not own the event loop; the app does. The library owns the two yield points, both on the §10a fd layer:

```c
cui_wait()                      /* blocking: the idle point */
{
    return read(0, kbuf, 1);    /* IO_READ on stdin (DEVICE): kernel blocks
                                   the task in WAIT on WCHAN_CONS_RD; the
                                   UART0 ISR (§10i) wakes it on a key.
                                   An idle app costs the system zero CPU. */
}

cui_poll()                      /* non-blocking: the working-app point */
{
    ctl(0, DEVCTL_NONBLOCK_ON); /* §10d: nonblocking toggle via IO_CTL */
    k = read(0, kbuf, 1);
    ctl(0, DEVCTL_NONBLOCK_OFF);
    return k;                   /* 0 = no key pending */
}
```

Canonical loop shape — draw only what changed, work in bounded chunks, poll between chunks so long work stays cancelable, block when idle:

```c
for (;;) {
    if (pending) { redraw(); pending = 0; }   /* only what changed   */
    if (work > 0) {                          /* chunked processing  */
        work = do_chunk();                   /* one chunk per pass  */
        if (work && !cui_poll()) continue;   /* keys cancel the work */
    } else {
        c = cui_wait();                      /* YIELDS: task sleeps */
        switch (c) {                         /* until a key arrives */
        case 'Q': cui_close(); exit(0);
        /* ... */
        }
    }
}
```

Complete example — a file viewer with live status and windowed access (§10l):

```c
/* vw.c — full-screen CUI file viewer */
main(argc, argv)
{
    long pos, fsize;
    int c;

    wfd   = open(argv[1], 0);
    fsize = wseek(wfd, 0L, SEEK_END);
    pos   = 0;
    cui_open("VW", "N Next  P Prev  G Goto  Q Quit");

    for (;;) {
        draw_page(pos);                       /* body rows via cui_write */
        cui_status("%ld of %ld (%d%%)", pos, fsize,
                   fsize ? (int)(pos*100/fsize) : 100);
        c = cui_wait();                       /* sleeps until a key */
        if (c == 'N') { if (pos + PAGESZ < fsize) pos += PAGESZ; }
        else if (c == 'P') { if (pos >= PAGESZ) pos -= PAGESZ; }
        else if (c == 'G') { if (cui_prompt("goto:", buf))
                                 pos = wparse(buf) & ~(long)(PAGESZ-1); }
        else if (c == 'Q') { cui_close(); exit(0); }
        else cui_error(EINVAL);
    }
}
```

Rules: no cui-level timers or callbacks — an app needing periodic wakeups (a clock display) uses PROC_SLEEP for its own tick plus cui_poll; the kernel already owns time. Blocking read is exactly the §10i WCHAN_CONS_RD path working as designed.

### Sizing and order notes

- Phase 1 and 2 dominate risk; Phase 3 dominates effort (the compiler is the single largest artifact).
- The CUI library must exist by Phase 2 in minimal form (palette + error format), or every utility gets its own idea of colors and the retrofit costs more than the library.
- Documentation is written per-phase (the doc page is part of each applet's definition of done), not backfilled in Phase 5; Phase 5 only formats and ships it.

## 13b. Language portfolio (§20 strategy in roadmap terms)

See §20 for the full strategy. Phase mapping: **C = Phase 3** (compiler + system tools), **Pascal = Phase 4 entry** (compiler + productivity apps), **Scheme + BASIC interpreters = Phase 4** (userspace applets, no kernel or crt0 changes), assembler always available as the zeroth language.

## 14. Open specification items (close before/at these phases)

Tracked gaps in this document. ~~The shell spec is deliberately excluded (added later)~~ **The shell spec now exists: §28.** Each item names its blocking phase; tick when the spec is written into this document.

| # | Item | Blocks | What it must define |
| --- | --- | --- | --- |
| 1 | COP syscall entry frame | 1 | ~~what COP pushes; dispatch; save/restore; IRQ masking~~ **specified in §15** |
| 2 | Per-task direct-page map | 1 | ~~full DP layout~~ **specified in §17** |
| 3 | Errno values | 1 | ~~numeric assignment~~ **specified in §16** |
| 4 | Interrupt map | 1 | ~~265S IRQ sources → vectors, priorities, nesting~~ **specified in §18** |
| 5 | crt0 / .x65 startup contract | 2 | ~~entry state, argc/argv, return semantics~~ **specified in §19** |
| 6 | Library calling convention | 3 | ~~register vs stack params, callee-saves~~ **specified in §21** |
| 7 | libc API inventory | 3 | ~~function list~~ **specified in §22** |
| 8 | rtc time format | 2 | ~~units and epoch~~ **specified in §24** |
| 9 | cui L0 VT100 sequence set | 2 | ~~bounded escape list~~ **specified in §25** |
| 10 | Emulator conventions cross-reference | 0 | ~~pointer~~ **specified in §26** |
| 11 | Datasheet-verify inventory | 0 | ~~consolidated table~~ **specified in §26** |
| 12 | Per-phase acceptance scripts | all | ~~exit criteria as tests~~ **specified in §26** |
| 13 | hd6fs file mtimes | 3 (make) | ~~inode timestamp~~ **resolved: inode grown to 64 B, mtime u32 at offset 32 (§10g)** — resolved before mkfs existed |
| 14 | Shell cwd: kernel syscall + PCB field | 2 | ~~`cd` had no kernel backing~~ **resolved: IO_CHDIR (76) + IO_GETWD (78) in §10d; PCB +$20 cwd u16 (§10); PROC_NEW copies parent cwd** |
| 15 | Shell v2 features | open | **the only open item.** Tracked, not decided: command substitution `$(...)` (my recommendation: yes — without it scripts cannot capture command output), `&&`/`||` separators (recommendation: yes), `exit n` builtin, `shift`, variable inheritance for scripts, here-docs, tab completion. Rule: none of these enter v1 silently; each is a decision at the §28 revision that ships it |

Rule for the coding agent: an item in this table means the implementation must *stop and ask* when it reaches that topic, not invent an answer.

## 15. COP syscall frame and IRQ policy (closes §14 item 1)

**One uniform frame for every syscall.** The COP signature byte selects the handler; the entry, save, exit, and error conventions never vary. Per-call variation is entirely in the A/X/Y argument registers (§10d).

### Entry (native mode)

`COP #$NN` pushes PBR, PCH, PCL, P (native-mode order). The kernel prologue:

```asm
kop_entry:
        REP #$30            ; FIRST stack-modifying instruction (§10 rule)
        SEI                 ; mask IRQ (policy below)
        PHB / PHD / PHA / PHX / PHY   ; 9 bytes pushed with 16-bit A/X
```

Frame offsets from S (after the five pushes):

| S+n | Contents |
| --- | --- |
| +0 | Y (2) |
| +2 | X (2) |
| +4 | A (2) |
| +6 | caller DP (2) |
| +8 | caller DBR (1) |
| +9 | P (pushed by CPU) |
| +10 | PCL (return PC) |
| +11 | PCH |
| +12 | PBR |

### Signature fetch and dispatch

The signature byte is the operand of the COP instruction: located at `PBR:(return PC − 1)`:

```asm
        SEP #$20            ; A = 8-bit, X stays 16-bit (set at REP #$30)
        LDA 12,S            ; frame PBR -> scratch pointer bank byte
        STA KSIGP+2
        REP #$30
        LDA 10,S            ; return PC (16-bit)
        DEC A               ; -> signature byte address
        STA KSIGP
        SEP #$20
        LDA [KSIGP]         ; absolute-long indirect: the signature byte
        TAX                 ; zero-extends into 16-bit X (VERIFY mixed-
                            ; width TAX semantics on the 65816)
        LSR A               ; C = 1 for odd signatures: parity check is
        BCC kop_dispatch    ; the only validation needed (§10d rule)
        JMP kop_enosys      ; odd sig -> ENOSYS, skip to exit
kop_dispatch:
        REP #$30            ; X survives; the even signature IS the byte
        JSR (KJTAB,X)       ; offset into the word-aligned KJTAB (stride 2
                            ; by construction: sigs are even)
```

### Exit

```asm
kop_exit:
        ; handler returned: A = result, C = error flag; errno already
        ; written to the CALLER's DP cell via the saved frame D
        PLY / PLX / PLA     ; restore Y, X, A (16-bit each)
        PLD
        PLB                 ; 8-bit pull
        RTI                 ; pulls P, PC, PBR -- restores the caller's
                            ; I-bit state automatically: SEI above never
                            ; leaks, because RTI restores the pushed P
```

Two subtleties that make this design work:

1. **The frame lives on the task's own stack.** A blocking handler (WAIT/SLEEP/rendezvous) does not unwind: the sleeping task simply keeps the whole COP frame on its $200 stack, and the scheduler's S-switch *is* the block. Resume re-enters the handler with the frame intact.
2. **Errno is written through the saved frame DP** (`LDA 6,S` → temporary `TCD` into a scratch, store, restore): the kernel may run with its own DP while the caller's errno cell stays reachable.

### IRQ masking policy

**Mask at entry (SEI); unmask at the block boundary.** This makes every non-blocking syscall atomic with respect to tasks, and every blocking syscall atomic *up to the moment it blocks*:

- The **block path itself clears I** before the scheduler switches S — the tick must run to ever wake the task, so blocking with I masked would freeze the system. Rule: `queue_wait` (the one kernel subroutine every blocking handler funnels through) is the single point that does CLI.
- ISRs never call syscalls; they only wake tasks (§10f/§10i already assume this). So the kernel is never re-entered through an IRQ while a syscall runs masked.

**Why mask at all (benefits):**

- **No in-kernel locks.** PCB, OFT, run queue, sd queue, rings are all safe because no other code can touch them mid-syscall: the "syscalls are non-reentrant per structure" rule from §10f becomes an architectural guarantee instead of a convention.
- **No kernel reentrancy**: no nested frames, bounded kernel stack usage, no reentrancy bugs (the 6303 ledger's most expensive class).
- **Simpler reasoning**: the fast path is a straight-line critical section, testable by inspection.

**Downsides, and the discipline that pays for them:**

- **Interrupt latency = syscall duration.** The tick can slip and UART RX can overrun if a masked path runs too long. Discipline: masked sections bounded to **< 500 µs target**; `MAXMASKED` (longest masked path, tick-measured) is a Phase 1 acceptance metric — if it regresses, the offending path gets split or converted to a block.
- **Never poll hardware while masked.** Any operation that could loop on a device (CH376 ready, UART TX) must instead enqueue-and-block, which by the rule above unmask. The §10f/§10i "no busy-wait in the runtime path" rules are what keep the masked sections short by construction.

**The alternative (never mask) is rejected on record:** allowing IRQs during dispatch means the kernel becomes reentrant, which demands per-structure locking, reentrancy-safe statics, and nested-frame accounting — the largest complexity cost in the design — for the single benefit of lower interrupt latency on a machine whose fastest interrupt source is a 9600-baud UART. Not worth it.
## 16. Errno assignments (closes §14 item 3)

Errno is a single byte in the caller's DP cell, written by the kernel on every C=1 return (§10d/§15). Values 1-42 deliberately match the classic 16-bit errno numbers, so compiler headers (`errno.h`) and every textbook table line up; 43-127 are free for standard growth; 128+ is the CP/Mensch-specific block (empty — none needed yet, and the empty block is cheaper than wrong early assignments).

### Assigned now (already cited in this document)

| Value | Name | Cited/needed by |
| --- | --- | --- |
| 1 | EPERM | rtc write without root authority (§10j) |
| 2 | ENOENT | open/rename/unlink: missing path component |
| 3 | ESRCH | IPC_NOTE to dead pid; PROC_WAIT/kill target |
| 4 | EINTR | reserved for a future interruptible-call wrapper; note wakes currently change return values, not errno (documented §10d PROC_SLEEP) |
| 5 | EIO | sd driver error path (§10h), UART framing |
| 7 | E2BIG | task image too large for a region (§10e), argv overflow |
| 8 | ENOEXEC | loader validation failure (§10b): bad o65 header/mode/relocation checksum |
| 9 | EBADF | fd not open, close/read/write/dup/seek on bad fd |
| 10 | ECHILD | PROC_WAIT with no unwaited children |
| 11 | EAGAIN | nonblocking read/write would block (cui_poll, §13a) |
| 12 | ENOMEM | MEM_SBRK neighbor taken (§10e); kernel pool exhausted |
| 13 | EACCES | permissions where the fs gains them later (v3 inodes carry rwx) |
| 17 | EEXIST | mkdir/create where name exists |
| 19 | ENODEV | IO_CTL GETDEV on a removed/unplugged device |
| 20 | ENOTDIR | path component is a file |
| 21 | EISDIR | open-for-write on a directory |
| 22 | EINVAL | the catch-all: bad args, unknown IO_CTL command, bad seek whence |
| 23 | ENFILE | OFT pool exhausted (64 entries, §10a) |
| 24 | EMFILE | per-task fd table full (16 cells) |
| 28 | ENOSPC | disk full: bitmap allocation fails (§10g) |
| 29 | ESPIPE | IO_SEEK on a pipe/console (§10d) |
| 30 | EROFS | write to a read-only mount (second-card use case) |
| 32 | EPIPE | write to a pipe with no reader (SIGPIPE-analog: exit status convention) |
| 33 | EDOM | math library domain (§10a signed wrappers) |
| 34 | ERANGE | math library overflow |
| 36 | ENAMETOOLONG | path > 127 bytes (128-byte buffer, §10k) |
| 40 | ENOSYS | odd/unknown syscall signature (§15); unassigned IO_CTL command |

### Assigned proactively (near-certain; assigning now avoids renumbering)

| Value | Name | Needed when |
| --- | --- | --- |
| 6 | ENXIO | device open: no card in the socket (sd0 before mount) |
| 14 | EFAULT | bad DBR-off pointer across the syscall boundary (defensive loader check) |
| 16 | EBUSY | unmount/IO_CTL while another task holds the device |
| 18 | EXDEV | rename across a mount boundary |
| 27 | EFBIG | write past the u32 file-size ceiling (§10g) |
| 41 | ENOTEMPTY | rmdir on a non-empty directory |
| 42 | ELOOP | path with too many symlink-alikes (reserved: v3 has no symlinks; the fsck/tight-loop guard uses it) |
| 46 | ETIMEDOUT | timeout variants of RENDZ/SLEEP/ALARM (advisory §10d) |
| 128+ | OS block | empty, unassigned until a real need is on the table |

Rules:

- **One byte, one truth:** the errno cell is written only on C=1; a successful call leaves it untouched (no implicit clearing — callers that check errno check C first, the classic UNIX wart avoided by design).
- **ENOSYS is the default failure of dispatch**, and EINVAL is the last resort of handlers — a handler may not return both C=1 and errno=0 (kernel asserts errno != 0 on the error path; a Phase 1 acceptance check).
- The shell prints `PROG: message (errno)` via the cui error format (§13a), so numbers never leak to users unmediated by `strerror`-style tables in libc (§14 item 7).

## 17. Per-task direct-page map (closes §14 item 2)

Every task owns one 256-byte page from the bank-0 DP pool ($2000-$3FFF, 32 pages). The task's D register points at it whenever user code runs; the kernel keeps its own DP at $0200 (kernel statics page) after the §15 PHD.

### The map (offsets from the task's D)

| Offset | Size | Name | Contents and owner |
| --- | --- | --- | --- |
| $00 | 1 | errno | written by kernel on C=1 (§16); never cleared on success |
| $01 | 1 | flags | bit 0 = stdin nonblocking; rest reserved |
| $02-$07 | 6 | T0-T2 | kernel transfer cells (u16 each): IO_CTL args, MEM_SBRK results, READDIR dirent pointer. Written by kernel, read by task after the call |
| $08-$0B | 4 | T3 + rsv | second transfer pair (32-bit values like sizes/offsets returned to the task) |
| $0C | 1 | pid | filled by PROC_NEW/RFORK (parent re-patches child, child re-patches on RFMEM copy) |
| $0D | 1 | ppid | same |
| $0E | 1 | note-pending | 0 = none; 1 = note value waiting in $14 (set by IPC_NOTE delivery) |
| $0F | 1 | rsv | |
| $10 | 1 | argc | filled by PROC_NEW from the caller's Y |
| $11 | 1 | pad | |
| $12 | 2 | argv | DBR-off pointer to the argv pointer-table, copied by the kernel into the child's bss (strings + table arrive with the image request) |
| $14 | 2 | note value | last delivered note |
| $16-$1F | 10 | rsv (kernel) | future identity/transfer cells; reserved so early applets never squat here |
| $20-$3F | 32 | user area A | compiler/libc scratch: stdio state, math temporaries |
| $40-$5F | 32 | fd table | 16 × u16 OFT indices, $FF = closed (§10a; cells start at $40) |
| $60-$FF | 160 | user area B | compiler register variables and app fast storage — the whole point of a per-task DP |

### Initialization rules

- **PROC_NEW** builds the page: errno 0, flags 0, pid/ppid from the PCB, argc/argv per above, **fd 0/1/2 pre-bound to `con`** (kernel takes the console OFT entries and refcounts them; children inherit a working stdin/stdout/stderr), fds 3-15 = $FF. This pre-binding is why `open` then hands out fd 3 first — the lowest-free rule sees 0-2 taken.
- **PROC_RFORK** with RFMEM copies the page wholesale (the "256 B DP copy" of §10), then the child's kernel-side trampoline patches pid/ppid (new identity in copied cells) and, with RFCFDG, clears the fd cells and drops their refcounts.
- **PROC_EXIT** frees the page with the PCB and stack slice (§10).

### Kernel access and the DBR discipline

- **Kernel never adopts the task's D.** Task DP cells are reached from the §15 frame: `LDA 6,S` (frame D) + `LDA 8,S`-bank (frame DBR) build a 24-bit cell address; writes go through absolute-long addressing. Brief `TCD` windows are allowed inside a handler (e.g. to write errno quickly) but must restore before return.
- **DP addressing is DBR-relative**, and the DP pool is in bank 0 — therefore **user code runs with DBR = 0 at all times**. The DBR discipline (parallel to the M/X discipline of §10c): a library function that wants a banked address may save/set/restore DBR around its use, or use 24-bit long addressing; a task may never return from a syscall or yield with DBR ≠ 0, because the next task's DP cells would resolve into the wrong bank. crt0 sets DBR = 0 (§14 item 5); the compiler and libc own it thereafter.
- The errno assert of §16 (C=1 with errno 0 forbidden) executes at kop_exit against the frame-reached cell, before RTI.

## 18. Interrupt map (closes §14 item 4)

The 65816 has no vectored interrupt controller: one IRQB line, one native-mode IRQ vector. Every source — internal peripherals and external chips — wire-ORs into it, and the kernel's IRQ entry is a **priority-ordered poll**. Latency is bounded by the poll chain (a few register reads), not by hardware.

### Sources, present and planned

| Pri | Source | Line / mechanism | ISR action |
| --- | --- | --- | --- |
| 0 | **NMI** | reserved: hardware debug / ICE / panic button; never used by the OS | must not touch kernel state; may only bump a counter or halt with a message |
| 1 | **System tick** | 265S timer 1 (TIC-selectable), 100 Hz | scheduler tick handler (§10): quanta, delta lists, wakeups |
| 2 | **UART0 RX** | on-chip UART0 interrupt (RX ready) | §10i: push ring, drop+count if full, wake WCHAN_CONS_RD |
| 3 | **UART0 TX** | UART0 TX-empty (enabled on demand) | §10i: drain TX ring, disable when empty |
| 4 | **CH376S** | INT# → **P56** (GPIO input, active low) | §10h state machine: burst data, wake queue owner, start next request |
| 5 | **UART1 RX/TX** | on-chip UART1 (second console /dev/con1) | same driver, U1_* rings |
| 6 | **Wall-clock epoch** | timer 2 (free-running; polled, never interrupts) | — (SYS_TIME reads it; low priority is why it never IRQs) |
| 7 | **DS3231 alarm** (future) | INT/SQW → **P57** (level, cleared by I2C status read) | set rtc-alarm pending flag; the rtc task does the I2C ack (NMI-class latency not needed: alarms are seconds-granular) |
| 8 | **YM2149** (future) | **no interrupt** — sound + its two joystick ports are polled | joy0/joy1 reads go through the PSG I/O ports (A/B); envelopes generated by the 100 Hz tick, not by the chip |
| — | AT24C32 (future) | no interrupt line exists | pure I2C polling; the I2C master itself is bit-banged on two spare GPIO pins (SCL/SDA, e.g. P54/P55) |

GPIO pin ledger so far: P54/P55 = I2C SCL/SDA (future), P56 = CH376 INT# (rev A), P57 = DS3231 INT/SQW (future). P4x/P6x/P7x remain spare.

### Policy

- **One IRQ, software poll, priority order 1→7.** Each level reads its status register, services, and moves on. The full chain costs tens of cycles — negligible against a 10 ms tick. Pending lower-priority sources that assert *while* the handler runs are caught because the handler's last poll pass re-reads the chain (loop until all clear), so no edge is lost and no source starves.
- **IRQs masked for the whole ISR** (the §15 discipline: the IRQ path is one critical section). Sources wake tasks; they never run task code, never call syscalls, never touch the COP frame.
- **Tick is priority 1** because scheduling accuracy degrades cumulatively; UART0 RX is 2 because its overflow policy (drop) is the only latency-sensitive degradation; CH376 is 4 because SD progress merely delays a blocked task that has nothing better to do.
- **NMI and the 65816 ABORT vector are both reserved** for development: NMI for a hardware debug/panic input, ABORT for a future kernel-trace hook. Neither is part of the OS design.
- **Timers: T1 = tick, T2 = wall-clock epoch** (polled, cascades into the rtc/§10j timestamp base), T3-T8 free (envelope generators for the YM2149 later are tick-derived, not timer-per-channel).
- Native vectors live in the flash page at reset (§2); the kernel's rev A keeps them there (ROM-verified handlers only). A RAM-revector option (copy vectors to a RAM page under the §2 paging scheme) is deferred — it buys runtime handler swapping nobody needs yet.

## 19. .x65 startup contract and crt0 (closes §14 item 5)

Two halves: the kernel's **entry obligations** (fixed ABI, every image) and the optional **crt0** (linked only into C images; assembler applets enter their first instruction directly).

### Kernel entry state (the ABI)

| Item | Value |
| --- | --- |
| P | native mode, M/X = 16-bit (§10c convention) |
| D | the task's DP page (§17) |
| DBR | 0 (§17 DBR discipline) |
| S | top of the task's $200 stack slice, holding an RTI frame |
| A / X / Y | A = 0 (child marker), X = argv pointer (DBR-off), Y = argc |
| bss | zeroed by the kernel at load (see D1) |
| fd 0/1/2 | pre-bound to `con` (§17) |
| DP $10/$12 | argc / argv pointer — the persistent copy; crt0 reads these (D2) |

### crt0 (libc, linked per C image, ~80-100 B)

```asm
crt0:
        REP #$30                 ; per contract, already true - idempotent
        ; 1. copy argc/argv from DP cells into libc globals
        LDA $10 / STA _argc      ; DP-relative, DBR = 0
        LDA $12 / STA _argv
        ; 2. heap init: MEM_SBRK(0) returns the image top = heap start
        LDA #0 / COP #MEM_SBRK   ; Y = old top (§10e)
        STY _heapbase / STY _heaptop
        JSR _malloc_init
        ; 3. stdio buffers (from the heap, not before)
        JSR _stdio_init
        ; 4. main
        LDA _argc / LDX _argv
        JSR _main
        ; 5. exit: flush stdio, then PROC_EXIT; A already = return status
        JSR _stdio_flush
        COP #PROC_EXIT
```

### Decisions on record

- **D1 — kernel zeroes bss at load.** Rides free with the §10e image copy; a corrupt image can't wipe memory inside crt0's zero loop before main. Kernel trusts its own region arithmetic (it must, for the heap bound anyway).
- **D2 — argc/argv in both registers and DP cells; DP cells are canonical** (persistent, re-readable); the register form exists because the RTI frame needs values.
- **D3 — crt0 is linked-in, not kernel-provided.** The o65 entry point is just an address: C images point it at crt0.o65; assembler applets point it at their first instruction and never link libc. One kernel trampoline for all images would force C semantics onto every applet.
- **D4 — exit flushes, never closes.** crt0 flushes stdio and calls PROC_EXIT (A = status, implicit if main returns); the kernel's exit sweep closes fds and frees the region — the one place that can't leak. `main` returning and `exit()` share this path. atexit hooks deferred (no consumer yet; stdio flush is hardcoded instead).
- **D5 — heap base from MEM_SBRK(0), not a linker symbol.** No `__heapbase` coupling between linker script and runtime; §10e's "kernel owns regions, library owns bytes" holds exactly.
- **D6 — no stack canary (omitted on record).** $200 slices, bank 0 low pages are chip I/O (fault visibly on wild writes), and a canary costs a prologue in every function. Watch item: a slowly overflowing stack corrupts the slice below before detection — ledger it if it ever bites.

### Multiple crt0s (D3 in practice)

The kernel entry ABI above is language-neutral; each toolchain links its own startup:

- **crt0.o65 (C):** the listing above.
- **prt0.o65 (Pascal):** same entry state, different body: walks the **unit initialization chain in link order** (Turbo-Pascal semantics — the natural HLL for this machine's lineage), initializes the Pascal file-buffer table instead of C stdio, and runs `New`/`Dispose` either mapped onto the §10e malloc or as classic Mark/Release over a private sub-heap (same MEM_SBRK ceiling either way). Exit: flush Pascal file buffers (close-flush semantics), PROC_EXIT.
- **Assembler applets:** no crt0; the o65 entry point is the first instruction; argc/argv reachable from the DP cells if wanted.

Rule: crt0 differences never leak past the image boundary — the kernel sees only the entry state of §19 and PROC_EXIT at the end.

## 20. Language portfolio

Four user languages, one kernel, one ABI. Every compiler and interpreter is a userspace program — a client of the §10d syscall set and the §17 task environment. The kernel knows nothing about any of them (§19 D3 already guarantees this for images).

| Language | Role | Ships | Runtime footprint model |
| --- | --- | --- | --- |
| **65816 assembler** | the zeroth language; drivers of last resort, hand-tuned loops (§10a) | Phase 3 | none (it *is* the target) |
| **C** | system language: shell utilities, fsck, the toolchain's own tools, libc's reference consumers | Phase 3 | crt0.o65 + libc; stdio + §10e malloc |
| **Pascal** | productivity language, *preferred* for user-facing applications: editor, calc, todo, the doc reader | Phase 4 | prt0.o65 + Pascal units (§19) |
| **Scheme** | extension/scripting: small interpreter, application macro languages, teaching | Phase 4 | interpreter applet; heap via malloc |
| **BASIC (BBC-style dialect)** | immediate-mode glue: quick one-liners, hardware exploration, **inline 65816 asm** | Phase 4 | tokenized interpreter applet |

Decisions on record:

- **Order is deliberate:** C first because the toolchain and system tools need it (and a C compiler is the smallest bootstrap after the assembler); Pascal second so it arrives into a working toolchain and inherits the whole libc/PDS infrastructure; interpreters last because they're pure consumers.
- **BBC BASIC over Comal**, with the reasoning recorded: inline `ASM ... ENDASM` blocks make BASIC the *hardware exploration* language on this board (poke a YM2149 register from the prompt), tokenization keeps the interpreter snappy at 3.68 MHz, and its 6502 lineage matches the machine. Comal's structured constructs (procedures, lists) are exactly what Pascal already provides, so it would duplicate the portfolio. Comal remains the CP/M-authentic alternative if the BASIC dialect ever needs replacing.
- **Scheme, not Lisp:** explicit the smaller core; the interpreter targets a subset (define, lambda, quote, if, begin, set!, letrec, closures) small enough to hold in one .x65. No continuations, no tail-call *guarantee* beyond the eval loop's trampoline — documented limits, not surprises.
- **No shared runtime:** each language links its own crt0/libraries (§19 multiple-crt0s rule). C and Pascal *may* share the §10e heap by both mapping onto malloc, but nothing requires it — a Comal-style divergence in one language must never fork the others.
- **Interpreters are cui.lib apps** (§13a): same bar/status contract, same cui_wait yield points, same doc-page rule. A language whose REPL doesn't yield on console read gets fixed, not shipped.

## 21. Library calling convention (closes §14 item 6)

One convention set agreed by all five §20 runtimes. Libraries are linked into the caller's image (§13a module granularity), so all calls are **within-bank `JSR`/`RTS`** — never JSL, which exists only for cross-bank calls userspace doesn't make (images are single-bank, §10e; the kernel boundary is COP, §15, a different ABI entirely).

### Tier 1 — raw convention (hand-written library routines)

For leaf routines in libc, cui.lib, and the §10a arithmetic section. This is the convention malloc and mul16/div16 already follow.

- **Arguments:** A (primary), X, Y — up to three 16-bit values, in that order of preference. The routine's documented signature lists which registers are arguments; absent registers are not arguments.
- **Return:** A (16-bit). C = error flag per §16/§10d semantics where applicable. X and Y **may** carry secondary results when the signature says so (e.g. PROC-style pid + status pairs).
- **Callee-saves: X, Y, DBR, DP user areas.** A is the only freely clobbered register. DBR discipline (§17): if the routine swaps DBR, it restores before return — malloc is the reference implementation of this rule.
- **Standard state rule:** every public entry is *entered and returns* with REP #$30 in force (M/X = 16-bit). Callers never restore M/X after a call; routines needing 8-bit work SEP internally and REP before return.
- **No stack frame.** Raw routines use no stack beyond their own pushes; stack args do not exist in tier 1 (that is the point).
- **Errno:** preserved on success, written only on C=1 (§16).
- **DP scratch:** routines may use DP area A ($20-$3F, §17); user areas B and the task cells are untouched. Single-entry routines are legal with the non-reentrancy documented in their header (malloc's rule); reentrancy arrives with RFMEM threads plus a DP semaphore.

### Tier 2 — compiled convention (C and Pascal codegen)

For compiler-generated calls between compiled functions and into libc's stdio/stdlib surface.

- **Arguments:** on the stack, **16-bit slots, pushed right-to-left** (C order). One convention for both compilers: right-to-left is required for varargs, and Pascal gains nothing from left-to-right that is worth forking the ABI.
- **Caller pops** (cdecl rule): the caller removes its own arguments after return. Again: varargs demands it, and it makes a mixed C/Pascal call graph uniform.
- **Return:** scalar ≤ 16 bits in A; 32-bit in **A:Y** (low:high) — matching the §10d convention for X:Y pairs, mirrored so the compiler never shuffles; structures via hidden first argument (caller-allocated pointer); 8-bit values returned in A with the high byte zeroed.
- **Frame pointer: none.** The 65816's stack-relative addressing (`LDA n,S`, `STA n,S`) makes S the frame pointer; a compiler with block-local scopes tracks constant offsets per lexical level (non-nested functions only — both C and Pascal here are non-nested; *nested* Pascal procedures use the §17 DP user area for the static link instead of a display chain).
- **Leaf optimization:** the compiler may call tier-1 routines *directly* from tier-2 code without a wrapper when the prototype is marked raw in the libc headers (`raw` attribute; the Phase 3 compiler's one annotation). unmarked libc functions are tier-2.
- **No name mangling:** one leading underscore for compiler-created globals; library entry points are plain symbols resolved by the §10c linker. Static linking only.

### The efficiency argument, on the record

- Tier 1 makes the *hot* calls nearly free: `JSR` + registers + `RTS`, zero stack traffic for up to three arguments — the shape every leaf in the system (cui draws, ring pops, mul/div) actually has.
- Tier 2 pays stack traffic only where compilers genuinely need it (variadic printf, many-arg functions), and the right-to-left/caller-pops rules are chosen so the two compilers share one epilogue generator.
- JSR over JSL saves 3 cycles and 2 bytes per call; over a multi-thousand-call program that is real code size, and there is no cross-bank case to pay for it.
- No frame pointer and no display chain: two per-call overheads eliminated outright, both enabled by §17's DP design rather than imposed on it.

### Worked example (tier 2, compiler output shape)

```asm
; int filecopy(int src, int dst, long len)   -- tier-2 prologue shape
        ; caller pushed, right-to-left: len_hi, len_lo, dst, src
filecopy:
        ; no frame pointer: S-relative addressing IS the frame
        LDA 4,S              ; src
        ... work, stack-relative ...
        RTS                  ; caller pops the 4 argument slots
; a tier-1 call from inside compiled code:
        LDA 4,S / LDX 6,S    ; args to registers
        JSR _cuistatus      ; raw: A returned, X/Y/DBR intact,
                            ; REP #$30 held across the call
```

## 22. libc API inventory (closes §14 item 7)

**T** column = §21 tier (1 = raw asm, dual-use by construction; 2 = compiled-convention, stack args). Every tier-1 entry is directly callable from Pascal; tier-2 entries are callable from Pascal too (its codegen does stack args per §21), the only C-only shape being varargs.

### syscall wrappers (module: scall, all tier-2 thin, one per §10d row)

`proc_new proc_wait proc_exit proc_yield proc_sleep proc_rfork proc_getpid ipc_rendz ipc_note mem_sbrk mem_shrink mem_info io_open io_close io_read io_write io_seek io_ctl io_dup io_pipe` — each is a register-shuffle + `COP #nn`; errno forwarded with C. Generated by a table script at build time, never hand-written (same single-sourcing discipline as the CH376 constants).

### memory (module: heap)

| Function | T | Notes |
| --- | --- | --- |
| `_malloc_init` | 1 | from crt0/prt0; sets HEAPB/FREEL |
| `malloc free` | 1 | §10e listing; free coalesces + MEM_SHRINK at top |
| `calloc realloc` | 2 | malloc+memset; realloc = copy-min(header sizes) move |

### strings and blocks (module: str, all tier-1 asm, the dual-use core)

`strlen strcpy strncpy strcmp strncmp strchr strrchr strcat strncat` / `memcpy memmove memset memchr memeq upcase`

- **`memcpy` is one `MVN` instruction** and **`memmove` one `MVP`** (65816 block moves) — the strongest asm-implementation arguments in the library.
- `memeq` (nonstandard, tier-1) exists because string equality and buffer compares want the same result-flag shape without an int around it.
- `strtok` deliberately absent: hidden static state breaks the single-entry discipline; shell tokenizing lives in the shell.

### stdio (module: stdio)

| Function | T | Notes |
| --- | --- | --- |
| `fopen fclose fflush` | 2 | FILE = fd + 512 B buffer + mode (16-B struct in the task heap) |
| `getc putc` | 1 | the hot path: inline buffer check, syscall only on refill/flush |
| `fread fwrite fgets fputs` | 2 | loops over getc/putc; memcpy when buffer-aligned |
| `printf sprintf puts` | 2 | **the only varargs consumer**; %d %u %x %s %c %ld only |
| `scanf` | 2 | minimal: %d %s %c; ships because Pascal's Read needs the parse core anyway |
| `wopen wgetc wputc wseek wflush` | 1 | the §10l windowed-access API; window state = FILE variant |

### stdlib (module: std)

| Function | T | Notes |
| --- | --- | --- |
| `atoi itoa utoa ltoa` | 1 | the number-format core (16- and 32-bit forms) |
| `exit` | 2 | crt0 path: flush, PROC_EXIT (§19 D4) |
| `abs` | 1 | two instructions |
| `rand srand` | 1 | 16-bit Galois LFSR; documented weak, fine for games |
| `qsort bsearch` | 2 | function pointers are plain code addresses; usable from both compilers |

### arithmetic (module: arith, tier-1, §10a)

`mul16 divmod16 mul16s divmod16s` + 32-bit long forms `lmul ldivmod`. Floats: **absent from rev A, on record** — FP arrives later as its own library, never inside libc's core ABI.

### time (module: time, stubbed until §14 item 8)

`time ticks` — `time` = rtc seconds (epoch per item 8), `ticks` = free-running §18 timer-2 count. The only two functions whose signatures cite an unresolved item; item 8 must land before they are final.

### cui (module: cui — §13a)

Referenced, not duplicated: the cui.lib function set is that module's inventory; all tier-1.

### Pascal intrinsic mapping (the double-use contract, on record)

The Pascal compiler does **not** carry a private runtime for these; it emits libc calls:

| Pascal intrinsic | Emits |
| --- | --- |
| `Move(src,dst,n)` | `memcpy` |
| `FillChar(dst,n,b)` | `memset` |
| `Str(i, s)` | `itoa`/`ltoa` into the string buffer |
| `Val(s, i, err)` | `atoi` + error index |
| `New(p)` / `Dispose(p)` | `malloc` / `free` |
| `Chr` / `Ord` | inline (no call emitted) |
| Write/Writeln (file) | `fputs`-family tier-2 calls on FILE buffers |

Pascal-only surface (prt0 + its units, never in libc): unit init chain (§19), file-buffer table, and Mark/Release if the classic heap model is exposed — implemented over the same malloc region either way.

### Explicitly not in libc rev A (bloat defense, on record)

No locale, no wide characters, no signals (notes are the §10d mechanism), no FP, no regex, no termios (cui owns the terminal), no `strtok`, no dynamic linking. Anything on this list arrives with a consumer that needs it, not before.

## 23. Math library: softfloat, trig tables, and shared segments

### f32 module (single-precision softfloat, tier-1 asm, ships when calc needs it)

- **IEEE 754 single only** — a 32-bit value rides `A:Y` (§21) and one stack slot; double is rejected on record: twice the cost everywhere, for precision no consumer on this machine needs.
- Surface: `f_add f_sub f_mul f_div f_sqrt f_cmp` + conversions `f_from_i16 f_from_i32 f_to_i32 f_str f_val` (ascii via the §22 number core). All tier-1, all A:Y in/out.
- **Deviations, on record:** round-to-nearest-even only; denormals flushed to zero; one canonical NaN; no rounding modes, no traps, no exceptions. A SoftFloat-shaped subset (~1-2 KB asm), not IEEE conformance. Consumers: `calc`, Pascal productivity apps; the compiler never depends on it (integers only).

### trig tables: a shared Q15 object, not softfloat

- `sin.o65`: **1024-entry u16 Q15 sine table (2 KB) + linear-interpolation routine** (tier-1). ~4-5 digits with integer arithmetic only — better than f32 sin for graphics/games/waveforms, at a fraction of the cost. `cos` = table offset by 256 entries; no second table.
- Shared *source* via the linker now (per-image copies, rev A): three apps × 2 KB is nothing against 1 MB, and zero new kernel surface.

### SHARED segments (rev B design, sketched so rev A never conflicts)

This machine shares memory natively: tasks reach data through DBR (§17), so a refcounted shared bank is "set DBR = shared bank while reading" — no MMU, no copy.

- A shared bank pool (§10e bitmap region, refcounted like images), syscalls **MEM_MAP (26)** / **MEM_UNMAP (28)** (from §10d reserved space): map by name → bank byte in the caller's DP transfer cells.
- Read-only by discipline (the DBR discipline extends: shared banks are never written; a writer would fork or copy-on-write, both out of scope).
- First consumer: the trig tables. Later: fonts/charsets, logo art data, Pascal unit code segments.
- **Rev A rule:** apps link `sin.o65` directly; no app may *depend* on a shared segment existing, so the rev B introduction is purely a memory optimization, not an ABI break.

### Three sharing mechanisms — do not conflate

| Mechanism | Shares | Access | Lifetime | Status |
| --- | --- | --- | --- | --- |
| **RFORK/RFMEM** (§10e) | the entire image bank (text+data+heap) between parent/child | **write-shared** (that is the point: the thread mode) | refcount until both EXIT | specified, Phase 1 |
| **SHARED segment** (this section) | read-only data banks between *unrelated* tasks, by name | read-only by DBR discipline | refcount until last MEM_UNMAP | rev B, sketched |
| **Split-image text sharing** | the text portion of the same program between two PROC_NEW instances | read-only text, private data+heap | per-text-bank refcount | **deferred, and not sketched** |

The third is deliberately *not* designed: images are single-bank (§10e), so text has no bank boundary to refcount against; a split o65 header would be real kernel surface to save memory only when the same app is launched twice — an optimization without a rev A victim. Rule for the coding agent: if a "share code between instances" request appears, it is a design question, not an implementation task.

## 24. rtc time format (closes §14 item 8)

**Decision: epoch seconds, u32, MENSCH epoch = 2000-01-01T00:00:00 UTC.** Alternatives considered and rejected on record: packed FAT-style Y-M-D bitfields (2-second granularity, no single-compare ordering, 2107 ceiling — the only thing it buys is direct DS3231 BCD mapping, and one conversion at boot is cheaper than a bad storage format forever); tick-count wall time (monotonic and boot-relative — that is `ticks`, not `time`); 1970 epoch (nothing here speaks Unix: hd6fs is custom, timestamps never cross to another OS except as hd6fs data; 2000 keeps u32 valid to 2136).

| Item | Format |
| --- | --- |
| `time()` | u32 seconds since the MENSCH epoch (fits A:Y, §21) |
| `ticks()` | u32 100 Hz ticks since boot (monotonic, wraps ~497 days; §18 timer 2) |
| `/dev/rtc` read | 4 bytes = `time` value (position = snapshot counter per §10j) |
| `/dev/rtc` write (root) | 4 bytes = new epoch value |
| disk timestamps (future) | u32 epoch seconds; conversion at display, never at compare |
| display | Y-M-D H:M:S via libc (civil-from-days over the §10a divmod) |

**Rev A has no battery RTC — and does not need one:** the kernel maintains wall seconds in software: the 100 Hz tick ISR increments a seconds cell every 100 ticks, seeded by `date` at boot (an rc.cmd line in Phase 2). The 3.6864 MHz crystal is 20-30 ppm: software-clock accuracy is real-clock accuracy. Rev B's DS3231 becomes the authoritative source at boot plus alarm delivery (§18, priority 7), **without any format change** — it writes the same seconds cell.

**No timezones, no DST, on record:** single-user machine; wall time is whatever `date` set. The kernel is UTC by another name.

libc module `time` (§22) is now unblocked: `time` and `ticks` return the two u32s above; `date` (Phase 2 utility) is their first consumer, plus the boot sign-on clock line if wanted.

## 25. cui L0 VT100 sequence set (closes §14 item 9)

The **complete** list of escapes cui L0 may emit. Nothing else; applets never emit raw ESC themselves (the comms terminal emulator is the one sanctioned exception — it is *emulating*, not drawing). Nine sequences, all DEC-standard, all decodable by any VT100/ANSI terminal since 1978:

| Function | Sequence | Used for |
| --- | --- | --- |
| cursor position | `ESC[y;xH` | every cui_goto/cui_write |
| erase display | `ESC[2J` | cui_open body clear (one per app start) |
| erase line | `ESC[K` | status line redraw, editor line redraw |
| SGR reset | `ESC[0m` | end of any color/inverse run |
| SGR inverse | `ESC[7m` | title bar, selection highlight |
| SGR palette | `ESC[33m` / `ESC[43m` / `ESC[1;33m` / `ESC[32m` | §11 palette: mustard, orange-on-brown, amber-bold; **alert green** (§13a) |
| scroll region | `ESC[t;b r` (DECSTBM) + home | locks the title bar and status line: scrolling happens in rows 2-24 only; set once at cui_open, `ESC[r` reset at cui_close |
| cursor hide / show | `ESC[?25l` / `ESC[?25h` | during redraws, in batched passes |

**Input decode** (cui_key), likewise bounded: arrows `ESC[A-D`, Home/End `ESC[H`/`ESC[F`, PgUp/PgDn `ESC[5~`/`ESC[6~`, F1-F4 `ESCOP-OS` (VT100 PF keys — the set real terminals actually send); anything else passes through as its byte. Arrow keys return single internal codes ($11-$14 range, outside printable ASCII), F-keys $15-$18, so applets switch on bytes with no parse logic.

Rules:

- **Bounded by construction:** the library emits ≤9 output sequences and decodes ≤11 input forms; a terminal that lacks one degrades (unknown SGR ignored, unknown input passes as bytes) rather than breaks.
- **The scroll region is the layout trick:** DECSTBM is why the title bar and status line never smear — the terminal enforces the frame, the library only draws inside it.
- **Batching interplay (§13a):** all sequences go into the 512 B flush buffer; a full-screen app start is ~40 bytes of chrome, one flush.

**Game palette exception (on record):** games — and only games — may use the full VT100 SGR 30-37 color range *inside the body*, because dungeon denizens and items (scrolls, potions, gnomes, imps, dwarfs) must be distinguishable at a glance and the three-tone identity palette cannot do that. The chrome (title bar, status line) and the error/alert channels stay palette-of-record even in games. This is the §22 bloat-defense philosophy applied to color: the exception exists because a consumer needs it, and its scope is bounded by rule.
## 26. Housekeeping: emulator reference, verify inventory, acceptance scripts (closes §14 items 10-12)

### 26a. Emulator and workflow cross-reference (Phase 0 starting point)

Phase 0 does not start from a blank file. The prior HD6303Y/HD63C03YP machine projects established the conventions this build inherits:

- **Emulator architecture:** JS single-file emulator (asm6303.js lineage), extended here to 65816 native mode, the §2 memory map, CH376 + UART0 device models, and the §18 IRQ chain — implemented as a *poll-order replica* so kernel ISR code is testable before the board exists.
- **Patch-ledger discipline:** every fix is a numbered ledger entry with symptom, root cause, and the regression that guards it; unverified port constants never enter the tree (§10h's ledger rule is this discipline verbatim). The ledger for this project starts at D1 and lives beside the sources.
- **Rebuild script:** the sandbox filesystem is not durable between work sessions; the project keeps a single rebuild script that reconstructs the source tree, ledger, and build state from the knowledge base. Run it at the start of every session before touching code.
- **Test harness:** emulator-driven batch tests (golden console output comparison), the same mechanism that validates the §26c acceptance scripts.

### 26b. Datasheet-verify inventory (consolidated; every `verify` flag in this document)

All single-sourced into one include file per chip; never retyped (§10h/§10i rules). Status: `UNV` = unverified placeholder, must be checked against the datasheet before Phase 1 commit.

| Chip / topic | Items | Where in this doc |
| --- | --- | --- |
| W65C265S core | native vector addresses (COP $FFE4, IRQ $FFEE, NMI $FFEA, ABORT $FFE8, RESET $FFFC) | §15/§18 |
| W65C265S core | mixed-width `TAX` zero-extension (A 8-bit → X 16-bit) | §15 |
| W65C265S core | MVN/MVP bank operands order | §22 str module |
| W65C265S bus | CS5B priority over internal decodes (512 B SRAM / I/O shadow); fallback decode exists (U8 footprint) | §2, §12 |
| W65C265S BCR | internal-ROM disable bit and boot-time write sequence | §9 |
| W65C265S IO | UART0/1 register block layout (odd/even stride, U0_* offsets) — placeholders until datasheet numbers land | §10i |
| W65C265S IO | CSR baud codes (3.6864 MHz table), STS/IER bit masks, timer TIC register | §10i, §18 |
| W65C265S TOD | whether the chip's ToD counter exists in this mask and its register set (drives /dev/time rev A; §24 software clock is the fallback either way) | §10j, §24 |
| CH376S | command set ($15 SET_USB_MODE etc.), interrupt status values, SD host mode code, data-port burst protocol | §10h |
| CH376S | module variant pinout (SD-socket vs USB-A) | §12 |
| 39SF010A | sector-program timing for the §2 paging latch writes (boot image only) | §2 |

Rule: a build with any `UNV` constant is bring-up code, not a release; the ledger entry that verifies a constant moves it out of this table.

### 26c. Per-phase acceptance scripts (each roadmap exit criterion as a runnable test)

| Phase | Test | Pass condition |
| --- | --- | --- |
| 0 | `t00boot.js` | emulator: banner string byte-exact on console; bare-metal: same on hardware |
| 1 | `t01race.t65` | two tasks racing file create/delete 1000 iterations; fsck clean before AND after |
| 1 | `t01cut.js` | emulator simulates power cut mid-write at 100 random block offsets; fsck clean or recoverable-in fsck-repair every time |
| 1 | `t01soak.t65` | PROC_NEW/EXIT/WAIT loop 10k cycles, no pid leaks (MEM_INFO region/bitmap stable) |
| 1 | `t01maxmask.js` | instrumented emulator reports MAXMASKED < 500 µs across the syscall suite |
| 2 | `t02pipe.t65` | `cat big.txt | wc` where big.txt = 10 × RAM; byte counts match a precomputed golden sum |
| 2 | `t02rc.t65` | rc.cmd executes 5 commands at boot; console log matches golden output |
| 3 | `t03boot.t65` | **the assembler assembles itself on the target**; output .x65 byte-identical to the host-built binary |
| 4 | `t04soak.t65` | every applet soaked 5 min under 100 Hz preemption with concurrent fs writes; no errno leaks, no heap growth (MEM_INFO) |
| 4 | `t04db.t65` | database index survives `t01cut`-style power cut; fsck clean, index rebuilds in ≤ 1 s |
| 5 | `t05card.t65` | clean golden card boots to shell with zero host I/O; every `/bin` entry has a `/doc` page (script-checked) |

Each script's golden output is committed with it; a passing test means byte-exact console match, not eyeballing. Ledger entries reference the script that regresses them.
## 27. Handoff protocol

What the coding tool receives, and how it is driven. This section travels with the document.

### The package (besides this canvas)

1. **Datasheets** — W65C265S (core + IO chapter), CH376S, AS6C4008, SST39SF010A. Load-bearing: §26b's UNV table is resolved *from these files*; without them the agent can only trust placeholders, which is the failure mode the ledger exists to prevent.
   - W65C265S: [WDC current datasheet](https://www.westerndesigncenter.com/wdc/documentation/w65c265s.pdf) (canonical; mirrors: [Mouser](https://www.mouser.com/datasheet/2/436/w65c265s-2125.pdf), [6502.org 2007 edition](https://6502.org/documents/datasheets/wdc/wdc_w65c265s_jul_11_2007.pdf))
   - CH376S: [WCH official download page](https://www.wch-ic.com/downloads/CH376DS1_PDF.html) (CH376DS1.PDF — the English datasheet; module vendors mirror it, e.g. [hubtronics](https://hubtronics.in/docs/CH376S.pdf))
   - AS6C4008 SRAM: [Farnell-hosted Alliance datasheet](https://www.farnell.com/datasheets/1911297.pdf)
   - SST39SF010A flash: [Microchip DS20005022](https://ww1.microchip.com/downloads/aemDocuments/documents/MPD/ProductDocuments/DataSheets/SST39SF010A-SST39SF020A-SST39SF040-Data-Sheet-DS20005022.pdf)
2. **WDC 65816 programming manual** — canonical for native-mode semantics; arbiter for the flagged core questions (mixed-width TAX, MVN/MVP operand order): [WDC's own copy](https://wdc65xx.com/Programming-Manual/) (Eyes & Lichty), with the widely-used PDF mirror at [6502.org](http://archive.6502.org/datasheets/wdc_65816_programming_manual.pdf).
3. **o65 file format spec** — §10b is written against it; the loader validation needs the normative source: [Andre Fachat's reference repo (maintained)](https://github.com/fachat/o65), the [v1.3 format document](https://6502.org/users/andre/o65/fileformat.html), and the [format index](https://6502.org/users/andre/o65/index.html) (v2 draft exists — this project targets v1.3 `simple` mode). Bonus: [vasm's o65 module chapter](http://sun.hasenbraten.de/vasm/release/vasm_15.html) documents the relocation types an independent toolchain implements.
4. **Future chips** (already cited in §18/§20, links recorded now): YM2149/AY-3-8910: [Yamaha data manual (bitsavers)](http://bitsavers.informatik.uni-stuttgart.de/components/yamaha/YM2149_199209.pdf), [AY-3-8910 mirror](https://www.ym2149.com/ay8910.pdf). DS3231 and AT24C32 datasheets: from the usual vendors when the rev B driver is specified.
5. **The 6303 machine sources** — emulator (asm6303.js lineage), rebuild script, patch ledger (§26a). Phase 0 extends the emulator; the ledger continues at D1; the rebuild script reconstructs the tree every session.
6. **The four screen mockups** (commander, IDE, dungeon, monochrome) — visual acceptance reference for Phase 2+ CUI work.

### Operating rules

- **Phases, then tasks.** Never "build the OS." Each session names the phase, the governing sections, and the §26c acceptance script that defines done. A phase closes when its scripts pass byte-exact against committed golden output.
- **The canvas is normative.** Where agent habit disagrees (naming, error handling, structure), the document wins. The likeliest silent-substitution sites: §21's two-tier convention, §17's DBR discipline — both specified precisely to prevent it.
- **Stop-and-ask is a rule, not a suggestion:** open §14 items (none as of this writing — the table is fully resolved) and the §23 "three sharing mechanisms" rule are design questions, not implementation tasks.
- **Session start = rebuild script; fix = ledger entry** (symptom, root cause, regressing script). The ledger is how a many-session build stays one project.
- **Datasheet verification is a first-class task:** each §26b row resolved gets its own ledger entry and leaves the table. A build containing any UNV constant is bring-up code, not a release (§26b rule).
- **Phase 2's shell starts from §28** — the grammar and semantics are now specified; the one-time exclusion (§14 preamble) is closed.
## 28. Shell grammar and semantics (the §14 exclusion, closed)

### Grammar

```
program        ::= stmt_list

stmt_list      ::= stmt
                | stmt_list separator stmt

separator      ::= ";"
                | newline

stmt           ::= command
                | command "&"                 ; background job (simple/pipeline/if/for/block)

command        ::= pipeline
                | if_stmt
                | for_stmt
                | block

pipeline       ::= pipe_stage
                | pipe_stage "|" pipeline     ; each stage: PROC_NEW + IO_PIPE chain

pipe_stage     ::= simple_command redirections

block          ::= "{" stmt_list "}"

simple_command ::= word arg_list

arg_list       ::= word arg_list
                 | ε

redirections   ::= redirection redirections
                 | ε

redirection    ::= "<" word
                 | ">" word
                 | ">>" word

if_stmt        ::= "if" pipeline block
                 | "if" pipeline block "else" block

for_stmt       ::= "for" "(" word "in" word_list ")" block

word_list      ::= word word_list
                 | ε
```

Grammar notes: the pipeline level sits between `command` and `simple_command` (the recursive-`command` shape cannot express `a | b | c`); `&` attaches to the *statement* so `if ... { } &` is a parse error rather than a background conditional; the `if` condition is a full *pipeline*, so `if cmd | grep x { ... }` works and the pipeline's status is the last stage's.

### Word expansion (in order)

1. Quoting: `"..."` (expansions active), `'...'` (literal); `\X` emits literal `X` (so `\$` writes a literal dollar — needed for `.rc` scripts and `echo ... > /X.RC`).
2. Parameters: `$name`, `${name}`, `$1`-`$9`, `$#`, `$?` (exit status of the last pipeline), `$0`-`$n` bound in scripts.
3. **Globbing:** unquoted `*` and `?` in the *last path component* expand against the (virtual) directory, sorted; **no match → the word passes through literally** (classic rule — typos must not become silent no-ops). Multi-component globs and character classes are out of scope v1 (§22 discipline).

### Redirections

`<` file as stdin; `>` truncate/create stdout; `>>` append. All open through the §10a fd layer before the command runs; failures abort the statement with the errno in `$?` and `$ERR`-style message via the §13a format. Redirections and program paths resolve against the current directory; `..` is allowed but **cannot escape the SD root** (path canonicalization clamps at `/`).

### Pipelines and background

- `|`: each stage is PROC_NEW with IO_PIPE to the next; the shell waits on all stages; `$?` = last stage's status.
- `&`: launch async, print `[n] PID`, continue; the job's exit status is *not* folded into `$?`. Reaping: the shell harvests dead children on each prompt (PROC_WAIT pid=0 nonblocking poll); no job control beyond that in v1 (no fg/bg/kill builtins — `kill`-by-note arrives with PROC_KILL if §10d's candidate is ever needed).

### Builtins

- `echo`, `true`, `false` (status 0/1), `unset`.
- **`return [n]`** — exits the current block or script; with no value, the current `$?` propagates; with one, `$?` becomes n. Optional argument, not grammar (the shell parses `return` like any command).
- **`read var`** — reads one line from stdin into var (via §22 scanf/stdio core). Deliberate complement to command substitution, not a substitute: **`read` captures *typed input* (the only way user input reaches a variable); `$(...)` captures *command output*** — different sources, both needed, and §14 item 15 tracks whether `$()` joins v1.
- `cd path`: change working directory via **IO_CHDIR (76)** — the cwd lives in the PCB (+$20, kernel-side truth for relative-path resolution); scripts get their parent's cwd *copied* at PROC_NEW, so a script's `cd` cannot strand the interactive shell.
- `let`: concatenates its word arguments into one expression, then evaluates: `name = expr`, expr over u16 with `+ - * / ( )`, via the §10a runtime; `let n = n + 1` works as written because the shell passes the five words and let joins them.
- `test`: file tests (`-e -f -d -s`), string (`= != -z -n`), numeric (`-eq -ne -lt -le -gt -ge`); sets only `$?`. Usable bare in `if` without brackets; `[ ... ]` spelling optional alias if wanted later.

### Interactive shell: prompt and history

- **The prompt is the cwd.** The shell prints the current working directory (IO_GETWD) followed by `> ` — `$PWD` *is* the prompt, re-evaluated after every command, so `cd` visibly moves you. No configurable PS1 in v1; the fixed form is the §13a consistency principle applied to the prompt.
- **Command history: five lines.** A 5-entry ring on the shell's heap, interactive mode only (never in scripts); up/down arrows (§25 input codes $11/$12) walk it, editing a recalled line submits a fresh entry; the ring overwrites oldest. Five is the deliberate size: enough for the common "repeat the last few" habit, cheap on a heap measured in KB, and it makes history a convenience rather than a feature that needs its own UI.
- `let`: concatenates its word arguments into one expression, then evaluates: `name = expr`, expr over u16 with `+ - * / ( )`, via the §10a runtime; `let n = n + 1` works as written because the shell passes the five words and let joins them.
- `test`: file tests (`-e -f -d -s`), string (`= != -z -n`), numeric (`-eq -ne -lt -le -gt -ge`); sets only `$?`. Usable bare in `if` without brackets; `[ ... ]` spelling optional alias if wanted later.

### Command resolution

In order: builtin name → `/bin/WORD.RC` (script, run through this same parser, `$0`..`$n` bound) → `/bin/WORD.X65` (image, PROC_NEW). A word containing `/` skips to direct path resolution (same .RC-then-.X65 order at that path). Not found → `PROG: ENOENT (2)` and `$? = 1`.
### 28a. Shell limits (decided)

| Limit | Value | Rationale |
| --- | --- | --- |
| Command line length | 256 B | one shell heap buffer; the §10i 128 B ring is console-side, not parse-side |
| Variable name length | 16 B | shell-internal; capped, no other consumer |
| Variable value length | 127 B | matches the §10k path buffer |
| Variable count | heap-bound (≈200) | `name=value` nodes on the §10e heap — no fixed max; the heap is the ceiling |
| Glob expansion result | one 4 KB heap buffer | E2BIG beyond; bounds the argv copy at PROC_NEW |
| Positional params | $0-$9, no `shift` in v1 | `for` over explicit lists mitigates; `shift` is item 15 material |
| Pipeline depth | pool-bound (PCB 32, OFT 64) | each stage = 1 task + 2 OFT entries; ~8 stages practical; documented, not enforced |
| Script nesting | task-pool-bound | `.rc` calling `.rc` consumes PCB slots; fails honestly (ENOMEM/ESRCH) |
| Word count per command | bounded by the 4 KB argv buffer | E2BIG at PROC_NEW (§16) |
| History | 5 entries (interactive only) | §28 interactive section |
