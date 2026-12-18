char *message = "A\nB";
int sentinel = 42;
int *ref = &sentinel;
char exact[3] = "xyz";

int main(void) {
    char text[3] = "a\t";
    if (message[1] != 10) return 1;
    if (message[2] != 'B') return 2;
    if (*ref != 42) return 3;
    if (exact[2] != 'z') return 4;
    if (text[1] != 9) return 5;
    if (text[2] != 0) return 6;
    return 42;
}
