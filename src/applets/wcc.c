/* wc.c - cc816-compatible 1D-array version */

int WANT_LINES;
int WANT_WORDS;
int WANT_BYTES;
int WANT_MAXLN;
int EAGAIN_VAL;

char g_buf[256];
char g_num[16];
char g_sp[2] = " ";
char g_nl[2] = "\n";
char g_total[8] = "total";

int g_want;
unsigned int g_tot_l;
unsigned int g_tot_w;
unsigned int g_tot_b;
unsigned int g_tot_m;

void write_all(char *s, int n) {
    int off;
    int r;
    off = 0;
    while (off < n) {
        r = _swrite(1, s + off, n - off);
        if (r < 0) {
            if (_serrno() == EAGAIN_VAL) {
                continue;
            }
            return;
        }
        if (r == 0) {
            return;
        }
        off += r;
    }
}

void put_s(char *s) {
    int n;
    n = 0;
    while (s[n] != 0) {
        n++;
    }
    if (n > 0) {
        write_all(s, n);
    }
}

int read_retry(int fd, char *buf, int n) {
    int r;
    r = _sread(fd, buf, n);
    while (r < 0 && _serrno() == EAGAIN_VAL) {
        r = _sread(fd, buf, n);
    }
    return r;
}

void put_uint_pad(unsigned int v, int width) {
    int i;
    int j;
    unsigned int q;

    i = 0;
    if (v == 0) {
        g_num[i] = '0';
        i++;
    } else {
        while (v > 0 && i < 14) {
            q = v / 10;
            g_num[i] = '0' + (v - q * 10);
            i++;
            v = q;
        }
    }

    j = i;
    while (j < width) {
        write_all(g_sp, 1);
        j++;
    }

    while (i > 0) {
        i--;
        write_all(g_num + i, 1);
    }
}

void print_counts(unsigned int lines, unsigned int words, unsigned int bytes,
                  unsigned int maxln, char *label) {
    int need_sp;
    need_sp = 0;

    if (g_want & WANT_LINES) {
        put_uint_pad(lines, 7);
        need_sp = 1;
    }
    if (g_want & WANT_WORDS) {
        if (need_sp) {
            write_all(g_sp, 1);
        }
        put_uint_pad(words, 7);
        need_sp = 1;
    }
    if (g_want & WANT_BYTES) {
        if (need_sp) {
            write_all(g_sp, 1);
        }
        put_uint_pad(bytes, 7);
        need_sp = 1;
    }
    if (g_want & WANT_MAXLN) {
        if (need_sp) {
            write_all(g_sp, 1);
        }
        put_uint_pad(maxln, 7);
        need_sp = 1;
    }
    if (label != 0) {
        write_all(g_sp, 1);
        put_s(label);
    }
    write_all(g_nl, 1);
}

void count_fd(int fd, char *label) {
    int n;
    int i;
    int in_word;
    unsigned int lines;
    unsigned int words;
    unsigned int bytes;
    unsigned int cur_len;
    unsigned int maxln;
    char c;

    in_word = 0;
    lines = 0;
    words = 0;
    bytes = 0;
    cur_len = 0;
    maxln = 0;

    while (1) {
        n = read_retry(fd, g_buf, 256);
        if (n <= 0) {
            break;
        }
        i = 0;
        while (i < n) {
            c = g_buf[i];
            bytes++;
            if (c == '\n') {
                lines++;
                if (cur_len > maxln) {
                    maxln = cur_len;
                }
                cur_len = 0;
            } else if (c != '\r') {
                cur_len++;
            }

            if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
                in_word = 0;
            } else if (!in_word) {
                in_word = 1;
                words++;
            }
            i++;
        }
    }

    if (cur_len > maxln) {
        maxln = cur_len;
    }

    print_counts(lines, words, bytes, maxln, label);
    g_tot_l = g_tot_l + lines;
    g_tot_w = g_tot_w + words;
    g_tot_b = g_tot_b + bytes;
    if (maxln > g_tot_m) {
        g_tot_m = maxln;
    }
}

int parse_flags(char *s) {
    int j;
    char c;
    j = 1;
    if (s[0] != '-' || s[1] == 0) {
        return 0;
    }
    while (s[j] != 0) {
        c = s[j];
        if (c == 'l') {
            g_want = g_want | WANT_LINES;
        } else if (c == 'w') {
            g_want = g_want | WANT_WORDS;
        } else if (c == 'c') {
            g_want = g_want | WANT_BYTES;
        } else if (c == 'L') {
            g_want = g_want | WANT_MAXLN;
        } else {
            return -1;
        }
        j++;
    }
    return 1;
}

int main(int argc, char **argv) {
    int i;
    int files;
    int fd;
    int f;
    char *arg;

    WANT_LINES = 1;
    WANT_WORDS = 2;
    WANT_BYTES = 4;
    WANT_MAXLN = 8;
    EAGAIN_VAL = 11;

    i = 1;
    files = 0;
    g_want = 0;
    g_tot_l = 0;
    g_tot_w = 0;
    g_tot_b = 0;
    g_tot_m = 0;

    while (i < argc) {
        arg = argv[i];
        if (arg[0] != '-' || arg[1] == 0) {
            break;
        }
        if (arg[1] == '-' && arg[2] == 0) {
            i++;
            break;
        }
        f = parse_flags(arg);
        if (f < 0) {
            put_s("usage: wc [-lwcL] [file ...]\n");
            return 1;
        }
        i++;
    }

    if (g_want == 0) {
        g_want = WANT_LINES | WANT_WORDS | WANT_BYTES;
    }

    if (i >= argc) {
        count_fd(0, 0);
        return 0;
    }

    while (i < argc) {
        arg = argv[i];
        fd = _sopen(arg);
        if (fd < 0) {
            put_s("wc: cannot open ");
            put_s(arg);
            put_s("\n");
        } else {
            count_fd(fd, arg);
            _sclose(fd);
            files++;
        }
        i++;
    }

    if (files > 1) {
        print_counts(g_tot_l, g_tot_w, g_tot_b, g_tot_m, g_total);
    }
    return 0;
}