/* ld816.c - C port of src/applets/ld816.asm (D226, self-hosting milestone 2).
 *
 * Differential oracle: the .asm ld816 installed as /bin/ld816. This file
 * builds through the on-target pipeline (oracle cpp -> cc816 -> asm816 ->
 * oracle ld816 + syscallfar) into /bin/ld816c.x65; SKIP_C_WIP in
 * tools/host/build.sh keeps the .asm oracle as /bin/ld816 until differential
 * parity passes (tools/host/diffld.js).
 *
 * Semantics mirror ld816.asm exactly (quirks included): @N bank directives
 * with library-member inheritance, one-member-per-restart archive pulling,
 * MAX_MOD=8 / MAX_SYM=64 / NAME_CAP=12 limits, RT_WORD/RT_LONG relocation
 * patching, TLV type-1/2/3 emission, the legacy single-bank byte-identical
 * path, per-bank ceilings ($C000 bank 0 for C images, 64 KB elsewhere),
 * bank-0 rejection for multi-bank links, and the oracle's diagnostics and
 * exit codes (2 for all fatals except i/o error = 1).
 *
 * Internal representation differs only where invisible on the wire: the
 * symbol table uses parallel arrays instead of packed 16-byte entries, the
 * patch list uses a contiguous byte buffer with the count in its first two
 * bytes (the asm relies on patch_buf being immediately followed by
 * patch_entries), and the dead T/D/total_sz stores are dropped. Wire formats
 * (o65 header, TLV records, patch list, streamed segments) are byte-identical.
 *
 * No hinit/heap: all tables are static, so the hinit even-alignment guard
 * is not applicable.
 *
 * cc816 subset constraints discovered while porting (probed on target):
 *   - MAX_VARS=64 counts globals plus the current function's locals, so
 *     scalar state is packed into the single st[] array below (S_* indices)
 *     and only index-like scalars stay as separate globals.
 *   - Identifiers reaching cc816 must be all lowercase (bT fails, bt works);
 *     #define names are fine because cpp expands them before cc816 runs.
 *   - No ++/-- operators: use x = x + 1 (no existing applet uses ++).
 *   - No digit-ending function names (unproven; avoided here).
 *   - Array-element stores take their width from the RHS expression type,
 *     not the array's element type (probed at runtime): an int array
 *     element assigned from a char-derived expression is truncated to its
 *     low byte, so word assembly from byte buffers goes through an int
 *     local first (st[S_PH_TLEN] = t, never st[...] = (buf[i] & 255) | ...).
 *     Char array elements are always stored as single bytes (safe).
 *   - long and unsigned ordering operators miscompile context-dependently,
 *     so all unsigned 16/32-bit math goes through ult/uadd/uadd32/ult32 on
 *     signed-int bit patterns. Byte loads are masked with & 255 before
 *     assembly into words.
 *
 * Function budget: cc816 exports every definition and ld816's MAX_SYM=64
 * must also fit the 21 syscallfar exports, so this file stays near 31
 * functions.
 */

#define MAX_MOD 8
#define MAX_SYM 64
#define NAME_CAP 12
#define IO_CHUNK 512
#define RT_WORD_EXT 128
#define RT_WORD_TXT 130
#define RT_WORD_DAT 131
#define RT_LONG_EXT 132
#define RT_LONG_TXT 134
#define RT_LONG_DAT 135
#define RT_LONG_MIN 132
#define SEG_TXT 2
#define SEG_DAT 3
#define EAGAIN 11

#define S_MOD_COUNT 0
#define S_LIB_COUNT 1
#define S_SYMNAME_LEN 2
#define S_SYM_BANK 3
#define S_FS_FOUND 4
#define S_FS_VAL 5
#define S_LM_FD 6
#define S_LM_READ 7
#define S_RD_VALID 8
#define S_RD_LEN 9
#define S_RD_REQUEST 10
#define S_PH_TLEN 11
#define S_PH_FAR 12
#define S_DLEN_CUR 13
#define S_MB_T 14
#define S_MB_D 15
#define S_MB_BANK 16
#define S_SEG_KIND 17
#define S_SEG_LEN 18
#define S_SEG_POS 19
#define S_SEG_BIAS 20
#define S_ROFF 21
#define S_ES_COUNT 22
#define S_AR_DELTA 23
#define S_AR_TYPE 24
#define S_AR_SYM 25
#define S_AR_ADDEND 26
#define S_AR_BADDEND 27
#define S_AR_BANK 28
#define S_AR_WORD 29
#define S_RR_VAL 30
#define S_C_IMAGE 31
#define S_SAW_FAR 32
#define S_SAW_NEAR 33
#define S_IN_BANK 34
#define S_EO_RTREL 35
#define S_G_CARRY 36
#define S_G_LO 37
#define S_G_HI 38
#define S_CUR_LO 39
#define S_CUR_HI 40
#define S_LM_OFF_LO 41
#define S_LM_OFF_HI 42
#define S_LM_SIZE_LO 43
#define S_LM_SIZE_HI 44
#define S_RD_BASE_LO 45
#define S_RD_BASE_HI 46
#define S_P_UNDEF_LO 47
#define S_P_UNDEF_HI 48
#define S_P_TREL_LO 49
#define S_P_TREL_HI 50
#define S_P_DREL_LO 51
#define S_P_DREL_HI 52
#define S_P_EXP_LO 53
#define S_P_EXP_HI 54
#define S_M_UNDEF_CUR_LO 55
#define S_M_UNDEF_CUR_HI 56
#define S_SOURCE_CUR_LO 57
#define S_SOURCE_CUR_HI 58
#define S_RELOC_CUR_LO 59
#define S_RELOC_CUR_HI 60
#define S_FL_OFF_LO 61
#define S_FL_OFF_HI 62
#define S_FL_SIZE_LO 63
#define S_FL_SIZE_HI 64
#define S_IDX_LO 65
#define S_IDX_HI 66

