int helper(int x) {
    return x + 1;
}

int main(void) {
    int i;
    long wide;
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
