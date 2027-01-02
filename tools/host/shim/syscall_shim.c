#include <errno.h>
#include <fcntl.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "compat65816.h"

#undef int

#define SHIM_MAX_FDS 32
#define SHIM_MAX_FAR_BLOCKS 16
#define SHIM_FAR_BANK_BYTES 65536u

typedef struct {
    int used;
    int host_fd;
    int owned;
    int readable;
    int writable;
    unsigned char *data;
    size_t len;
    size_t cap;
    size_t pos;
} shim_fd;

static shim_fd shim_fds[SHIM_MAX_FDS];
static unsigned char *shim_far_blocks[SHIM_MAX_FAR_BLOCKS];
static size_t shim_far_blocks_used;
static int shim_last_error;
static int shim_relocs;
static volatile int shim_exit_armed;
static volatile int shim_exit_status;
static jmp_buf shim_exit_jmp;

static cpm_int shim_error(int error)
{
    shim_last_error = error;
    return -1;
}

static void shim_clear_fd(shim_fd *fd)
{
    if (fd->used && fd->owned && fd->host_fd >= 0) {
        close(fd->host_fd);
    }
    free(fd->data);
    memset(fd, 0, sizeof(*fd));
    fd->host_fd = -1;
}

void shim_far_release(void)
{
    size_t i;
    for (i = 0; i < shim_far_blocks_used; i++) {
        free(shim_far_blocks[i]);
        shim_far_blocks[i] = NULL;
    }
    shim_far_blocks_used = 0;
}

void shim_reset(void)
{
    int i;
    for (i = 0; i < SHIM_MAX_FDS; i++) {
        shim_clear_fd(&shim_fds[i]);
    }
    shim_far_release();
    shim_last_error = 0;
    shim_relocs = 0;
    shim_exit_armed = 0;
    shim_exit_status = 0;
}

static void shim_host_fd(cpm_int fd, int host_fd, int readable, int writable)
{
    shim_fds[fd].used = 1;
    shim_fds[fd].host_fd = host_fd;
    shim_fds[fd].owned = 0;
    shim_fds[fd].readable = readable;
    shim_fds[fd].writable = writable;
}

static void shim_memory_fd(cpm_int fd, int readable, int writable)
{
    shim_fds[fd].used = 1;
    shim_fds[fd].host_fd = -1;
    shim_fds[fd].owned = 0;
    shim_fds[fd].readable = readable;
    shim_fds[fd].writable = writable;
}

void shim_stdio_host(void)
{
    shim_reset();
    shim_host_fd(0, STDIN_FILENO, 1, 0);
    shim_host_fd(1, STDOUT_FILENO, 0, 1);
    shim_host_fd(2, STDERR_FILENO, 0, 1);
}

void shim_stdio_memory(void)
{
    shim_reset();
    shim_memory_fd(0, 1, 0);
    shim_memory_fd(1, 0, 1);
    shim_memory_fd(2, 0, 1);
}

cpm_int shim_set_stdin(const void *data, size_t len)
{
    shim_fd *fd = &shim_fds[0];
    unsigned char *copy = NULL;
    if (!fd->used || fd->host_fd >= 0 || len > 0x7fffffffu) {
        return shim_error(EINVAL);
    }
    if (len != 0) {
        copy = (unsigned char *)malloc(len);
        if (copy == NULL) {
            return shim_error(ENOMEM);
        }
        memcpy(copy, data, len);
    }
    free(fd->data);
    fd->data = copy;
    fd->len = len;
    fd->cap = len;
    fd->pos = 0;
    fd->readable = 1;
    fd->writable = 0;
    return 0;
}

static cpm_int shim_alloc_fd(void)
{
    int i;
    for (i = 3; i < SHIM_MAX_FDS; i++) {
        if (!shim_fds[i].used) {
            return i;
        }
    }
    return shim_error(ENFILE);
}

cpm_int shim_memfd(const void *data, size_t len)
{
    cpm_int fd;
    unsigned char *copy = NULL;
    if (len > 0x7fffffffu) {
        return shim_error(EINVAL);
    }
    fd = shim_alloc_fd();
    if (fd < 0) {
        return fd;
    }
    if (len != 0) {
        copy = (unsigned char *)malloc(len);
        if (copy == NULL) {
            return shim_error(ENOMEM);
        }
        memcpy(copy, data, len);
    }
    shim_memory_fd(fd, 1, 1);
    shim_fds[fd].data = copy;
    shim_fds[fd].len = len;
    shim_fds[fd].cap = len;
    return fd;
}

