# CPMENSCH(2) - System Calls Manual

## NAME
`cpmensch` — cpmensch 65816 kernel entry conventions, `COP` system calls, and C syscall library

## SYNOPSIS
```asm
        .setcpu "65816"
        .p816
        .include "syscalls.inc"
```

```c
#include "syscalls.h"
#include "errno.h"
#include "fcntl.h"
```

### System Call Identifiers (`COP`)
| Group | Name | Signature |
| --- | --- | --- |
| Process | `PROC_NEW` | `0` |
| Process | `PROC_WAIT` | `2` |
| Process | `PROC_EXIT` | `4` |
| Process | `PROC_YIELD` | `6` |
| Process | `PROC_SLEEP` | `8` |
| Process | `PROC_RFORK` | `10` |
| Process | `PROC_GETPID` | `12` |
| IPC | `IPC_RENDZ` | `20` |
| IPC | `IPC_NOTE` | `22` |
| Memory | `MEM_SBRK` | `40` |
| Memory | `MEM_SHRINK` | `42` |
| Memory | `MEM_INFO` | `44` |
| Memory | `PROC_STAT` | `48` |
| Memory | `MEM_SBRKB` | `50` |
| Memory | `MEM_SHRINKB` | `52` |
| Memory | `MEM_FREAD` | `54` |
| Memory | `MEM_FWRITE` | `56` |
| I/O | `IO_OPEN` | `60` |
| I/O | `IO_CLOSE` | `62` |
| I/O | `IO_READ` | `64` |
| I/O | `IO_WRITE` | `66` |
| I/O | `IO_SEEK` | `68` |
| I/O | `IO_CTL` | `70` |
| I/O | `IO_DUP` | `72` |
| I/O | `IO_PIPE` | `74` |
| I/O | `IO_CHDIR` | `76` |
| I/O | `IO_GETWD` | `78` |

Odd signatures and unimplemented even slots dispatch to `kop_enosys` and return `ENOSYS` (`40`).

### Flags

#### Open Flags (`fcntl.h` / `kmain.asm`)
| Kernel Name | `fcntl.h` Name | Value | Meaning |
| --- | --- | --- | --- |
| `O_RDONLY` | `O_READ` | `$0001` (`1`) | Open for reading |
| `O_WRONLY` | `O_WRITE` | `$0002` (`2`) | Open for writing |
| `O_RDWR` | `O_RW` | `$0004` (`4`) | Open for reading and writing |
| `O_CREAT` | `O_CREATE` | `$0100` (`256`) | Create file if it does not exist |
| `O_TRUNC` | `O_TRUNC` | `$0200` (`512`) | Truncate existing file when opened for writing |
| `O_APPEND` | — | `$0400` (`1024`) | Defined in kernel header (append) |
| `O_NONBLOCK` | — | `$0800` (`2048`) | Defined in kernel header (nonblocking) |

#### `PROC_RFORK` Flags
| Name | Value | Meaning |
| --- | --- | --- |
| `RFMEM` | `$0001` (`1`) | Share parent's 64 KB memory region instead of copying |
| `RFCFDG` | `$0002` (`2`) | Close all inherited file descriptors in the child |
| `RFNOWAIT` | `$0004` (`4`) | Detach child (`ppid = 0`); slot freed immediately on exit |

#### `IO_CTL` Commands
| Cmd | Name | Meaning |
| --- | --- | --- |
| `1` | `GETDEV` | Return device ID (`O_INO`) for open descriptor |
| `2` | `REWINDDIR` | Reset directory/file offset to `0` |
| `3` | `READDIR` | Read next 32-byte dirent into caller DP `$08..$27` |
| `4` | `UNLINK` | Unlink file path given by caller DP `$02` |
| `5` | `MKDIR` | Create directory path given by caller DP `$02` |
| `6` | `RMDIR` | Remove empty directory path given by caller DP `$02` |
| `10` | `GETSTAT` | Copy 12-byte inode metadata to caller DP `$08..$13` |
| `11` | `DSTRACE_OFF` | Disable kernel heap trace (`K_TRACE = 0`, reset `K_TCOUNT`) |
| `12` | `DSTRACE1` | Set kernel heap trace level to `1` |
| `13` | `DSTRACE2` | Set kernel heap trace level to `2` |
| `14` | `SETMTIME` | Set the open file's inode mtime to the current RTC value |

