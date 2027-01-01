/* grep.c - basic substring grep for cpmensch / cc816 */
#include <errno.h>
#include <syscalls.h>

/* Standard file descriptors */
#define STDIN_FILENO   0
#define STDOUT_FILENO  1
#define STDERR_FILENO  2

#define LINEFEED 10
#define CARRRETN 13

char inbuf[512];
char linebuf[512];
char g_colon[2] = ":";
char g_nl[2] = "\n";

int slen(char *s) {
    int n = 0;
    while (s[n] != 0) {
        n = n + 1;
    }
    return n;
}

int read_retry(int fd, char *buf, int len) {
    int r = _sread(fd, buf, len);
    while (r < 0 && _serrno() == EAGAIN) {
        r = _sread(fd, buf, len);
    }
    return r;
}

int write_all(int fd, char *buf, int len) {
    int off = 0;
    int w;
    while (off < len) {
        w = _swrite(fd, buf + off, len - off);
        if (w < 0) {
            if (_serrno() == EAGAIN) {
                continue;
            }
            return -1;
        }
        if (w == 0) {
            return -1;
        }
        off = off + w;
    }
    return 0;
}

int write_str(int fd, char *s) {
    return write_all(fd, s, slen(s));
}

int match_sub(char *line, int linelen, char *pat, int patlen) {
    int i;
    int j;
    if (patlen == 0) {
        return 1;
    }
    if (patlen > linelen) {
        return 0;
    }
    i = 0;
    while (i <= linelen - patlen) {
        j = 0;
        while (j < patlen) {
            if (line[i + j] != pat[j]) {
                break;
            }
            j = j + 1;
        }
        if (j == patlen) {
            return 1;
        }
        i = i + 1;
    }
    return 0;
}

void emit_match(char *fname, int show_name, int linelen) {
    if (show_name) {
        write_str(STDOUT_FILENO, fname);
        write_all(STDOUT_FILENO, g_colon, 1);
    }
    write_all(STDOUT_FILENO, linebuf, linelen);
    write_all(STDOUT_FILENO, g_nl, 1);
}

/* Returns 0 = matched >=1 line, 1 = no match, -1 = error. */
int grep_fd(int fd, char *pat, int patlen, char *fname, int show_name) {
    int n;
    int i;
    int overflow = 0;
    int pos = 0;
    int matched = 0;
    char c;

    while (1) {
        n = read_retry(fd, inbuf, 512);
        if (n < 0) {
            return -1;
        }
        if (n == 0) {
            break;
        }
        i = 0;
        while (i < n) {
            c = inbuf[i];
            i = i + 1;
            if (c == CARRRETN) {
                continue;
            }
            if (c == LINEFEED) {
                linebuf[pos] = 0;
                if (overflow) {
                    write_str(STDERR_FILENO, "grep: line too long\n");
                    return -1;
                }
                if (match_sub(linebuf, pos, pat, patlen)) {
                    emit_match(fname, show_name, pos);
                    matched = 1;
                }
                pos = 0;
                overflow = 0;
            } else {
                if (pos < 511) {
                    linebuf[pos] = c;
                    pos = pos + 1;
                } else {
                    overflow = 1;
                }
            }
        }
    }

    if (pos > 0) {
        linebuf[pos] = 0;
        if (overflow) {
            write_str(STDERR_FILENO, "grep: line too long\n");
            return -1;
        }
        if (match_sub(linebuf, pos, pat, patlen)) {
            emit_match(fname, show_name, pos);
            matched = 1;
        }
    }

    if (matched) {
        return 0;
    }
    return 1;
}

int main(int argc, char **argv) {
    char *pat;
    int patlen;
    int i;
    int fd;
    int show_name;
    int r;
    int any_match = 0;
    int err = 0;

    if (argc < 2) {
        write_str(STDERR_FILENO, "usage: grep pattern [file ...]\n");
        _sexit(2);
    }

    pat = argv[1];
    patlen = slen(pat);

    if (argc == 2) {
        r = grep_fd(STDIN_FILENO, pat, patlen, "", 0);
        if (r < 0) {
            err = 1;
        } else if (r == 0) {
            any_match = 1;
        }
    } else {
        show_name = (argc > 3);
        i = 2;
        while (i < argc) {
            fd = _sopen(argv[i]);
            if (fd < 0) {
                write_str(STDERR_FILENO, "grep: cannot open ");
                write_str(STDERR_FILENO, argv[i]);
                write_all(STDERR_FILENO, g_nl, 1);
                err = 1;
            } else {
                r = grep_fd(fd, pat, patlen, argv[i], show_name);
                _sclose(fd);
                if (r < 0) {
                    err = 1;
                } else if (r == 0) {
                    any_match = 1;
                }
            }
            i = i + 1;
        }
    }

    if (err) {
        _sexit(2);
    }
    if (any_match) {
        _sexit(0);
    }
    _sexit(1);
    return 1;
}