char crlf[2] = {13, 10};
char o65_tlv3[3] = {1, 3, 0};
char fl_header[10];
char fl_byte[1];
char rd_buf[IO_CHUNK];
char stream_buf[IO_CHUNK];
char objbuf[26];
char o65_hdr[32];
char o65_tlv[8];
char o65_tlvx[128];
char patch_bytes[2050];
char symname[NAME_CAP];
char sy_name[768];

int m_arg[MAX_MOD];
int m_off_lo[MAX_MOD];
int m_off_hi[MAX_MOD];
int m_size_lo[MAX_MOD];
int m_size_hi[MAX_MOD];
int m_bank[MAX_MOD];
int m_tlen[MAX_MOD];
int m_dlen[MAX_MOD];
int m_tbase[MAX_MOD];
int m_dbase[MAX_MOD];
int m_undef_lo[MAX_MOD];
int m_undef_hi[MAX_MOD];
int m_trel_lo[MAX_MOD];
int m_trel_hi[MAX_MOD];
int m_drel_lo[MAX_MOD];
int m_drel_hi[MAX_MOD];
int m_exp_lo[MAX_MOD];
int m_exp_hi[MAX_MOD];
int sy_len[MAX_SYM];
int sy_bank[MAX_SYM];
int sy_val[MAX_SYM];
int bt[16];
int bd[16];
int lib_arg[MAX_MOD];
int lib_bank[MAX_MOD];
int st[80];

int mod_idx;
int cur_bank;
int sym_count;
int patch_buf;
int stream_used;

int ult(int a, int b) {
    if ((a < 0) == (b < 0)) return a < b;
    return b < 0;
}

int uadd(int a, int b) {
    int s;
    s = a + b;
    st[S_G_CARRY] = ult(s, a);
    return s;
}

void uadd32(int alo, int ahi, int blo, int bhi) {
    int lo, hi, t, c1, c2, c3;
    lo = alo + blo;
    c1 = ult(lo, alo);
    t = ahi + bhi;
    c2 = ult(t, ahi);
    hi = t + c1;
    c3 = ult(hi, t);
    st[S_G_LO] = lo;
    st[S_G_HI] = hi;
    st[S_G_CARRY] = c2 | c3;
}

int ult32(int alo, int ahi, int blo, int bhi) {
    if (ahi != bhi) return ult(ahi, bhi);
    return ult(alo, blo);
}

void put_err(char *s) {
    int n;
    n = 0;
    while (s[n] != 0) n = n + 1;
    _swrite(2, s, n);
}

void fatal(int kind) {
    if (kind == 0) put_err("ld816: usage: ld816 [@N] <input.o65|library.a65> [...]");
    else if (kind == 1) put_err("ld816: cannot open module");
    else if (kind == 2) put_err("ld816: mixed JSR/JSL call conventions (relink all modules with the same -F flag)");
    else if (kind == 3) put_err("ld816: bad object format");
    else if (kind == 4) put_err("ld816: duplicate symbol or table full");
    else if (kind == 5) put_err("ld816: C image exceeds $BFFF");
    else if (kind == 6) put_err("ld816: bank exceeds 64 KB");
    else if (kind == 7) put_err("ld816: cross-bank word reloc (use a: operand or JSL)");
    else if (kind == 8) put_err("ld816: bank 0 is reserved for the kernel");
    else if (kind == 9) put_err("ld816: too many same-bank LONG sites (patch list full)");
    else if (kind == 10) put_err("ld816: undefined symbol");
    else put_err("ld816: i/o error");
    _swrite(2, crlf, 2);
    if (kind == 11) _sexit(1);
    _sexit(2);
}

