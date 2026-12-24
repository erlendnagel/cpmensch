#ifndef _CPMENSCH_SYSCALLS_H
#define _CPMENSCH_SYSCALLS_H

/* CP/Mensch COP syscall signatures (mirrors syscalls.inc) */

/* Process */
#define PROC_NEW     0
#define PROC_WAIT    2
#define PROC_EXIT    4
#define PROC_YIELD   6
#define PROC_SLEEP   8
#define PROC_RFORK   10
#define PROC_GETPID  12

/* IPC */
#define IPC_RENDZ    20
#define IPC_NOTE     22

/* Memory */
#define MEM_SBRK     40
#define MEM_SHRINK   42
#define MEM_INFO     44
#define PROC_STAT    48
#define MEM_SBRKB    50
#define MEM_SHRINKB  52

/* I/O */
#define IO_OPEN      60
#define IO_CLOSE     62
#define IO_READ      64
#define IO_WRITE     66
#define IO_SEEK      68
#define IO_CTL       70
#define IO_DUP       72
#define IO_PIPE      74
#define IO_CHDIR     76
#define IO_GETWD     78

/* PROC_RFORK flags */
#define RFMEM        1
#define RFCFDG       2
#define RFNOWAIT     4

/* IO_CTL commands */
#define CTL_GETDEV      1
#define CTL_REWINDDIR   2
#define CTL_READDIR     3
#define CTL_UNLINK      4
#define CTL_MKDIR       5
#define CTL_RMDIR       6
#define CTL_GETSTAT     10
#define CTL_DSTRACE_OFF 11
#define CTL_DSTRACE1    12
#define CTL_DSTRACE2    13

/* Nonblocking flags (_snonblock) */
#define NB_STDIN     1
#define NB_STDOUT    2

/* libc (/lib/syscall.a65) C wrappers (no prototypes for cc816) */
extern int _sopen();
extern int _sopenf();
extern int _sclose();
extern int _sread();
extern int _swrite();
extern int _sseek();
extern int _sdup();
extern int _spipe();
extern int _snonblock();
extern int _sctl();
extern int _sreaddir();
extern int _sstat();
extern int _sgetwd();
extern int _schdir();
extern int _sunlink();
extern int _smkdir();
extern int _srmdir();
extern int _sspawn();
extern int _sspawnv();
extern int _swait();
extern int _sgetpid();
extern int _syield();
extern int _ssleep();
extern int _sexit();
extern int _serrno();

#endif