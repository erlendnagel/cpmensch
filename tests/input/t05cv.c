long widen(unsigned);
long echo(long);

int main(void) {
    unsigned n;
    n = 65535;
    if (widen(n) < 0) return 1;
    if (echo(n) < 0) return 2;
    if (echo(-2) >= 0) return 3;
    return 42;
}

long widen(unsigned n) {
    return n;
}

long echo(long n) {
    return n;
}
