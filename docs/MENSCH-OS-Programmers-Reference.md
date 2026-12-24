# CP/Mensch Programmer's Reference — writing a 65816 application

Audience: a programmer who wants to write an applet (`.x65`) that runs on
CP/Mensch. This document is the *implemented* contract: everything here is
backed by `src/kernel/kmain.asm`, `src/shell/sh.asm`, the applets in
`src/applets/`, and the canvas `docs/MENSCH-OS-Board-PCB.md` (§10d syscall
table, §15 COP frame, §16 errno, §17 task DP map, §19 startup contract —
section numbers refer to that document). Where the canvas and the code
disagree, the code wins and the canvas should be corrected (canvas §27).

## 1. What an application is

- A 65816 native-mode program, linked as a **flat binary at $020000**
  (`src/applets/applet.cfg`), wrapped as an **o65 `.x65` executable**
  (`tools/host/mko65.py`, canvas §10b `simple` mode), and stored on the SD
  card as **`/bin/<name>.x65`**. `tools/host/build.sh` builds assembly
  applets and the shell, and builds eligible `src/applets/*.c` applets
  with the native compiler, assembler, and linker in the target emulator.
  C applets listed in `SKIP_C_WIP` are included as source only.
- The kernel loads the image as one contiguous block into a task-RAM region
  and re-bases all PBR/DBR-relative references; the image always runs with
  **PBR = DBR = its image bank**. There is no bank switching and no shared
  code: each task gets its own copy (RFMEM children share one, refcounted).
- Execution starts at image offset 0 (the first instruction of segment
  CODE — no kernel trampoline; assembler applets enter directly, canvas
  §19 D3). End with **PROC_EXIT**; the kernel's exit sweep closes fds and
  frees the region, so nothing leaks.

## 2. Entry state (the ABI the kernel guarantees)

| Item | Value at entry |
| --- | --- |
| P | native mode, M/X = 16-bit (`rep #$30` is idempotent — do it anyway) |
| D | the task's own DP page (one 256 B page from the bank-0 pool $2000-$3FFF) |
| DBR = PBR | the image bank (image linked at $020000, runs at its region bank) |
| S | top of the task's $200 stack slice, holding an RTI frame |
| A / X / Y | A = 0, X = argv pointer-table offset (DP-relative), Y = argc |
| DP $10 / $12 | persistent argc / argv copies (canonical — re-readable any time) |
| fd 0 / 1 / 2 | pre-bound to `/dev/con` (stdin/stdout/stderr); fds 3-15 = $FF closed |
| bss | zeroed by the kernel at load |

DP-relative data lives in bank 0 (the DP pool); image data (segment DATA)
lives in the image bank. Addressing conventions that work (see the header
comment of `src/shell/sh.asm`):

- image-bank cells/buffers: `sym & $ffff` — abs/abs,X/abs,Y are all
  DBR-relative. Indexed image-bank buffers may use ,x or ,y.
- DP cells: plain `dp` or `dp,X` only — **the 65816 has no dp,Y opcode**.
- dereferencing a 16-bit image-bank pointer: copy it to a DP cell (e.g.
  `PTR`), then `lda (PTR),y` (dpIndY).
- byte loops under `sep #$20`; 16-bit cell math under `rep #$30`. Pin the
  mode explicitly in leaf routines called from both widths — ca65 `.smart`
  assembles immediates per the *static* mode (ledger D8).

C pointers use the same word-sized representation across calls. Image
pointers are DBR offsets below `$C000`. A pointer produced from a task
stack address (`$4000`–`$7FFF`) has bit 15 set (`$C000`–`$FFFF`);
generated C dereferences clear that bit and access bank 0. The cc816
`_sread`/`_swrite` wrappers also decode the tag and run the COP with DBR 0
for stack buffers. Other handwritten assembly receiving a C pointer must
perform the same tag check or explicitly restrict its contract to image
pointers. `ld816` rejects C images larger than `$C000` bytes so the two
ranges cannot alias.