int rd_b(void) {
    int diff, rem_lo, rem_hi, borrow, n, c, cached;
    cached = 0;
    diff = 0;
    if (st[S_RD_VALID] != 0) {
        if (st[S_CUR_HI] == st[S_RD_BASE_HI]) {
            if (!ult(st[S_CUR_LO], st[S_RD_BASE_LO])) {
                diff = st[S_CUR_LO] - st[S_RD_BASE_LO];
                if (ult(diff, st[S_RD_LEN])) cached = 1;
            }
        }
    }
    if (cached == 0) {
        st[S_RD_BASE_LO] = st[S_CUR_LO];
        st[S_RD_BASE_HI] = st[S_CUR_HI];
        st[S_RD_VALID] = 1;
        if (!ult32(st[S_CUR_LO], st[S_CUR_HI], st[S_LM_SIZE_LO], st[S_LM_SIZE_HI])) fatal(3);
        rem_lo = st[S_LM_SIZE_LO] - st[S_CUR_LO];
        borrow = ult(st[S_LM_SIZE_LO], st[S_CUR_LO]);
        rem_hi = st[S_LM_SIZE_HI] - st[S_CUR_HI] - borrow;
        if (rem_hi != 0) {
            st[S_RD_REQUEST] = IO_CHUNK;
        } else {
            if (ult(rem_lo, IO_CHUNK)) st[S_RD_REQUEST] = rem_lo;
            else st[S_RD_REQUEST] = IO_CHUNK;
        }
        uadd32(st[S_LM_OFF_LO], st[S_LM_OFF_HI], st[S_CUR_LO], st[S_CUR_HI]);
        if (st[S_G_CARRY] != 0) fatal(3);
        if (_sseek(st[S_LM_FD], st[S_G_LO], st[S_G_HI]) != 0) fatal(3);
        n = _sread(st[S_LM_FD], rd_buf, st[S_RD_REQUEST]);
        if (n < 0) fatal(3);
        st[S_RD_LEN] = n;
        if (st[S_RD_LEN] == 0) fatal(3);
        diff = st[S_CUR_LO] - st[S_RD_BASE_LO];
    }
    c = rd_buf[diff] & 255;
    st[S_CUR_LO] = st[S_CUR_LO] + 1;
    if (st[S_CUR_LO] == 0) {
        st[S_CUR_HI] = st[S_CUR_HI] + 1;
        if (st[S_CUR_HI] == 0) fatal(3);
    }
    return c;
}

int rd_w(void) {
    int lo, hi;
    lo = rd_b();
    hi = rd_b();
    return lo | (hi << 8);
}

void walk_relocs(void) {
    int d;
    while (1) {
        d = rd_b();
        if (d == 0) return;
        rd_b();
        rd_w();
    }
}

void find_sym(void) {
    int i, y;
    st[S_FS_FOUND] = 0;
    st[S_FS_VAL] = 0;
    i = 0;
    while (i < sym_count) {
        if (sy_len[i] == st[S_SYMNAME_LEN]) {
            y = 0;
            while (y < st[S_SYMNAME_LEN]) {
                if (sy_name[i * NAME_CAP + y] != symname[y]) break;
                y = y + 1;
            }
            if (y == st[S_SYMNAME_LEN]) {
                st[S_FS_FOUND] = 1;
                st[S_FS_VAL] = sy_val[i];
                st[S_SYM_BANK] = sy_bank[i];
                return;
            }
        }
        i = i + 1;
    }
}

int reg_exports(void) {
    int n, len, seg, off, y, c, val, i, bk;
    n = rd_w();
    while (n != 0) {
        n = n - 1;
        len = rd_b();
        y = 0;
        while (y < len) {
            c = rd_b();
            if (y < NAME_CAP) symname[y] = c;
            y = y + 1;
        }
        seg = rd_b();
        off = rd_w();
        if (len > NAME_CAP) len = NAME_CAP;
        st[S_SYMNAME_LEN] = len;
        if (len == 5) {
            if (symname[0] == '_' && symname[1] == 'm' && symname[2] == 'a' && symname[3] == 'i' && symname[4] == 'n') st[S_C_IMAGE] = 1;
        }
        find_sym();
        if (st[S_FS_FOUND] != 0) return 1;
        if (seg == SEG_TXT) {
            val = st[S_MB_T] + off;
        } else {
            bk = st[S_MB_BANK];
            val = bt[bk] + st[S_MB_D] + off;
        }
        if (sym_count >= MAX_SYM) return 1;
        sy_len[sym_count] = len;
        i = 0;
        while (i < len) {
            sy_name[sym_count * NAME_CAP + i] = symname[i];
            i = i + 1;
        }
        sy_bank[sym_count] = st[S_MB_BANK];
        sy_val[sym_count] = val;
        sym_count = sym_count + 1;
    }
    return 0;
}

int parse_header(void) {
    int mode, n, len, t;
    if ((objbuf[0] & 255) != 1) return 1;
    if ((objbuf[1] & 255) != 0) return 1;
    if ((objbuf[2] & 255) != 'o') return 1;
    if ((objbuf[3] & 255) != '6') return 1;
    if ((objbuf[4] & 255) != '5') return 1;
    mode = (objbuf[6] & 255) | ((objbuf[7] & 255) << 8);
    if ((mode & 0x9000) != 0x9000) return 1;
    st[S_PH_FAR] = mode & 0x0400;
    t = (objbuf[10] & 255) | ((objbuf[11] & 255) << 8);
    st[S_PH_TLEN] = t;
    t = (objbuf[14] & 255) | ((objbuf[15] & 255) << 8);
    st[S_DLEN_CUR] = t;
    st[S_CUR_LO] = 26;
    st[S_CUR_HI] = 0;
    if (rd_b() != 0) return 1;
    uadd32(27, 0, st[S_PH_TLEN], 0);
    st[S_CUR_LO] = st[S_G_LO];
    st[S_CUR_HI] = st[S_G_HI];
    uadd32(st[S_CUR_LO], st[S_CUR_HI], st[S_DLEN_CUR], 0);
    st[S_CUR_LO] = st[S_G_LO];
    st[S_CUR_HI] = st[S_G_HI];
    st[S_P_UNDEF_LO] = st[S_CUR_LO];
    st[S_P_UNDEF_HI] = st[S_CUR_HI];
    n = rd_w();
    while (n != 0) {
        n = n - 1;
        len = rd_b();
        while (len != 0) {
            len = len - 1;
            rd_b();
        }
    }
    st[S_P_TREL_LO] = st[S_CUR_LO];
    st[S_P_TREL_HI] = st[S_CUR_HI];
    walk_relocs();
    st[S_P_DREL_LO] = st[S_CUR_LO];
    st[S_P_DREL_HI] = st[S_CUR_HI];
    walk_relocs();
    st[S_P_EXP_LO] = st[S_CUR_LO];
    st[S_P_EXP_HI] = st[S_CUR_HI];
    return 0;
}

