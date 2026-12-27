#include <heap.h>
#include <buf.h>

void buf_init(struct buf *b) {
    b->data = 0;
    b->len = 0;
    b->cap = 0;
}

int buf_reserve(struct buf *b, int need) {
    int cap;
    int i;
    char *p;
    char *old;
    if (need < 0 || need > 32766) return -1;
    if (need <= b->cap) return 0;
    cap = b->cap;
    if (cap == 0) cap = 16;
    while (cap < need) {
        if (cap > 16383) cap = 32766;
        else cap = cap + cap;
    }
    p = halloc(cap);
    if (p == 0) return -1;
    old = b->data;
    i = 0;
    while (i < b->len) {
        p[i] = old[i];
        i = i + 1;
    }
    b->data = p;
    b->cap = cap;
    return 0;
}

int buf_putc(struct buf *b, int c) {
    char *p;
    if (b->len >= 32766 || buf_reserve(b, b->len + 1) < 0) return -1;
    p = b->data;
    p[b->len] = c;
    b->len = b->len + 1;
    return 0;
}

int buf_write(struct buf *b, char *src, int len) {
    int i;
    char *p;
    if (len < 0 || len > 32766 - b->len) return -1;
    if (len > 0 && src == 0) return -1;
    if (buf_reserve(b, b->len + len) < 0) return -1;
    p = b->data;
    i = 0;
    while (i < len) {
        p[b->len + i] = src[i];
        i = i + 1;
    }
    b->len = b->len + len;
    return 0;
}

int buf_term(struct buf *b) {
    char *p;
    if (b->len >= 32766 || buf_reserve(b, b->len + 1) < 0) return -1;
    p = b->data;
    p[b->len] = 0;
    return 0;
}

void buf_reset(struct buf *b) {
    b->len = 0;
}
