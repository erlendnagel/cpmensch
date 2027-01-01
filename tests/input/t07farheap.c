/* t07farheap.c - D221/D222 opt-in __far ergonomics guard:
 *   - *p = v far stores (char via _fstore_char, word via _fstore_word)
 *   - __far char *msg = "Q" string-literal initializer (.dword _str0 +
 *     DATA LONG reloc -> ld816 type-3 patch list -> kernel li_patch)
 *   - far struct member access: fpt->x / fpt->y read+write through a
 *     __far struct point * (D222 dogfood; the struct index rides in the
 *     packed aux, so this also guards the D221 prefix-star aux fix —
 *     `point` is struct index 1, and without the fix the member lookup
 *     would search struct 0 `dummy` and fail to compile)
 *   - C-side far-heap descriptor producer: far_heap() returns the
 *     P_FBASE/P_FLEN descriptor as a __far cell; far_write/far_read
 *     exercise MEM_FWRITE/MEM_FREAD (image<->far-heap bounce).
 * The char checks are offset-separated so a word-sized char store or
 * read would corrupt the neighbouring word and fail here.
 * Returns 42 on success; 1..12 identify the failing check. */
__far void *far_heap(int banks);
int far_read(int off, int *buf, int len);
int far_write(int off, int *buf, int len);

struct dummy {
    int z;
};

struct point {
    int x;
    int y;
};

__far char *msg = "Q";
__far struct point *fpt;
int wbuf[2];
int rbuf[2];

int main(void) {
    __far char *hp;
    __far int *ip;
    hp = far_heap(1);
    fpt = hp;                 /* global far struct pointer, same bank */
    fpt = fpt + 4;            /* struct area at bank:4..7 */
    ip = hp;
    ip = ip + 2;              /* word area at bank:2..3 */
    *ip = 4919;               /* word store at bank:2..3 */
    *hp = 65;                 /* 'A' — char store at bank:0, 1 byte only */
    if (*hp != 65) return 1;
    if (*ip != 4919) return 2;
    hp = hp + 1;              /* char pointer at bank:1 */
    *hp = 88;                 /* char store at bank:1, must not touch bank:2 */
    if (*hp != 88) return 8;  /* char read must not see bank:2 */
    if (*ip != 4919) return 2;
    fpt->x = 300;             /* far member write at bank:4..5 */
    fpt->y = 400;             /* far member write at bank:6..7 */
    if (fpt->x != 300) return 9;
    if (fpt->y != 400) return 10;
    if (*msg != 81) return 3; /* 'Q' — string-literal far initializer */
    wbuf[0] = 111;
    wbuf[1] = 222;
    if (far_write(0, wbuf, 4) != 0) return 4;   /* bank:0..3 only */
    rbuf[0] = 0;
    rbuf[1] = 0;
    if (far_read(0, rbuf, 4) != 0) return 5;
    if (rbuf[0] != 111) return 6;
    if (rbuf[1] != 222) return 7;
    if (fpt->x != 300) return 11;   /* struct data survived the bounce */
    if (fpt->y != 400) return 12;
    return 42;
}
