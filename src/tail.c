// tail.c - Print last N lines of a file or stdin via ring buffer (default 10)
char rbuf[256];
char ring[2048];
int lstarts[64];

int parse_num(int s_addr) {
    int i;
    int v;
    int c;
    char *s;

    s = s_addr;
    v = 0;
    i = 0;
    while (1) {
        c = s[i];
        if (c < 48 || c > 57) break;
        v = v * 10 + (c - 48);
        i = i + 1;
    }
    return v;
}

int main(int ac, int av) {
    int fd;
    int want;
    int argi;
    int n;
    int i;
    int wpos;
    int total;
    int lcnt;
    int lhead;
    int start;
    char *arg;
    char *path;

    want = 10;
    argi = 1;

    if (argi < ac) {
        arg = *(av + 2 * argi);
        if (arg[0] == 45) {
            if (arg[1] == 110 && arg[2] == 0) {
                argi = argi + 1;
                if (argi >= ac) {
                    _swrite(2, "tail: missing count\n", 20);
                    return 2;
                }
                want = parse_num(*(av + 2 * argi));
            } else {
                want = parse_num(arg + 1);
            }
            argi = argi + 1;
        }
    }

    if (want > 63) want = 63;

    fd = 0;
    if (argi < ac) {
        path = *(av + 2 * argi);
        fd = _sopen(path);
        if (fd < 0) {
            _swrite(2, "tail: cannot open file\n", 23);
            return 1;
        }
    }

    if (want <= 0) {
        if (argi < ac) _sclose(fd);
        return 0;
    }

    wpos = 0;
    total = 0;
    lstarts[0] = 0;
    lcnt = 1;
    lhead = 0;

    while (1) {
        n = _sread(fd, rbuf, 256);
        if (n <= 0) break;
        for (i = 0; i < n; i = i + 1) {
            ring[wpos] = rbuf[i];
            wpos = (wpos + 1) & 2047;
            total = total + 1;
            if (rbuf[i] == 10) {
                lstarts[(lhead + lcnt) & 63] = wpos;
                if (lcnt < 64) {
                    lcnt = lcnt + 1;
                } else {
                    lhead = (lhead + 1) & 63;
                }
            }
        }
    }

    if (argi < ac) _sclose(fd);
    if (total == 0) return 0;

    // If the file ended on '\n', the trailing lstarts entry points to EOF
    if (ring[(wpos - 1) & 2047] == 10 && lcnt > 1) {
        lcnt = lcnt - 1;
    }

    if (lcnt <= want) {
        if (total <= 2048) {
            start = 0;
        } else {
            start = wpos;
        }
    } else {
        start = lstarts[(lhead + lcnt - want) & 63];
    }

    if (start < wpos) {
        _swrite(1, ring + start, wpos - start);
    } else {
        _swrite(1, ring + start, 2048 - start);
        if (wpos > 0) _swrite(1, ring, wpos);
    }
    return 0;
}
