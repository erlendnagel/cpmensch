// grep.c - Search for a fixed substring in a file or stdin
char rbuf[256];
char line[256];

int match_line(int len, int pat_addr, int plen) {
    int i;
    int j;
    int ok;
    char *pat;

    pat = pat_addr;
    if (plen == 0) return 1;
    if (len < plen) return 0;

    for (i = 0; i <= len - plen; i = i + 1) {
        ok = 1;
        for (j = 0; j < plen; j = j + 1) {
            if (line[i + j] != pat[j]) {
                ok = 0;
                break;
            }
        }
        if (ok) return 1;
    }
    return 0;
}

int main(int ac, int av) {
    int fd;
    int n;
    int i;
    int lpos;
    int c;
    int pat;
    int plen;
    char *path;

    if (ac < 2) {
        _swrite(2, "usage: grep pattern [file]\n", 27);
        return 2;
    }

    pat = *(av + 2);
    plen = _strlen(pat);

    fd = 0;
    if (ac > 2) {
        path = *(av + 4);
        fd = _sopen(path);
        if (fd < 0) {
            _swrite(2, "grep: cannot open file\n", 23);
            return 1;
        }
    }

    lpos = 0;
    while (1) {
        n = _sread(fd, rbuf, 256);
        if (n <= 0) break;
        for (i = 0; i < n; i = i + 1) {
            c = rbuf[i];
            if (c == 13) continue;
            if (c == 10) {
                if (match_line(lpos, pat, plen)) {
                    _swrite(1, line, lpos);
                    _swrite(1, "\r\n", 2);
                }
                lpos = 0;
            } else {
                if (lpos < 255) {
                    line[lpos] = c;
                    lpos = lpos + 1;
                }
            }
        }
    }

    if (lpos > 0) {
        if (match_line(lpos, pat, plen)) {
            _swrite(1, line, lpos);
            _swrite(1, "\r\n", 2);
        }
    }

    if (ac > 2) _sclose(fd);
    return 0;
}
