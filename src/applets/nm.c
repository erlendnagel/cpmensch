/* nm.c - minimal o65/x65 inspector for cc816 on cp/mensch
 *
 * Uses /lib/syscall.a65 C wrappers:
 *   _sopen(path)          - open read-only, returns fd or -1
 *   _sread(fd, buf, len)  - returns bytes read, 0 at EOF, or -1
 *   _swrite(fd, buf, len) - returns bytes written (may be short), or -1
 *   _sclose(fd)           - returns 0 or -1
 *   _serrno()             - returns kernel errno (11 = EAGAIN)
 */

#include <errno.h>
#include <fcntl.h>

char g_buf[256];
char g_out[64];
char g_hex[17] = "0123456789ABCDEF";
char g_nl[2] = "\n";
int g_fd;
int g_pos;
int g_len;
int g_long;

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

void put_ch(char c) {
    g_out[0] = c;
    g_out[1] = 0;
    write_all(g_out, 1);
}

void put_hex16(unsigned int v) {
    g_out[0] = g_hex[(v >> 12) & 15];
    g_out[1] = g_hex[(v >> 8) & 15];
    g_out[2] = g_hex[(v >> 4) & 15];
    g_out[3] = g_hex[v & 15];
    g_out[4] = 0;
    put_s(g_out);
}

void put_hex32(unsigned long v) {
    unsigned int hi = v >> 16;
    unsigned int lo = v;
    put_hex16(hi);
    put_hex16(lo);
}

int get_byte() {
    if (g_pos >= g_len) {
        g_len = _sread(g_fd, g_buf, 256);
        while (g_len < 0 && _serrno() == EAGAIN) {
            g_len = _sread(g_fd, g_buf, 256);
        }
        g_pos = 0;
        if (g_len <= 0) {
            return -1;
        }
    }
    return g_buf[g_pos++] & 255;
}

unsigned int get_u16() {
    int lo = get_byte();
    int hi = get_byte();
    if (lo < 0 || hi < 0) {
        return 0;
    }
    return lo + (hi << 8);
}

unsigned long get_u32() {
    unsigned long lo = get_u16();
    unsigned long hi = get_u16();
    return lo + (hi << 16);
}

unsigned long get_word() {
    if (g_long) {
        return get_u32();
    }
    return get_u16();
}

void skip_bytes(unsigned long n) {
    unsigned long i = 0;
    while (i < n) {
        if (get_byte() < 0) {
            return;
        }
        i++;
    }
}

void print_seg(char *label, unsigned long base, unsigned long sz) {
    put_s(label);
    put_s(": base=");
    if (g_long) {
        put_hex32(base);
    } else {
        put_hex16(base);
    }
    put_s(" size=");
    if (g_long) {
        put_hex32(sz);
    } else {
        put_hex16(sz);
    }
    put_s(g_nl);
}

void skip_opts() {
    int olen = get_byte();
    while (olen > 0) {
        skip_bytes(olen - 1);
        olen = get_byte();
    }
}

void skip_reloc_table() {
    int delta;
    int typebyte;
    int kind;
    delta = get_byte();
    while (delta > 0) {
        if (delta == 255) {
            delta = get_byte();
            continue;
        }
        typebyte = get_byte();
        if (typebyte < 0) {
            return;
        }
        kind = typebyte & 0xE0;
        if ((typebyte & 0x07) == 0) {
            /* undefined symbol reference: 2-byte symbol index */
            skip_bytes(2);
        }
        if (kind == 0x40) {
            /* high byte relocation: extra low byte follows */
            skip_bytes(1);
        } else if (kind == 0xC0) {
            /* seg relocation: extra 2-byte word follows */
            skip_bytes(2);
        }
        delta = get_byte();
    }
}

char seg_char(int segid) {
    if (segid == 2) {
        return 'T';
    }
    if (segid == 3) {
        return 'D';
    }
    if (segid == 4) {
        return 'B';
    }
    if (segid == 5) {
        return 'Z';
    }
    if (segid == 1) {
        return 'A';
    }
    return '?';
}

void dump_undefs() {
    unsigned int cnt = get_u16();
    unsigned int i = 0;
    int ch;
    int j;
    put_s("UNDEF: ");
    put_hex16(cnt);
    put_s(g_nl);
    while (i < cnt) {
        j = 0;
        ch = get_byte();
        while (ch > 0) {
            if (j < 62) {
                g_out[j++] = ch;
            }
            ch = get_byte();
        }
        g_out[j] = 0;
        put_s("  U ");
        put_s(g_out);
        put_s(g_nl);
        i++;
    }
}

void dump_exports() {
    unsigned int cnt = get_u16();
    unsigned int i = 0;
    int ch;
    int j;
    int segid;
    unsigned long val;
    put_s("EXPORTS: ");
    put_hex16(cnt);
    put_s(g_nl);
    while (i < cnt) {
        j = 0;
        ch = get_byte();
        while (ch > 0) {
            if (j < 62) {
                g_out[j++] = ch;
            }
            ch = get_byte();
        }
        g_out[j] = 0;
        segid = get_byte();
        val = get_word();
        put_s("  ");
        put_ch(seg_char(segid));
        put_s(" ");
        if (g_long) {
            put_hex32(val);
        } else {
            put_hex16(val);
        }
        put_s(" ");
        put_s(g_out);
        put_s(g_nl);
        i++;
    }
}

int dump_file(char *path) {
    int b0, b1, b2, b3, b4, b5;
    unsigned int mode;
    unsigned long tbase, tlen, dbase, dlen;
    unsigned long bbase, blen, zbase, zlen, stk;

    g_fd = _sopen(path);
    if (g_fd < 0) {
        put_s("nm: cannot open\n");
        return 1;
    }
    g_pos = 0;
    g_len = 0;

    b0 = get_byte();
    b1 = get_byte();
    b2 = get_byte();
    b3 = get_byte();
    b4 = get_byte();
    b5 = get_byte();
    if (b0 != 1 || b1 != 0 || b2 != 111 || b3 != 54 || b4 != 53 || b5 != 0) {
        put_s("nm: not o65\n");
        _sclose(g_fd);
        return 1;
    }

    mode = get_u16();
    g_long = (mode & 0x2000) != 0;
    put_s(path);
    put_s(" mode=");
    put_hex16(mode);
    put_s(g_nl);

    tbase = get_word();
    tlen  = get_word();
    dbase = get_word();
    dlen  = get_word();
    bbase = get_word();
    blen  = get_word();
    zbase = get_word();
    zlen  = get_word();
    stk   = get_word();

    print_seg("TEXT ", tbase, tlen);
    print_seg("DATA ", dbase, dlen);
    print_seg("BSS  ", bbase, blen);
    print_seg("ZP   ", zbase, zlen);
    put_s("STACK: size=");
    if (g_long) {
        put_hex32(stk);
    } else {
        put_hex16(stk);
    }
    put_s(g_nl);

    skip_opts();
    skip_bytes(tlen);
    skip_bytes(dlen);
    dump_undefs();
    skip_reloc_table();
    skip_reloc_table();
    dump_exports();

    _sclose(g_fd);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        put_s("usage: nm file.o65\n");
        return 1;
    }
    return dump_file(argv[1]);
}
