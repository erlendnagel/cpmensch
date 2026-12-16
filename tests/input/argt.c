// argt.c - Phase 3 step 6h acceptance: C argv end-to-end on-target.
// crt0 relocates the kernel's bank-0 DP-page argv strings into the image
// bank (_argbuf) and calls main(argc, _argvt); this prints argc and each
// argv[i] via _swrite/_strlen. Globals precede main on purpose: that used
// to misregister the params as external symbols (D148 cc816 fix).
// Run with: argt alpha beta  ->  argc=3 / alpha / beta, exit 0.
char buf[16];
char crlf[2];

int main(int ac, int av) {
    int i;
    int n;
    int j;
    int p;
    crlf[0] = 13;
    crlf[1] = 10;
    _swrite(1, "argc=", 5);
    n = ac;
    j = 0;
    while (n > 0) {
        buf[j] = 48 + n % 10;
        n = n / 10;
        j = j + 1;
    }
    for (i = j - 1; i >= 0; i = i - 1) _swrite(1, buf + i, 1);
    _swrite(1, crlf, 2);
    for (i = 1; i < ac; i = i + 1) {
        p = *(av + 2 * i);
        _swrite(1, p, _strlen(p));
        _swrite(1, crlf, 2);
    }
    return 0;
}