int load_module(char *path, char *buf) {
    int n;
    if (st[S_LM_FD] != 0) {
        _sclose(st[S_LM_FD]);
    }
    st[S_LM_FD] = 0;
    n = _sopen(path);
    if (n < 0) return 1;
    st[S_LM_FD] = n;
    st[S_RD_VALID] = 0;
    if (_sseek(st[S_LM_FD], st[S_LM_OFF_LO], st[S_LM_OFF_HI]) != 0) {
        _sclose(st[S_LM_FD]);
        st[S_LM_FD] = 0;
        return 1;
    }
    if (st[S_LM_SIZE_HI] == 0) {
        if (ult(st[S_LM_SIZE_LO], 26)) {
            _sclose(st[S_LM_FD]);
            st[S_LM_FD] = 0;
            return 1;
        }
    }
    st[S_LM_READ] = 0;
    while (st[S_LM_READ] < 26) {
        n = _sread(st[S_LM_FD], buf + st[S_LM_READ], 26 - st[S_LM_READ]);
        if (n < 0) {
            _sclose(st[S_LM_FD]);
            st[S_LM_FD] = 0;
            return 1;
        }
        if (n == 0) {
            _sclose(st[S_LM_FD]);
            st[S_LM_FD] = 0;
            return 1;
        }
        st[S_LM_READ] = st[S_LM_READ] + n;
    }
    return 0;
}

int reload_cur_mod(char **av) {
    int ai;
    ai = m_arg[mod_idx];
    st[S_LM_OFF_LO] = m_off_lo[mod_idx];
    st[S_LM_OFF_HI] = m_off_hi[mod_idx];
    st[S_LM_SIZE_LO] = m_size_lo[mod_idx];
    st[S_LM_SIZE_HI] = m_size_hi[mod_idx];
    return load_module(av[ai], objbuf);
}

int flb(int fd) {
    int n;
    n = _sread(fd, fl_byte, 1);
    if (n < 0) fatal(3);
    if (n != 1) fatal(3);
    return fl_byte[0] & 255;
}

int flw(int fd) {
    int lo, hi;
    lo = flb(fd);
    hi = flb(fd);
    return lo | (hi << 8);
}

int find_library_member(char **av) {
    int fl_lib, fl_fd, fl_arg, fl_len, fl_equal, fl_i, fl_y, c, n, w;
    char *path;
    if (st[S_LM_FD] != 0) {
        _sclose(st[S_LM_FD]);
        st[S_LM_FD] = 0;
    }
    fl_lib = 0;
    while (fl_lib < st[S_LIB_COUNT]) {
        fl_arg = lib_arg[fl_lib];
        path = av[fl_arg];
        fl_fd = _sopen(path);
        if (fl_fd < 0) fatal(1);
        n = _sread(fl_fd, fl_header, 10);
        if (n < 0) fatal(1);
        if (n != 10) fatal(3);
        w = (fl_header[0] & 255) | ((fl_header[1] & 255) << 8);
        if (w != 0x3661) fatal(3);
        w = (fl_header[2] & 255) | ((fl_header[3] & 255) << 8);
        if (w != 0x0235) fatal(3);
        if ((fl_header[8] & 255) == 0) {
            if ((fl_header[9] & 255) == 0) {
                w = (fl_header[6] & 255) | ((fl_header[7] & 255) << 8);
                if (ult(w, 10)) fatal(3);
            }
        }
        w = (fl_header[6] & 255) | ((fl_header[7] & 255) << 8);
        st[S_IDX_LO] = w;
        w = (fl_header[8] & 255) | ((fl_header[9] & 255) << 8);
        st[S_IDX_HI] = w;
        if (_sseek(fl_fd, st[S_IDX_LO], st[S_IDX_HI]) != 0) fatal(3);
        while (1) {
            c = flb(fl_fd);
            if (c == 0) break;
            fl_len = c;
            fl_equal = 1;
            if (fl_len != st[S_SYMNAME_LEN]) fl_equal = 0;
            fl_y = 0;
            while (fl_y < fl_len) {
                c = flb(fl_fd);
                if (fl_y >= NAME_CAP) {
                    fl_equal = 0;
                } else {
                    if (c != (symname[fl_y] & 255)) fl_equal = 0;
                }
                fl_y = fl_y + 1;
            }
            st[S_FL_OFF_LO] = flw(fl_fd);
            st[S_FL_OFF_HI] = flw(fl_fd);
            st[S_FL_SIZE_LO] = flw(fl_fd);
            st[S_FL_SIZE_HI] = flw(fl_fd);
            if (fl_equal == 0) continue;
            fl_i = 0;
            while (fl_i < st[S_MOD_COUNT]) {
                if (m_arg[fl_i] == fl_arg) {
                    if (m_off_lo[fl_i] == st[S_FL_OFF_LO]) {
                        if (m_off_hi[fl_i] == st[S_FL_OFF_HI]) break;
                    }
                }
                fl_i = fl_i + 1;
            }
            if (fl_i < st[S_MOD_COUNT]) continue;
            if (st[S_FL_OFF_HI] == 0) {
                if (ult(st[S_FL_OFF_LO], 10)) fatal(3);
            }
            if (st[S_FL_SIZE_HI] == 0) {
                if (ult(st[S_FL_SIZE_LO], 26)) fatal(3);
            }
            uadd32(st[S_FL_OFF_LO], st[S_FL_OFF_HI], st[S_FL_SIZE_LO], st[S_FL_SIZE_HI]);
            if (st[S_G_CARRY] != 0) fatal(3);
            if (ult32(st[S_IDX_LO], st[S_IDX_HI], st[S_G_LO], st[S_G_HI])) fatal(3);
            if (st[S_MOD_COUNT] >= MAX_MOD) fatal(3);
            m_arg[st[S_MOD_COUNT]] = fl_arg;
            m_off_lo[st[S_MOD_COUNT]] = st[S_FL_OFF_LO];
            m_off_hi[st[S_MOD_COUNT]] = st[S_FL_OFF_HI];
            m_size_lo[st[S_MOD_COUNT]] = st[S_FL_SIZE_LO];
            m_size_hi[st[S_MOD_COUNT]] = st[S_FL_SIZE_HI];
            m_bank[st[S_MOD_COUNT]] = lib_bank[fl_lib];
            st[S_MOD_COUNT] = st[S_MOD_COUNT] + 1;
            if (_sclose(fl_fd) < 0) fatal(1);
            return 0;
        }
        if (_sclose(fl_fd) < 0) fatal(1);
        fl_lib = fl_lib + 1;
    }
    return 1;
}

