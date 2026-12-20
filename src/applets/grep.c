/* grep.c - basic substring grep for cpmensch / cc816 */

char inbuf[512];
char linebuf[512];
char tmpbuf[128];

int slen(char *s) {
    int n;
    n = 0;
    while (s[n] != 0) {
        n = n + 1;
    }
    return n;
}

int write_all(int fd, char *buf, int len) {
    int off;
    int w;
    off = 0;
    while (off < len) {
        w = _swrite(fd, buf + off, len - off);
        if (w <= 0) {
            return -1;
        }
        off = off + w;
    }
    return 0;
}

int write_str(int fd, char *s) {
    return write_all(fd, s, slen(s));
}

int match_sub(char *line, int linelen, char *pat, int patlen) {
    int i;
    int j;
    if (patlen == 0) {
        return 1;
    }
    if (patlen > linelen) {
        return 0;
    }
    i = 0;
    while (i <= linelen - patlen) {
        j = 0;
        while (j < patlen) {
            if (line[i + j] != pat[j]) {
                break;
            }
            j = j + 1;
        }
        if (j == patlen) {
            return 1;
        }
        i = i + 1;
    }
    return 0;
}

int emit_match(char *fname, int show_name, int linelen) {
    if (show_name) {
        write_str(1, fname);
        tmpbuf[0] = ':';
        write_all(1, tmpbuf, 1);
    }
    write_all(1, linebuf, linelen);
    tmpbuf[0] = '\n';
    write_all(1, tmpbuf, 1);
    return 1;
}

int grep_fd(int fd, char *pat, int patlen, char *fname, int show_name) {
    int n;
    int i;
    int pos;
    int matched;
    char c;

    pos = 0;
    matched = 0;

    while (1) {
        n = _sread(fd, inbuf, 512);
        if (n <= 0) {
            break;
        }
        i = 0;
        while (i < n) {
            c = inbuf[i];
            i = i + 1;
            if (c == '\r') {
                continue;
            }
            if (c == '\n') {
                linebuf[pos] = 0;
                if (match_sub(linebuf, pos, pat, patlen)) {
                    matched = matched + emit_match(fname, show_name, pos);
                }
                pos = 0;
            } else {
                if (pos < 511) {
                    linebuf[pos] = c;
                    pos = pos + 1;
                }
            }
        }
    }

    if (pos > 0) {
        linebuf[pos] = 0;
        if (match_sub(linebuf, pos, pat, patlen)) {
            matched = matched + emit_match(fname, show_name, pos);
        }
    }

    return matched;
}

int main(int argc, char **argv) {
    char *pat;
    int patlen;
    int i;
    int fd;
    int show_name;
    int total;
    int err;

    if (argc < 2) {
        write_str(2, "usage: grep pattern ");
        write_str(2, "[file ...]\n");
        _sexit(2);
    }

    pat = argv[1];
    patlen = slen(pat);
    total = 0;
    err = 0;

    if (argc == 2) {
        total = grep_fd(0, pat, patlen, "", 0);
    } else {
        show_name = (argc > 3);
        i = 2;
        while (i < argc) {
            fd = _sopen(argv[i]);
            if (fd < 0) {
                write_str(2, "grep: cannot open ");
                write_str(2, argv[i]);
                tmpbuf[0] = '\n';
                write_all(2, tmpbuf, 1);
                err = 1;
            } else {
                total = total + grep_fd(fd, pat, patlen, argv[i], show_name);
                _sclose(fd);
            }
            i = i + 1;
        }
    }

    if (err) {
        _sexit(2);
    }
    if (total > 0) {
        _sexit(0);
    }
    _sexit(1);
    return 1;
}