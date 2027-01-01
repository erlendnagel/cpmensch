char buf[4];
char entry[32];
int values[3];

int classify(char *b, int n) {
    int r;
    r = 0;
    if (n > 0) {
        if (b[0] == 'a') r = r + 1;
        else r = r + 2;
        r = r + 4;
    }
    if (n > 1 && b[1] != 0 && b[1] == 'b') r = r + 8;
    if (n < 0 || b[0] == 'z' || b[0] == 'a') r = r + 16;
    return r;
}

/* the initializer's variable references must not retarget the store */
int init_from_call(char *b, int n) {
    int r = classify(b, n);
    return r;
}

int main(void) {
    int a, b, fd;
    int identifier_one_123456789012345;
    int identifier_two_1234567890123456;
    int identifier_three_123456789012345;
    int local[2] = { 7, 9 };
    int *p;
    char *s;
    long wide;
    if (_sgetpid() <= 0) return 1;
    buf[0] = 'a';
    buf[1] = 'b';
    /* nested if/else and && / || must keep their labels distinct */
    if (classify(buf, 2) != 29) return 2;
    if (init_from_call(buf, 2) != 29) return 16;
    a = 13;
    b = 5;
    if (a - b != 8 || b - a != -8 || a - a != 0) return 3;
    a -= b;
    if (a != 8) return 4;
    values[1] = 20;
    p = values + 2;
    p = p - 1;
    if (*p != 20) return 5;
    identifier_one_123456789012345 = 1;
    identifier_two_1234567890123456 = 2;
    for (a = 0; a < 1; a = a + 1) b = b + 1;
    identifier_three_123456789012345 = 3;
    identifier_three_123456789012345 += 1;
    if (identifier_one_123456789012345 +
        identifier_two_1234567890123456 +
        identifier_three_123456789012345 != 7) return 6;
    goto long_label_1234567890123456789012345;
    return 15;
long_label_1234567890123456789012345:
    if (classify(buf, identifier_two_1234567890123456) != 29) return 12;
    wide = 1234;
    if (wide != 1234) return 7;
    if (local[0] != 7 || local[1] != 9) return 13;
    s = buf;
    s[0] = 'z';
    if (buf[0] != 'z' || s[1] != 'b') return 14;
    fd = _sopen("/");
    if (fd < 0 || _sreaddir(fd, entry) <= 0) return 8;
    if (entry[0] != 4 || entry[4] != 'b' || entry[5] != 'o' ||
        entry[6] != 'o' || entry[7] != 't') return 9;
    p = values;
    p[0] = 17;
    if (values[0] != 17) return 10;
    if (_swrite(1, entry + 4, entry[0]) != 4) return 11;
    _sclose(fd);
    return 42;
}
