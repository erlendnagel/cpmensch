# MENSCH-OS Kermit (comm applet) — Design Brief for the Coding Agent

The office-shell Kermit entry is three tools in one task, mirroring real
C-Kermit's shape: **terminal emulator** (connect mode), **file transfer
engines** (Kermit protocol, XMODEM-CRC, YMODEM), and a **script language
subset** (modem control, dialing, login sequences, automation). All file
I/O via the fd layer; all serial I/O via one comm UART plus GPIO modem
lines.

## 1. Hardware and serial plumbing

- **Line**: UART1 (UART0 stays the OS console, per the board draft's
  J1). The W65C265S has four UARTs; the applet owns exactly one, wired
  to J3/header DE-9: an external Hayes-style modem, a null-modem peer,
  or a USB-serial host.
- **Speed honesty at 3.6864 MHz**: interrupt-per-byte RX with a ring
  buffer is fine to **19200 bps** (a byte every ~520 µs = ~1900 CPU
  cycles; the ISR costs ~200 — comfortable). 38400 is marginal
  (byte every ~260 µs, ~950 cycles — workable only with a tight ISR and
  no SD traffic); 57600+ is out for rev A. Document 1200-19200 as the
  supported range; the OS is the bottleneck, not the UART.
- **RX ring**: 512 B in the task heap (a half SD-block, so a burst
  drains in one chunked write), head/tail in DP cells. RX is
  interrupt-driven (the UART's own vector, priority-encoded per the
  board's 29-interrupt controller); TX is polled with a wait-for-empty
  loop (senders are protocol-paced and rate-limited by definition).
- **Modem control lines**: the 265's UARTs have no DTR/RTS/CD/DSR pins,
  so modem control is **GPIO bit-banged on the J3 spare pins**:

| Signal | Direction | Meaning | Script verb |
| --- | --- | --- | --- |
| DTR | out | data terminal ready; drop = hangup | `SET DTR ON/OFF` |
| RTS | out | flow control (honest: software XON/XOFF is primary; RTS is for hardware-flow peers) | `SET RTS ON/OFF` |
| CD (DCD) | in | carrier detect — monitored by CONNECT and scripts | `IF CARRIER ...` |
| DSR | in | modem ready | `IF DSR ...` |
| RI | in | ring indicator — auto-answer mode watches it | `IF RING ...` |

  GPIO access is via the kernel's device interface (the `/dev`
  namespace device entry for the port pins), not raw POKEs — the
  office-shell rule: tools go through the fd layer, and this applet is
  the one that justifies a `/dev/gpio` device entry in the registry.

- **Dialing**: real modems are AT-command engines; Kermit scripts dial
  by *talking to the modem, not to a phone* — `OUTPUT ATDT5551234` then
  `INPUT 60 CONNECT` (§3). No separate dialer exists or is needed;
  the DTR toggle is the only direct line control.

## 2. Terminal emulation (CONNECT mode)

- **VT100 subset**, the same dialect the office shell and applets
  already emit: cursor addressing, erase/clear, inverse video, scroll
  region basics. Kermit filters what it passes both ways:
  - The **remote → screen** path renders through the same draw
    conventions (so a remote MENSCH-OS or a Unix host looks right in
    the house style: no remapping of colors, only of escape
    sequences the subset lacks — unknown sequences are swallowed,
    never dumped raw to the console).
  - The **keyboard → remote** path maps the console's keys to the
    remote's expectation (arrows to escape sequences, etc.).
- **Escape character**: `Ctrl-]` followed by one command letter (the
  C-Kermit convention: `c` = close back to the Kermit prompt, `?` =
  help). Escape is checked before anything is sent — the one place
  the applet must never be preempted mid-byte.
- **Session capture**: `LOG SESSION <file>` writes everything the
  remote sends to an hd6fs file (chunked writes, ≥128 B per flush per
  the SD-queue discipline). Capture is the raw exchange format for
  "download what the screen shows".
