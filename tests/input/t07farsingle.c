int helper(int x) {
    return x + 1;
}

int main(int ac, char **av) {
    char *p;
    int i;
    long wide;
    if (ac != 1 && ac != 2) return 4;   /* D217: kernel must pass argc/argv */
    p = av[0];
    if (p[0] == 0) return 5;
    if (ac == 2) {
        p = av[1];
        if (p[0] != 120) return 6;      /* 'x' */
    }
    i = 0;
    do {
        i = i + 1;
    } while (i < 3);
    wide = 1234;
    if (wide != 1234) return 1;
    if (i != 3) return 3;
    if (helper(helper(40)) != 42) return 2;
    return 42;
}
