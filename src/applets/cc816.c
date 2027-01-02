/* cc816.c - C port of src/applets/cc816.asm (D228, self-hosting milestone 3:
 * vertical slice). Differential oracle: the .asm cc816 installed as
 * /bin/cc816. This file builds through the on-target pipeline (oracle cpp ->
 * oracle cc816 -> asm816 -> oracle ld816 + far crt0 + syscallfar) into
 * /bin/cc816c.x65 via tools/host/build-c-applets.js; SKIP_C_WIP in
 * tools/host/build.sh keeps the .asm oracle as /bin/cc816 until differential
 * parity passes (tools/host/diffcc.js).
 *
 * SLICE SCOPE (D228): this is the first vertical slice, not the full port.
 * Supported input grammar, per function definition:
 *   int name(void) { return <decimal 0..32767>; }
 *   int name(void) { }                    (falls off the end: returns 0)
 * Multiple definitions per file are accepted. Anything else is a syntax
 * error (exit 1, diagnostic on fd 2), matching the oracle's fail_syntax
 * exit code. Options: -n selects the near call convention (rts, no
 * .farcalls tag); the default is the far convention (rtl + .farcalls),
 * mirroring the oracle's D218 default. Input is read from fd 0, assembly
 * is written to fd 1, diagnostics to fd 2, exactly like the oracle.
 *
 * Emitted output mirrors the oracle's fragment-for-fragment shape for the
 * supported subset (file header, .global/_name: header, _fp prologue,
 * lda #imm / tax / leave / txa / rtl|rts return sequence, fall-off-end
 * leave + lda #$0000 + ret, and the trailing DATA cells _fp/_tmp_rhs/
 * _tmp_rem/_sw_val). The oracle's runtime helper routines (_fpa, _mul16,
 * _udivmod, _divmod16s, _shl16, _shr16 and the pointer/32-bit/far helper
 * texts) are NOT emitted yet: nothing in the slice references them, and
 * helper emission grows with the slice (see doc/selfhost-c-port.MD section
 * 11 for the full partition plan).
 *
 * cc816 subset constraints respected (probed on target in D226/D227):
 * lowercase identifiers only, no ++/--, no for/goto/casts/ternary/sizeof,
 * locals only at the top of the outermost block, scalar state packed into
 * st[] (MAX_VARS=64 counts globals plus the current function's locals),
 * string literals <= 30 chars with only \n \t \0 \\ escapes (the double
 * quote is emitted through the quot[] cell instead of a \" escape),
 * single-literal array sizes, no digit-ending function names, no reserved
 * runtime names (fp, fpa, tmp_rhs, tmp_rem, sw_val, mul16, ...), and every
 * function is defined before its first call (implicit declarations are
 * int-returning, so void helpers are never called before their definition).
 * No hinit/heap: all tables are static, so the hinit even-alignment guard
 * is not applicable.
 *
 * ORACLE BUG WORKED AROUND (D228, found via generated-.s inspection):
 * a nested subscript used as an index, e.g. `inbuf[st[S_POS]]`, miscompiles
 * in the oracle: parsing the inner subscript `st[S_POS]` clobbers the
 * shared sub_ty/expr_ty cell, so the outer load takes the INNER array's
 * element type — `inbuf[st[S_POS]]` (char array) emits a scale-2
 * _deref_word load instead of scale-1 _deref_char (same clobber class as
 * the D227 pa_arr_as store-side fix, but on the pp_sub load path; the
 * oracle itself is unchanged in this PR). Workaround used throughout:
 * copy the index to a plain local first (`p = st[S_POS]; c = inbuf[p];`),
 * which compiles correctly (verified in the generated .s). Pointer
 * arithmetic (`inbuf + st[S_LEN]`) is unscaled and unaffected.
 *
 * Function budget: cc816 exports every definition and ld816's MAX_SYM=64
 * must also fit the pulled syscallfar members (sysio 8 + sysproc 5) and
 * crt0's exports, so this slice stays near 21 functions.
 */

#define T_END 0
#define T_IDENT 1
#define T_NUM 2
#define T_PUNCT 3

#define S_POS 0
#define S_LEN 1
#define S_TOK 2
#define S_CH 3
#define S_NUM 4
#define S_NEAR 5
#define S_RET 6

