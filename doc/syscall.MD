# CPMENSCH(2) - System Calls Manual

## NAME
`cpmensch` — introduction to cpmensch 65816 kernel entry conventions and core system calls

## SYNOPSIS
```asm
        .setcpu "65816"
        .p816

; System Call Identifiers (COP)
PROC_NEW    = 0
PROC_WAIT   = 2
PROC_EXIT   = 4
PROC_YIELD  = 6
PROC_SLEEP  = 8
PROC_GETPID = 12
IO_OPEN     = 60
IO_CLOSE    = 62
IO_READ     = 64
IO_WRITE    = 66
IO_SEEK     = 68
IO_CTL      = 70
IO_DUP      = 72
IO_PIPE     = 74
IO_CHDIR    = 76
IO_GETWD    = 78

; Flags
O_RDONLY    = $0001
```

## DESCRIPTION

### Process Entry Conventions
When a cpmensch binary execution begins, the kernel passes initial process context in the 65816 CPU registers and standard file descriptors:

* **CPU Mode:** Executing in 16-bit index/accumulator mode (`native mode`, `MX = %00`).
* **Registers at Entry:**
  * `A` = `0`
  * `X` = Direct Page (DP) offset pointing to the `argv` pointer array.
  * `Y` = `argc` (total count of command-line arguments).
  * `DP` = Base direct page location for the process.
  * `DBR` = Data Bank Register set to process data bank.
* **Standard File Descriptors:**
  * `0` — Standard input (`stdin`)
  * `1` — Standard output (`stdout`)
  * `2` — Standard error (`stderr`)

---

### System Call Interface (`COP`)
All cpmensch kernel routines are invoked using the 65816 `cop` instruction with 16-bit register widths (`rep #$30`) expected unless otherwise documented. On return, Carry clear (`C = 0`) indicates success and Carry set (`C = 1`) indicates an error.

Note on `cc816` stack frame argument offsets: in the wrappers below, `3,s` is the first (rightmost) C argument pushed on the stack, `5,s` is the second, and `7,s` is the third (accounting for the 2-byte return address at `1,s..2,s`).

---

## SYSTEM CALLS

### C syscall library

The disk image provides `/lib/syscall.a65`, an indexed library of cc816-callable wrappers. Assemble `crt0` separately and link it first:

```sh
cc816 < tool.c > /tmp/tool.s
asm816 < /tmp/tool.s > /tmp/tool.o65
asm816 < /src/libc_crt0.asm > /tmp/crt0.o65
ld816 /tmp/crt0.o65 /tmp/tool.o65 /lib/syscall.a65 > /tmp/tool.x65
```

`cc816` does not support C prototypes or preprocessor directives. Integer arguments and return values are 16-bit. Except `_sexit`, `_syield`, `_ssleep`, and `_serrno`, wrappers return `-1` (`$ffff`) on failure; `_serrno()` returns the kernel errno from DP `$00` (e.g., `11` for `EAGAIN`, `22` for invalid argument, `36` for an overlong pathname).

