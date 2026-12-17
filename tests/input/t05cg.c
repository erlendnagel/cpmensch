void *opaque;
char text[2];
char *p;
char **pp;
int nums[2];
int *q;

int first(char **arg) {
    goto done;
done:
    return **arg;
}

void nop(void *arg) {
    goto done;
done:
    return;
}

int main(void) {
    int n;
    char **localpp;
    void *localv;

    text[0] = 'A';
    text[1] = 'B';
    p = text;
    pp = &p;
    localpp = pp;
    opaque = p;
    localv = opaque;
    n = 0;
    n = 2;
    if (n++ != 2) return 1;
    if (n != 3) return 7;
    if (n-- != 3) return 8;
    if (n != 2) return 9;
    if (first(pp) != 'A') return 2;
    if (*localpp != p) return 12;
    if (p++ != text) return 3;
    if (*p != 'B') return 4;
    nums[0] = 12;
    nums[1] = 34;
    q = nums;
    if (*(q + 1) != 34) return 10;
    q += 1;
    if (*q != 34) return 11;
    nop(localv);
    return 42;
}
