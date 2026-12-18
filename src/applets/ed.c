/* Minimal ed-style line editor for cc816 / cp/mensch */
/* Commands: a (append), i (insert), d (delete), p (print), */
/*           n (numbered print), 1..N (goto line),          */
/*           s/a/b/ (sub first), w (write), q (quit), Q, ?  */

char fname[128];
char pool[3072];
int  lstart[64];
int  llen[64];
int  nlines;
int  cur;
int  dirty;
int  pool_used;

char cmdbuf[128];
char linebuf[128];
char io_buf[256];
char ch_buf[2];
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

void put_num(int v) {
    int i;
    if (v < 0) {
        _swrite(1, "-", 1);
        v = 0 - v;
    }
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

void copy_bytes(char *dst, char *src, int n) {
    int i;
    i = 0;
    while (i < n) {
        dst[i] = src[i];
        i = i + 1;
    }
}

int parse_int(char *s) {
    int i;
    int v;
    i = 0;
    v = 0;
    while (s[i] >= 48 && s[i] <= 57) {
        v = v * 10 + (s[i] - 48);
        i = i + 1;
    }
    return v;
}

int read_line_fd(int fd, char *dst, int cap) {
    int n;
    int r;
    n = 0;
    while (n < cap - 1) {
        r = _sread(fd, ch_buf, 1);
        if (r <= 0) {
            if (n == 0) return -1;
            break;
        }
        if (ch_buf[0] == 10) break;
        if (ch_buf[0] != 13) {
            dst[n] = ch_buf[0];
            n = n + 1;
        }
    }
    dst[n] = 0;
    return n;
}

int store_line(char *src, int len) {
    int off;
    if (nlines >= 64) return -1;
    if (pool_used + len > 3072) return -1;
    off = pool_used;
    copy_bytes(pool + off, src, len);
    pool_used = pool_used + len;
    return off;
}

void insert_at(int idx, char *src, int len) {
    int i;
    int off;
    off = store_line(src, len);
    if (off < 0) {
        put_str("?mem");
        put_crlf();
        return;
    }
    i = nlines;
    while (i > idx) {
        lstart[i] = lstart[i - 1];
        llen[i] = llen[i - 1];
        i = i - 1;
    }
    lstart[idx] = off;
    llen[idx] = len;
    nlines = nlines + 1;
    cur = idx;
    dirty = 1;
}

void delete_at(int idx) {
    int i;
    if (nlines <= 0 || idx < 0 || idx >= nlines) {
        put_str("?range");
        put_crlf();
        return;
    }
    i = idx;
    while (i + 1 < nlines) {
        lstart[i] = lstart[i + 1];
        llen[i] = llen[i + 1];
        i = i + 1;
    }
    nlines = nlines - 1;
    if (cur >= nlines) cur = nlines - 1;
    if (cur < 0) cur = 0;
    dirty = 1;
}

void print_line(int idx, int numbered) {
    if (nlines <= 0 || idx < 0 || idx >= nlines) {
        put_str("?range");
        put_crlf();
        return;
    }
    if (numbered) {
        put_num(idx + 1);
        _swrite(1, "\t", 1);
    }
    _swrite(1, pool + lstart[idx], llen[idx]);
    put_crlf();
}

void load_file(char *path) {
    int fd;
    int r;
    int i;
    int lpos;
    fd = _sopen(path);
    if (fd < 0) {
        put_str("?open");
        put_crlf();
        return;
    }
    nlines = 0;
    pool_used = 0;
    lpos = 0;
    while (1) {
        r = _sread(fd, io_buf, 256);
        if (r <= 0) break;
        i = 0;
        while (i < r) {
            if (io_buf[i] == 10) {
                insert_at(nlines, linebuf, lpos);
                lpos = 0;
            } else if (io_buf[i] != 13 && lpos < 127) {
                linebuf[lpos] = io_buf[i];
                lpos = lpos + 1;
            }
            i = i + 1;
        }
    }
    if (lpos > 0) insert_at(nlines, linebuf, lpos);
    _sclose(fd);
    cur = 0;
    dirty = 0;
    put_num(pool_used);
    put_crlf();
}

void write_file(char *path) {
    int fd;
    int i;
    int total;
    if (path[0] == 0) {
        put_str("?file");
        put_crlf();
        return;
    }
    fd = _sopenf(path, 2 | 256 | 512);
    if (fd < 0) {
        put_str("?write");
        put_crlf();
        return;
    }
    total = 0;
    i = 0;
    while (i < nlines) {
        _swrite(fd, pool + lstart[i], llen[i]);
        _swrite(fd, crlf + 1, 1);
        total = total + llen[i] + 1;
        i = i + 1;
    }
    _sclose(fd);
    dirty = 0;
    put_num(total);
    put_crlf();
}

void do_input(int after) {
    int pos;
    int n;
    if (after) pos = cur + 1;
    else pos = cur;
    if (nlines == 0) pos = 0;
    while (1) {
        n = read_line_fd(0, linebuf, 128);
        if (n < 0) break;
        if (n == 1 && linebuf[0] == 46) break;
        insert_at(pos, linebuf, n);
        pos = pos + 1;
    }
}

void do_subst(char *cmd) {
    char d;
    int i;
    int o_s;
    int o_len;
    int n_s;
    int n_len;
    int pos;
    int tail;
    if (nlines <= 0) {
        put_str("?range");
        put_crlf();
        return;
    }
    d = cmd[1];
    if (d == 0) return;
    i = 2;
    o_s = i;
    while (cmd[i] != 0 && cmd[i] != d) i = i + 1;
    o_len = i - o_s;
    if (cmd[i] == d) i = i + 1;
    n_s = i;
    while (cmd[i] != 0 && cmd[i] != d) i = i + 1;
    n_len = i - n_s;

    copy_bytes(linebuf, pool + lstart[cur], llen[cur]);
    linebuf[llen[cur]] = 0;
    pos = 0;
    while (pos + o_len <= llen[cur]) {
        int k;
        int match;
        match = 1;
        k = 0;
        while (k < o_len) {
            if (linebuf[pos + k] != cmd[o_s + k]) match = 0;
            k = k + 1;
        }
        if (match && o_len > 0) {
            tail = llen[cur] - (pos + o_len);
            if (pos + n_len + tail >= 128) return;
            copy_bytes(io_buf, linebuf + pos + o_len, tail);
            copy_bytes(linebuf + pos, cmd + n_s, n_len);
            copy_bytes(linebuf + pos + n_len, io_buf, tail);
            insert_at(cur + 1, linebuf, pos + n_len + tail);
            delete_at(cur);
            cur = pos;
            print_line(cur, 0);
            return;
        }
        pos = pos + 1;
    }
    put_str("?nomatch");
    put_crlf();
}

int main(int ac, char **av) {
    int n;
    int warn;
    int i;
    crlf[0] = 13;
    crlf[1] = 10;
    fname[0] = 0;
    nlines = 0;
    cur = 0;
    dirty = 0;
    pool_used = 0;
    warn = 0;

    if (ac >= 2) {
        i = 0;
        while (av[1][i] != 0 && i < 127) {
            fname[i] = av[1][i];
            i = i + 1;
        }
        fname[i] = 0;
        load_file(fname);
    }

    while (1) {
        n = read_line_fd(0, cmdbuf, 128);
        if (n < 0) break;
        if (n == 0) continue;

        if (cmdbuf[0] >= 48 && cmdbuf[0] <= 57) {
            i = parse_int(cmdbuf) - 1;
            if (i < 0 || i >= nlines) {
                put_str("?range");
                put_crlf();
            } else {
                cur = i;
                print_line(cur, 0);
            }
        } else if (cmdbuf[0] == 'a') {
            do_input(1);
            warn = 0;
        } else if (cmdbuf[0] == 'i') {
            do_input(0);
            warn = 0;
        } else if (cmdbuf[0] == 'd') {
            delete_at(cur);
            warn = 0;
        } else if (cmdbuf[0] == 'p') {
            print_line(cur, 0);
        } else if (cmdbuf[0] == 'n') {
            print_line(cur, 1);
        } else if (cmdbuf[0] == 's') {
            do_subst(cmdbuf);
            warn = 0;
        } else if (cmdbuf[0] == 'w') {
            if (n > 2 && cmdbuf[1] == ' ') {
                i = 0;
                while (cmdbuf[2 + i] != 0 && i < 127) {
                    fname[i] = cmdbuf[2 + i];
                    i = i + 1;
                }
                fname[i] = 0;
            }
            write_file(fname);
            warn = 0;
        } else if (cmdbuf[0] == 'Q') {
            break;
        } else if (cmdbuf[0] == 'q') {
            if (dirty && !warn) {
                put_str("?unsaved");
                put_crlf();
                warn = 1;
            } else {
                break;
            }
        } else if (cmdbuf[0] == '?') {
            put_str("a i d p n s/o/n/ w q Q");
            put_crlf();
        } else {
            put_str("?");
            put_crlf();
        }
    }
    return 0;
}
```[cite: 4, 5, 7]