/* cpp.c - C port of src/applets/cpp.asm (D224, self-hosting milestone 1).
 *
 * Differential oracle: the .asm cpp installed as /bin/cpp. This file builds
 * through the on-target pipeline (oracle cpp -> cc816 -> asm816 -> ld816)
 * into /bin/cppc.x65; SKIP_C_WIP in tools/host/build.sh keeps the .asm
 * oracle as /bin/cpp until differential parity passes.
 *
 * Semantics mirror cpp.asm exactly (quirks included): verbatim macro-body
 * emission without re-scan, empty #define body -> "1", lowercase-only
 * directive keywords, '\r' skipped by the line reader, the unconditional
 * extra newline after each consumed directive in C dialect, -D always
 * appending a fresh slot, include frames saving the full 1 KiB input
 * buffer, and the oracle's diagnostics/exit codes.
 *
 * Milestone-1 gaps vs the oracle (doc/selfhost-c-port.MD):
 *   - RTC predefined macros (date/time/timestamp) not defined.
 *   - -m is parsed but line markers are not emitted.
 *   - include frames live in the far heap (cpp_far.asm) instead of a near
 *     inc_buf[4][1024]; byte behavior is identical.
 *
 * Keep the oracle's RTC macro names out of this file entirely (even in
 * comments): the oracle defines them at startup and expands them everywhere,
 * so self-preprocessing (differential case 11) would diverge.
 *
 * No system includes: literal constants keep the host oracle cpp's macro
 * slots (MAX_MAC=96) free and avoid header dialect quirks. far_* helpers
 * are provided by src/applets/cpp_far.asm (MEM_SBRK/MEM_FREAD/MEM_FWRITE).
 *
 * cc816 exports every function definition (.global), and ld816's symbol
 * table caps at MAX_SYM=64 entries; with cpp_far.asm (3) and the pulled
 * syscallfar members (21) this file must stay at 38 functions, so small
 * single-call-site helpers are inlined into their callers.
 */

#define MAX_MAC 96
#define MAX_DEPTH 16
#define NAME_CAP 32
#define VAL_CAP 256
#define MAX_COND 16
#define MAX_INC 4
#define MAX_INC_DIRS 8
#define PATH_CAP 128
#define LINE_CAP 512
#define IN_CAP 1024
#define OUT_CAP 1024
#define DIAL_C 0
#define DIAL_ASM 1
#define DIAL_GEN 2
#define INC_FAR_BASE 24576

int far_init(void);
int far_read(int off, char *buf, int len);
int far_write(int off, char *buf, int len);

char mac_names[3072];
int mac_count;
char mac_body_tmp[256];
char mac_exp_buf[256];
char tok_name[32];
char kw_buf[32];
int kw_end_idx;
int val_start_idx;

char linebuf[512];
int llen;
char inbuf[1024];
int rlen;
int ridx;
int cur_fd;
int line_lo;
int line_hi;

char outbuf[1024];
int outpos;
int out_fd;
int out_is_stdout;

int inc_fd[4];
int inc_line_lo[4];
int inc_line_hi[4];
int inc_rlen[4];
int inc_ridx[4];
int inc_sp;
char inc_files[512];
char inc_name_buf[128];
char inc_path_buf[128];
char inc_dirs[1024];
int inc_dir_count;
int inc_noent;
char *current_file;

char cond_stack[32];
int cond_sp;

int dialect;
int dial_explicit;
int case_insens;
int gen_markers;
char *in_path_ptr;
char *out_path_ptr;
char def_out_buf[128];
int emit_active;
int first_ch;
int line_lead_idx;
int exp_depth;

char *opt_val;
int opt_next;

int put_fd(int fd, char *s) {
    int n;
    n = 0;
    while (s[n] != 0) n = n + 1;
    return _swrite(fd, s, n);
}

int str_eq(char *a, char *b) {
    int i;
    i = 0;
    while (a[i] != 0 && a[i] == b[i]) i = i + 1;
    return a[i] == b[i];
}

