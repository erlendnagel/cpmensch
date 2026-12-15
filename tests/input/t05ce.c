// Phase 3 step 6d sample: globals, arrays, string literal, char pointer,
// break/continue, compound assignment.
// nums = [0,1,4,9,16]; s = 0+1+9+16 = 26 (skip i==2); "Hi!" -> i = 3;
// total = 26 + 3 = 29; crt0 exits with main's return value.
int nums[5];
int total;
int main(void) {
    int i;
    int s;
    char *p;
    for (i = 0; i < 5; i += 1) {
        nums[i] = i * i;
    }
    s = 0;
    for (i = 0; i < 5; i += 1) {
        if (i == 2) continue;
        if (i == 9) break;
        s += nums[i];
    }
    total = s;
    p = "Hi!";
    i = 0;
    while (*p) {
        i += 1;
        p += 1;
    }
    total += i;
    return total;
}
