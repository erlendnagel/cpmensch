/* Minimal ed-style line editor for cc816 / cp/mensch */
/* Commands: a (append), i (insert), d (delete), p (print), */
/*           n (numbered print), 1..N, $, +, -, =, f,       */
/*           s/a/b/ (sub first), w (write), q (quit), Q, ?  */

#include <errno.h>
#include <syscalls.h>

char fname[128];
/* Keep these sizes paired with store_line and insert_at until a header can name them. */
char pool[10240];
int  lstart[512];
int  llen[512];
int  nlines;
int  cur;
int  dirty;
int  pool_used;
int  echo;      /* stdin is the console, which does not echo by itself */
int  after_cr;

char cmdbuf[130];
char linebuf[128];
char io_buf[256];
char numbuf[16];
char crlf[2];
char erase[3];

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

void report_long_line() {
    put_str("?line too long");
    put_crlf();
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

int read_line(int fd, char *dst, int cap) {
    int n;
    int r;
    int overflow;
    char ch;
    n = 0;
    overflow = 0;
    while (1) {
        /* cc816 stores char locals in words; _sread writes only one byte. */
        ch = 0;
        r = _sread(fd, &ch, 1);
        if (r < 0 && _serrno() == EAGAIN) continue;
        if (r < 0) return -2;
        if (r == 0) {
            if (n == 0 && !overflow) return -1;
            break;
        }
        /* Terminals send CR for Enter; swallow the LF of a CRLF pair. */
        if (ch == 10 && after_cr) {
            after_cr = 0;
            continue;
        }
        after_cr = ch == 13;
        if (ch == 10 || ch == 13) {
            if (echo) put_crlf();
            break;
        }
        if (echo && (ch == 8 || ch == 127) && !overflow) {
            if (n > 0) {
                n = n - 1;
                _swrite(1, erase, 3);
            }
        } else if (n < cap - 1) {
            dst[n] = ch;
            n = n + 1;
            if (echo) _swrite(1, &ch, 1);
        } else {
            overflow = 1;
        }
    }
    dst[n] = 0;
    if (overflow) return -3;
    return n;
}

int store_line(char *src, int len) {
    int off;
    if (pool_used + len > 10240) return -1;
    off = pool_used;
    copy_bytes(pool + off, src, len);
    pool_used = pool_used + len;
    return off;
}

int insert_at(int idx, char *src, int len) {
    int i;
    int off;
    off = -1;
    if (nlines < 512) off = store_line(src, len);
    if (off < 0) {
        put_str("?mem");
        put_crlf();
        return -1;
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
    return 0;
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

void print_status() {
    put_str("file: ");
    if (fname[0] == 0) put_str("(none)");
    else put_str(fname);
    put_crlf();
    put_str("lines: ");
    put_num(nlines);
    put_crlf();
    put_str("current: ");
    if (nlines == 0) put_num(0);
    else put_num(cur + 1);
    put_crlf();
    put_str("status: ");
    if (dirty) put_str("modified");
    else put_str("unmodified");
    put_crlf();
    put_str("pool: ");
    put_num(pool_used);
    put_str(" bytes");
    put_crlf();
}

void load_file(char *path) {
    int fd;
    int r;
    int i;
    int lpos;
    int total;
    int overflow;
    int line_overflow;
    fd = _sopen(path);
    if (fd < 0) {
        if (_serrno() == 2) { /* ENOENT; named once errno.h lands with cpp P0 */
            nlines = 0;
            pool_used = 0;
            dirty = 0;
            return;
        }
        put_str("?open");
        put_crlf();
        return;
    }
    nlines = 0;
    pool_used = 0;
    lpos = 0;
    total = 0;
    overflow = 0;
    line_overflow = 0;
    while (1) {
        r = _sread(fd, io_buf, 256);
        if (r < 0) {
            put_str("?read");
            put_crlf();
            if (overflow) report_long_line();
            dirty = 1;
            _sclose(fd);
            return;
        }
        if (r == 0) break;
        total = total + r;
        i = 0;
        while (i < r) {
            if (io_buf[i] == 10) {
                if (!line_overflow && insert_at(nlines, linebuf, lpos) < 0) {
                    if (overflow) report_long_line();
                    dirty = 1;
                    _sclose(fd);
                    return;
                }
                lpos = 0;
                line_overflow = 0;
            } else if (io_buf[i] != 13) {
                if (lpos < 127) {
                    linebuf[lpos] = io_buf[i];
                    lpos = lpos + 1;
                } else {
                    overflow = 1;
                    line_overflow = 1;
                }
            }
            i = i + 1;
        }
    }
    if (lpos > 0 && !line_overflow && insert_at(nlines, linebuf, lpos) < 0) {
        if (overflow) report_long_line();
        dirty = 1;
        _sclose(fd);
        return;
    }
    if (_sclose(fd) < 0) {
        put_str("?read");
        put_crlf();
        if (overflow) report_long_line();
        dirty = 1;
        return;
    }
    if (nlines > 0)
        cur = nlines - 1;
    else
        cur = 0;

    dirty = overflow;
    put_num(total);
    put_crlf();
    if (overflow) report_long_line();
}

int write_all(int fd, char *buf, int len) {
    int n;
    while (len > 0) {
        n = _swrite(fd, buf, len);
        if (n <= 0) return -1;
        buf = buf + n;
        len = len - n;
    }
    return 0;
}

int write_file(char *path) {
    int fd;
    int i;
    int total;
    int failed;
    char newline;
    if (path[0] == 0) {
        put_str("?file");
        put_crlf();
        return -1;
    }
    fd = _sopenf(path, 2 | 256 | 512);
    if (fd < 0) {
        put_str("?write");
        put_crlf();
        return -1;
    }
    total = 0;
    i = 0;
    failed = 0;
    newline = 10;
    while (i < nlines) {
        if (write_all(fd, pool + lstart[i], llen[i]) < 0 ||
            write_all(fd, &newline, 1) < 0) {
            failed = 1;
            break;
        }
        total = total + llen[i] + 1;
        i = i + 1;
    }
    if (_sclose(fd) < 0) failed = 1;
    if (failed) {
        put_str("?write");
        put_crlf();
        return -1;
    }
    dirty = 0;
    put_num(total);
    put_crlf();
    return 0;
}

void do_input(int after) {
    int pos;
    int n;
    if (after) pos = cur + 1;
    else pos = cur;
    if (nlines == 0) pos = 0;
    while (1) {
        n = read_line(0, linebuf, 128);
        if (n == -2) {
            put_str("?read");
            put_crlf();
            break;
        }
        if (n == -3) {
            report_long_line();
            continue;
        }
        if (n < 0) break;
        if (n == 1 && linebuf[0] == 46) break;
        if (insert_at(pos, linebuf, n) == 0) pos = pos + 1;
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
    int k;
    int match;
    int off;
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
        match = 1;
        k = 0;
        while (k < o_len) {
            if (linebuf[pos + k] != cmd[o_s + k]) match = 0;
            k = k + 1;
        }
        if (match && o_len > 0) {
            tail = llen[cur] - (pos + o_len);
            if (pos + n_len + tail >= 128) {
                put_str("?mem");
                put_crlf();
                return;
            }
            copy_bytes(io_buf, linebuf + pos + o_len, tail);
            copy_bytes(linebuf + pos, cmd + n_s, n_len);
            copy_bytes(linebuf + pos + n_len, io_buf, tail);
            off = store_line(linebuf, pos + n_len + tail);
            if (off < 0) {
                put_str("?mem");
                put_crlf();
                return;
            }
            lstart[cur] = off;
            llen[cur] = pos + n_len + tail;
            dirty = 1;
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
    char *arg;
    crlf[0] = 13;
    crlf[1] = 10;
    erase[0] = 8;   /* cc816 has no backspace escape */
    erase[1] = 32;
    erase[2] = 8;
    fname[0] = 0;
    nlines = 0;
    cur = 0;
    dirty = 0;
    pool_used = 0;
    warn = 0;
    after_cr = 0;
    /* Device 0 alone also matches pipe 0, whose read end rejects writes. */
    echo = _sctl(0, CTL_GETDEV) == 0 && _swrite(0, crlf, 0) == 0;

    if (ac >= 2) {
        i = 0;
        arg = av[1];
        if (str_len(arg) > 127) {
            put_str("?filename too long");
            put_crlf();
            return 1;
        }
        while (arg[i] != 0) {
            fname[i] = arg[i];
            i = i + 1;
        }
        fname[i] = 0;
        load_file(fname);
    }

    while (1) {
        n = read_line(0, cmdbuf, 130);
        if (n == -2) {
            put_str("?read");
            put_crlf();
            return 1;
        }
        if (n == -3) {
            if (cmdbuf[0] == 'w' && cmdbuf[1] == ' ')
                put_str("?filename too long");
            else
                put_str("?line too long");
            put_crlf();
            warn = 0;
            continue;
        }
        if (n < 0) break;
        if (n != 0 && cmdbuf[0] != 'q') warn = 0;

        if (n == 0) {
        } else if (cmdbuf[0] >= 48 && cmdbuf[0] <= 57) {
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
        } else if (cmdbuf[0] == '$') {
            if (nlines == 0) {
                put_str("?range");
                put_crlf();
            } else {
                cur = nlines - 1;
                print_line(cur, 0);
            }
        } else if (cmdbuf[0] == '+' || cmdbuf[0] == '-') {
            i = cur;
            if (cmdbuf[0] == '+') i = i + 1;
            else i = i - 1;
            if (nlines == 0 || i < 0 || i >= nlines) {
                put_str("?range");
                put_crlf();
            } else {
                cur = i;
                print_line(cur, 0);
            }
        } else if (cmdbuf[0] == '=') {
            if (nlines == 0) put_num(0);
            else put_num(cur + 1);
            put_crlf();
        } else if (cmdbuf[0] == 'f') {
            print_status();
        } else if (cmdbuf[0] == 's') {
            do_subst(cmdbuf);
            warn = 0;
        } else if (cmdbuf[0] == 'w') {
            if (n > 2 && cmdbuf[1] == ' ') {
                if (write_file(cmdbuf + 2) == 0) {
                    i = 0;
                    while (cmdbuf[2 + i] != 0) {
                        fname[i] = cmdbuf[2 + i];
                        i = i + 1;
                    }
                    fname[i] = 0;
                }
            } else write_file(fname);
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
            put_str("a i d p n $ + - = f s/o/n/ w q Q");
            put_crlf();
        } else {
            put_str("?");
            put_crlf();
        }
    }
    return 0;
}
