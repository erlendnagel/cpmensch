int get() {
    return 7;
}

int sum(int a, int b) {
    return a + b;
}

int main(void) {
    char text[8];
    int values[2];
    int guard;
    int i;
    guard = 43;
    i = 4;
    text[0] = '\t';
    text[1] = '\\';
    values[0] = 18;
    values[1] = 19;
    if (text[0] != 9) return 1;
    if (text[1] != 92) return 2;
    if (i++ + 2 != 6) return 3;
    if (sum(i--, get()) != 12) return 4;
    if (i != 4) return 5;
    if (text[0]++ + 1 != 10) return 6;
    if (sum(text[0]--, i) != 14) return 7;
    if (values[0] + values[1] != 37) return 9;
    if (i++ + guard != 47) return 10;
    if (guard != 43) return 8;
    return 42;
}