void discover_inputs(int ac, char **av) {
    int arg_idx, y, di_bank, fd, n, w0, w1, c;
    char *arg;
    st[S_MOD_COUNT] = 0;
    st[S_LIB_COUNT] = 0;
    st[S_LM_FD] = 0;
    st[S_IN_BANK] = 0;
    arg_idx = 1;
    while (arg_idx < ac) {
        arg = av[arg_idx];
        if (arg[0] == '@') {
            di_bank = 0;
            y = 1;
            while (1) {
                c = arg[y];
                if (c < '0') break;
                if (c > '9') break;
                di_bank = di_bank * 10 + (c - '0');
                if (di_bank >= 16) fatal(0);
                y = y + 1;
            }
            st[S_IN_BANK] = di_bank;
            arg_idx = arg_idx + 1;
            continue;
        }
        fd = _sopen(arg);
        if (fd < 0) fatal(1);
        n = _sread(fd, objbuf, 4);
        if (n < 0) fatal(1);
        if (n != 4) fatal(3);
        if (_sclose(fd) < 0) fatal(1);
        w0 = (objbuf[0] & 255) | ((objbuf[1] & 255) << 8);
        w1 = (objbuf[2] & 255) | ((objbuf[3] & 255) << 8);
        if (w0 == 1) {
            if (w1 != 0x366F) fatal(3);
            m_arg[st[S_MOD_COUNT]] = arg_idx;
            m_off_lo[st[S_MOD_COUNT]] = 0;
            m_off_hi[st[S_MOD_COUNT]] = 0;
            m_size_lo[st[S_MOD_COUNT]] = -1;
            m_size_hi[st[S_MOD_COUNT]] = -1;
            m_bank[st[S_MOD_COUNT]] = st[S_IN_BANK];
            st[S_MOD_COUNT] = st[S_MOD_COUNT] + 1;
        } else {
            if (w0 != 0x3661) fatal(3);
            if (w1 != 0x0235) fatal(3);
            lib_arg[st[S_LIB_COUNT]] = arg_idx;
            lib_bank[st[S_LIB_COUNT]] = st[S_IN_BANK];
            st[S_LIB_COUNT] = st[S_LIB_COUNT] + 1;
        }
        arg_idx = arg_idx + 1;
    }
}

void select_libraries(char **av) {
    int restart, append, n, len, y, c;
    int sl_cur_lo, sl_cur_hi;
    restart = 1;
    while (restart) {
        restart = 0;
        sym_count = 0;
        mod_idx = 0;
        st[S_MB_T] = 0;
        st[S_MB_D] = 0;
        st[S_MB_BANK] = 0;
        while (mod_idx < st[S_MOD_COUNT]) {
            if (reload_cur_mod(av) != 0) fatal(1);
            if (parse_header() != 0) fatal(3);
            st[S_CUR_LO] = st[S_P_EXP_LO];
            st[S_CUR_HI] = st[S_P_EXP_HI];
            if (reg_exports() != 0) fatal(4);
            mod_idx = mod_idx + 1;
        }
        mod_idx = 0;
        append = 0;
        while (mod_idx < st[S_MOD_COUNT]) {
            if (append != 0) break;
            if (reload_cur_mod(av) != 0) fatal(1);
            if (parse_header() != 0) fatal(3);
            st[S_CUR_LO] = st[S_P_UNDEF_LO];
            st[S_CUR_HI] = st[S_P_UNDEF_HI];
            n = rd_w();
            while (n != 0) {
                if (append != 0) break;
                n = n - 1;
                len = rd_b();
                st[S_SYMNAME_LEN] = len;
                y = 0;
                while (y < len) {
                    c = rd_b();
                    if (y < NAME_CAP) symname[y] = c;
                    y = y + 1;
                }
                if (st[S_SYMNAME_LEN] < NAME_CAP + 1) {
                    find_sym();
                    if (st[S_FS_FOUND] == 0) {
                        sl_cur_lo = st[S_CUR_LO];
                        sl_cur_hi = st[S_CUR_HI];
                        if (find_library_member(av) == 0) {
                            append = 1;
                        } else {
                            if (reload_cur_mod(av) != 0) fatal(1);
                            st[S_CUR_LO] = sl_cur_lo;
                            st[S_CUR_HI] = sl_cur_hi;
                        }
                    }
                }
            }
            if (append == 0) mod_idx = mod_idx + 1;
        }
        if (append != 0) restart = 1;
    }
}

