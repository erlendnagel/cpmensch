/* Minimal ls for cc816 / cp/mensch (-l: ro/rw, size, mtime, trailing /) */

#include <errno.h>
#include <syscalls.h>

char dirent[32];
char statbuf[12];
char cwd_buf[128];
char path_buf[128];
char numbuf[16];
char crlf[2];
int write_error;

void write_all(char *buf, int len) {
    int n;
    while (len > 0) {
        n = _swrite(1, buf, len);
        if (n < 0 && _serrno() == EAGAIN) continue;
        if (n <= 0) {
            write_error = 1;
            return;
        }
        buf = buf + n;
        len = len - n;
    }
}

int str_len(char *s) {
    int i;
    i = 0;
    while (s[i] != 0) i = i + 1;
    return i;
}

void put_str(char *s) {
    int n;
    n = str_len(s);
    if (n > 0) write_all(s, n);
}

void put_crlf() {
    write_all(crlf, 2);
}

void put_u32_dec(unsigned int lo, unsigned int hi);

int get_u16(char *b, int off) {
    return (b[off] & 255) | ((b[off + 1] & 255) << 8);
}

void build_path(char *dir, char *name, int nlen) {
    int i;
    int j;
    i = 0;
    while (dir[i] != 0 && i < 126) {
        path_buf[i] = dir[i];
        i = i + 1;
    }
    if (i > 0 && path_buf[i - 1] != '/' && i < 126) {
        path_buf[i] = '/';
        i = i + 1;
    }
    j = 0;
    while (j < nlen && i < 127) {
        path_buf[i] = name[j];
        i = i + 1;
        j = j + 1;
    }
    path_buf[i] = 0;
}

void print_stat() {
    int flags;
    int sz_lo;
    int sz_hi;
    int mt_lo;
    int mt_hi;

    flags = statbuf[3] & 255;
    if ((flags & 2) != 0) put_str("ro ");
    else put_str("rw ");
    sz_lo = get_u16(statbuf, 4);
    sz_hi = get_u16(statbuf, 6);
    put_u32_dec(sz_lo, sz_hi);
    write_all(" ", 1);
    mt_lo = get_u16(statbuf, 8);
    mt_hi = get_u16(statbuf, 10);
    put_u32_dec(mt_lo, mt_hi);
    write_all(" ", 1);
}

void print_entry(char *dir, char *d, int long_fmt) {
    int nlen;
    int dtype;
    int efd;
    int have_stat;

    /* _sreaddir 32-byte layout:
     *   offset 0: length (1 B)
     *   offset 1: type   (1 B)  (1 = file, 2 = dir)
     *   offset 2: inode  (2 B)
     *   offset 4: name   (28 B)
     */
    dtype = d[1] & 255;
    nlen = d[0] & 255;
    if (nlen > 28) nlen = 28;

    have_stat = 0;
    if (long_fmt) {
        build_path(dir, d + 4, nlen);
        efd = _sopen(path_buf);
        if (efd >= 0) {
            if (_sstat(efd, statbuf) >= 0) {
                have_stat = 1;
            }
            _sclose(efd);
        }

        if (have_stat) {
            if (get_u16(statbuf, 0) == 2) dtype = 2;
            print_stat();
        } else {
            put_str("?? ? ? ");
        }
    }

    if (nlen > 0) write_all(d + 4, nlen);
    if (long_fmt && dtype == 2) write_all("/", 1);
    put_crlf();
}

int list_dir(char *path, int long_fmt) {
    int fd;
    int r;
    fd = _sopen(path);
    if (fd < 0) {
        put_str("ls: open err");
        put_crlf();
        return 1;
    }
    if (_sstat(fd, statbuf) < 0) {
        put_str("ls: stat err");
        put_crlf();
        _sclose(fd);
        return 1;
    }
    if (get_u16(statbuf, 0) != 2) {
        if (long_fmt) print_stat();
        put_str(path);
        put_crlf();
        _sclose(fd);
        return 0;
    }
    while (1) {
        r = _sreaddir(fd, dirent);
        if (r < 0) {
            put_str("ls: read err");
            put_crlf();
            _sclose(fd);
            return 1;
        }
        if (r == 0) break;
        if (dirent[4] == 0) continue;
        print_entry(path, dirent, long_fmt);
    }
    _sclose(fd);
    return 0;
}

int main(int ac, char **av) {
    int i;
    int long_fmt;
    int targets;
    int status;
    int flags;
    char *arg;

    crlf[0] = 13;
    crlf[1] = 10;
    long_fmt = 0;
    targets = 0;
    status = 0;
    write_error = 0;
    flags = _snonblock(NB_STDOUT);
    _snonblock(flags | NB_STDOUT);

    i = 1;
    while (i < ac) {
        arg = av[i];
        if (arg[0] == '-' && arg[1] == 'l' && arg[2] == 0) {
            long_fmt = 1;
        } else {
            targets = targets + 1;
        }
        i = i + 1;
    }

    if (targets == 0) {
        if (_sgetwd(cwd_buf) < 0) {
            status = list_dir(".", long_fmt);
        } else {
            status = list_dir(cwd_buf, long_fmt);
        }
        if (write_error) return 1;
        return status;
    }

    i = 1;
    while (i < ac) {
        arg = av[i];
        if (!(arg[0] == '-' && arg[1] == 'l' && arg[2] == 0)) {
            if (targets > 1) {
                put_str(arg);
                put_str(":");
                put_crlf();
            }
            if (list_dir(arg, long_fmt) != 0) status = 1;
        }
        i = i + 1;
    }
    if (write_error) return 1;
    return status;
}

void put_u32_dec(unsigned int lo, unsigned int hi) {
    int i;
    int j;
    int carry;
    int digit;

    i = 0;
    while (i < 10) {
        numbuf[i] = 0;
        i = i + 1;
    }
    i = 0;
    while (i < 32) {
        carry = (hi >> 15) & 1;
        hi = (hi << 1) | (lo >> 15);
        lo = lo << 1;
        j = 0;
        while (j < 10) {
            digit = numbuf[j] * 2 + carry;
            carry = 0;
            if (digit >= 10) {
                digit = digit - 10;
                carry = 1;
            }
            numbuf[j] = digit;
            j = j + 1;
        }
        i = i + 1;
    }
    i = 9;
    while (i > 0 && numbuf[i] == 0) i = i - 1;
    while (i >= 0) {
        numbuf[i] = numbuf[i] + 48;
        write_all(numbuf + i, 1);
        i = i - 1;
    }
}
