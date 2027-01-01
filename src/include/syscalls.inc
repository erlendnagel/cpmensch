; CP/Mensch syscall signatures (cop #SIG).
; Every source and test tool must use these names, never literal signatures.

; Idempotent include guard for both ca65 and cpp. ca65 .ifndef tests the
; symbol table (equates), not .define macros, and its tokenizer expands
; .define macros even inside .ifndef arguments, so a single .ifndef/.define
; pair cannot serve both tools (ledger D186). The outer equate guard serves
; ca65 and the inner .define macro guard serves cpp; on re-inclusion each
; rests inside the other's false branch, so neither tool re-evaluates the
; other's guard argument.
.ifndef _CPMENSCH_SYSCALLS_INC
.ifndef _CPMENSCH_SYSCALLS_INC_CPP
.define _CPMENSCH_SYSCALLS_INC_CPP
_CPMENSCH_SYSCALLS_INC = 1

; Process
PROC_NEW     = 0
PROC_WAIT    = 2
PROC_EXIT    = 4
PROC_YIELD   = 6
PROC_SLEEP   = 8
PROC_RFORK   = 10
PROC_GETPID  = 12

; IPC
IPC_RENDZ    = 20
IPC_NOTE     = 22

; Memory
MEM_SBRK     = 40
MEM_SHRINK   = 42
MEM_INFO     = 44
PROC_STAT    = 48
MEM_SBRKB    = 50
MEM_SHRINKB  = 52
; Far-heap access (D205): A = offset in far heap, X = image (DBR) buffer,
; Y = length. Far address = P_FBASE << 16 | A (24-bit bank+offset, no
; bit-15 tag); heap length = P_FLEN banks (MEM_SBRK). FREAD: far->image,
; FWRITE: image->far. Errors: ENOMEM (no heap), EINVAL (out of bounds).
MEM_FREAD    = 54
MEM_FWRITE   = 56

; I/O
IO_OPEN      = 60
IO_CLOSE     = 62
IO_READ      = 64
IO_WRITE     = 66
IO_SEEK      = 68
IO_CTL       = 70
IO_DUP       = 72
IO_PIPE      = 74
IO_CHDIR     = 76
IO_GETWD     = 78

CTL_SETMTIME = 14

.endif
.endif
