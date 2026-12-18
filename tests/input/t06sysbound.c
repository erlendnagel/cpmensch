int args[16];
int status;
char longarg[113];
char cwd[128];

int main(void) {
    int i;
    int pid;
    if (_smkdir("/tmp/abcdefghijklmno") != 0) return 7;
    if (_schdir("/tmp/abcdefghijklmno") != 0) return 8;
    for (i = 0; i < 111; i = i + 1) longarg[i] = 97;
    longarg[111] = 0;
    args[0] = longarg;
    pid = _sspawnv("chd", args, 1);
    if (pid < 0) return 1;
    if (_swait(pid, &status) != pid) return 2;
    if (status != 41) return 3;
    longarg[111] = 97;
    longarg[112] = 0;
    if (_sspawnv("chd", args, 1) != -1) return 13;
    for (i = 0; i < 16; i = i + 1) args[i] = "x";
    pid = _sspawnv("chd", args, 16);
    if (pid < 0) return 4;
    if (_swait(pid, &status) != pid) return 5;
    if (status != 41) return 6;
    if (_sgetwd(cwd) < 0) return 9;
    if (cwd[17] != 109) return 10;
    if (_schdir("/tmp") != 0) return 11;
    if (_srmdir("abcdefghijklmno") != 0) return 12;
    return 0;
}
