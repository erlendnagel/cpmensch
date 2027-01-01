char data[8];
char gwd[64];

int main(void) {
    char loc[4];
    int fd;
    int pid;
    loc[0] = 88;
    loc[1] = 89;
    loc[2] = 0;
    _swrite(1, "FAR1\n", 5);
    if (_swrite(1, loc, 2) != 2) return 21;
    _swrite(1, "\n", 1);
    pid = _sgetpid();
    if (pid <= 0) return 22;
    if (_strlen("abc") != 3) return 23;
    fd = _sopen("/f.txt");
    if (fd < 0) return 24;
    if (_sread(fd, data, 3) != 3) return 25;
    if (data[0] != 102) return 26;
    if (_sclose(fd) != 0) return 27;
    if (_sgetwd(gwd) < 0) return 28;
    _swrite(1, "FAR2\n", 5);
    return 0;
}
