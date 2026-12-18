int main(int argc, char **argv) {
    char *arg;
    if (argc != 3) return 41;
    arg = argv[1];
    if (arg[0] != 97) return 42;
    arg = argv[2];
    if (arg[0] != 98) return 43;
    return 37;
}
