int add(int, int);
int add(int left, int right);
void observe(void *);
int *numbers(void);
long wide(void);
long identity(long);
int values[2];

int main(void) {
    long result;
    values[0] = 9;
    values[1] = 42;
    if (*(numbers() + 1) != 42) return 3;
    result = identity(wide());
    if (result != 65538) return 7;
    if (identity(42) != 42) return 8;
    if (identity(-2) != -2) return 9;
    if (add(wide(), 0) != 2) return 10;
    return 42;
}

int add(int left, int right) {
    return left + right;
}

int *numbers(void) {
    return values;
}

long wide(void) {
    long result;
    result = 65538;
    return result;
}

long identity(long n) {
    return n;
}
