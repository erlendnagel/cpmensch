/* more.c - minimal VT100 pager for cp/mensch (cc816-safe) */
#include <errno.h>
#include <syscalls.h>

#define STDIN_FILENO   0
#define STDOUT_FILENO  1
#define STDERR_FILENO  2

#define PAGE_LINES 23

char g_buf[256];
char g_key[4];
char g_prompt[16] = "--More--";
char g_clear_ln[8];
char g_nl[2] = "\n";
char g_hdr_pre[8] = "::: ";
char g_hdr_suf[8] = " :::\n";

int g_lines;
int g_pending_prompt;
int g_multi;

void write_all(int fd, char *s, int n) {
    int off;
    int r;
    off = 0;
    while (off < n) {
        r = _swrite(fd, s + off, n - off);
        if (r < 0) {
            if (_serrno() == EAGAIN) {
                continue;
            }
            return;
        }
        if (r == 0) {
            return;
        }
        off = off + r;
    }
}

void put_s(int fd, char *s) {
    int n;
    n = 0;
    while (s[n] != 0) {
        n = n + 1;
    }
    if (n > 0) {
        write_all(fd, s, n);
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

/* Returns 0 for full page, 1 for one line, -1 to quit. */
int wait_user(int key_fd) {
    int r;
    char c;

    put_s(STDOUT_FILENO, g_prompt);
    while (1) {
        r = read_retry(key_fd, g_key, 1);
        if (r <= 0) {
            write_all(STDOUT_FILENO, g_clear_ln, 4);
            return -1;
        }
        c = g_key[0];
        if (c == 'q' || c == 'Q') {
            write_all(STDOUT_FILENO, g_clear_ln, 4);
            return -1;
        }
        if (c == ' ') {
            write_all(STDOUT_FILENO, g_clear_ln, 4);
            return 0;
        }
        if (c == '\n' || c == '\r') {
            write_all(STDOUT_FILENO, g_clear_ln, 4);
            return 1;
        }
    }
}

/* Returns 0 if finished, 1 if user quit early. */
int page_fd(int fd, int key_fd) {
    int n;
    int i;
    int span_start;
    int cmd;
    char c;

    while (1) {
        n = read_retry(fd, g_buf, 256);
        if (n <= 0) {
            return 0;
        }

        if (g_pending_prompt) {
            cmd = wait_user(key_fd);
            if (cmd < 0) {
                return 1;
            }
            if (cmd == 0) {
                g_lines = 0;
            } else {
                g_lines = PAGE_LINES - 1;
            }
            g_pending_prompt = 0;
        }

        i = 0;
        span_start = 0;
        while (i < n) {
            c = g_buf[i];
            if (c == '\n') {
                write_all(STDOUT_FILENO, g_buf + span_start, i - span_start + 1);
                span_start = i + 1;
                g_lines = g_lines + 1;
                if (g_lines >= PAGE_LINES) {
                    if (i + 1 < n) {
                        cmd = wait_user(key_fd);
                        if (cmd < 0) {
                            return 1;
                        }
                        if (cmd == 0) {
                            g_lines = 0;
                        } else {
                            g_lines = PAGE_LINES - 1;
                        }
                    } else {
                        g_pending_prompt = 1;
                    }
                }
            }
            i = i + 1;
        }

        if (span_start < n) {
            write_all(STDOUT_FILENO, g_buf + span_start, n - span_start);
        }
    }
}

int main(int argc, char **argv) {
    int i;
    int fd;
    int quit;

    g_clear_ln[0] = 13;
    g_clear_ln[1] = 27;
    g_clear_ln[2] = '[';
    g_clear_ln[3] = 'K';
    g_clear_ln[4] = 0;

    g_lines = 0;
    g_pending_prompt = 0;
    g_multi = 0;

    if (argc < 2) {
        page_fd(STDIN_FILENO, STDIN_FILENO);
        return 0;
    }

    if (argc > 2) {
        g_multi = 1;
    }
    i = 1;
    while (i < argc) {
        fd = _sopen(argv[i]);
        if (fd < 0) {
            put_s(STDERR_FILENO, "more: cannot open ");
            put_s(STDERR_FILENO, argv[i]);
            write_all(STDERR_FILENO, g_nl, 1);
        } else {
            if (g_multi) {
                put_s(STDOUT_FILENO, g_hdr_pre);
                put_s(STDOUT_FILENO, argv[i]);
                put_s(STDOUT_FILENO, g_hdr_suf);
                g_lines = g_lines + 1;
            }
            quit = page_fd(fd, STDIN_FILENO);
            _sclose(fd);
            if (quit) {
                return 0;
            }
        }
        i = i + 1;
    }
    return 0;
}