static shim_fd *shim_get_fd(cpm_int fd, int write)
{
    if (fd < 0 || fd >= SHIM_MAX_FDS || !shim_fds[fd].used) {
        shim_error(EBADF);
        return NULL;
    }
    if (write ? !shim_fds[fd].writable : !shim_fds[fd].readable) {
        shim_error(EBADF);
        return NULL;
    }
    return &shim_fds[fd];
}

cpm_int _sread(cpm_int fd, char *buf, cpm_int len)
{
    shim_fd *f = shim_get_fd(fd, 0);
    size_t amount;
    ssize_t n;
    if (f == NULL) {
        return -1;
    }
    if (len < 0) {
        return shim_error(EINVAL);
    }
    if (len == 0) {
        return 0;
    }
    if (f->host_fd >= 0) {
        n = read(f->host_fd, buf, (size_t)len);
        if (n < 0) {
            return shim_error(errno);
        }
        return (cpm_int)n;
    }
    if (f->pos >= f->len) {
        return 0;
    }
    amount = (size_t)len;
    if (amount > f->len - f->pos) {
        amount = f->len - f->pos;
    }
    if (amount != 0) {
        memcpy(buf, f->data + f->pos, amount);
        f->pos += amount;
    }
    return (cpm_int)amount;
}

static cpm_int shim_grow(shim_fd *f, size_t needed)
{
    unsigned char *p;
    size_t cap;
    if (needed <= f->cap) {
        return 0;
    }
    cap = f->cap == 0 ? 256 : f->cap;
    while (cap < needed) {
        if (cap > 0x7fffffffu / 2) {
            cap = needed;
            break;
        }
        cap *= 2;
    }
    p = (unsigned char *)realloc(f->data, cap);
    if (p == NULL) {
        return shim_error(ENOMEM);
    }
    f->data = p;
    f->cap = cap;
    return 0;
}

cpm_int _swrite(cpm_int fd, char *buf, cpm_int len)
{
    shim_fd *f = shim_get_fd(fd, 1);
    size_t amount;
    ssize_t n;
    if (f == NULL) {
        return -1;
    }
    if (len < 0) {
        return shim_error(EINVAL);
    }
    if (len == 0) {
        return 0;
    }
    amount = (size_t)len;
    if (f->host_fd >= 0) {
        n = write(f->host_fd, buf, amount);
        if (n < 0) {
            return shim_error(errno);
        }
        return (cpm_int)n;
    }
    if (amount > 0x7fffffffu - f->pos || shim_grow(f, f->pos + amount) != 0) {
        return shim_error(ENOMEM);
    }
    memcpy(f->data + f->pos, buf, amount);
    f->pos += amount;
    if (f->pos > f->len) {
        f->len = f->pos;
    }
    return (cpm_int)amount;
}

cpm_int _sopen(char *path)
{
    return _sopenf(path, 1);
}

cpm_int _sopenf(char *path, cpm_int flags)
{
    cpm_int fd;
    int host_fd;
    int host_flags = O_RDONLY;
    if ((flags & 4) != 0) {
        host_flags = O_RDWR;
    } else if ((flags & 2) != 0) {
        host_flags = O_WRONLY;
    }
    if ((flags & 256) != 0) {
        host_flags |= O_CREAT;
    }
    if ((flags & 512) != 0) {
        host_flags |= O_TRUNC;
    }
    host_fd = open(path, host_flags, 0666);
    if (host_fd < 0) {
        return shim_error(errno);
    }
    fd = shim_alloc_fd();
    if (fd < 0) {
        close(host_fd);
        return -1;
    }
    shim_fds[fd].used = 1;
    shim_fds[fd].host_fd = host_fd;
    shim_fds[fd].owned = 1;
    shim_fds[fd].readable = (flags & 2) == 0 || (flags & 4) != 0;
    shim_fds[fd].writable = (flags & 2) != 0 || (flags & 4) != 0;
    return fd;
}

cpm_int _sclose(cpm_int fd)
{
    shim_fd *f;
    if (fd < 0 || fd >= SHIM_MAX_FDS || !shim_fds[fd].used) {
        return shim_error(EBADF);
    }
    f = &shim_fds[fd];
    if (f->owned && f->host_fd >= 0 && close(f->host_fd) != 0) {
        return shim_error(errno);
    }
    shim_clear_fd(f);
    return 0;
}

