// head.c - Print first N lines of a file or stdin (default 10)
char buf[256];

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
    int limit;
    int argi;
    int n;
    int i;
    int lines;
    char *arg;
    char *path;

    limit = 10;
    argi = 1;

    if (argi < ac) {
        arg = *(av + 2 * argi);
        if (arg[0] == 45) {
            if (arg[1] == 110 && arg[2] == 0) {
                argi = argi + 1;
                if (argi >= ac) {
                    _swrite(2, "head: missing count\n", 20);
                    return 2;
                }
                limit = parse_num(*(av + 2 * argi));
            } else {
                limit = parse_num(arg + 1);
            }
            argi = argi + 1;
        }
    }

    fd = 0;
    if (argi < ac) {
        path = *(av + 2 * argi);
        fd = _sopen(path);
        if (fd < 0) {
            _swrite(2, "head: cannot open file\n", 23);
            return 1;
        }
    }

    if (limit <= 0) {
        if (argi < ac) _sclose(fd);
        return 0;
    }

    lines = 0;
    while (lines < limit) {
        n = _sread(fd, buf, 256);
        if (n <= 0) break;
        for (i = 0; i < n; i = i + 1) {
            if (buf[i] == 10) {
                lines = lines + 1;
                if (lines == limit) {
                    _swrite(1, buf, i + 1);
                    break;
                }
            }
        }
        if (lines < limit) {
            _swrite(1, buf, n);
        }
    }

    if (argi < ac) _sclose(fd);
    return 0;
}
