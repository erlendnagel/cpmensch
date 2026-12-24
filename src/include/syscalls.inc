; CP/Mensch syscall signatures (cop #SIG).
; Every source and test tool must use these names, never literal signatures.

.ifndef _CPMENSCH_SYSCALLS_INC
.define _CPMENSCH_SYSCALLS_INC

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

.endif