---

## DESCRIPTION

### Process Entry Conventions
When a cpmensch `.o65` binary begins execution, the kernel passes initial process context in the 65816 CPU registers and standard file descriptors:

* **CPU Mode:** Executing in 16-bit native mode (`MX = %00`, `P = $00`).
* **Registers at Entry:**
  * `A` = `0`
  * `X` = Direct Page (DP) offset pointing to the `argv` pointer table (`$00E0`).
  * `Y` = `argc` (total count of command-line arguments).
  * `DP` = Base direct page location for the process (`DP_POOL + slot * $100`).
  * `DBR` = `PBR` = Process 64 KB image bank.
* **Standard File Descriptors:**
  * `0` — Standard input (`stdin`, pre-bound to `/dev/con` at boot)
  * `1` — Standard output (`stdout`, pre-bound to `/dev/con` at boot)
  * `2` — Standard error (`stderr`, pre-bound to `/dev/con` at boot)

### Caller Direct Page Layout
| DP Offset | Size | Purpose |
| --- | --- | --- |
| `$00` | 1 B | `errno` written by kernel on `C = 1` return |
| `$01` | 1 B | Flags: bit `0` = stdin nonblocking, bit `1` = stdout nonblocking |
| `$02` | 2 B | `T0` (also path pointer for `IO_CTL` `UNLINK`/`MKDIR`/`RMDIR`) |
| `$04` | 2 B | `T1` (returned bank for `MEM_SBRK`, `0` for `MEM_SBRKB`) |
| `$08..$27` | 32 B | `READDIR` dirent output / `GETSTAT` 12-byte metadata output |
| `$0C` | 1 B | `pid` (low byte) |
| `$0D` | 1 B | `ppid` (low byte) |
| `$0E` | 1 B | `note-pending` flag (set to `1` by `IPC_NOTE`) |
| `$10` | 1 B | `argc` |
| `$12` | 2 B | `argv` table offset (`$00E0`) |
| `$14` | 1 B | Pending note value (set by `IPC_NOTE`) |
| `$40..$5F` | 32 B | Per-process fd table (16 entries × 2 B; `$00FF` = closed) |
| `$60` | up to 128 B | Current working directory path string |
| `$70..$DF` | 112 B | Packed `argv` NUL-terminated strings |
| `$E0..$FF` | 32 B | `argv` pointer table (u16 DP offsets) |

### System Call Interface (`COP`)
All kernel routines are invoked using the 65816 `cop #SIG` instruction in 16-bit register mode (`rep #$30`). On return, Carry clear (`C = 0`) indicates success and Carry set (`C = 1`) indicates an error with the error code stored in caller DP `$00` (`errno`).

The kernel executes `COP` handlers with `DBR = 0` and `D = KDP ($0200)`, saving and restoring the caller's `DBR` and `DP` across the call.

### C Wrapper Library (`/lib/syscall.a65` and `/lib/syscallfar.a65`)
C programs call the kernel through the `__s*` wrappers in `src/libc/sysio.asm`,
`syspath.asm`, `sysdir.asm`, `sysproc.asm` (plus `string.asm` for `_strlen`),
archived as `/lib/syscall.a65`. Each wrapper reads its word arguments from the
stack (`lda N,s`), passes them to the `cop` in registers/DP, and returns the
result in `A`.

* **Near build (default):** `cpp -x asm -I /include` + `asm816`; wrappers use
  `jsr`/`rts` and read arguments at their JSR-frame offsets.