void pass1(char **av) {
    int bk, s;
    mod_idx = 0;
    while (mod_idx < st[S_MOD_COUNT]) {
        if (reload_cur_mod(av) != 0) fatal(1);
        if (parse_header() != 0) fatal(3);
        if (st[S_PH_FAR] != 0) st[S_SAW_FAR] = st[S_SAW_FAR] + 1;
        else st[S_SAW_NEAR] = st[S_SAW_NEAR] + 1;
        m_tlen[mod_idx] = st[S_PH_TLEN];
        m_dlen[mod_idx] = st[S_DLEN_CUR];
        m_undef_lo[mod_idx] = st[S_P_UNDEF_LO];
        m_undef_hi[mod_idx] = st[S_P_UNDEF_HI];
        m_trel_lo[mod_idx] = st[S_P_TREL_LO];
        m_trel_hi[mod_idx] = st[S_P_TREL_HI];
        m_drel_lo[mod_idx] = st[S_P_DREL_LO];
        m_drel_hi[mod_idx] = st[S_P_DREL_HI];
        m_exp_lo[mod_idx] = st[S_P_EXP_LO];
        m_exp_hi[mod_idx] = st[S_P_EXP_HI];
        bk = m_bank[mod_idx];
        m_tbase[mod_idx] = bt[bk];
        m_dbase[mod_idx] = bd[bk];
        s = uadd(bt[bk], st[S_PH_TLEN]);
        if (st[S_G_CARRY] != 0) fatal(3);
        bt[bk] = s;
        s = uadd(bd[bk], st[S_DLEN_CUR]);
        if (st[S_G_CARRY] != 0) fatal(3);
        bd[bk] = s;
        mod_idx = mod_idx + 1;
    }
    if (st[S_SAW_FAR] != 0) {
        if (st[S_SAW_NEAR] != 0) fatal(2);
    }
}

void pass2_exports(char **av) {
    mod_idx = 0;
    while (mod_idx < st[S_MOD_COUNT]) {
        if (reload_cur_mod(av) != 0) fatal(1);
        st[S_MB_T] = m_tbase[mod_idx];
        st[S_MB_D] = m_dbase[mod_idx];
        st[S_MB_BANK] = m_bank[mod_idx];
        st[S_CUR_LO] = m_exp_lo[mod_idx];
        st[S_CUR_HI] = m_exp_hi[mod_idx];
        if (reg_exports() != 0) fatal(4);
        mod_idx = mod_idx + 1;
    }
}

void ceilings(void) {
    int b, total;
    b = 0;
    while (b < 16) {
        total = bt[b] + bd[b];
        if (ult(total, bt[b])) fatal(6);
        if (b == 0) {
            if (st[S_C_IMAGE] != 0) {
                if (ult(0xC000, total)) fatal(5);
            }
        }
        b = b + 1;
    }
}

int write_all(int fd, char *buf, int len) {
    int left, n, chunk;
    left = len;
    while (left != 0) {
        chunk = IO_CHUNK;
        if (ult(left, IO_CHUNK)) chunk = left;
        n = _swrite(fd, buf, chunk);
        if (n < 0) {
            if (_serrno() != EAGAIN) return 1;
            _syield();
            continue;
        }
        if (n == 0) return 1;
        buf = buf + n;
        left = left - n;
    }
    return 0;
}

void stream_byte(int b) {
    stream_buf[stream_used] = b;
    stream_used = stream_used + 1;
    if (stream_used >= IO_CHUNK) {
        if (write_all(1, stream_buf, IO_CHUNK) != 0) fatal(11);
        stream_used = 0;
    }
}

void es_copy(void) {
    st[S_CUR_LO] = st[S_SOURCE_CUR_LO];
    st[S_CUR_HI] = st[S_SOURCE_CUR_HI];
    while (st[S_ES_COUNT] != 0) {
        stream_byte(rd_b());
        st[S_SEG_POS] = st[S_SEG_POS] + 1;
        st[S_ES_COUNT] = st[S_ES_COUNT] - 1;
    }
    st[S_SOURCE_CUR_LO] = st[S_CUR_LO];
    st[S_SOURCE_CUR_HI] = st[S_CUR_HI];
}

