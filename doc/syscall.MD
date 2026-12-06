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