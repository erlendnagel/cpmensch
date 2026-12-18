int args[3];
int status;
char cwd[128];
char longarg[113];

int main(void) {
    int pid;
    int i;
    args[0] = "chd";
    args[1] = "alpha";
    args[2] = "beta";
    pid = _sspawnv("chd", args, 3);
    if (pid < 0) return 1;
    if (_swait(pid, &status) != pid) return 2;
    if (status != 37) return 3;
    if (_sgetwd(cwd) < 0) return 4;
    if (cwd[0] != 47) return 5;
    if (_sspawnv("chd", args, 17) != -1) return 6;
    if (_serrno() != 22) return 7;
    for (i = 0; i < 112; i = i + 1) longarg[i] = 97;
    longarg[112] = 0;
    args[0] = longarg;
    if (_sspawnv("chd", args, 1) != -1) return 8;
    if (_serrno() != 36) return 9;
    if (_sgetwd(cwd) < 0) return 10;
    if (cwd[0] != 47) return 11;
    return 0;
}