* **Far-call build (`-F` images):** the same sources preprocessed with
  `cpp -D__FAR_CALLS` produce `/lib/syscallfar.a65`. `src/include/farcalls.inc`
  (D212) maps every macro to the far form: `FRET` becomes `rtl`, `FFAR` emits
  `.farcalls` (o65 mode bit 10, so `ld816` rejects mixed images), and the
  `SA3`/`SA5`/`SA7`/`SA8`/`SA131` offset macros shift each stack-argument read
  up by one byte. `JSL` pushes a 3-byte return (`pcl,pch,pbr`) where `JSR`
  pushes 2, so only the extra `pbr` byte moves the arguments; stack allocs,
  boundary bytes and S-relative pointer arithmetic are unaffected and need no
  prologue. Far objects are the same size as near objects.
* A `-F` image links `crt0` built with `cpp -D__FAR_CALLS` (it then calls
  `_main` via `jsl`), its `cc816 -F` objects, and `/lib/syscallfar.a65`;
  `ld816` refuses to mix far-call and near-call objects in one image.
  **D213:** the link must be position-fixed multi-bank (`ld816 @N ...`);
  far-tagged single-bank links are rejected because `JSL` encodes absolute
  target banks while single-bank images are runtime-relocated.
* Multi-bank `-F` images keep each module's DATA in its own bank: modules with
  static data (crt0, `string.asm`) must share the entry bank (DBR at entry =
  entry bank), while the data-less syscall wrappers may live in other banks.

---

## KERNEL `COP` REFERENCE

### Process Calls

* **`PROC_NEW` (0)**
  * **In:** `A` = path/name pointer (DBR-relative; leading `/` uses `<name>.x65`, otherwise `/bin/<name>.x65`), `X` = DP offset of `argv` pointer table, `Y` = `argc`.
  * **Out:** `C = 0`, `A` = child PID.
  * **Errors:** `ENOENT`, `ENOEXEC`, `EAGAIN`, `ENOMEM`, `EIO`.

* **`PROC_WAIT` (2)**
  * **In:** `A` = target child `pid` (`0` = any child). Blocks until a matching child exits.
  * **Out:** `C = 0`, `A` = reaped child PID, `Y` = child exit status.
  * **Errors:** `ECHILD` (no matching live or dead child).

* **`PROC_EXIT` (4)**
  * **In:** `A` = exit status.
  * **Out:** Does not return. Frees far heap banks, image region, open fd references, and DP page; wakes parent if waiting in `PROC_WAIT`. If `ppid == 0` (`RFNOWAIT`), immediately frees the PCB slot.

* **`PROC_YIELD` (6)**
  * **In:** None.
  * **Out:** Resets quantum to `QUANTUM_TICKS` (5) and moves task to the tail of the ready queue.

* **`PROC_SLEEP` (8)**
  * **In:** `A` = ticks to sleep (`0` acts as `PROC_YIELD`; clamped to `$7FFF`).
  * **Out:** `C = 0`, `A` = `0` on wake (full sleep or early `IPC_NOTE`).

* **`PROC_RFORK` (10)**
  * **In:** `Y` = flags (`RFMEM | RFCFDG | RFNOWAIT`; bits outside `$0007` are rejected).
  * **Out:** `C = 0`; parent receives `A` = child PID, child receives `A` = `0`, `Y` = `0`.
  * **Errors:** `EINVAL` (invalid flags), `EAGAIN` (no free slot or 64 KB region).

* **`PROC_GETPID` (12)**
  * **In:** None.
  * **Out:** `C = 0`, `A` = current PID, `Y` = parent PID (`ppid`).

### IPC Calls

* **`IPC_RENDZ` (20)**
  * **In:** `A` = rendezvous tag, `X` = value to send. Blocks until another task calls `IPC_RENDZ` with the same tag.
  * **Out:** `C = 0`, `A` = peer's value, `Y` = peer's PID.