## 3. The COP syscall mechanism (canvas §15)

One instruction: **`cop #sig`** where `sig` is the even syscall number.

- Arguments in **A / X / Y** (16-bit). Results: **A** (and Y for some
  calls), plus the **C flag**: C = 1 = error.
- On error, **errno** (one byte) is written to the caller's DP cell **$00**.
  On success errno is *not* cleared — always test C first (canvas §16).
- Odd signatures and unassigned numbers return C=1, errno=ENOSYS (40) by
  definition (parity check in dispatch).
- Syscalls are atomic w.r.t. the caller; blocking calls (WAIT, SLEEP,
  blocking read/write on pipes/console) reschedule — never busy-wait.
- Kernel handlers run with DBR=0 and D=$0200 internally; your DBR/D are
  restored bit-exact on return. **Never return from a COP with DBR/D
  changed** — they are part of your context.

Minimal example (from `src/applets/hello.asm`):

```asm
        .setcpu "65816"
        .p816
        .smart  on
        .segment "CODE"
start:  rep #$30
        lda #1                  ; fd 1 = stdout
        ldx #(msg & $ffff)      ; DBR-off buffer
        ldy #19
        cop #$42                ; IO_WRITE (sig 66)
        lda #0
        cop #$04                ; PROC_EXIT (sig 4), status 0
msg:    .byte "HELLO FROM APPLET",13,10
```

Build + install: put the source in `src/applets/myapp.asm`, run
`./rebuild.sh` — it becomes `/bin/myapp.x65` on the SD image; the shell
runs it as `myapp`.

## 4. Syscall reference (canvas §10d; implemented in kmain.asm KJTAB)

Signatures are the COP signature bytes (even numbers).

### PROC — process control

| sig | Call | Args (A/X/Y) | Returns | Notes |
| --- | --- | --- | --- | --- |
| 0 | PROC_NEW | A = name (DBR-off), X = argv table (DBR-off), Y = argc | A = child pid; C=1 ENOENT/ENOMEM/ENOMEM/E2BIG | name is a **bare word**: the kernel opens `/bin/<name>.x65` |
| 2 | PROC_WAIT | A = pid (0 = any child) | A = reaped pid, Y = exit status; ECHILD if none | blocks until a child dies |
| 4 | PROC_EXIT | A = exit status | never returns | closes fds, frees region |
| 6 | PROC_YIELD | — | — | cooperative reschedule |
| 8 | PROC_SLEEP | A = ticks (10 ms each; 0 = yield) | A = ticks remaining | may wake early on a note |
| 10 | PROC_RFORK | Y = flags | parent: A = child pid; child: A = 0 | RFMEM shares image, RFCFDG closes fds, RFNOWAIT |
| 12 | PROC_GETPID | — | A = pid, Y = ppid | |

argv for PROC_NEW: a table of u16 **DP-relative** offsets (from the caller's
D) to NUL-terminated strings in the caller's DP; X = table offset (DBR-off),
Y = argc. The kernel copies strings + table into the child DP (strings at
$70.., table at $E0..; child argv cells are DP-relative, see canvas §19 D2 /
ledger D18).

### IPC

| sig | Call | Args | Returns |
| --- | --- | --- | --- |
| 20 | IPC_RENDZ | A = tag, X = value | blocks until a peer rendezvous with the same tag; A = peer value, Y = peer pid |
| 22 | IPC_NOTE | A = target pid, X = note value | C=0 delivered, C=1 ESRCH; target's DP $0E/$14 get pending/value |

### MEM (canvas §10e — kernel allocates regions, the app manages bytes)

