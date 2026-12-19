/* Minimal ls for cc816 / cp/mensch (-l: read-only, size, mtime)                          */
/* | Offset | Size | Field |                                                              */
/* | --- | --- | --- |                                                                    */
/* | `$00` | 1 | `len` — name length (only the first `len` bytes of the name are valid) | */
/* | `$01` | 1 | `type` — entry typ same as inode type (1 = regular file, T_DIR = dirs) | */
/* | `$02` | 2 | `ino` — u16 inode number, little-endian (`de[2] \| de[3] << 8`) |        */
/* | `$04` | 28 | `name` — name characters, padded out to 28 bytes |                      */

char dirent[32];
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
    _swrite(1, s, str_len(s));
}

void put_crlf() {
    _swrite(1, crlf, 2);
}

void put_u32_dec(int lo, int hi) {
    /* Best-effort decimal print for 16-bit/low-word values; */
    /* handles hi==0 directly and avoids 32-bit div helpers.  */
    int i;
    int v;
    if (hi != 0) {
        put_str("0x");
        return;
    }
    v = lo;
    if (v == 0) {
        _swrite(1, "0", 1);
        return;
    }
    i = 0;
    while (v > 0) {
        numbuf[i] = 48 + (v % 10);
        v = v / 10;
        i = i + 1;
    }
    while (i > 0) {
        i = i - 1;
        _swrite(1, numbuf + i, 1);
    }
}

int get_u16(char *b, int off) {
    return (b[off] & 255) | ((b[off + 1] & 255) << 8);
}

int is_readonly(char *b) {
    /* Adjust bit mask if hd6fs v3 stores RO flag elsewhere. */
    int flags;
    flags = b[18] & 255;
    if ((flags & 2) != 0) return 1;
    return 0;
}

void print_entry(char *b, int long_fmt) {
    int nlen;
    int ro;
    int sz_lo;
    int sz_hi;
    int mt_lo;
    int mt_hi;

    if (long_fmt) {
        ro = is_readonly(b);
        if (ro) put_str("ro ");
        else put_str("rw ");

        sz_lo = get_u16(b, 20);
        sz_hi = get_u16(b, 22);
        put_u32_dec(sz_lo, sz_hi);
        _swrite(1, " ", 1);

        mt_lo = get_u16(b, 24);
        mt_hi = get_u16(b, 26);
        put_u32_dec(mt_lo, mt_hi);
        _swrite(1, " ", 1);
    }

    nlen = b[0];
    if (nlen > 28) nlen = 28;
    _swrite(1, b + 4, nlen);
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
        if (dirent[0] == 0) continue;
        print_entry(dirent, long_fmt);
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
