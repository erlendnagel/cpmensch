// cat.c - Concatenate files or stdin to stdout for CP/Mensch
char buf[256];

int copy_fd(int fd) {
    int n;
    while (1) {
        n = _sread(fd, buf, 256);
        if (n <= 0) break;
        _swrite(1, buf, n);
    }
    return 0;
}

int main(int ac, int av) {
    int i;
    int fd;
    char *path;

    if (ac <= 1) {
        copy_fd(0);
        return 0;
    }

    for (i = 1; i < ac; i = i + 1) {
        path = *(av + 2 * i);
        fd = _sopen(path);
        if (fd < 0) {
            _swrite(2, "cat: cannot open ", 17);
            _swrite(2, path, _strlen(path));
            _swrite(2, "\n", 1);
            return 1;
        }
        copy_fd(fd);
        _sclose(fd);
    }
    return 0;
}
