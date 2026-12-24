# ERRNO(2) - CP/Mensch Error Numbers Manual

## NAME
`errno` — error codes returned by CP/Mensch kernel `COP` system calls

## SYNOPSIS
```c
#include "errno.h"
```

```asm
; Stored as an 8-bit value at caller DP $00 when COP returns with Carry set (C = 1).
ERRNO_DP = $00
```

## DESCRIPTION
When a CP/Mensch kernel system call fails, it returns with the 65816 Carry flag set (`C = 1`) and writes an 8-bit error code to caller Direct Page offset `$00` (`ERRNO_DP`). In C programs linked against `/lib/syscall.a65`, wrappers return `-1` (`$FFFF`) on failure and `_serrno()` retrieves the code from DP `$00`.

## ERROR CODES

| Value | Name | Meaning | Kernel / Library Sources |
| --- | --- | --- | --- |
| `1` | `EPERM` | Operation not permitted | Defined in `errno.h` / `kmain.asm` |
| `2` | `ENOENT` | No such file, directory, device, or slot | `k_open`, `k_new`, `k_chdir`, `k_write` (unlinked inode), `fs_create_common`, `fs_unlink_path`, `k_procstat` (`slot >= 32`) |
| `3` | `ESRCH` | No such process | `k_note` (target PID not found) |
| `5` | `EIO` | I/O error | `k_read` / `k_write` on `/dev/sd0`, `load_image` |
| `7` | `E2BIG` | Argument list too long | Defined in `errno.h` / `kmain.asm` |
| `8` | `ENOEXEC` | Exec format error (invalid `.o65` header, magic, CPU, or mode word) | `load_image` |
| `9` | `EBADF` | Bad file descriptor (out of range, closed, or wrong mode for read/write) | `k_close`, `k_read`, `k_write`, `k_seek`, `k_ctl`, `k_dup` |
| `10` | `ECHILD` | No child processes | `k_wait` (no matching live or dead child) |
| `11` | `EAGAIN` | Try again / resource temporarily unavailable | `k_read` (empty nonblocking `/dev/con` or pipe), `k_write` (full nonblocking pipe), `k_rfork` / `load_image` (no free slot or region) |
| `12` | `ENOMEM` | Out of memory | `k_sbrk` (request `>= 16` or no contiguous free banks), `k_sbrkb` (near-break overflow), `load_image` (`region_alloc64` failure) |
| `13` | `EACCES` | Permission denied | Defined in `errno.h` / `kmain.asm` |
| `17` | `EEXIST` | File or directory already exists | `fs_create_common` (`fs_mkdir_path` / `fs_create_path`) |
| `20` | `ENOTDIR` | Not a directory | `k_chdir`, `k_ctl` (`READDIR` on non-directory), `fs_create_common`, `fs_unlink_path` / `fs_unlink_checks` |
| `21` | `EISDIR` | Is a directory | `k_open` (write/rdwr on directory), `k_read`, `k_write`, `fs_unlink_checks` (`UNLINK` on directory) |
| `22` | `EINVAL` | Invalid argument | `k_rfork` (unknown flags), `k_dup` (`target >= 16`), `k_read` / `k_write` (unknown OFT type), `_sspawnv` (`argc >= 17`) |
| `23` | `ENFILE` | File table overflow (system-wide 64-entry OFT pool or 4-pipe limit full) | `k_open`, `k_pipe` |
| `24` | `EMFILE` | Too many open files (per-process 16-fd table full) | `k_open`, `k_dup`, `k_pipe` |
| `28` | `ENOSPC` | No space left on device | Defined in `errno.h` / `kmain.asm` (`fs_alloc_chunk` failure) |
| `29` | `ESPIPE` | Illegal seek (descriptor refers to a pipe or device) | `k_seek` |
| `32` | `EPIPE` | Broken pipe | Defined in `errno.h` / `kmain.asm` |
| `36` | `ENAMETOOLONG` | File name or pathname too long (`>= 128` bytes without NUL) | `copy_path_in` (`k_open`, `k_chdir`, `k_ctl` path ops), `_sspawnv` (packed args overrun DP `$E0`) |
| `39` | `ENOTEMPTY` | Directory not empty | `fs_unlink_checks` (`RMDIR` on non-empty directory) |
| `40` | `ENOSYS` | Function not implemented | `kop_enosys` (odd or unimplemented `COP` signature), `kc_ctl_extended` (unknown `IO_CTL` command) |

## SEE ALSO
`cpmensch(2)`, `errno.h`