- **Exchange with the CP/MENSCH editor** — the integration points:
  1. **Capture to file → edit**: a logged session file is an ordinary
     text file; the editor opens it after CONNECT ends (shell handoff
     or `CONNECT` recipes ending with a spawned editor task).
  2. **Clipboard round trip**: capture-to-`CLIP` (the office-shell
     clipboard file) makes remote text pasteable into the editor and
     Calc — remote data arriving as `MENSCHCLIP,0` text (office brief
     §3). One keybinding in CONNECT (`Ctrl-] b` = "grab to clipboard").
  3. **Upload from edit**: transfer files the editor wrote —
     trivially, since the editor's output is a file and §4 works on
     files; the two applets never exchange buffers directly (the
     files-are-the-contract rule, spreadsheet brief §14.1).
  4. What is deliberately NOT built: embedding a terminal pane inside
     the editor (the monolith boundary again).

## 3. Script language (Kermit subset)

Goal: automation of the connect/login/dial/hangup cycle, exactly the
classic terminal-room scripts, small and flat. The interpreter is
**loop-based with explicit stacks** — the toolchain's no-recursion
discipline; a script nests via `TAKE` (include), depth 8, as a table.

| Command | Semantics |
| --- | --- |
| `OUTPUT <string>` | send to the line; `\{n}` escapes for CR/LF/esc/control |
| `INPUT <secs> <text>` | wait up to secs for text from the line; sets SUCCESS/FAILURE — **the login-sequence verb**: timeout or mismatch = FAILURE |
| `MINPUT <secs> a b c` | wait for any of several strings (login:/username: prompts) |
| `PAUSE <secs>` | sleep (PROC_SLEEP, ticks) |
| `SET <param> <value>` | SPEED, LINE, PARITY, DTR, RTS, DEBUG, ESCAPE-char, FLOW |
| `IF <cond> [ELSE]` | conditions: SUCCESS/FAILURE, CARRIER, DSR, RING, COUNT |
| `WHILE / ENDWHILE`, `FOR / ENDFOR` | loops, 16-deep counter table |
| `DECLARE/ASSIGN \v = value` | string/int variables, `$(\v)` substitution; up to 26 named + `$$` script args |
| `TAKE <file>` | run a script file (depth 8) |
| `DIAL <number>` | convenience macro: ATDT via OUTPUT, INPUT for CONNECT |
| `ECHO`, `EXIT <n>`, `!` comment | obvious |
| `GET / SEND <file>` | run a protocol transfer (§4) from inside a script |
| `RUN <img> <argv>` | spawn an OS task, check exit (the make-style recipe rule) |

**Excluded**: Kermit's full macro/definition system, variables-in-
variables, `\f` function library, file wildcard actions — the subset is
deliberately the "expect/send + flow control" core. Script files are
plain text (510-B lines), parse with the same tolerant reader as
everything else; unknown commands are **hard errors** (reject-don't-
ignore — a mistyped `INPUT` that silently no-ops turns a login script
into a transcript of a wrong password).

**Login sequence, canonical example** (the workload that justifies the
whole subset):

```
set speed 9600
output atdt5551234\r
input 60 connect
output \r
minput 10 login: username:
output erlend\r
input 10 password:
output s3cret\r
input 10 \$ \x20                 ; wait for shell prompt
get budget.sht                   ; pull the day's file
exit
```

## 4. Transfer protocols

All three share one transport core: the RX ring, a packet buffer in the
heap, and the fd layer for local files. Protocol selection is per
command (`SEND/GET` = Kermit; `RX/SX` = XMODEM/YMODEM).