cpm_int _sseek(cpm_int fd, cpm_int lo, cpm_int hi)
{
    shim_fd *f;
    uint32_t offset = ((uint32_t)(uint16_t)hi << 16) | (uint16_t)lo;
    if (fd < 0 || fd >= SHIM_MAX_FDS || !shim_fds[fd].used) {
        return shim_error(EBADF);
    }
    f = &shim_fds[fd];
    if (f->host_fd >= 0) {
        if (lseek(f->host_fd, (off_t)offset, SEEK_SET) < 0) {
            return shim_error(errno);
        }
        return 0;
    }
    f->pos = (size_t)offset;
    return 0;
}

cpm_int _serrno(void)
{
    return shim_last_error;
}

void _syield(void)
{
}

void _sexit(cpm_int status)
{
    shim_exit_status = status;
    if (shim_exit_armed) {
        longjmp(shim_exit_jmp, 1);
    }
    exit((int)status);
}

cpm_int shim_invoke(cpm_applet_main fn, cpm_int ac, char **av)
{
    cpm_int result;
    shim_exit_status = 0;
    shim_exit_armed = 1;
    if (setjmp(shim_exit_jmp) == 0) {
        result = fn(ac, av);
        shim_exit_armed = 0;
        return result;
    }
    shim_exit_armed = 0;
    return (cpm_int)shim_exit_status;
}

const unsigned char *shim_stdout_data(void)
{
    return shim_fds[1].data;
}

size_t shim_stdout_len(void)
{
    return shim_fds[1].len;
}

const unsigned char *shim_stderr_data(void)
{
    return shim_fds[2].data;
}

size_t shim_stderr_len(void)
{
    return shim_fds[2].len;
}

int shim_open_fd_count(void)
{
    int i;
    int count = 0;
    for (i = 3; i < SHIM_MAX_FDS; i++) {
        if (shim_fds[i].used) {
            count++;
        }
    }
    return count;
}

int shim_far_block_count(void)
{
    return (int)shim_far_blocks_used;
}

int shim_leak_count(void)
{
    return shim_open_fd_count() + shim_far_block_count();
}

int shim_reloc_count(void)
{
    return shim_relocs;
}

cpm_int far_init(void)
{
    unsigned char *block;
    if (shim_far_blocks_used >= SHIM_MAX_FAR_BLOCKS) {
        return shim_error(ENOMEM);
    }
    block = (unsigned char *)calloc(1, SHIM_FAR_BANK_BYTES);
    if (block == NULL) {
        return shim_error(ENOMEM);
    }
    shim_far_blocks[shim_far_blocks_used++] = block;
    return 0;
}

static cpm_int shim_far_copy(cpm_int off, char *buf, cpm_int len, int write)
{
    uint32_t offset = (uint16_t)off;
    uint32_t amount = (uint16_t)len;
    uint32_t total = shim_far_blocks_used * SHIM_FAR_BANK_BYTES;
    uint32_t done = 0;
    if (shim_far_blocks_used == 0) {
        return shim_error(ENOMEM);
    }
    if (offset > total || amount > total - offset) {
        return shim_error(EINVAL);
    }
    while (done < amount) {
        uint32_t at = offset + done;
        size_t bank = at / SHIM_FAR_BANK_BYTES;
        size_t in_bank = at % SHIM_FAR_BANK_BYTES;
        size_t part = SHIM_FAR_BANK_BYTES - in_bank;
        if (part > amount - done) {
            part = amount - done;
        }
        if (write) {
            memcpy(shim_far_blocks[bank] + in_bank, buf + done, part);
        } else {
            memcpy(buf + done, shim_far_blocks[bank] + in_bank, part);
        }
        done += part;
    }
    return 0;
}

cpm_int far_read(cpm_int off, char *buf, cpm_int len)
{
    if (len < 0) {
        return shim_error(EINVAL);
    }
    return shim_far_copy(off, buf, len, 0);
}

cpm_int far_write(cpm_int off, char *buf, cpm_int len)
{
    if (len < 0) {
        return shim_error(EINVAL);
    }
    return shim_far_copy(off, buf, len, 1);
}

cpm_int shim_reloc_word(cpm_int value)
{
    shim_relocs++;
    return (cpm_int)(uint16_t)value;
}

uint32_t shim_reloc_long(cpm_int value, cpm_int bank)
{
    shim_relocs++;
    return ((uint32_t)(uint16_t)bank << 16) | (uint16_t)value;
}
