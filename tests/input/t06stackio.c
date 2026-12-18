char global_buf[4];
int read_byte_fd(int fd, char *dst) {
    return _sread(fd, dst, 1);
}
int write_byte_fd(int fd, char *src) {
    return _swrite(fd, src, 1);
}
int read_line_fd(int fd, char *dst, int cap) {
    int n;
    int r;
    char ch;
    n = 0;
    ch = 0;
    while (n < cap) {
        r = _sread(fd, &ch, 1);
        if (r != 1) return n;
        if (ch == 10) return n;
        dst[n] = ch;
        n = n + 1;
        ch = 0;
    }
    return n;
}
int main(void) {
    char line[4];
    char ch;
    int fd;
    int outfd;
    int n;
    int r;
    r = ptr_test();
    if (r != 42) return 30;
    fd = _sopen("/tmp/in.txt");
    if (fd < 0) return 10;
    if (_sread(fd, global_buf, 2) != 2) return 11;
    if (global_buf[0] != 65 || global_buf[1] != 10) return 12;
    ch = 0;
    if (_sread(fd, &ch, 1) != 1) return 13;
    if (ch != 66) return 14;
    n = read_line_fd(fd, line, 4);
    if (n != 1 || line[0] != 67) return 15;
    if (read_byte_fd(fd, line) != 1 || line[0] != 90) return 16;
    if (_sread(fd, line, 1) != 0) return 17;
    if (_sclose(fd) != 0) return 18;
    if (_sread(-1, &ch, 1) != -1) return 19;
    outfd = _sopenf("/tmp/stackptr.out", 772);
    if (outfd < 0) return 20;
    line[0] = 88;
    if (write_byte_fd(outfd, line) != 1) return 21;
    ch = 90;
    if (_swrite(outfd, &ch, 1) != 1) return 22;
    if (_swrite(-1, &ch, 1) != -1) return 23;
    global_buf[0] = 89;
    if (_swrite(outfd, global_buf, 1) != 1) return 31;
    if (_sclose(outfd) != 0) return 24;
    if (_sclose(outfd) != -1) return 32;
    fd = _sopen("/tmp/stackptr.out");
    if (fd < 0) return 25;
    if (_sread(fd, global_buf, 3) != 3) return 26;
    if (global_buf[0] != 88 || global_buf[1] != 90 || global_buf[2] != 89) return 27;
    if (_sclose(fd) != 0) return 28;
    if (_sunlink("/tmp/stackptr.out") != 0) return 29;
    return 42;
}
