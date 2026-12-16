// wc.c - Count lines, words, and bytes for CP/Mensch
char buf[256];
char numbuf[16];

int print_long(long v) {
    int j;
    int d;
    long rem;

    if (v == 0) {
        _swrite(1, "0", 1);
        return 0;
    }
    j = 0;
    while (v > 0) {
        rem = v % 10;
        d = rem;
        numbuf[j] = 48 + d;
        v = v / 10;
        j = j + 1;
    }
    while (j > 0) {
        j = j - 1;
        _swrite(1, numbuf + j, 1);
    }
    return 0;
}

int main(int ac, int av) {
    int fd;
    int n;
    int i;
    int in_word;
    int c;
    char *path;
    long lines;
    long words;
    long bytes;

    fd = 0;
    if (ac > 1) {
        path = *(av + 2);
        fd = _sopen(path);
        if (fd < 0) {
            _swrite(2, "wc: open failed\n", 16);
            return 1;
        }
    }

    lines = 0;
    words = 0;
    bytes = 0;
    in_word = 0;

    while (1) {
        n = _sread(fd, buf, 256);
        if (n <= 0) break;
        bytes = bytes + n;
        for (i = 0; i < n; i = i + 1) {
            c = buf[i];
            if (c == 10) {
                lines = lines + 1;
            }
            if (c == 32 || c == 9 || c == 10 || c == 13) {
                in_word = 0;
            } else {
                if (in_word == 0) {
                    in_word = 1;
                    words = words + 1;
                }
            }
        }
    }

    if (ac > 1) _sclose(fd);

    _swrite(1, " ", 1);
    print_long(lines);
    _swrite(1, " ", 1);
    print_long(words);
    _swrite(1, " ", 1);
    print_long(bytes);
    if (ac > 1) {
        _swrite(1, " ", 1);
        _swrite(1, path, _strlen(path));
    }
    _swrite(1, "\n", 1);
    return 0;
}