int st[8];
char inbuf[1024];
char tok[32];
char fname[32];
char hexb[4];
char quot[2] = {34, 0};

void outz(char *s) {
    int n;
    n = 0;
    while (s[n] != 0) n = n + 1;
    _swrite(1, s, n);
}

void errz(char *s) {
    int n;
    n = 0;
    while (s[n] != 0) n = n + 1;
    _swrite(2, s, n);
}

void fatal_syn(void) {
    errz("cc816c: syntax error\n");
    _sexit(1);
}

void fatal_io(void) {
    errz("cc816c: i/o error\n");
    _sexit(1);
}

void fatal_usage(void) {
    errz("usage: cc816c [-n]\n");
    errz("  < in.c > out.s\n");
    _sexit(1);
}

void put_hex(int v) {
    int i;
    int d;
    int t;
    t = v;
    i = 0;
    while (i < 4) {
        d = (t >> 12) & 15;
        if (d < 10) hexb[i] = d + 48;
        else hexb[i] = d + 55;
        t = (t & 4095) << 4;
        i = i + 1;
    }
    _swrite(1, hexb, 4);
}

int is_idst(int c) {
    if (c == 95) return 1;
    if (c >= 97) {
        if (c <= 122) return 1;
    }
    return 0;
}

int is_idch(int c) {
    if (c == 95) return 1;
    if (c >= 97) {
        if (c <= 122) return 1;
    }
    if (c >= 48) {
        if (c <= 57) return 1;
    }
    return 0;
}

void next_tok(void) {
    int c;
    int n;
    int p;
    int run;
    run = 1;
    while (run == 1) {
        if (st[S_POS] >= st[S_LEN]) run = 0;
        else {
            p = st[S_POS];
            c = inbuf[p];
            if (c == 32) st[S_POS] = st[S_POS] + 1;
            else if (c == 9) st[S_POS] = st[S_POS] + 1;
            else if (c == 10) st[S_POS] = st[S_POS] + 1;
            else if (c == 13) st[S_POS] = st[S_POS] + 1;
            else run = 0;
        }
    }
    if (st[S_POS] >= st[S_LEN]) st[S_TOK] = T_END;
    else {
        p = st[S_POS];
        c = inbuf[p];
        if (is_idst(c) == 1) {
            st[S_TOK] = T_IDENT;
            n = 0;
            run = 1;
            while (run == 1) {
                if (st[S_POS] >= st[S_LEN]) run = 0;
                else {
                    p = st[S_POS];
                    c = inbuf[p];
                    if (is_idch(c) == 1) {
                        if (n < 31) {
                            tok[n] = c;
                            n = n + 1;
                        }
                        st[S_POS] = st[S_POS] + 1;
                    } else run = 0;
                }
            }
            tok[n] = 0;
        } else if (c >= 48) {
            if (c <= 57) {
                st[S_TOK] = T_NUM;
                st[S_NUM] = 0;
                run = 1;
                while (run == 1) {
                    if (st[S_POS] >= st[S_LEN]) run = 0;
                    else {
                        p = st[S_POS];
                        c = inbuf[p];
                        if (c >= 48) {
                            if (c <= 57) {
                                st[S_NUM] = st[S_NUM] * 10 + c - 48;
                                if (st[S_NUM] < 0) fatal_syn();
                                st[S_POS] = st[S_POS] + 1;
                            } else run = 0;
                        } else run = 0;
                    }
                }
            } else {
                st[S_CH] = c;
                st[S_POS] = st[S_POS] + 1;
                st[S_TOK] = T_PUNCT;
            }
        } else {
            st[S_CH] = c;
            st[S_POS] = st[S_POS] + 1;
            st[S_TOK] = T_PUNCT;
        }
    }
}

int tok_is(char *s) {
    int i;
    i = 0;
    while (s[i] != 0) {
        if (tok[i] != s[i]) return 0;
        i = i + 1;
    }
    if (tok[i] != 0) return 0;
    return 1;
}

int rd_all(void) {
    int n;
    st[S_LEN] = 0;
    n = 1;
    while (n > 0) {
        if (st[S_LEN] >= 1024) n = 0;
        else {
            n = _sread(0, inbuf + st[S_LEN], 1024 - st[S_LEN]);
            if (n < 0) return 1;
            st[S_LEN] = st[S_LEN] + n;
        }
    }
    return 0;
}