* **`IPC_NOTE` (22)**
  * **In:** `A` = target `pid`, `X` = note value.
  * **Out:** `C = 0`. Sets target DP `$0E = 1` and DP `$14 = value`. If the target is in `S_WAIT`, wakes it with `A = 0`, `Y = 0`, `C = 0`.
  * **Errors:** `ESRCH` (PID not found).

### Memory & Process Info Calls

* **`MEM_SBRK` (40)**
  * **In:** `A` = number of contiguous 64 KB far banks to allocate (`0` = query current end bank).
  * **Out:** `C = 0`, `A` = `T1` (DP `$04`) = allocated/end bank, `Y` = `T0` (DP `$02`) = `0`.
  * **Errors:** `ENOMEM` (request `>= 16` or no contiguous run available in banks `1..14`). Prints diagnostic run stats to UART0 on failure.

* **`MEM_SHRINK` (42)**
  * **In:** `A` = number of far banks to release from the top of the task's far heap (`0` = no-op).
  * **Out:** `C = 0`.

* **`MEM_FREAD` (54)** / **`MEM_FWRITE` (56)** (D205)
  * **In:** `A` = byte offset within the task's far heap, `X` = image-bank
    (DBR-relative) buffer address, `Y` = length in bytes.
  * **Out:** `C = 0`; `A`/`X`/`Y` preserved. `MEM_FREAD` copies far heap ->
    image bank, `MEM_FWRITE` copies image bank -> far heap.
  * **Descriptor (24-bit):** far address = `P_FBASE << 16 | A` (bank +
    16-bit offset, never a bit-15 tagged pointer); heap length = `P_FLEN`
    64 KiB banks, allocated with `MEM_SBRK` and freed at process exit
    (`exit_sweep`). This bank+offset/length form is unchanged by the
    Phase 4 JSL/far-pointer migration.
  * **Errors:** `ENOMEM` (no far heap allocated), `EINVAL` (offset +
    length beyond the heap).

* **`MEM_INFO` (44)**
  * **In:** `X` = bank-0 buffer pointer (14 bytes).
  * **Out:** `C = 0`. Writes 7 `u16` fields:
    * `+0`: slots used
    * `+2`: slots free (`32 - used`)
    * `+4`: free 1 KB region blocks (`MEMBIT` `0..1007`)
    * `+6`: next PID
    * `+8`: kernel ticks (`K_TICKS`)
    * `+10`: caller region base (`P_RBASE`, 1 KB blocks)
    * `+12`: caller region length (`P_RLEN`, 1 KB blocks)

* **`PROC_STAT` (48)**
  * **In:** `A` = slot index (`0..31`), `X` = bank-0 buffer pointer (16 bytes).
  * **Out:** `C = 0`, `A` = slot state (`0` = free). Writes:
    * `+0`: state (`u16`)
    * `+2`: `pid` (`u16`)
    * `+4`: `ppid` (`u16`)
    * `+6..+13`: task name (8 bytes)
  * **Errors:** `ENOENT` (`slot >= 32`).

* **`MEM_SBRKB` (50)**
  * **In:** `A` = byte increment for near break (`0` = query current `P_NBREAK`).
  * **Out:** `C = 0`, `Y` = `T0` (DP `$02`) = previous near break, `T1` (DP `$04`) = `0`.
  * **Errors:** `ENOMEM` (addition overflows 16-bit range or reaches `$FFFF`).

* **`MEM_SHRINKB` (52)**
  * **In:** `A` = bytes to subtract from near break (`0` = no-op). Clamped at `P_IMGEND`.
  * **Out:** `C = 0`.

### File & Descriptor I/O Calls