void resolve_reloc(void) {
    int wtype, count, n, len, y;
    if (st[S_AR_TYPE] >= RT_LONG_MIN) wtype = st[S_AR_TYPE] - 4;
    else wtype = st[S_AR_TYPE];
    if (wtype == RT_WORD_TXT) {
        st[S_AR_BANK] = cur_bank;
        st[S_RR_VAL] = st[S_MB_T] + st[S_AR_SYM];
        return;
    }
    if (wtype == RT_WORD_DAT) {
        st[S_AR_BANK] = cur_bank;
        st[S_RR_VAL] = bt[cur_bank] + st[S_MB_D] + st[S_AR_SYM];
        return;
    }
    if (wtype != RT_WORD_EXT) fatal(3);
    st[S_CUR_LO] = st[S_M_UNDEF_CUR_LO];
    st[S_CUR_HI] = st[S_M_UNDEF_CUR_HI];
    count = rd_w();
    if (!ult(st[S_AR_SYM], count)) fatal(3);
    n = 0;
    while (n != st[S_AR_SYM]) {
        n = n + 1;
        len = rd_b();
        while (len != 0) {
            len = len - 1;
            rd_b();
        }
    }
    st[S_SYMNAME_LEN] = rd_b();
    if (st[S_SYMNAME_LEN] >= NAME_CAP + 1) fatal(10);
    y = 0;
    while (y < st[S_SYMNAME_LEN]) {
        symname[y] = rd_b();
        y = y + 1;
    }
    find_sym();
    if (st[S_FS_FOUND] == 0) fatal(10);
    st[S_AR_WORD] = st[S_FS_VAL];
    if (st[S_AR_TYPE] >= RT_LONG_MIN) {
        st[S_AR_BANK] = st[S_SYM_BANK];
    } else {
        if (st[S_SYM_BANK] != cur_bank) fatal(7);
        st[S_AR_BANK] = cur_bank;
    }
    st[S_RR_VAL] = st[S_AR_WORD];
}

void emit_segment(void) {
    int delta, s, base, val, pi, patch_off, ar_val;
    st[S_SEG_POS] = 0;
    stream_used = 0;
    while (1) {
        st[S_CUR_LO] = st[S_RELOC_CUR_LO];
        st[S_CUR_HI] = st[S_RELOC_CUR_HI];
        delta = rd_b();
        if (delta == 0) break;
        st[S_AR_DELTA] = delta;
        st[S_AR_TYPE] = rd_b();
        st[S_AR_SYM] = rd_w();
        st[S_RELOC_CUR_LO] = st[S_CUR_LO];
        st[S_RELOC_CUR_HI] = st[S_CUR_HI];
        s = uadd(st[S_ROFF], st[S_AR_DELTA]);
        if (st[S_G_CARRY] != 0) fatal(3);
        st[S_ROFF] = s;
        if (st[S_AR_TYPE] == 0) continue;
        if (ult(st[S_ROFF], st[S_SEG_BIAS])) fatal(3);
        patch_off = st[S_ROFF] - st[S_SEG_BIAS];
        if (ult(patch_off, st[S_SEG_POS])) fatal(3);
        if (st[S_AR_TYPE] >= RT_LONG_MIN) {
            if (patch_off + 1 == 0) fatal(3);
            if (patch_off + 2 == 0) fatal(3);
            if (!ult(patch_off + 2, st[S_SEG_LEN])) fatal(3);
        } else {
            if (patch_off + 1 == 0) fatal(3);
            if (!ult(patch_off + 1, st[S_SEG_LEN])) fatal(3);
        }
        st[S_ES_COUNT] = patch_off - st[S_SEG_POS];
        es_copy();
        st[S_AR_ADDEND] = rd_w();
        if (st[S_AR_TYPE] >= RT_LONG_MIN) {
            st[S_AR_BADDEND] = rd_b();
            st[S_SEG_POS] = st[S_SEG_POS] + 1;
        }
        st[S_SOURCE_CUR_LO] = st[S_CUR_LO];
        st[S_SOURCE_CUR_HI] = st[S_CUR_HI];
        st[S_SEG_POS] = st[S_SEG_POS] + 2;
        resolve_reloc();
        ar_val = st[S_RR_VAL] + st[S_AR_ADDEND];
        stream_byte(ar_val & 255);
        stream_byte((ar_val >> 8) & 255);
        if (st[S_AR_TYPE] >= RT_LONG_MIN) {
            if (st[S_EO_RTREL] != 0) {
                if (st[S_SAW_FAR] != 0) {
                    if (st[S_AR_BANK] == 0) {
                        if (patch_buf >= 1024) fatal(9);
                        if (st[S_SEG_KIND] == 0) {
                            base = st[S_MB_T];
                        } else {
                            base = bt[cur_bank] + st[S_MB_D];
                        }
                        val = base + patch_off + 2;
                        pi = 2 + 2 * patch_buf;
                        patch_bytes[pi] = val & 255;
                        patch_bytes[pi + 1] = (val >> 8) & 255;
                        patch_buf = patch_buf + 1;
                    }
                }
            }
            stream_byte((st[S_AR_BANK] + st[S_AR_BADDEND]) & 255);
        }
    }
    st[S_ES_COUNT] = st[S_SEG_LEN] - st[S_SEG_POS];
    es_copy();
    if (write_all(1, stream_buf, stream_used) != 0) fatal(11);
}

void emit_patchlist(void) {
    int len;
    patch_bytes[0] = patch_buf & 255;
    patch_bytes[1] = (patch_buf >> 8) & 255;
    len = 2 + 2 * patch_buf;
    if (write_all(1, patch_bytes, len) != 0) fatal(11);
}

