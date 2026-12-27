#ifndef CPM_BUF_H
#define CPM_BUF_H

/* Buffers borrow the active heap; init after hinit and discard before
 * hreset/hinit. Growth copies data into a new arena allocation; old
 * allocations and any borrowed data pointers remain allocated but stale.
 * reset keeps capacity; term adds a NUL without changing length.
 * reserve takes the required total capacity, not extra space.
 * Mutators return 0 on success and -1 on invalid size or arena OOM.
 * A failed operation leaves existing contents and length unchanged. */
struct buf {
    char *data;
    int len;
    int cap;
};

void buf_init(struct buf *b);
int buf_reserve(struct buf *b, int need);
int buf_putc(struct buf *b, int c);
int buf_write(struct buf *b, char *src, int len);
int buf_term(struct buf *b);
void buf_reset(struct buf *b);

#endif