int is_ident_char(int c) {
    if (c == '_' || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')) return 1;
    if (c >= '0' && c <= '9') return 1;
    return 0;
}

int flush_outbuf(void) {
    int left;
    int done;
    int n;
    if (outpos == 0) return 0;
    left = outpos;
    done = 0;
    while (left > 0) {
        if (out_is_stdout) n = _swrite(1, outbuf + done, left);
        else n = _swrite(out_fd, outbuf + done, left);
        if (n <= 0) return -1;
        done = done + n;
        left = left - n;
    }
    outpos = 0;
    return 0;
}

int emit_byte(int c) {
    outbuf[outpos] = c;
    outpos = outpos + 1;
    if (outpos >= OUT_CAP) return flush_outbuf();
    return 0;
}

void fatal_io(void) {
    put_fd(2, "cpp: I/O error\n");
    _sexit(2);
}

void fatal_far(void) {
    if (flush_outbuf() != 0) fatal_io();
    put_fd(2, "cpp: far heap error\n");
    _sexit(2);
}

void fatal_diag(void) {
    flush_outbuf();
    if (inc_noent) put_fd(2, "cpp: cannot open include file\n");
    else put_fd(2, "cpp: preprocessor directive error\n");
    _sexit(1);
}

void fatal_num(int kind) {
    char digits[6];
    int v;
    int i;
    if (flush_outbuf() != 0) fatal_io();
    if (kind == 0) {
        put_fd(2, "cpp: line too long (512 at ");
        v = line_lo;
    } else {
        put_fd(2, "cpp: include nesting too deep (4) at ");
        put_fd(2, current_file);
        put_fd(2, ":");
        v = line_lo - 1;
    }
    if (v == 0) {
        _swrite(2, "0", 1);
    } else {
        i = 0;
        while (v > 0) {
            digits[i] = 48 + v % 10;
            v = v / 10;
            i = i + 1;
        }
        while (i > 0) {
            i = i - 1;
            _swrite(2, digits + i, 1);
        }
    }
    if (kind == 0) put_fd(2, ")\n");
    else put_fd(2, "\n");
    _sexit(1);
}

void fatal_usage(void) {
    put_fd(2, "usage: cpp [-x c|asm|gen] [-o file|-] [-D name[=val]] [-U name] [-I dir] [-i] [-m] <file>\n");
    _sexit(2);
}

int read_next_line(void) {
    int c;
    int n;
    llen = 0;
    while (1) {
        if (ridx >= rlen) {
            n = _sread(cur_fd, inbuf, IN_CAP);
            if (n < 0) fatal_io();
            if (n == 0) {
                if (llen != 0) {
                    linebuf[llen] = 0;
                    return 0;
                }
                return 1;
            }
            rlen = n;
            ridx = 0;
        }
        c = inbuf[ridx];
        ridx = ridx + 1;
        if (c == 10) {
            linebuf[llen] = 0;
            return 0;
        }
        if (c == 13) continue;
        if (llen >= LINE_CAP - 1) fatal_num(0);
        linebuf[llen] = c;
        llen = llen + 1;
    }
}

int skip_ws(int x) {
    while (x < llen) {
        if (linebuf[x] != ' ' && linebuf[x] != '\t') break;
        x = x + 1;
    }
    return x;
}

int is_emitting(void) {
    if (cond_sp == 0) return 1;
    return cond_stack[(cond_sp - 1) * 2];
}

int find_macro(char *name) {
    int i;
    int j;
    i = 0;
    while (i < mac_count) {
        j = 0;
        while (name[j] != 0 && name[j] == mac_names[i * NAME_CAP + j]) j = j + 1;
        if (name[j] == mac_names[i * NAME_CAP + j]) return i;
        i = i + 1;
    }
    return -1;
}

int store_macro(void) {
    int idx;
    int j;
    idx = find_macro(tok_name);
    if (idx < 0) {
        if (mac_count >= MAX_MAC) return -1;
        idx = mac_count;
        mac_count = mac_count + 1;
    }
    j = 0;
    while (tok_name[j] != 0) {
        mac_names[idx * NAME_CAP + j] = tok_name[j];
        j = j + 1;
    }
    mac_names[idx * NAME_CAP + j] = 0;
    if (far_write(idx * VAL_CAP, mac_body_tmp, VAL_CAP) != 0) fatal_far();
    return 0;
}

int read_ident_at_kw_end(void) {
    int x;
    int y;
    int c;
    x = kw_end_idx;
    while (1) {
        if (x >= llen) return -1;
        c = linebuf[x];
        if (c != ' ' && c != '\t') break;
        x = x + 1;
    }
    y = 0;
    while (x < llen) {
        c = linebuf[x];
        if (!is_ident_char(c)) break;
        if (y < NAME_CAP - 1) {
            tok_name[y] = c;
            y = y + 1;
        }
        x = x + 1;
    }
    val_start_idx = x;
    tok_name[y] = 0;
    if (y == 0) return -1;
    return 0;
}

int do_define(void) {
    int x;
    int y;
    int c;
    int empty;
    if (read_ident_at_kw_end() != 0) return -1;
    x = val_start_idx;
    empty = 1;
    while (x < llen) {
        c = linebuf[x];
        if (c != ' ' && c != '\t') {
            empty = 0;
            break;
        }
        x = x + 1;
    }
    if (empty) {
        mac_body_tmp[0] = '1';
        mac_body_tmp[1] = 0;
    } else {
        y = 0;
        while (x < llen && y < VAL_CAP - 1) {
            mac_body_tmp[y] = linebuf[x];
            x = x + 1;
            y = y + 1;
        }
        mac_body_tmp[y] = 0;
    }
    if (store_macro() != 0) return -1;
    return 0;
}

int do_undef(void) {
    int idx;
    if (read_ident_at_kw_end() != 0) return -1;
    idx = find_macro(tok_name);
    if (idx >= 0) mac_names[idx * NAME_CAP] = 0;
    return 0;
}

int do_ifdef(void) {
    int found;
    int active;
    if (cond_sp >= MAX_COND) return -1;
    if (read_ident_at_kw_end() != 0) return -1;
    found = find_macro(tok_name);
    if (found >= 0) active = is_emitting();
    else active = 0;
    cond_stack[cond_sp * 2] = active;
    cond_stack[cond_sp * 2 + 1] = active;
    cond_sp = cond_sp + 1;
    return 0;
}

int do_ifndef(void) {
    int found;
    int active;
    if (cond_sp >= MAX_COND) return -1;
    if (read_ident_at_kw_end() != 0) return -1;
    found = find_macro(tok_name);
    if (found >= 0) active = 0;
    else active = is_emitting();
    cond_stack[cond_sp * 2] = active;
    cond_stack[cond_sp * 2 + 1] = active;
    cond_sp = cond_sp + 1;
    return 0;
}

int do_else(void) {
    int x;
    if (cond_sp == 0) return -1;
    x = (cond_sp - 1) * 2;
    if (cond_stack[x + 1] != 0) {
        cond_stack[x] = 0;
        return 0;
    }
    if (x != 0 && cond_stack[x - 2] == 0) {
        cond_stack[x] = 0;
        return 0;
    }
    cond_stack[x] = 1;
    cond_stack[x + 1] = 1;
    return 0;
}

int do_endif(void) {
    if (cond_sp == 0) return -1;
    cond_sp = cond_sp - 1;
    return 0;
}

void push_include_frame(void) {
    if (far_write(INC_FAR_BASE + inc_sp * IN_CAP, inbuf, IN_CAP) != 0) fatal_far();
    inc_fd[inc_sp] = cur_fd;
    inc_line_lo[inc_sp] = line_lo;
    inc_line_hi[inc_sp] = line_hi;
    inc_rlen[inc_sp] = rlen;
    inc_ridx[inc_sp] = ridx;
    inc_sp = inc_sp + 1;
}

void pop_include_frame(void) {
    inc_sp = inc_sp - 1;
    if (far_read(INC_FAR_BASE + inc_sp * IN_CAP, inbuf, IN_CAP) != 0) fatal_far();
    cur_fd = inc_fd[inc_sp];
    line_lo = inc_line_lo[inc_sp];
    line_hi = inc_line_hi[inc_sp];
    rlen = inc_rlen[inc_sp];
    ridx = inc_ridx[inc_sp];
    if (inc_sp == 0) current_file = in_path_ptr;
    else current_file = inc_files + (inc_sp - 1) * PATH_CAP;
}

int do_include(void) {
    int fd;
    int x;
    int y;
    int c;
    int delim;
    int d;
    int i;
    int j;
    if (inc_sp >= MAX_INC) fatal_num(1);
    x = kw_end_idx;
    while (1) {
        if (x >= llen) return -1;
        c = linebuf[x];
        if (c == ' ' || c == '\t') {
            x = x + 1;
            continue;
        }
        if (c == 34) {
            delim = 34;
            x = x + 1;
            break;
        }
        if (c == '<') {
            delim = '>';
            x = x + 1;
            break;
        }
        return -1;
    }
    y = 0;
    while (1) {
        if (x >= llen) return -1;
        c = linebuf[x];
        if (c == delim) break;
        if (y < PATH_CAP - 1) {
            inc_name_buf[y] = c;
            y = y + 1;
        }
        x = x + 1;
    }
    inc_name_buf[y] = 0;
    if (y == 0) return -1;
    i = 0;
    while (inc_name_buf[i] != 0 && i < PATH_CAP - 1) {
        inc_path_buf[i] = inc_name_buf[i];
        i = i + 1;
    }
    inc_path_buf[i] = 0;
    fd = _sopen(inc_path_buf);
    if (fd < 0) {
        d = 0;
        while (d < inc_dir_count && fd < 0) {
            i = 0;
            j = 0;
            while (inc_dirs[d * PATH_CAP + i] != 0 && j < PATH_CAP - 1) {
                inc_path_buf[j] = inc_dirs[d * PATH_CAP + i];
                i = i + 1;
                j = j + 1;
            }
            if (i > 0 && inc_path_buf[j - 1] != '/') {
                inc_path_buf[j] = '/';
                j = j + 1;
            }
            i = 0;
            while (inc_name_buf[i] != 0 && j < PATH_CAP - 1) {
                inc_path_buf[j] = inc_name_buf[i];
                i = i + 1;
                j = j + 1;
            }
            inc_path_buf[j] = 0;
            fd = _sopen(inc_path_buf);
            d = d + 1;
        }
    }
    if (fd < 0) {
        inc_noent = 1;
        return -1;
    }
    push_include_frame();
    i = (inc_sp - 1) * PATH_CAP;
    j = 0;
    while (inc_path_buf[j] != 0) {
        inc_files[i + j] = inc_path_buf[j];
        j = j + 1;
    }
    inc_files[i + j] = 0;
    cur_fd = fd;
    line_lo = 1;
    line_hi = 0;
    rlen = 0;
    ridx = 0;
    current_file = inc_files + i;
    return 0;
}

int parse_dir_keyword(void) {
    int x;
    int y;
    int c;
    x = line_lead_idx;
    y = 0;
    while (x < llen) {
        c = linebuf[x];
        if (c >= 'a' && c <= 'z') {
            if (y < NAME_CAP - 1) {
                kw_buf[y] = c;
                y = y + 1;
            }
        } else if (c != '_') {
            break;
        }
        x = x + 1;
    }
    kw_end_idx = x;
    kw_buf[y] = 0;
    if (y == 0) return -1;
    return 0;
}

int is_directive_char(void) {
    int save;
    if (dialect == DIAL_GEN) return first_ch == '%';
    if (dialect == DIAL_ASM) {
        if (first_ch == '%' || first_ch == '#') return 1;
        if (first_ch != '.') return 0;
        save = line_lead_idx;
        line_lead_idx = line_lead_idx + 1;
        if (parse_dir_keyword() != 0) {
            line_lead_idx = save;
            return 0;
        }
        line_lead_idx = save;
        if (str_eq(kw_buf, "include")) return 1;
        if (str_eq(kw_buf, "ifndef")) return 1;
        if (str_eq(kw_buf, "define")) return 1;
        if (str_eq(kw_buf, "endif")) return 1;
        return 0;
    }
    return first_ch == '#';
}

int handle_directive(void) {
    if (parse_dir_keyword() != 0) return -1;
    if (str_eq(kw_buf, "ifdef")) return do_ifdef();
    if (str_eq(kw_buf, "ifndef")) return do_ifndef();
    if (str_eq(kw_buf, "else")) return do_else();
    if (str_eq(kw_buf, "endif")) return do_endif();
    if (!emit_active) return 0;
    if (str_eq(kw_buf, "define")) return do_define();
    if (str_eq(kw_buf, "undef")) return do_undef();
    if (str_eq(kw_buf, "include")) return do_include();
    if (str_eq(kw_buf, "error")) return -1;
    if (str_eq(kw_buf, "pragma")) return 0;
    return -1;
}

int try_expand_at(int x) {
    int y;
    int c;
    int end;
    int idx;
    int i;
    if (exp_depth >= MAX_DEPTH) return -1;
    y = 0;
    while (x < llen) {
        c = linebuf[x];
        if (!is_ident_char(c)) break;
        if (y < NAME_CAP - 1) {
            tok_name[y] = c;
            y = y + 1;
        }
        x = x + 1;
    }
    tok_name[y] = 0;
    end = x;
    idx = find_macro(tok_name);
    if (idx < 0) return -1;
    exp_depth = exp_depth + 1;
    if (far_read(idx * VAL_CAP, mac_exp_buf, VAL_CAP) != 0) fatal_far();
    i = 0;
    while (mac_exp_buf[i] != 0) {
        if (emit_byte(mac_exp_buf[i]) != 0) fatal_io();
        i = i + 1;
    }
    exp_depth = exp_depth - 1;
    return end;
}

int expand_and_emit_line(void) {
    int x;
    int r;
    int c;
    exp_depth = 0;
    x = 0;
    while (x < llen) {
        c = linebuf[x];
        if (c == '_' || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')) {
            r = try_expand_at(x);
            if (r >= 0) {
                x = r;
                continue;
            }
        }
        if (emit_byte(linebuf[x]) != 0) return -1;
        x = x + 1;
    }
    if (emit_byte(10) != 0) return -1;
    return 0;
}

int run_loop(void) {
    int r;
    while (1) {
        r = read_next_line();
        if (r != 0) {
            if (flush_outbuf() != 0) fatal_io();
            if (inc_sp == 0) {
                if (!out_is_stdout) _sclose(out_fd);
                return 0;
            }
            _sclose(cur_fd);
            pop_include_frame();
            continue;
        }
        line_lo = line_lo + 1;
        if (line_lo == 0) line_hi = line_hi + 1;
        emit_active = is_emitting();
        line_lead_idx = skip_ws(0);
        if (line_lead_idx < llen) {
            first_ch = linebuf[line_lead_idx];
            if (is_directive_char()) {
                line_lead_idx = line_lead_idx + 1;
                line_lead_idx = skip_ws(line_lead_idx);
                if (handle_directive() != 0) fatal_diag();
                if (dialect == DIAL_C) {
                    if (emit_byte(10) != 0) fatal_io();
                }
                continue;
            }
        }
        if (emit_active) {
            if (expand_and_emit_line() != 0) fatal_io();
        }
    }
}

int apply_define_arg(char *s) {
    int i;
    int y;
    int has_eq;
    if (mac_count >= MAX_MAC) return -1;
    i = 0;
    y = 0;
    has_eq = 0;
    while (s[i] != 0) {
        if (s[i] == '=') {
            has_eq = 1;
            i = i + 1;
            break;
        }
        if (y < NAME_CAP - 1) {
            tok_name[y] = s[i];
            y = y + 1;
        }
        i = i + 1;
    }
    if (y == 0) return -1;
    tok_name[y] = 0;
    y = 0;
    while (tok_name[y] != 0) {
        mac_names[mac_count * NAME_CAP + y] = tok_name[y];
        y = y + 1;
    }
    mac_names[mac_count * NAME_CAP + y] = 0;
    if (!has_eq) {
        mac_body_tmp[0] = '1';
        mac_body_tmp[1] = 0;
    } else {
        y = 0;
        while (s[i] != 0 && y < VAL_CAP - 1) {
            mac_body_tmp[y] = s[i];
            i = i + 1;
            y = y + 1;
        }
        mac_body_tmp[y] = 0;
    }
    if (far_write(mac_count * VAL_CAP, mac_body_tmp, VAL_CAP) != 0) fatal_far();
    mac_count = mac_count + 1;
    return 0;
}

int add_include_dir(char *s) {
    int y;
    if (inc_dir_count >= MAX_INC_DIRS) return -1;
    y = 0;
    while (s[y] != 0 && y < PATH_CAP - 2) {
        inc_dirs[inc_dir_count * PATH_CAP + y] = s[y];
        y = y + 1;
    }
    inc_dirs[inc_dir_count * PATH_CAP + y] = 0;
    inc_dir_count = inc_dir_count + 1;
    return 0;
}

int get_opt_value(char *arg, int i, int ac, char **av) {
    opt_val = arg + 2;
    opt_next = 0;
    if (arg[2] != 0) return 1;
    if (i + 1 >= ac) return 0;
    opt_val = av[i + 1];
    opt_next = 1;
    return 1;
}

void infer_dialect(void) {
    int i;
    int dot;
    int c;
    i = 0;
    dot = 0;
    while (in_path_ptr[i] != 0) {
        if (in_path_ptr[i] == '.') dot = i;
        i = i + 1;
    }
    if (dot == 0) {
        dialect = DIAL_GEN;
        return;
    }
    c = in_path_ptr[dot + 1];
    if (c == 'c' || c == 'h') {
        dialect = DIAL_C;
        return;
    }
    if (c == 'a' || c == 's') {
        dialect = DIAL_ASM;
        return;
    }
    dialect = DIAL_GEN;
}

int build_default_out_name(void) {
    int i;
    int dot;
    int c;
    int j;
    i = 0;
    dot = 0;
    while (1) {
        c = in_path_ptr[i];
        if (c == 0) break;
        if (c == '.') dot = i;
        def_out_buf[i] = c;
        i = i + 1;
        if (i >= PATH_CAP - 6) return -1;
    }
    if (dot == 0) j = i;
    else j = dot;
    def_out_buf[j] = '.';
    def_out_buf[j + 1] = 'i';
    def_out_buf[j + 2] = 0;
    out_path_ptr = def_out_buf;
    return 0;
}

void parse_args(int ac, char **av) {
    int i;
    int c;
    int y;
    int idx;
    char *arg;
    char *v;
    i = 1;
    while (i < ac) {
        arg = av[i];
        if (arg[0] != '-') {
            in_path_ptr = arg;
            i = i + 1;
            continue;
        }
        if (arg[1] == 0) {
            in_path_ptr = arg;
            i = i + 1;
            continue;
        }
        c = arg[1];
        if (c == 'x') {
            if (!get_opt_value(arg, i, ac, av)) fatal_usage();
            v = opt_val;
            if (v[0] == 'c') dialect = DIAL_C;
            else if (v[0] == 'a') dialect = DIAL_ASM;
            else if (v[0] == 'g') dialect = DIAL_GEN;
            else fatal_usage();
            dial_explicit = 1;
            i = i + 1 + opt_next;
            continue;
        }
        if (c == 'o') {
            if (!get_opt_value(arg, i, ac, av)) fatal_usage();
            v = opt_val;
            if (v[0] == '-' && v[1] == 0) out_is_stdout = 1;
            else {
                out_path_ptr = v;
                out_is_stdout = 0;
            }
            i = i + 1 + opt_next;
            continue;
        }
        if (c == 'D' || c == 'U' || c == 'I') {
            if (!get_opt_value(arg, i, ac, av)) fatal_usage();
            if (c == 'D') {
                if (apply_define_arg(opt_val) != 0) fatal_usage();
            } else if (c == 'U') {
                v = opt_val;
                y = 0;
                while (v[y] != 0 && y < NAME_CAP - 1) {
                    tok_name[y] = v[y];
                    y = y + 1;
                }
                tok_name[y] = 0;
                idx = find_macro(tok_name);
                if (idx >= 0) mac_names[idx * NAME_CAP] = 0;
            } else {
                if (add_include_dir(opt_val) != 0) fatal_usage();
            }
            i = i + 1 + opt_next;
            continue;
        }
        if (c == 'i' || c == 'm' || c == 'k') {
            if (c == 'i') case_insens = 1;
            if (c == 'm') gen_markers = 1;
            i = i + 1;
            continue;
        }
        fatal_usage();
    }
}

int main(int ac, char **av) {
    int i;
    int same;
    dialect = DIAL_GEN;
    dial_explicit = 0;
    out_is_stdout = 0;
    out_path_ptr = 0;
    in_path_ptr = 0;
    case_insens = 0;
    gen_markers = 0;
    mac_count = 0;
    inc_dir_count = 0;
    inc_sp = 0;
    cond_sp = 0;
    outpos = 0;
    line_hi = 0;
    line_lo = 1;
    rlen = 0;
    ridx = 0;
    inc_noent = 0;
    exp_depth = 0;
    if (far_init() != 0) fatal_far();
    parse_args(ac, av);
    if (in_path_ptr == 0) fatal_usage();
    current_file = in_path_ptr;
    if (!dial_explicit) infer_dialect();
    if (!out_is_stdout) {
        if (out_path_ptr == 0) {
            if (build_default_out_name() != 0) fatal_io();
        } else {
            i = 0;
            same = 1;
            while (1) {
                if (in_path_ptr[i] != out_path_ptr[i]) {
                    same = 0;
                    break;
                }
                if (in_path_ptr[i] == 0) break;
                i = i + 1;
            }
            if (same) {
                put_fd(2, "cpp: input and output paths match\n");
                _sexit(2);
            }
        }
    }
    cur_fd = _sopen(in_path_ptr);
    if (cur_fd < 0) {
        put_fd(2, "cpp: cannot open input file\n");
        _sexit(2);
    }
    if (!out_is_stdout) {
        out_fd = _sopenf(out_path_ptr, 2 | 256 | 512);
        if (out_fd < 0) {
            put_fd(2, "cpp: cannot open output file\n");
            _sexit(2);
        }
    }
    return run_loop();
}