| C function | Parameters & types | Return value & semantics |
| --- | --- | --- |
| `_sopen(path)` | `path`: `char *` (image-bank NUL-terminated path, ≤ 128 B) | File descriptor `fd`, or `-1` |
| `_sopenf(path, flags)` | `path`: `char *`; `flags`: `int` (read `1`, write `2`, read/write `4`, create `256`, truncate `512`) | File descriptor `fd`, or `-1` |
| `_sclose(fd)` | `fd`: `int` | `0` on success, `-1` on error |
| `_sread(fd, buf, len)` | `fd`: `int`; `buf`: `char *` (image bank or tagged stack `>= $c000`); `len`: `int` | Bytes read (`0` at EOF), or `-1` |
| `_swrite(fd, buf, len)` | `fd`: `int`; `buf`: `char *` (image bank or tagged stack `>= $c000`); `len`: `int` | Bytes written (may be short), or `-1` |
| `_sseek(fd, low, high)` | `fd`: `int`; `low`: `u16`; `high`: `u16` (absolute `u32` offset) | `0` on success, `-1` on error |
| `_sdup(fd, target)` | `fd`: `int`; `target`: `int` (`255` = lowest free descriptor) | New descriptor, or `-1` |
| `_spipe(fds)` | `fds`: `int *` (2-word image-bank array `[read_fd, write_fd]`) | `0` on success, `-1` on error |
| `_snonblock(flags)` | `flags`: `int` (bit `1` = nonblocking input, bit `2` = nonblocking output; masked to 2 bits) | Previous 2-bit flags from DP `$01` |
| `_sctl(fd, cmd)` | `fd`: `int`; `cmd`: `int` (`1` = get device, `2` = rewind directory) | Control result, or `-1` |
| `_sreaddir(fd, entry)` | `fd`: `int`; `entry`: `char *` (32-byte image-bank buffer) | Inode (`> 0`), `0` at EOF, or `-1` |
| `_sstat(fd, buf)` | `fd`: `int`; `buf`: `char *` (12-byte image-bank buffer) | Inode number, or `-1` |
| `_sgetwd(buf)` | `buf`: `char *` (image-bank buffer, ≥ 128 bytes) | Working directory inode, or `-1` |
| `_schdir(path)` | `path`: `char *` (image-bank path, ≤ 128 B) | `0` on success, `-1` on error |
| `_sunlink(path)` | `path`: `char *` (image-bank path, ≤ 128 B) | `0` on success, `-1` on error |
| `_smkdir(path)` | `path`: `char *` (image-bank path, ≤ 128 B) | `0` on success, `-1` on error |
| `_srmdir(path)` | `path`: `char *` (image-bank path, ≤ 128 B) | `0` on success, `-1` on error |
| `_sspawn(name)` | `name`: `char *` (image-bank path, ≤ 128 B; no args) | Child PID, or `-1` |
| `_sspawnv(name, argv, argc)` | `name`: `char *`; `argv`: `char **` (≤ 16 ptrs); `argc`: `int` (≤ 16, strings ≤ 112 B total) | Child PID, or `-1` |
| `_swait(pid, status)` | `pid`: `int` (`0` = any child); `status`: `int *` (optional image-bank word, or `0`) | Reaped PID, or `-1` |
| `_sgetpid()` | None | Current PID, or `-1` |
| `_syield()` | None | `0` (preserves `DBR`) |
| `_ssleep(ticks)` | `ticks`: `int` (kernel ticks) | `0` (preserves `DBR`) |
| `_sexit(status)` | `status`: `int` | Does not return |

### Data Structures & Buffer Rules

* **Directory entry (`_sreaddir` — 32 bytes):** Copied from DP `$08..$27` into the caller's image-bank buffer (unchanged at EOF). Layout: `length` (1 B), `type` (1 B), `inode` (2 B), `name` (28 B).
* **Metadata (`_sstat` — 12 bytes):** Copied from DP `$08..$13` into the caller's image-bank buffer: `[type u16, nlink u8, flags u8, size_lo u16, size_hi u16, mtime_lo u16, mtime_hi u16]` (`type`: `1` = file, `2` = directory; `size` and `mtime` are little-endian `u32` split into low/high 16-bit words).
* **Pipe pair (`_spipe` — 4 bytes):** Stores two 16-bit words `[read_fd, write_fd]` in the image-bank `fds` array.
* **Pathnames & CWD:** Pathnames are copied to a 128-byte bank-0 scratch buffer and must contain a NUL within 128 bytes (otherwise errno `36`). `_sgetwd` initializes a 128-byte bank-0 buffer, invokes `IO_GETWD` (78), and copies the NUL-terminated result into the image-bank buffer.
* **Tagged stack buffers (`_sread` / `_swrite`):** Addresses `>= $c000` have bit 15 cleared (`and #$7fff`), switch `DBR` to bank 0 for the `COP`, and restore `DBR` afterward. Other buffers, paths, `argv` arrays, and `status` pointers must reside in the image bank.
* **Spawn argument packing (`_sspawnv`):** Rejects `argc >= 17` with errno `22`. Temporarily saves 144 bytes of DP `$70..$ff` onto the stack, packs `argv` pointers at DP `$e0+` and NUL-terminated strings starting at DP `$70` (must stay `< $e0`, else errno `36`), calls `PROC_NEW` (0), and restores DP `$70..$ff`.

