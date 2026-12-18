int global_x;
int read_int(int *p) {
    return *p;
}
int write_int(int *p, int v) {
    p[0] = v;
    return *p;
}
int *same_int(int *p) {
    return p;
}
int ptr_test(void) {
    int x;
    int y;
    int *p;
    char local[2];
    char *cp;
    x = 0;
    y = 0;
    p = &x;
    p[0] = 11;
    if (x != 11) return 1;
    if (read_int(p) != 11) return 2;
    if (write_int(p, 12) != 12 || x != 12) return 3;
    p = same_int(&y);
    p[0] = 13;
    if (y != 13) return 4;
    p = &global_x;
    p[0] = 14;
    if (read_int(p) != 14 || global_x != 14) return 5;
    local[0] = 7;
    local[1] = 9;
    cp = local;
    if (cp[0] != 7 || cp[1] != 9) return 6;
    cp[0] = 8;
    if (local[0] != 8) return 7;
    cp = cp + 1;
    if (*cp != 9) return 8;
    cp[0] = 10;
    if (local[1] != 10) return 9;
    return 42;
}