* **`IO_OPEN` (60)**
  * **In:** `A` = open flags, `X` = pathname (DBR-relative NUL-terminated, `< 128` B). Supports `/dev/con`, `/dev/nul`, `/dev/sd0`, `/dev/rtc`, and `hd6fs v3` paths.
  * **Out:** `C = 0`, `A` = file descriptor (`0..15`).
  * **Errors:** `ENAMETOOLONG`, `ENOENT`, `ENOTDIR`, `EISDIR`, `EEXIST`, `ENFILE`, `EMFILE`.

* **`IO_CLOSE` (62)**
  * **In:** `A` = `fd`.
  * **Out:** `C = 0`. Decrements OFT reference count; if a pipe endpoint reaches 0, wakes blocked readers/writers and releases the pipe slot when both ends are closed.
  * **Errors:** `EBADF`.

* **`IO_READ` (64)**
  * **In:** `A` = `fd`, `X` = buffer address (DBR-relative), `Y` = max byte count.
  * **Out:** `C = 0`, `A` = bytes read (`0` = EOF).
  * **Errors:** `EBADF`, `EISDIR`, `EAGAIN` (nonblocking empty con/pipe), `EIO`, `EINVAL`.

* **`IO_WRITE` (66)**
  * **In:** `A` = `fd`, `X` = buffer address (DBR-relative), `Y` = byte count.
  * **Out:** `C = 0`, `A` = bytes written.
  * **Errors:** `EBADF`, `EISDIR`, `ENOENT` (unlinked file inode), `EAGAIN` (nonblocking full pipe), `EIO`, `EINVAL`.

* **`IO_SEEK` (68)**
  * **In:** `A` = `fd`, `X` = offset low `u16`, `Y` = offset high `u16`.
  * **Out:** `C = 0`. Sets absolute 32-bit `O_POS` on files and directories.
  * **Errors:** `EBADF`, `ESPIPE` (device or pipe).

* **`IO_CTL` (70)**
  * **In:** `A` = `fd`, `Y` = command (`1..6`, `10..14`). Path commands (`4`..`6`) read DBR-relative path pointer from caller DP `$02`.
  * **Out:** `C = 0`, command-specific result in `A` (`GETDEV`: dev ID; `READDIR`: entry inode or `0` at EOF; `GETSTAT`: inode).
  * **Errors:** `EBADF`, `ENOTDIR`, `EISDIR`, `ENOTEMPTY`, `ENOENT`, `EEXIST`, `ENAMETOOLONG`, `ENOSYS`.

* **`IO_DUP` (72)**
  * **In:** `A` = source `fd`, `X` = target `fd` (`$00FF` = lowest free descriptor). Closes target first if already open.
  * **Out:** `C = 0`, `A` = new descriptor.
  * **Errors:** `EBADF`, `EINVAL` (`target >= 16`), `EMFILE`.

* **`IO_PIPE` (74)**
  * **In:** None.
  * **Out:** `C = 0`, `A` = read `fd`, `Y` = write `fd`. Allocates one of 4 kernel 256-byte ring pipes.
  * **Errors:** `ENFILE`, `EMFILE`.

* **`IO_CHDIR` (76)**
  * **In:** `X` = pathname (DBR-relative, `< 128` B).
  * **Out:** `C = 0`. Updates `P_CWD` and copies path string into caller DP `$60`.
  * **Errors:** `ENAMETOOLONG`, `ENOENT`, `ENOTDIR`.

* **`IO_GETWD` (78)**
  * **In:** `X` = buffer pointer (DBR-relative, ≥ 128 B).
  * **Out:** `C = 0`, `A` = current working directory inode; copies NUL-terminated path from caller DP `$60`.

---

## C SYSCALL LIBRARY (`/lib/syscall.a65`)

```sh
cc816 < tool.c > /tmp/tool.s
asm816 < /tmp/tool.s > /tmp/tool.o65
asm816 < /src/libc_crt0.asm > /tmp/crt0.o65
ld816 /tmp/crt0.o65 /tmp/tool.o65 /lib/syscall.a65 > /tmp/tool.x65
```