---

## KERNEL `COP` REFERENCE

### Process Calls
* **`PROC_NEW` (0):** `A` = bank-0 path/table pointer, `X` = DP argv table (`0` for `_sspawn`, `$e0` for `_sspawnv`), `Y` = `argc` (`0` for `_sspawn`). Returns child PID in `A` (`C = 0`).
* **`PROC_WAIT` (2):** `A` = `pid` (`0` = any). Returns reaped PID in `A` and status in `Y` (`C = 0`); `__swait` optionally writes `Y` to `status`.
* **`PROC_EXIT` (4):** `A` = exit status. Does not return.
* **`PROC_YIELD` (6):** Yields CPU; `__syield` brackets with `phb`/`plb` and returns `0`.
* **`PROC_SLEEP` (8):** `A` = ticks; `__ssleep` brackets with `phb`/`plb` and returns `0`.
* **`PROC_GETPID` (12):** Returns current PID in `A` (`C = 0`).

### File & Descriptor I/O Calls
* **`IO_OPEN` (60):** `A` = open flags, `X` = bank-0 NUL-terminated pathname. Returns `fd` in `A` (`C = 0`).
* **`IO_CLOSE` (62):** `A` = `fd`. Closes descriptor (`C = 0`).
* **`IO_READ` (64):** `A` = `fd`, `X` = buffer address (DBR-relative, or bank-0 when `__sread` swaps `DBR`), `Y` = max byte count. Returns bytes read in `A` (`0` = EOF).
* **`IO_WRITE` (66):** `A` = `fd`, `X` = buffer address, `Y` = byte count. Returns bytes written in `A`.
* **`IO_SEEK` (68):** `A` = `low` u16, `X` = `high` u16, `Y` = `fd`. Seeks to absolute `u32` offset.
* **`IO_CTL` (70):** `A` = command/arg, `Y` = `fd` (or `A` = bank-0 path, `X` = `cmd`, `Y` = `1` in `path_ctl`). Used directly by `__sctl` (`cmd`), `__sreaddir` (`Y = 3`, 32-byte entry at DP `$08`), and `__sstat` (`Y = 10`, 12-byte metadata at DP `$08`).
* **`IO_DUP` (72):** `A` = `target`, `X` = `fd`. Returns duplicated descriptor in `A`.
* **`IO_PIPE` (74):** Returns read `fd` in `A` and write `fd` in `Y` (`C = 0`).
* **`IO_CHDIR` (76):** `X` = bank-0 pathname. Changes working directory (`C = 0`).
* **`IO_GETWD` (78):** `X` = bank-0 buffer pointer. Writes NUL-terminated current working directory (`C = 0`).

---

## EXAMPLES

### Opening and Reading a File
```asm
        rep #$30
        ldx cur_arg & $ffff
        txa
        clc
        adc dpbase & $ffff
        tax                     ; X = Bank-0 path address
        lda #O_RDONLY
        cop #IO_OPEN
        bcs open_error
        sta fd & $ffff          ; Save returned file descriptor

read_loop:
        lda fd & $ffff
        ldx #(inbuf & $ffff)
        ldy #512
        cop #IO_READ
        bcs io_error
        cmp #0
        beq eof_reached         ; A=0 means EOF
```

### Writing to Standard Error and Exiting
```asm
        lda #(err_msg & $ffff)
        ldx #err_msg_len
        phx                     ; Y = len
        tax                     ; X = buffer pointer
        ply
        lda #2                  ; fd 2 = stderr
        cop #IO_WRITE

        lda #1                  ; exit status = 1
        cop #PROC_EXIT
```

## SEE ALSO
`head(1)`, `strings(1)`, `cat(1)`