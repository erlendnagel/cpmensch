unsigned int st[6];
unsigned int oldlo;
unsigned int oldhi;

int fail(char *tag, int len) {
    _swrite(1, tag, len);
    return 1;
}

int main() {
    int fd;
    int dir;
    fd = _sopenf("/tmp/x", 260);
    if (fd < 0) return fail("FAIL open\n", 10);
    if (_swrite(fd, "hello", 5) != 5) return fail("FAIL write1\n", 12);
    if (_sstat(fd, st) < 0) return fail("FAIL stat1\n", 11);
    if (st[0] != 1 || st[1] != 1 || st[2] != 5 ||
        st[3] != 0) return fail("FAIL fields1\n", 13);
    oldlo = st[4];
    oldhi = st[5];
    if (_swrite(fd, "more", 4) != 4) return fail("FAIL write2\n", 12);
    if (_sstat(fd, st) < 0) return fail("FAIL stat2\n", 11);
    if (st[4] == 0 && st[5] == 0) return fail("FAIL zero\n", 10);
    if (st[5] != oldhi) {
        if (st[5] < oldhi) return fail("FAIL high\n", 10);
    } else if (st[4] != oldlo) {
        if (st[4] < oldlo) return fail("FAIL low\n", 9);
    }
    if (st[2] != 9 || st[3] != 0) return fail("FAIL size2\n", 11);
    dir = _sopen("/");
    if (dir < 0) return fail("FAIL diropen\n", 13);
    if (_sstat(dir, st) < 0) return fail("FAIL dirstat\n", 13);
    if (st[0] != 2) return fail("FAIL dirtype\n", 13);
    st[0] = 0xA55A;
    st[1] = 0x5AA5;
    st[2] = 0x1234;
    st[3] = 0x4321;
    st[4] = 0x9876;
    st[5] = 0x6789;
    if (_sstat(99, st) != -1) return fail("FAIL badfd\n", 11);
    if (st[0] != 0xA55A || st[1] != 0x5AA5 ||
        st[2] != 0x1234 || st[3] != 0x4321 ||
        st[4] != 0x9876 || st[5] != 0x6789) return fail("FAIL sentinel\n", 14);
    _swrite(1, "type: 1\n", 8);
    _swrite(1, "nlink: 1\n", 9);
    _swrite(1, "flags: 0\n", 9);
    _swrite(1, "size: 5\n", 8);
    _swrite(1, "mtime: valid\n", 13);
    _swrite(1, "dir: 2\n", 7);
    _swrite(1, "badfd: untouched\n", 17);
    _swrite(1, "STATTESTEND\n", 12);
    return 0;
}