void emit_head(void) {
    outz(" .setcpu ");
    outz(quot);
    outz("65816");
    outz(quot);
    outz("\n");
    outz(" .p816\n");
    outz(" .smart  on\n\n");
    outz(" .segment ");
    outz(quot);
    outz("CODE");
    outz(quot);
    outz("\n");
    if (st[S_NEAR] == 0) outz(" .farcalls\n");
}

void emit_fn(void) {
    outz(" .global _");
    outz(fname);
    outz("\n_");
    outz(fname);
    outz(":\n");
    outz(" lda _fp & $ffff\n");
    outz(" pha\n");
    outz(" tsc\n");
    outz(" sta _fp & $ffff\n");
}

void emit_leave(void) {
    outz(" lda _fp & $ffff\n");
    outz(" tcs\n");
    outz(" pla\n");
    outz(" sta _fp & $ffff\n");
}

void emit_ret(void) {
    if (st[S_NEAR] == 0) outz(" rtl\n");
    else outz(" rts\n");
}

void emit_retnum(int v) {
    outz(" lda #$");
    put_hex(v);
    outz("\n");
    outz(" tax\n");
    emit_leave();
    outz(" txa\n");
    emit_ret();
}

void emit_fall(void) {
    emit_leave();
    outz(" lda #$0000\n");
    emit_ret();
}

void emit_data(void) {
    outz(" .segment ");
    outz(quot);
    outz("DATA");
    outz(quot);
    outz("\n");
    outz("_fp:    .word 0\n");
    outz("_tmp_rhs: .word 0\n");
    outz("_tmp_rem: .word 0\n");
    outz("_sw_val: .word 0\n");
    outz(" .segment ");
    outz(quot);
    outz("CODE");
    outz(quot);
    outz("\n");
}

int parse_func(void) {
    int v;
    int n;
    if (st[S_TOK] != T_IDENT) return 1;
    if (tok_is("int") == 0) return 1;
    next_tok();
    if (st[S_TOK] != T_IDENT) return 1;
    n = 0;
    while (tok[n] != 0) {
        fname[n] = tok[n];
        n = n + 1;
    }
    fname[n] = 0;
    next_tok();
    if (st[S_TOK] != T_PUNCT) return 1;
    if (st[S_CH] != 40) return 1;
    next_tok();
    if (st[S_TOK] != T_IDENT) return 1;
    if (tok_is("void") == 0) return 1;
    next_tok();
    if (st[S_TOK] != T_PUNCT) return 1;
    if (st[S_CH] != 41) return 1;
    next_tok();
    if (st[S_TOK] != T_PUNCT) return 1;
    if (st[S_CH] != 123) return 1;
    emit_fn();
    next_tok();
    st[S_RET] = 0;
    if (st[S_TOK] == T_IDENT) {
        if (tok_is("return") == 1) {
            next_tok();
            if (st[S_TOK] != T_NUM) return 1;
            v = st[S_NUM];
            next_tok();
            if (st[S_TOK] != T_PUNCT) return 1;
            if (st[S_CH] != 59) return 1;
            emit_retnum(v);
            st[S_RET] = 1;
            next_tok();
        }
    }
    if (st[S_TOK] != T_PUNCT) return 1;
    if (st[S_CH] != 125) return 1;
    if (st[S_RET] == 0) emit_fall();
    next_tok();
    return 0;
}

int arg_near(char *s) {
    if (s[0] != 45) return 0;
    if (s[1] != 110) return 0;
    if (s[2] != 0) return 0;
    return 1;
}

int main(int ac, char **av) {
    int i;
    st[S_NEAR] = 0;
    i = 1;
    while (i < ac) {
        if (arg_near(av[i]) == 1) st[S_NEAR] = 1;
        else fatal_usage();
        i = i + 1;
    }
    if (rd_all() != 0) fatal_io();
    st[S_POS] = 0;
    emit_head();
    next_tok();
    while (st[S_TOK] != T_END) {
        if (parse_func() != 0) fatal_syn();
    }
    emit_data();
    return 0;
}