| sig | Call | Args | Returns |
| --- | --- | --- | --- |
| 40 | MEM_SBRK | A = banks (0 = query) | A/T1 = allocated base bank, Y/T0 = offset 0; C=1 ENOMEM. Request the full far demand in one call; extension is best-effort |
| 42 | MEM_SHRINK | A = trailing banks to release | C=0 |
| 44 | MEM_INFO | X = buffer (DBR-off) | region/bitmap summary copied to buffer (powers `mem`/`ps`) |
| 50 | MEM_SBRKB | A = bytes (0 = query) | Y/T0 = pre-growth near break, or current break for a query; C=1 ENOMEM. T1 is not a bank |
| 52 | MEM_SHRINKB | A = bytes to release | C=0; clamps the near break at image end |

### IO — everything is a file (canvas §10a OFT)

| sig | Call | Args (A/X/Y) | Returns | Notes |
| --- | --- | --- | --- | --- |
| 60 | IO_OPEN | X = path (DBR-off), A = flags | A = fd (lowest free), C=1 errno | flags below |
| 62 | IO_CLOSE | A = fd | C=0 / EBADF | last close of a pipe end = peer-closed event |
| 64 | IO_READ | A = fd, X = buf (DBR-off), Y = len | A = bytes read (0 = EOF) | blocks on empty pipe/console |
| 66 | IO_WRITE | A = fd, X = buf, Y = len | A = bytes written | blocks on full pipe |
| 68 | IO_SEEK | A = fd, X:Y = u32 absolute offset | C=0 / ESPIPE | position is set absolutely (no whence); ESPIPE on pipes/devices |
| 70 | IO_CTL | A = fd, Y = command | per command | commands below |
| 72 | IO_DUP | A = fd, X = target fd or $FF | A = new fd | $FF = lowest free; explicit target = dup2 semantics; same-entry target = no-op |
| 74 | IO_PIPE | — | A = read fd, Y = write fd | one PIPE OFT entry, refcount 2 |
| 76 | IO_CHDIR | X = path (DBR-off) | C=0 / ENOENT/ENOTDIR | changes *this task's* cwd only (canvas §10 P_CWD) |
| 78 | IO_GETWD | X = buffer (DBR-off, 127 B) | A = cwd inode, path copied to buffer | |

Open flags (`kmain.asm`): `O_RDONLY=$0001`, `O_WRONLY=$0002`, `O_RDWR=$0004`,
`O_CREAT=$0100`, `O_TRUNC=$0200`, `O_APPEND=$0400`. O_TRUNC is honored at
open (ledger D20); O_APPEND is emulated by seek-to-end.

IO_CTL commands (Y), path args passed as a DBR-off pointer in **DP $02**:

| cmd | Name | Effect |
| --- | --- | --- |
| 1 | GETDEV | A = device/inode id of the open entry |
| 2 | REWINDDIR | reset directory position to 0 |
| 3 | READDIR | next 32 B dirent copied to **DP $08**; A = ino, A=0 at end. Dirent: `len(1), type(1), ino(2), name[28]` |
| 4 | UNLINK | path at DP $02 |
| 5 | MKDIR | path at DP $02 |
| 6 | RMDIR | path at DP $02 (via unlink on empty dir) |

Devices (canvas §10j, open as `/dev/<name>`): `con`, `con1`, `sd0` (512 B
blocks; position = block #), `rtc` (read = wall-clock timestamp — the
supported way to read time), `nul`, `zero`, `joy0`, `joy1`.

### fd model (canvas §10a/§17)

- fds 0-15 are indices into cells **DP+$40 + 2*fd** (u16 OFT index,
  $FF = closed). fd 0/1/2 start bound to `con`.
- `dup`/fork-inherited fds share one OFT entry — **file position is
  shared**; separate `open`s get independent positions.
- Max 16 fds per process (EMFILE), 64 OFT entries system-wide (ENFILE).

## 5. Data structures the kernel exposes

**Per-task direct page** (canvas §17 — offsets from D):

