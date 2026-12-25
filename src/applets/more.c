/* more.c - minimal VT100 pager for cp/mensch
 *
 * Uses /lib/syscall.a65 C wrappers (matching nm.c):
 *   _sopen(path)          - open read-only, returns fd or -1
 *   _sread(fd, buf, len)  - returns bytes read, 0 at EOF, or -1
 *   _swrite(fd, buf, len) - returns bytes written (may be short), or -1
 *   _sclose(fd)           - returns 0 or -1
 *   _serrno()             - returns kernel errno (11 = EAGAIN)
 */

#include <errno.h>

#define PAGE_LINES 23

char g_buf[256];
char g_key[4];
char g_prompt[16] = "--More--";
char g_clear_ln[8];

void write_all(char *s, int n) {
    int off = 0;
    int r;
    while (off < n) {
        r = _swrite(1, s + off, n - off);
        if (r < 0) {
            if (_serrno() == EAGAIN) {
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
    int n = 0;
    while (s[n] != 0) {
        n++;
    }
    if (n > 0) {
        write_all(s, n);
    }
}

int read_retry(int fd, char *buf, int n) {
    int r = _sread(fd, buf, n);
    while (r < 0 && _serrno() == EAGAIN) {
        r = _sread(fd, buf, n);
    }
    return r;
}

/* Returns 0 to continue, 1 to quit. */
int wait_user(void) {
    int r;
    char c;

    put_s(g_prompt);
    while (1) {
        r = read_retry(0, g_key, 1);
        if (r <= 0) {
            write_all(g_clear_ln, 4);
            return 1;
        }
        c = g_key[0];
        if (c == 'q' || c == 'Q') {
            write_all(g_clear_ln, 4);
            return 1;
        }
        if (c == '\n' || c == '\r' || c == ' ') {
            write_all(g_clear_ln, 4);
            return 0;
        }
    }
}

/* Returns 0 if finished, 1 if user quit early. */
int page_fd(int fd) {
    int n;
    int i;
    int lines = 0;
    char c;

    while (1) {
        n = read_retry(fd, g_buf, 256);
        if (n <= 0) {
            return 0;
        }
        i = 0;
        while (i < n) {
            c = g_buf[i];
            write_all(g_buf + i, 1);
            if (c == '\n') {
                lines++;
                if (lines >= PAGE_LINES) {
                    if (wait_user()) {
                        return 1;
                    }
                    lines = 0;
                }
            }
            i++;
        }
    }
}

int main(int argc, char **argv) {
    int i;
    int fd;
    int quit;

    /* CR + ESC [ K (return to col 0 and clear prompt line) */
    g_clear_ln[0] = 13;
    g_clear_ln[1] = 27;
    g_clear_ln[2] = '[';
    g_clear_ln[3] = 'K';
    g_clear_ln[4] = 0;

    if (argc < 2) {
        page_fd(0);
        return 0;
    }

    i = 1;
    while (i < argc) {
        fd = _sopen(argv[i]);
        if (fd < 0) {
            put_s("more: cannot open ");
            put_s(argv[i]);
            put_s("\n");
        } else {
            quit = page_fd(fd);
            _sclose(fd);
            if (quit) {
                return 0;
            }
        }
        i++;
    }
    return 0;
}
