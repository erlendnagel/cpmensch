# CPMENSCH(2) - System Calls Manual

## NAME
`cpmensch` — introduction to cpmensch 65816 kernel entry conventions and core system calls

## SYNOPSIS
```asm
        .setcpu "65816"
        .p816

; System Call Identifiers
PROC_EXIT = 4
IO_OPEN   = 60
IO_CLOSE  = 62
IO_READ   = 64
IO_WRITE  = 66

; Flags
O_RDONLY  = $0001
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
All cpmensch kernel routines are invoked using the 65816 `cop` (Co-Processor) instruction followed by a system call signature byte or constant loaded into `A`. 

Unless otherwise specified, system calls adhere to the following register convention:
* **Status Flags:** On return, Carry clear (`C = 0`) indicates success; Carry set (`C = 1`) indicates an error.
* **Accumulator / Index Registers:** 16-bit register widths (`rep #$30`) are expected upon calling into the kernel unless explicitly documented.

---

## SYSTEM CALLS

### C syscall library

The disk image provides `/lib/syscall.a65`, an indexed library of cc816-callable
wrappers. Assemble `crt0` separately and link it first:

```sh
cc816 < tool.c > /tmp/tool.s
asm816 < /tmp/tool.s > /tmp/tool.o65
asm816 < /src/libc_crt0.asm > /tmp/crt0.o65
ld816 /tmp/crt0.o65 /tmp/tool.o65 /lib/syscall.a65 > /tmp/tool.x65
```

`cc816` does not support C prototypes or preprocessor directives. Call these
functions directly; integer arguments and return values are 16-bit. Except
`_sexit`, `_syield`, `_ssleep` and `_serrno`, wrappers return `-1` on failure;
`_serrno()` returns the kernel errno (36 for an overlong pathname).

| C function | Result or operation |
| --- | --- |
| `_sopen(path)` | Open read-only, returning a descriptor. |
| `_sopenf(path, flags)` | Open with flags: read `1`, write `2`, read/write `4`, create `256`, truncate `512`. |
| `_sclose(fd)` | Close a descriptor; returns zero on success. |
| `_sread(fd, buf, len)`, `_swrite(fd, buf, len)` | Return bytes transferred; reads can return zero at EOF and writes can be short. |
| `_sseek(fd, low, high)` | Seek to an absolute u32 byte offset supplied as two words; returns zero. |
| `_sdup(fd, target)` | Duplicate a descriptor; target `255` selects the lowest free descriptor. |
| `_spipe(fds)` | Create a pipe and store its read and write descriptors in the two-word array `fds`; returns zero. |
| `_snonblock(flags)` | Set task I/O flags: bit `1` enables nonblocking input, bit `2` nonblocking output; return the previous two bits. |
| `_sctl(fd, cmd)` | Descriptor control: `1` gets device, `2` rewinds a directory. Use `_sreaddir` and pathname wrappers for the other commands. |
| `_sreaddir(fd, entry)` | Copy a 32-byte directory entry (`length`, `type`, 2-byte inode, 28-byte name); return its inode, zero at EOF, or `-1`. |
| `_sstat(fd, buf)` | Copy inode metadata to a 12-byte buffer; return the inode number or `-1`. |
| `_sgetwd(buf)` | Copy the working directory into a buffer of at least 128 bytes and return its inode. |
| `_schdir(path)`, `_sunlink(path)`, `_smkdir(path)`, `_srmdir(path)` | Change directory, unlink a file, create or remove a directory; return zero. |
| `_sspawn(name)` | Start a program with no arguments, returning its PID. |
| `_sspawnv(name, argv, argc)` | Start a program with an image-bank array of up to 16 string pointers. The NUL-terminated strings must total at most 112 bytes; returns its PID. |
| `_swait(pid, status)` | Wait for a child (`pid = 0` means any), returning its PID; optionally store its status through `status` (or pass zero). |
| `_sgetpid()` | Return the current PID. |
| `_syield()`, `_ssleep(ticks)` | Yield or sleep in kernel ticks; return zero. |
| `_sexit(status)` | Terminate the process without returning. |

`_sread` and `_swrite` accept image-bank buffers and cc816 tagged stack
buffers, including `&local`, local arrays, and pointers forwarded through C
functions. Other buffers, paths, output arrays and status pointers must point
into the C image bank (for example, global arrays), not stack locals.
Pathnames are copied to bank zero and must contain a NUL within 128 bytes.
Nonblocking I/O can return `-1` with errno 11 (`EAGAIN`); callers must handle
retries and short writes.

`_sstat` writes `[type u16, nlink u8, flags u8, size_lo u16, size_hi u16,
mtime_lo u16, mtime_hi u16]` at byte offsets 0–11. The type is `1` for a file
and `2` for a directory; flags are passed through raw. Size and mtime are
unsigned 32-bit values represented by low and high 16-bit words.

### `IO_OPEN` (60) — Open a File
Opens the file specified by a bank-0 absolute pathname.

* **Inputs:**
  * `A` = Open mode flags (e.g., `O_RDONLY = $0001`).
  * `X` = Bank-0 absolute address of the null-terminated pathname string.
* **Outputs:**
  * `C = 0` — Success. `A` contains the assigned non-negative file descriptor (`fd`).
  * `C = 1` — Failure (file not found, invalid path, or max descriptor limit reached).

---

### `IO_CLOSE` (62) — Close an Open File Descriptor
Closes an active file descriptor, releasing associated kernel resources.

* **Inputs:**
  * `A` = File descriptor (`fd`) to close.
* **Outputs:**
  * `C = 0` — Success.
  * `C = 1` — Failure (invalid or unallocated `fd`).

---

### `IO_READ` (64) — Read Bytes from File Descriptor
Reads up to `Y` bytes from file descriptor `A` into buffer `X`.

* **Inputs:**
  * `A` = File descriptor (`fd`).
  * `X` = DBR-relative target buffer offset address.
  * `Y` = Maximum byte count to read.
* **Outputs:**
  * `C = 0` — Success. `A` contains the number of bytes actually read (`0` indicates EOF).
  * `C = 1` — Failure (I/O error or invalid `fd`).

---

### `IO_WRITE` (66) — Write Bytes to File Descriptor
Writes `Y` bytes from buffer `X` to file descriptor `A`.

* **Inputs:**
  * `A` = File descriptor (`fd`).
  * `X` = DBR-relative source buffer offset address.
  * `Y` = Byte count to write.
* **Outputs:**
  * `C = 0` — Success. `A` contains the number of bytes written.
  * `C = 1` — Failure (write error, disk full, or invalid `fd`).

---

### `PROC_EXIT` (4) — Terminate Calling Process
Terminates the executing program and returns a status code to the parent process/shell. This call does not return.

* **Inputs:**
  * `A` = Exit status code (`0` for success, non-zero for error).
* **Outputs:**
  * Does not return.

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