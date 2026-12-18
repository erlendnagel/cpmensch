/* Global values and partial arrays. */
int g = (2 * 3) - 9;
char letters[5] = "Hi";
int numbers[3] = {2 * 2, 1 + 4,};
char raw[3] = {65, 66, 67};

int main(void) {
    int a[3] = {g + 4, numbers[1],};
    char text[5] = "ok";
    char bytes[3] = {1, 2, 3};
    int result = 0;
    /* A multiline comment with a * and // inside.
       The slash / and stars ** do not close it. */
    result = a[0] + a[1] + a[2];
    if (result != 6) return 1;
    if (letters[0] != 'H') return 2;
    if (letters[2] != 0) return 3;
    if (numbers[2] != 0) return 4;
    if (raw[2] != 'C') return 5;
    if (text[0] != 'o') return 6;
    if (text[2] != 0) return 7;
    if (bytes[2] != 3) return 8;
    if (8 / 2 != 4) return 9;
    return 42;
}
