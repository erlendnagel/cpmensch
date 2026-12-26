/* wc.c - cc816-compatible 1D-array version */

#include <errno.h>
#include <syscalls.h>

#define WANT_LINES 1
#define WANT_WORDS 2
#define WANT_BYTES 4
#define WANT_MAXLN 8

char g_buf[256];
char g_num[16];
char g_sp[2] = " ";
char g_nl[2];
char g_total[8] = "total";

int g_want;
int g_write_error;
unsigned int g_lines[2];
unsigned int g_words[2];
unsigned int g_bytes[2];
unsigned int g_cur[2];
unsigned int g_max[2];
unsigned int g_tot_l[2];
unsigned int g_tot_w[2];
unsigned int g_tot_b[2];
unsigned int g_tot_m[2];

void write_all(char *s, int n) {
    int off;
    int r;
    off = 0;
    while (off < n) {
        r = _swrite(1, s + off, n - off);
        if (r < 0) {
            if (_serrno() == EAGAIN) {
                continue;
            }
            g_write_error = 1;
            return;
        }
        if (r == 0) {
            g_write_error = 1;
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
    while (r < 0 && _serrno() == EAGAIN) {
        r = _sread(fd, buf, n);
    }
    return r;
}

void put_uint(unsigned int *v) {
    unsigned int lo;
    unsigned int hi;
    int i;
    int j;
    int carry;
    int digit;

    lo = v[0];
    hi = v[1];
    i = 0;
    while (i < 10) {
        g_num[i] = 0;
        i = i + 1;
    }
    i = 0;
    while (i < 32) {
        carry = (hi >> 15) & 1;
        hi = (hi << 1) | (lo >> 15);
        lo = lo << 1;
        j = 0;
        while (j < 10) {
            digit = g_num[j] * 2 + carry;
            carry = 0;
            if (digit >= 10) {
                digit = digit - 10;
                carry = 1;
            }
            g_num[j] = digit;
            j = j + 1;
        }
        i = i + 1;
    }
    i = 9;
    while (i > 0 && g_num[i] == 0) i = i - 1;
    while (i >= 0) {
        g_num[i] = g_num[i] + '0';
        write_all(g_num + i, 1);
        i = i - 1;
    }
}

void print_counts(unsigned int *lines, unsigned int *words, unsigned int *bytes,
                  unsigned int *maxln, char *label) {
    int need_sp;
    need_sp = 0;

    if (g_want & WANT_LINES) {
        put_uint(lines);
        need_sp = 1;
    }
    if (g_want & WANT_WORDS) {
        if (need_sp) {
            write_all(g_sp, 1);
        }
        put_uint(words);
        need_sp = 1;
    }
    if (g_want & WANT_BYTES) {
        if (need_sp) {
            write_all(g_sp, 1);
        }
        put_uint(bytes);
        need_sp = 1;
    }
    if (g_want & WANT_MAXLN) {
        if (need_sp) {
            write_all(g_sp, 1);
        }
        put_uint(maxln);
        need_sp = 1;
    }
    if (label != 0) {
        write_all(g_sp, 1);
        put_s(label);
    }
    write_all(g_nl, 2);
}

void clear_count(unsigned int *v) {
    v[0] = 0;
    v[1] = 0;
}

void inc_count(unsigned int *v) {
    v[0] = v[0] + 1;
    if (v[0] == 0) v[1] = v[1] + 1;
}

void add_count(unsigned int *total, unsigned int *v) {
    unsigned int old;
    old = total[0];
    total[0] = old + v[0];
    total[1] = total[1] + v[1];
    if (total[0] < old) total[1] = total[1] + 1;
}

void max_count(unsigned int *max, unsigned int *v) {
    if (v[1] > max[1] || (v[1] == max[1] && v[0] > max[0])) {
        max[0] = v[0];
        max[1] = v[1];
    }
}

int count_fd(int fd, char *label) {
    int n;
    int i;
    int in_word;
    char c;

    in_word = 0;
    clear_count(g_lines);
    clear_count(g_words);
    clear_count(g_bytes);
    clear_count(g_cur);
    clear_count(g_max);

    while (1) {
        n = read_retry(fd, g_buf, 256);
        if (n < 0) {
            put_s("wc: read error");
            write_all(g_nl, 2);
            return 1;
        }
        if (n == 0) {
            break;
        }
        i = 0;
        while (i < n) {
            c = g_buf[i];
            inc_count(g_bytes);
            if (c == '\n') {
                inc_count(g_lines);
                max_count(g_max, g_cur);
                clear_count(g_cur);
            } else if (c != 13) {
                inc_count(g_cur);
            }

            if (c == ' ' || c == '\t' || c == '\n' || c == 13) {
                in_word = 0;
            } else if (!in_word) {
                in_word = 1;
                inc_count(g_words);
            }
            i++;
        }
    }

    max_count(g_max, g_cur);
    print_counts(g_lines, g_words, g_bytes, g_max, label);
    add_count(g_tot_l, g_lines);
    add_count(g_tot_w, g_words);
    add_count(g_tot_b, g_bytes);
    max_count(g_tot_m, g_max);
    return 0;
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
    int status;
    int flags;
    char *arg;

    i = 1;
    files = 0;
    g_want = 0;
    g_write_error = 0;
    status = 0;
    g_nl[0] = 13;
    g_nl[1] = 10;
    flags = _snonblock(NB_STDIN);
    _snonblock(flags | NB_STDIN);
    clear_count(g_tot_l);
    clear_count(g_tot_w);
    clear_count(g_tot_b);
    clear_count(g_tot_m);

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
            put_s("usage: wc [-lwcL] [file ...]");
            write_all(g_nl, 2);
            return 1;
        }
        i++;
    }

    if (g_want == 0) {
        g_want = WANT_LINES | WANT_WORDS | WANT_BYTES;
    }

    if (i >= argc) {
        status = count_fd(0, 0);
        if (g_write_error) return 1;
        return status;
    }

    while (i < argc) {
        arg = argv[i];
        fd = _sopen(arg);
        if (fd < 0) {
            put_s("wc: cannot open ");
            put_s(arg);
            write_all(g_nl, 2);
            status = 1;
        } else {
            if (count_fd(fd, arg) != 0) status = 1;
            else files++;
            if (_sclose(fd) < 0) status = 1;
        }
        i++;
    }

    if (files > 1) {
        print_counts(g_tot_l, g_tot_w, g_tot_b, g_tot_m, g_total);
    }
    if (g_write_error) return 1;
    return status;
}