char buf[4];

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

int main(void) {
    if (_sgetpid() <= 0) return 1;
    buf[0] = 'a';
    buf[1] = 'b';
    /* nested if/else and && / || must keep their labels distinct */
    if (classify(buf, 2) != 29) return 2;
    return 42;
}
