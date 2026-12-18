int fds[2];
int status;
char data[4];

int main(void) {
    int pid;
    if (_spipe(fds) != 0) return 1;
    if (_snonblock(3) != 0) return 10;
    if (_sread(fds[0], data, 3) != -1) return 11;
    if (_serrno() != 11) return 12;
    if (_swrite(fds[1], "abc", 3) != 3) return 2;
    if (_sread(fds[0], data, 3) != 3) return 3;
    if (data[1] != 98) return 4;
    if (_sclose(fds[0]) != 0) return 5;
    if (_sclose(fds[1]) != 0) return 6;
    if (_snonblock(0) != 3) return 13;
    status = 4321;
    pid = _sspawn("hello");
    if (pid < 0) return 7;
    if (_swait(pid, &status) != pid) return 8;
    if (status != 0) return 9;
    return 0;
}
