int main(void) {
    if (_sgetpid() <= 0) return 1;
    return 42;
}
