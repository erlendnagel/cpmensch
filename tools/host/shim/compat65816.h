#ifndef CPM_HOST_COMPAT65816_H
#define CPM_HOST_COMPAT65816_H

#include <limits.h>
#include <stddef.h>
#include <stdint.h>

#if CHAR_BIT != 8
#error "CP/Mensch shim requires 8-bit char"
#endif

typedef int16_t cpm_int;
typedef uint16_t cpm_uint;
typedef int32_t cpm_long;
typedef uint32_t cpm_ulong;
typedef cpm_int (*cpm_applet_main)(cpm_int ac, char **av);

_Static_assert(sizeof(char) == 1, "target char must be one byte");
_Static_assert(sizeof(cpm_int) == 2, "target int must be two bytes");
_Static_assert(sizeof(cpm_uint) == 2, "target unsigned int must be two bytes");
_Static_assert(sizeof(cpm_long) == 4, "target long must be four bytes");
_Static_assert(sizeof(cpm_ulong) == 4, "target unsigned long must be four bytes");

#define CPM_MAX_MOD 8
#define CPM_MAX_SYM 64
#define CPM_MAX_VARS 64
#define CPM_NAME_CAP 12
#define CPM_MAX_SRC 4096
#define CPM_PATCH_CAP 1024
#define CPM_BANK0_CAP 49152u
#define CPM_BANK_CAP 65536u

#ifndef MAX_MOD
#define MAX_MOD 8
#endif
#ifndef MAX_SYM
#define MAX_SYM 64
#endif
#ifndef MAX_VARS
#define MAX_VARS 64
#endif
#ifndef NAME_CAP
#define NAME_CAP 12
#endif
#ifndef MAX_SRC
#define MAX_SRC 4096
#endif

cpm_int _sread(cpm_int fd, char *buf, cpm_int len);
cpm_int _swrite(cpm_int fd, char *buf, cpm_int len);
cpm_int _sopen(char *path);
cpm_int _sopenf(char *path, cpm_int flags);
cpm_int _sclose(cpm_int fd);
cpm_int _sseek(cpm_int fd, cpm_int lo, cpm_int hi);
cpm_int _serrno(void);
void _syield(void);
void _sexit(cpm_int status);

cpm_int far_init(void);
cpm_int far_read(cpm_int off, char *buf, cpm_int len);
cpm_int far_write(cpm_int off, char *buf, cpm_int len);

void shim_reset(void);
void shim_stdio_host(void);
void shim_stdio_memory(void);
cpm_int shim_set_stdin(const void *data, size_t len);
cpm_int shim_memfd(const void *data, size_t len);
const unsigned char *shim_stdout_data(void);
size_t shim_stdout_len(void);
const unsigned char *shim_stderr_data(void);
size_t shim_stderr_len(void);
cpm_int shim_invoke(cpm_applet_main fn, cpm_int ac, char **av);
int shim_leak_count(void);
int shim_open_fd_count(void);
int shim_far_block_count(void);
int shim_reloc_count(void);
void shim_far_release(void);
cpm_int shim_reloc_word(cpm_int value);
uint32_t shim_reloc_long(cpm_int value, cpm_int bank);

#define int cpm_int

#endif
