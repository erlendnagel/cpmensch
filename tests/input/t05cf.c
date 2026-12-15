// Phase 3 step 6e sample: do-while, switch/case/default (fall-through, break),
// goto + labels (backward loop, forward jump).
// do-while: s = 5+4+3+2+1 = 15
// switch 1 (fall-through into default): 15 -> +20 = 35 -> default +5 = 40
// switch 2 (break): 40 -> +1 = 41
// switch 3 (default only): 41 -> +2 = 43
// goto loop: t = 1+2+3 = 6; s = 43+6 = 49; forward goto guard; return 49.
int main(void) {
    int i;
    int s;
    int t;
    i = 5;
    s = 0;
    do {
        s += i;
        i -= 1;
    } while (i > 0);
    switch (s) {
        case 14: s += 2;
        case 15: s += 20;
        default: s += 5;
    }
    switch (s) {
        case 40: s += 1; break;
        default: s += 100;
    }
    switch (s) {
        case 1: s += 50; break;
        default: s += 2;
    }
    i = 1;
    t = 0;
loop:
    t += i;
    i += 1;
    if (i <= 3) goto loop;
    s += t;
    if (s != 49) goto bad;
    return s;
bad:
    return 1;
}
