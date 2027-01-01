/* t07farheap.c - D221 opt-in __far ergonomics guard:
 *   - *p = v far stores (char via _fstore_char, word via _fstore_word)
 *   - __far char *msg = "Q" string-literal initializer (.dword _str0 +
 *     DATA LONG reloc -> ld816 type-3 patch list -> kernel li_patch)
 *   - C-side far-heap descriptor producer: far_heap() returns the
 *     P_FBASE/P_FLEN descriptor as a __far cell; far_write/far_read
 *     exercise MEM_FWRITE/MEM_FREAD (image<->far-heap bounce).
 * The char checks are offset-separated so a word-sized char store or
 * read would corrupt the neighbouring word and fail here.
 * Returns 42 on success; 1..8 identify the failing check. */
__far void *far_heap(int banks);
int far_read(int off, int *buf, int len);
int far_write(int off, int *buf, int len);

__far char *msg = "Q";
int wbuf[2];
int rbuf[2];

int main(void) {
    __far char *hp;
    __far int *ip;
    hp = far_heap(1);
    ip = hp;
    ip = ip + 2;              /* byte-granular far arithmetic */
    *ip = 4919;               /* word store at bank:2..3 */
    *hp = 65;                 /* 'A' — char store at bank:0, 1 byte only */
    if (*hp != 65) return 1;
    if (*ip != 4919) return 2;
    hp = hp + 1;              /* char pointer at bank:1 */
    *hp = 88;                 /* char store at bank:1, must not touch bank:2 */
    if (*hp != 88) return 8;  /* char read must not see bank:2 */
    if (*ip != 4919) return 2;
    if (*msg != 81) return 3; /* 'Q' — string-literal far initializer */
    wbuf[0] = 111;
    wbuf[1] = 222;
    if (far_write(0, wbuf, 4) != 0) return 4;
    rbuf[0] = 0;
    rbuf[1] = 0;
    if (far_read(0, rbuf, 4) != 0) return 5;
    if (rbuf[0] != 111) return 6;
    if (rbuf[1] != 222) return 7;
    return 42;
}
