// Phase 3 step 6b sample: locals, assignment, if/else, while, for.
int main(void) {
    int sum;
    int i;
    sum = 0;
    for (i = 1; i <= 10; i = i + 1) {
        sum = sum + i;
    }
    if (sum == 55) {
        i = 42;
    } else {
        i = 0;
    }
    while (i > 40) {
        i = i - 1;
    }
    return i + 2;
}
