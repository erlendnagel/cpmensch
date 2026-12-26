/* Minimal ls for cc816 / cp/mensch (-l: ro/rw, size, mtime, trailing /) */

char dirent[32];
char statbuf[12];
char cwd_buf[128];
char path_buf[128];
char numbuf[16];
char crlf[2];

int str_len(char *s) {
    int i;
    i = 0;
    while (s[i] != 0) i = i + 1;
    return i;
}

void put_str(char *s) {
    int n;
    n = str_len(s);
    if (n > 0) _swrite(1, s, n);
}

void put_crlf() {
    _swrite(1, crlf, 2);
}

void put_u32_dec(int lo, int hi) {
    int u_lo;
    int u_hi;
    int q_lo;
    int q_hi;
    int rem;
    int carry;
    int bit;
    int shift;
    int i;

    u_lo = lo & 65535;
    u_hi = hi & 65535;

    if (u_hi == 0 && u_lo == 0) {
        _swrite(1, "0", 1);
        return;
    }

    i = 0;
    while ((u_hi != 0 || u_lo != 0) && i < 15) {
        q_lo = 0;
        q_hi = 0;
        rem = 0;
        bit = 31;

        while (bit >= 0) {
            rem = (rem << 1) & 65535;
            if (bit >= 16) {
                shift = bit - 16;
                carry = (u_hi >> shift) & 1;
            } else {
                carry = (u_lo >> bit) & 1;
            }
            rem = rem | carry;

            if (rem >= 10 || rem < 0) {
                /* If rem wraps past 16 bits in signed int, fall back to simple decimal/hex */
                rem = rem - 10;
                if (bit >= 16) {
                    shift = bit - 16;
                    q_hi = q_hi | (1 << shift);
                } else {
                    q_lo = q_lo | (1 << bit);
                }
            }
            bit = bit - 1;
        }

        numbuf[i] = 48 + (rem & 15);
        i = i + 1;
        u_lo = q_lo;
        u_hi = q_hi;
    }

    while (i > 0) {
        i = i - 1;
        _swrite(1, numbuf + i, 1);
    }
}

int get_u16(char *b, int off) {
    return (b[off] & 255) | ((b[off + 1] & 255) << 8);
}

void build_path(char *dir, char *name) {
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
    while (name[j] != 0 && j < 28 && i < 127) {
        path_buf[i] = name[j];
        i = i + 1;
        j = j + 1;
    }
    path_buf[i] = 0;
}

void print_entry(char *dir, char *d, int long_fmt) {
    int nlen;
    int dtype;
    int flags;
    int stype;
    int sz_lo;
    int sz_hi;
    int mt_lo;
    int mt_hi;
    int efd;
    int have_stat;

    /* _sreaddir 32-byte layout:
     *   offset 0: length (1 B)
     *   offset 1: type   (1 B)  (1 = file, 2 = dir)
     *   offset 2: inode  (2 B)
     *   offset 4: name   (28 B)
     */
    dtype = d[1] & 255;
    nlen = 0;
    while (nlen < 28 && d[4 + nlen] != 0) nlen = nlen + 1;

    have_stat = 0;
    if (long_fmt) {
        build_path(dir, d + 4);
        efd = _sopen(path_buf);
        if (efd >= 0) {
            if (_sstat(efd, statbuf) >= 0) {
                have_stat = 1;
            }
            _sclose(efd);
        }

        if (have_stat) {
            /* _sstat 12-byte layout:
             *   0..1:  type    (u16: 1=file, 2=dir)
             *   2:     nlink   (u8)
             *   3:     flags   (u8)
             *   4..5:  size_lo (u16)
             *   6..7:  size_hi (u16)
             *   8..9:  mtime_lo (u16)
             *   10..11: mtime_hi (u16)
             */
            stype = get_u16(statbuf, 0);
            if (stype == 2) dtype = 2;

            flags = statbuf[3] & 255;
            if ((flags & 2) != 0) put_str("ro ");
            else put_str("rw ");

            sz_lo = get_u16(statbuf, 4);
            sz_hi = get_u16(statbuf, 6);
            put_u32_dec(sz_lo, sz_hi);
            _swrite(1, " ", 1);

            mt_lo = get_u16(statbuf, 8);
            mt_hi = get_u16(statbuf, 10);
            put_u32_dec(mt_lo, mt_hi);
            _swrite(1, " ", 1);
        } else {
            put_str("?? ? ? ");
        }
    }

    if (nlen > 0) _swrite(1, d + 4, nlen);
    if (dtype == 2) _swrite(1, "/", 1);
    put_crlf();
}

void list_dir(char *path, int long_fmt) {
    int fd;
    int r;
    fd = _sopen(path);
    if (fd < 0) {
        put_str("ls: open err");
        put_crlf();
        return;
    }
    while (1) {
        r = _sreaddir(fd, dirent);
        if (r <= 0) break;
        if (dirent[4] == 0) continue;
        print_entry(path, dirent, long_fmt);
    }
    _sclose(fd);
}

int main(int ac, char **av) {
    int i;
    int long_fmt;
    int targets;
    char *arg;

    crlf[0] = 13;
    crlf[1] = 10;
    long_fmt = 0;
    targets = 0;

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
            list_dir(".", long_fmt);
        } else {
            list_dir(cwd_buf, long_fmt);
        }
        return 0;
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
            list_dir(arg, long_fmt);
        }
        i = i + 1;
    }
    return 0;
}
