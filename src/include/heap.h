#ifndef CPM_HEAP_H
#define CPM_HEAP_H

/* One near arena in the image/DBR bank, not tagged stack or MEM_SBRK banks.
 * base must be an even image address below $C000, and base + cap must
 * not exceed $C000; cap must be 1..32766.
 * the caller owns the storage and keeps it alive until reset/reinit.
 * Allocations are even-aligned, never individually freed, and return 0
 * on invalid input or exhaustion. hreset invalidates every allocation,
 * including all buffers backed by the arena. Not reentrant. */
int hinit(char *base, int cap);
char *halloc(int size);
void hreset(void);

#endif
