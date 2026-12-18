char data[8];

int main(void) {
    int fd;
    int other;
    fd = _sopenf("/tmp/scfile", 772);
    if (fd < 0) return 5;
    if (_swrite(fd, "abcd", 4) != 4) return 6;
    if (_sseek(fd, 1, 0) != 0) return 7;
    if (_sread(fd, data, 3) != 3) return 8;
    if (data[0] != 98) return 9;
    other = _sdup(fd, 255);
    if (other < 0) return 10;
    if (_sclose(fd) != 0) return 11;
    if (_sclose(other) != 0) return 12;
    if (_sclose(other) != -1) return 13;
    if (_sunlink("/tmp/scfile") != 0) return 14;
    if (_sgetpid() <= 0) return 18;
    return 0;
}
