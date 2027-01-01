int helper(int x) {
    return x + 1;
}

int sentinel = 42;
int *ref = &sentinel;
char *msg = "Q";
__far int *fref = &sentinel;   /* D220: far init -> .dword LONG reloc */
__far int *fptr;               /* D220: uninitialized far cell -> .dword 0 */

int main(int ac, char **av) {
    char *p;
    int i;
    int loc;
    long wide;
    if (ac != 1 && ac != 2) return 4;   /* D217: kernel must pass argc/argv */
    p = av[0];
    if (p[0] == 0) return 5;
    if (ac == 2) {
        p = av[1];
        if (p[0] != 120) return 6;      /* 'x' */
    }
    if (*ref != 42) return 7;           /* D219: global address initializers */
    if (msg[0] != 81) return 8;         /* 'Q' — far-default DATA relocs */
    i = 0;
    do {
        i = i + 1;
    } while (i < 3);
    wide = 1234;
    if (wide != 1234) return 1;
    if (i != 3) return 3;
    if (helper(helper(40)) != 42) return 2;
    if (*fref != 42) return 9;  /* D220: li_patch rebased DATA bank byte */
    loc = 11;
    fptr = &loc;
    if (*fptr != 11) return 10; /* D220: tagged stack ptr -> bank 0 */
    fptr = &sentinel;
    if (*fptr != 42) return 11; /* D220: image ptr -> bank = DBR */
    return 42;
}