With the C preprocessor (`cpp`), include `syscalls.h` (plus `fcntl.h` / `errno.h` as needed). Integer arguments and return values are 16-bit. Except `_sexit`, `_syield`, `_ssleep`, and `_serrno`, wrappers return `-1` (`$ffff`) on failure; `_serrno()` returns the kernel errno from DP `$00`.

| C function | Parameters & types | Return value & semantics |
| --- | --- | --- |
| `_sopen(path)` | `char *path` (≤ 128 B) | File descriptor `fd`, or `-1` |
| `_sopenf(path, flags)` | `char *path`, `int flags` | File descriptor `fd`, or `-1` |
| `_sclose(fd)` | `int fd` | `0` on success, `-1` on error |
| `_sread(fd, buf, len)` | `int fd`, `char *buf` (image bank or tagged stack `>= $c000`), `int len` | Bytes read (`0` at EOF), or `-1` |
| `_swrite(fd, buf, len)` | `int fd`, `char *buf` (image bank or tagged stack `>= $c000`), `int len` | Bytes written (may be short), or `-1` |
| `_sseek(fd, low, high)` | `int fd`, `int low`, `int high` (absolute `u32` offset) | `0` on success, `-1` on error |
| `_sdup(fd, target)` | `int fd`, `int target` (`255` = lowest free) | New descriptor, or `-1` |
| `_spipe(fds)` | `int *fds` (2-word `[read_fd, write_fd]`) | `0` on success, `-1` on error |
| `_snonblock(flags)` | `int flags` (bit `1` = stdin, bit `2` = stdout) | Previous 2-bit flags from DP `$01` |
| `_sctl(fd, cmd)` | `int fd`, `int cmd` (`1` = getdev, `2` = rewinddir) | Control result, or `-1` |
| `_sreaddir(fd, entry)` | `int fd`, `char *entry` (32-byte buffer) | Inode (`> 0`), `0` at EOF, or `-1` |
| `_sstat(fd, buf)` | `int fd`, `char *buf` (12-byte buffer) | Inode number, or `-1` |
| `_sgetwd(buf)` | `char *buf` (≥ 128 bytes) | Working directory inode, or `-1` |
| `_schdir(path)` | `char *path` (≤ 128 B) | `0` on success, `-1` on error |
| `_sunlink(path)` | `char *path` (≤ 128 B) | `0` on success, `-1` on error |
| `_smkdir(path)` | `char *path` (≤ 128 B) | `0` on success, `-1` on error |
| `_srmdir(path)` | `char *path` (≤ 128 B) | `0` on success, `-1` on error |
| `_sspawn(name)` | `char *name` (≤ 128 B; no args) | Child PID, or `-1` |
| `_sspawnv(name, argv, argc)` | `char *name`, `char **argv` (≤ 16 ptrs), `int argc` (≤ 16) | Child PID, or `-1` |
| `_swait(pid, status)` | `int pid` (`0` = any), `int *status` (optional, or `0`) | Reaped PID, or `-1` |
| `_sgetpid()` | None | Current PID, or `-1` |
| `_syield()` | None | `0` (preserves `DBR`) |
| `_ssleep(ticks)` | `int ticks` | `0` (preserves `DBR`) |
| `_sexit(status)` | `int status` | Does not return |
| `_serrno()` | None | Current errno byte from DP `$00` |

### Data Structures
* **Directory entry (`_sreaddir` — 32 bytes):** `length` (1 B), `type` (1 B), `inode` (2 B), `name` (28 B).
* **Metadata (`_sstat` — 12 bytes):** `type` (`u16`: `1` = file, `2` = directory), `nlink` (`u8`), `flags` (`u8`), `size_lo` (`u16`), `size_hi` (`u16`), `mtime_lo` (`u16`), `mtime_hi` (`u16`).
* **Pipe pair (`_spipe` — 4 bytes):** `[read_fd, write_fd]`.

## SEE ALSO
`errno(2)`, `head(1)`, `strings(1)`, `cat(1)`