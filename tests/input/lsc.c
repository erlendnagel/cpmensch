char path[128];
char de[32];
char line[40];

int main(void) {
    int fd;
    int ino;
    int n;
    int i;
    _sgetwd(path);
    fd = _sopen(path);
    if (fd < 0) return 1;
    _sctl(fd, 2);
    while (1) {
        ino = _sreaddir(fd, de);
        if (ino <= 0) break;
        n = de[0];
        for (i = 0; i < n; i = i + 1) line[i] = de[4 + i];
        line[n] = 13;
        line[n + 1] = 10;
        _swrite(1, line, n + 2);
    }
    _sclose(fd);
    return 0;
}