| Protocol | Rev A scope | Why |
| --- | --- | --- |
| **Kermit** | classic: SOH packets, MARK..CHECK sequence, 1-94 B data packets, 3-byte checksum (type-1), ACK/NAK window of 1 (no sliding window), send/receive, text/binary attribute minimal (8th-bit prefixing OFF), long packets OFF | the interop standard for exactly this class of machine; window-1 keeps the state machine table-flat (one in-flight packet, timeout-driven — the SD request queue's own discipline) |
| **XMODEM** | both variants: classic 8-bit checksum AND `-CRC` CRC16 (negotiated by first-NAK convention: receiver NAKs 'C' for CRC, NAK for checksum); 132-B blocks; 3-attempt retry then abort | the `-CRC` option is named in the requirement explicitly |
| **YMODEM** | XMODEM-1K (1024-B blocks, STX) + batch header/trailer: filenames, sizes in block 0; empty filename = end-of-batch; CRC mandatory | the "send a directory" protocol of the era |

**Engineering notes that matter on this machine**:

- **Per-byte budget**: XMODEM at 19200 streams 132 B without flow
  control in ~70 ms (~256k cycles) — RX ring 512 B absorbs a full
  block plus turnaround; the block is written to the block cache in
  one `IO_WRITE` per block. Kermit's per-packet ACK turnaround
  (~94-B packets) is interrupt-friendly by construction.
- **Timeouts**: protocol timers use PROC_SLEEP ticks (10 ms), never
  busy loops — a stalled sender sleeps the task and the OS stays
  alive; the same rule as the sheet's recalc chunking.
- **File writes**: transfer payloads write in ≥128-B chunks (YMODEM-1K
  blocks are one write; Kermit 94-B packets coalesce in the packet
  buffer until 128 B+ or file end).
- **Error paths**: 3 retries (Kermit: 5) then abort with a diagnostic
  naming block/packet and byte count — partial received files are
  kept with a `.$$$` suffix? **No — partial files are deleted** (the
  office-shell rule: don't leave half-artifacts; the arrival note and
  status line tell the user what failed).
- **Data-flavored honesty**: the office brief's rule inverted here —
  an unknown Kermit packet type is a hard abort, not a skip: a
  corrupted stream must stop, never silently drop packets.

### 4a. Streaming: file size is never bounded by RAM

The rule that makes transfer useful on a 1 MB machine: **at no point
does more than one protocol unit of the file exist in memory.** A file
larger than the whole task window (or the whole RAM) transfers exactly
as fast as one that fits in a buffer — the file flows fd ↔ line in
fixed-size pieces, and the transfer engine's memory footprint is
constant regardless of file size. Both directions are streaming by
construction:

**Send path (local file → line), per packet:**

```
loop: IO_READ(localfd, chunkbuf, PACKET_DATA)   ; exactly one unit
      if 0 bytes: EOT, done                      ; 94 B / 128 B / 1K
      build packet from chunkbuf                 ; header + checksum
      write packet to /dev/ser1
      wait ACK/NAK                               ; window-1 sends
      on NAK: resend same chunkbuf (no re-read)
```

- The local file is never opened into memory; `IO_READ` serves from
  the block cache and the task holds **one chunk buffer** (1 KB, the
  largest protocol unit) plus one packet staging buffer. A 4 MB
  YMODEM transfer and a 4 KB one occupy the same ~4 KB heap.
- **Window-1 is a streaming feature, not a limitation**: waiting for
  ACK before reading the next unit means at most one SD read and one
  line write are ever pending — no pipelining machinery, no file
  offsets to track, no pressure on the SD request queue. Kermit
  sliding windows would trade exactly this for speed the UART clock
  can't use anyway.
- **Send-side SD pacing**: an `IO_READ` miss sleeps on `WCHAN_SD`
  while the remote waits; protocol timeouts must therefore be **at
  least 2× the worst block-read time** (a cold-cache 512 B read is
  single-digit ms; timers of 1 s+ are safe by orders of magnitude —
  set packet timeout 1 s, and the receiver's stall tolerance likewise).
  The failure mode being avoided: a slow SD read misread as a dead
  line.

**Receive path (line → local file), per packet:**

```
loop: read packet from RX ring
      validate (length, checksum/CRC, sequence)
      append data to coalescing buffer
      if buffer >= 128 B or end-of-file: IO_WRITE(localfd)  ; flush
      send ACK/NAK
```

- Received data coalesces into the same 1 KB buffer and flushes at
  ≥128 B (or at file end) — one `IO_WRITE` per flush, per the SD
  queue discipline. **Never** accumulate the file in RAM: the flush
  threshold is a constant.
- The partial-file rule stands: if a transfer aborts, the partial
  output is deleted (rename-atomicity only completes clean runs).
- Receive-side back-pressure is structural: the RX ring is 512 B and
  the protocol is stop-and-wait — the remote's ACK-wait is the flow
  control, so a slow local write (SD queue full) delays the ACK and
  the sender pauses. **No file, however large, can overflow the
  ring.**

**Consequences worth stating in the manual:**

| Statement | True because |
| --- | --- |
| "Files up to the SD card's limit transfer" | neither engine ever maps or holds the file; hd6fs's u32 offsets (§10f block arithmetic) are the only size ceiling |
| "A 10 KB sheet and a 500 KB archive use the same heap" | fixed buffers: chunk 1 KB + packet staging 1 KB + ring 512 B + tables ≈ 4-6 KB total |
| "Interrupt coexistence holds during transfers" | byte-at-a-time ISRs + one pending IO per direction; the block cache is shared write-through, so a concurrent Calc reading the same file sees completed blocks, never partials (the sheet-save coherence rule, §11.4) |
| "Aborts are clean" | partial files deleted; the arrival note reports bytes transferred so the caller knows it failed |

**Negative test** (the proof): a golden that transfers a file
deliberately larger than the task's entire heap region, verifying the
heap high-water mark during the transfer stays flat. That is the
regression that catches any future "read whole file" shortcut.

## 5. Modem control summary (the direct answer)

Real modem control on this board is three things, all covered:
1. **Electrical**: DTR/RTS driven by GPIO, CD/DSR/RI read from GPIO —
   the `SET DTR`, `IF CARRIER`, auto-answer-on-RI verbs of §1/§3.
2. **Conversational**: AT commands via `OUTPUT`/`INPUT` (dialing,
   init strings, hangup by `ATH0` or DTR-drop). This is where 100% of
   era modem behavior lives, and the script language reaches all of
   it — no modem-specific code beyond DTR/line state.
3. **Flow control**: XON/XOFF software flow primary (works with any
   era modem), hardware RTS/CTS optional when the peer supports it —
   `SET FLOW` switches both.

What is NOT built: Fax classes, modem AT register enumeration helpers,
or a phonebook (a phonebook is a `TAKE` file of `DIAL` lines — data,
not code).

## 6. Task integration

- Runs **takeover** (interactive CONNECT) or **detached** (office-shell
  registry flag `D`: a scripted login/poll cycle from cron-style
  scripts — the office-shell detach mode is the natural home for
  "call the BBS at 6 am and GET the price list").
- Arrival/departure notes: an IPC note to the shell and any listening
  office pid on transfer completion (office brief §7) — a running Calc
  refreshes its file list without polling.
- fd discipline: the comm UART is a DEVICE entry (`/dev/ser1`) like
  `/dev/con` — read/write through the fd layer like everything else;
  the applet never touches UART registers directly (kernel owns the
  vector; the applet sees a byte stream).
- Exit statuses: 0 clean, 1 line/protocol failure — make recipes
  (`kermit -y script.ksc` → `EXIT` propagation) compose with the build
  driver's status contract.

## 7. Ledger rules

- The escape character is checked **before** the remote-send path, on
  every keypress — a dropped escape locks the user inside CONNECT (the
  one unbounded-wait in the applet; the escape is its only exit).
- INPUT timeout must use the sleep queue, and CARRIED/byte-level
  tests go in the goldens first (the DIF axis-order lesson: each
  protocol's first test is a hand-built minimal session transcript).
- Protocol state machines are **tables, not code**: one row per state
  {on-SOH, on-EOT, on-NAK, on-timeout}; the YMODEM batch header parser
  reuses the XMODEM block engine (one block checksummer, three
  framings).
- Never write partial transfers to the final filename; complete then
  rename (§4) — the same atomicity rule as sheet saves.
- `RUN` inside scripts uses PROC_WAIT like make — a failing spawn is
  a failing script, with the toolchain-format diagnostic.

## 8. Build priorities

1. Comm plumbing: `/dev/ser1` device entry + GPIO line driver in the
   kernel, RX ring, IRQ hookup, loopback echo test (one wire, one
   scope point, the bring-up ladder's own style).
2. Terminal CONNECT: VT100-subset both-way filter, escape char,
   session log.
3. XMODEM checksum + `-CRC` against a host (the classic first
   transfer — smallest protocol, proves ring/timing/chunked writes).
4. Kermit send/receive, window 1, goldens vs host C-Kermit.
5. Script interpreter core: OUTPUT/INPUT/IF/SET/PAUSE + TAKE; the
   login-sequence golden.
6. YMODEM batch; clipboard grab; arrival notes.
7. Detached scripted cycles (office-shell `D` flag) + `RUN` spawning;
   the 6-am price-list capstone script.