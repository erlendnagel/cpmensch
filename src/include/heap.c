#include <heap.h>

char *heap_base;
int heap_cap;
int heap_used;

int hinit(char *base, int cap) {
    unsigned int address;
    heap_base = 0;
    heap_cap = 0;
    heap_used = 0;
    if (base == 0 || (base & 1) != 0 || cap <= 0 || cap > 32766) return -1;
    address = base;
    /* cc816 currently miscompiles unsigned >=; use an equivalent >. */
    if (address > 49151 || cap > 49152 - address) return -1;
    heap_base = base;
    heap_cap = cap;
    return 0;
}

char *halloc(int size) {
    char *result;
    int rounded;
    if (heap_base == 0 || size <= 0 || size > 32766) return 0;
    rounded = (size + 1) & 32766;
    if (rounded > heap_cap - heap_used) return 0;
    result = heap_base + heap_used;
    heap_used = heap_used + rounded;
    return result;
}

void hreset(void) {
    heap_used = 0;
}