| Offset | Contents |
| --- | --- |
| $00 | errno (written only on C=1) |
| $01 | flags (bit 0 = stdin nonblocking) |
| $02-$07 | T0-T2 kernel transfer cells (IO_CTL path ptr, READDIR scratch) |
| $08-$0B | T3 pair + READDIR dirent (32 B lands at $08) |
| $0C/$0D | pid / ppid |
| $0E/$14 | note pending / note value |
| $10/$12 | argc / argv (persistent) |
| $20-$3F | user area A (libc scratch) |
| $40-$5F | fd table, 16 × u16, $FF = closed |
| $60-$FF | user area B (fast storage) |

**Filesystem (canvas §10g, hd6fs v3):** 512 B blocks; superblock sector 1;
64 B inodes (type u16, nlink u16, size u32, three direct u32 ptrs, one
indirect); directories are files of 32 B dirents; 4 KB (8-block) chunk
allocation from the bitmap. Paths are ≤ 127 bytes, lowercase 8-char names,
tree rooted at `/` (canvas §10k): `/bin` = executables, `/etc/rc.cmd` boot
script, `/dev` synthesized, `/tmp` scratch, `/home` user files. Shell starts
in `/home`.

**Files larger than RAM (canvas §10l):** the kernel needs nothing new —
IO_SEEK + IO_READ give random access into multi-GB files through the block
cache. Pattern: keep one fixed buffer as a sliding window; on each access
check "is my offset inside the window?", else seek+reload. See
`src/applets/cat.asm` for the 512 B-chunk loop.

## 6. Errno values (canvas §16 — classic numbers)

EPERM 1, ENOENT 2, ESRCH 3, EIO 5, E2BIG 7, ENOEXEC 8, EBADF 9, ECHILD 10,
EAGAIN 11, ENOMEM 12, EACCES 13, EEXIST 17, ENODEV 19, ENOTDIR 20, EISDIR 21,
EINVAL 22, ENFILE 23, EMFILE 24, ENOSPC 28, ESPIPE 29, EROFS 30, EPIPE 32,
ENAMETOOLONG 36, ENOSYS 40. The shell prints `PROG: message (errno)`
(canvas §13a).

## 7. Rules and pitfalls (learned in the ledger — read before coding)

1. **DBR discipline:** image code runs with DBR = image bank; kernel
   handlers save/restore it. Never leave a COP/IRQ path with DBR pointing
   at the wrong bank (ledger D19).
2. **M/X discipline:** pin `sep`/`rep` in any routine that touches byte
   cells or is called from both widths. 16-bit stores to packed adjacent
   DP cells spill into the next cell (K_TMP5→K_CDBR class, ledger D19);
   16-bit loads from byte tables span two entries (bitmap/bitmask class,
   ledger D20). Pin `sep #$30` (both M and XF), not just `sep #$20`, when a
   `stx` is involved.
3. **Blocking is normal:** IO_READ on an empty pipe/console and PROC_WAIT
   block — design around it, never poll in a tight loop.
4. **Exit via PROC_EXIT** with the status in A; `main` returning in a C
   image goes through crt0 → PROC_EXIT (canvas §19 D4).
5. **Console output:** write fd 1, CRLF line endings (`13,10`), VT100
   escapes are understood by `/dev/con`.
6. Stack is a $200 slice in bank 0 — keep recursion and locals small
   (canvas §19 D6: no stack canary by design).
7. Test on the emulator first: `./rebuild.sh` runs the golden console tests;
   `emu/mensch.js` can drive scripted sessions (see `tests/t02shell.js`).

## 8. Checklist for a new applet

1. `src/applets/myapp.asm`, `.setcpu "65816"`, segments CODE/DATA.
2. Entry: `rep #$30`; read argc/argv from DP $10/$12 or X/Y; fds 0-2 ready.
3. Do work via COP calls; write errors as `name: message (errno)` to fd 2.
4. `cop #4` (PROC_EXIT) with status in A.
5. `./rebuild.sh` green; add a scripted session to `tests/` if it becomes a
   `/bin` tool (canvas §26c: golden output committed, byte-exact pass).
