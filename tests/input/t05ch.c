int nums[2];
char text[2];

int main(void) {
    char *p;
    nums[0] = 12;
    text[1] = 'B';
    p = text;
    if (nums[0]++ != 12) return 1;
    if (nums[0] != 13) return 2;
    if (text[1]-- != 'B') return 3;
    if (text[1] != 'A') return 4;
    if (p[1]++ != 'A') return 5;
    if (text[1] != 'B') return 6;
    return 42;
}
