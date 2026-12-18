char cwd[128];
char longpath[128];

int main(void) {
    int i;
    if (_smkdir("/tmp/scdir") != 0) return 1;
    if (_schdir("/tmp/scdir") != 0) return 2;
    if (_sgetwd(cwd) < 0) return 3;
    if (cwd[5] != 115) return 4;
    if (_schdir("/tmp") != 0) return 5;
    if (_srmdir("scdir") != 0) return 6;
    for (i = 0; i < 128; i = i + 1) longpath[i] = 97;
    if (_sopen(longpath) != -1) return 7;
    if (_serrno() != 36) return 12;
    if (_swait(0, 0) != -1) return 8;
    if (_syield() != 0) return 9;
    if (_ssleep(1) != 0) return 10;
    _sexit(0);
    return 11;
}