void stream_all(char **av) {
    int bk;
    cur_bank = 0;
    while (cur_bank < 16) {
        st[S_SEG_KIND] = 0;
        while (st[S_SEG_KIND] < 2) {
            mod_idx = 0;
            while (mod_idx < st[S_MOD_COUNT]) {
                bk = m_bank[mod_idx];
                if (bk != cur_bank) {
                    mod_idx = mod_idx + 1;
                    continue;
                }
                if (reload_cur_mod(av) != 0) fatal(1);
                st[S_MB_T] = m_tbase[mod_idx];
                st[S_MB_D] = m_dbase[mod_idx];
                st[S_M_UNDEF_CUR_LO] = m_undef_lo[mod_idx];
                st[S_M_UNDEF_CUR_HI] = m_undef_hi[mod_idx];
                if (st[S_SEG_KIND] == 0) {
                    st[S_SOURCE_CUR_LO] = 27;
                    st[S_SOURCE_CUR_HI] = 0;
                    st[S_ROFF] = 0;
                    st[S_SEG_BIAS] = 0;
                    st[S_SEG_LEN] = m_tlen[mod_idx];
                    st[S_RELOC_CUR_LO] = m_trel_lo[mod_idx];
                    st[S_RELOC_CUR_HI] = m_trel_hi[mod_idx];
                } else {
                    uadd32(27, 0, m_tlen[mod_idx], 0);
                    st[S_SOURCE_CUR_LO] = st[S_G_LO];
                    st[S_SOURCE_CUR_HI] = st[S_G_HI];
                    st[S_SEG_LEN] = m_dlen[mod_idx];
                    st[S_RELOC_CUR_LO] = m_drel_lo[mod_idx];
                    st[S_RELOC_CUR_HI] = m_drel_hi[mod_idx];
                    st[S_SEG_BIAS] = m_tlen[mod_idx];
                    st[S_ROFF] = 0;
                }
                emit_segment();
                mod_idx = mod_idx + 1;
            }
            st[S_SEG_KIND] = st[S_SEG_KIND] + 1;
        }
        cur_bank = cur_bank + 1;
    }
    if (st[S_EO_RTREL] != 0) {
        if (st[S_SAW_FAR] != 0) emit_patchlist();
    }
}

int emit_x65(void) {
    int i, b, len, nbanks, prim, count, p, tlvlen;
    st[S_EO_RTREL] = 0;
    patch_buf = 0;
    i = 0;
    while (i < 32) {
        o65_hdr[i] = 0;
        i = i + 1;
    }
    o65_hdr[0] = 1;
    o65_hdr[1] = 0;
    o65_hdr[2] = 'o';
    o65_hdr[3] = '6';
    o65_hdr[4] = '5';
    o65_hdr[7] = 0x8A;
    if (st[S_SAW_FAR] != 0) o65_hdr[7] = o65_hdr[7] | 4;
    nbanks = 0;
    prim = 16;
    b = 0;
    while (b < 16) {
        len = bt[b] + bd[b];
        if (len != 0) {
            nbanks = nbanks + 1;
            if (prim == 16) prim = b;
        }
        b = b + 1;
    }
    if (nbanks == 0) fatal(3);
    len = bt[prim] + bd[prim];
    o65_hdr[10] = len & 255;
    o65_hdr[11] = (len >> 8) & 255;
    o65_tlv[0] = 4;
    o65_tlv[1] = 1;
    o65_tlv[2] = 0;
    o65_tlv[3] = 4;
    o65_tlv[4] = 0;
    o65_tlv[5] = 0;
    o65_tlv[6] = 0;
    if (nbanks == 1) {
        if (prim == 0) {
            st[S_EO_RTREL] = 1;
            if (write_all(1, o65_hdr, 26) != 0) return 1;
            if (st[S_SAW_FAR] != 0) {
                if (write_all(1, o65_tlv3, 3) != 0) return 1;
            }
            if (write_all(1, o65_tlv, 7) != 0) return 1;
            return 0;
        }
    }
    if (prim == 0) fatal(8);
    count = nbanks;
    o65_tlvx[0] = 1 + 6 * count;
    o65_tlvx[1] = 2;
    o65_tlvx[2] = count;
    p = 3;
    b = 0;
    while (b < 16) {
        len = bt[b] + bd[b];
        if (len != 0) {
            o65_tlvx[p] = b;
            o65_tlvx[p + 1] = 0;
            o65_tlvx[p + 2] = 0;
            o65_tlvx[p + 3] = len & 255;
            o65_tlvx[p + 4] = (len >> 8) & 255;
            o65_tlvx[p + 5] = 0;
            p = p + 6;
        }
        b = b + 1;
    }
    i = 0;
    while (i < 7) {
        o65_tlvx[p + i] = o65_tlv[i];
        i = i + 1;
    }
    tlvlen = p + 7;
    if (write_all(1, o65_hdr, 26) != 0) return 1;
    if (write_all(1, o65_tlvx, tlvlen) != 0) return 1;
    return 0;
}

int main(int ac, char **av) {
    int i;
    if (ac < 2) fatal(0);
    if (ac - 1 >= MAX_MOD + 1) fatal(3);
    st[S_C_IMAGE] = 0;
    i = 0;
    while (i < 16) {
        bt[i] = 0;
        bd[i] = 0;
        i = i + 1;
    }
    st[S_IN_BANK] = 0;
    discover_inputs(ac, av);
    select_libraries(av);
    sym_count = 0;
    pass1(av);
    pass2_exports(av);
    ceilings();
    if (emit_x65() != 0) fatal(11);
    stream_all(av);
    return 0;
}
