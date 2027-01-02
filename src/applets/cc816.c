/* cc816.c - C port of src/applets/cc816.asm (D228/D229, milestone 3:
 * Slice A + Slice B). Oracle: /bin/cc816 (.asm, unchanged). Builds
 * on-target via tools/host/build-c-applets.js into cc816c.x65;
 * SKIP_C_WIP keeps the .asm oracle installed. Differential harness:
 * tools/host/diffcc.js. Full scope, limits, and the pp_sub nested-
 * subscript oracle bug + workaround are documented in
 * doc/selfhost-c-port.MD sections 11-12 and src/LEDGER.md D228/D229.
 *
 * Slice B adds: locals (<=8, fixed 17-byte frame), params (<=8, int),
 * expressions (binops with C precedence, unary - !, calls, && ||
 * short-circuit), statements (block, decl, assign, expr, return,
 * if/else, while, for), recursion. Deferred: globals, char, arrays,
 * pointers, structs, 32-bit long, void functions. Emission mirrors the
 * oracle's proven fragments (see doc). All parse_* functions return int
 * so implicit declarations never mismatch; void helpers are defined
 * before first use. Index expressions are always plain locals (pp_sub
 * bug workaround: never write arr[st[...]] or arr2[arr1[i]]).
 *
 * NOTE: the oracle cc816 compacts its 4096-byte source window only at
 * top-level declarations, so the text before the first declaration
 * (this comment + defines) must stay well under 4 KB, and so must the
 * gap between any two top-level declarations. Keep this header short.
 */

#define T_END 0
#define T_IDENT 1
#define T_NUM 2
#define T_PUNCT 3
#define T_OP 4

#define OP_LE 256
#define OP_GE 257
#define OP_EQ 258
#define OP_NE 259
#define OP_AND 260
#define OP_OR 261
#define OP_SHL 262
#define OP_SHR 263

#define S_POS 0
#define S_LEN 1
#define S_TOK 2
#define S_CH 3
#define S_NUM 4
#define S_NEAR 5
#define S_LAB 6
#define S_LC 7
#define S_TPOS 8
#define S_NP 9

int st[12];
char inbuf[1024];
char tok[32];
char fname[32];
char cname[32];
char hexb[4];
char decb[6];
char quot[2] = {34, 0};
char loc_names[256];
int loc_offs[16];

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

void put_dec(int v) {
    int i;
    int n;
    i = 0;
    n = v;
    if (n == 0) {
        decb[0] = 48;
        i = 1;
    } else {
        while (n > 0) {
            decb[i] = n % 10 + 48;
            i = i + 1;
            n = n / 10;
        }
    }
    while (i > 0) {
        i = i - 1;
        _swrite(1, decb + i, 1);
    }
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

void lex_op(int c) {
    int p;
    int c2;
    st[S_CH] = c;
    st[S_TOK] = T_PUNCT;
    st[S_POS] = st[S_POS] + 1;
    if (st[S_POS] < st[S_LEN]) {
        p = st[S_POS];
        c2 = inbuf[p];
        if (c == 60) {
            if (c2 == 60) {
                st[S_TOK] = T_OP;
                st[S_CH] = OP_SHL;
                st[S_POS] = st[S_POS] + 1;
            } else if (c2 == 61) {
                st[S_TOK] = T_OP;
                st[S_CH] = OP_LE;
                st[S_POS] = st[S_POS] + 1;
            }
        } else if (c == 62) {
            if (c2 == 62) {
                st[S_TOK] = T_OP;
                st[S_CH] = OP_SHR;
                st[S_POS] = st[S_POS] + 1;
            } else if (c2 == 61) {
                st[S_TOK] = T_OP;
                st[S_CH] = OP_GE;
                st[S_POS] = st[S_POS] + 1;
            }
        } else if (c == 61) {
            if (c2 == 61) {
                st[S_TOK] = T_OP;
                st[S_CH] = OP_EQ;
                st[S_POS] = st[S_POS] + 1;
            }
        } else if (c == 33) {
            if (c2 == 61) {
                st[S_TOK] = T_OP;
                st[S_CH] = OP_NE;
                st[S_POS] = st[S_POS] + 1;
            }
        } else if (c == 38) {
            if (c2 == 38) {
                st[S_TOK] = T_OP;
                st[S_CH] = OP_AND;
                st[S_POS] = st[S_POS] + 1;
            }
        } else if (c == 124) {
            if (c2 == 124) {
                st[S_TOK] = T_OP;
                st[S_CH] = OP_OR;
                st[S_POS] = st[S_POS] + 1;
            }
        }
    }
}

int skip_cmt(void) {
    int p;
    int c2;
    int run;
    /* st[S_POS] points at '/'; returns 1 if a comment was skipped, 0 if
       this is a real division operator. */
    p = st[S_POS] + 1;
    if (p >= st[S_LEN]) return 0;
    c2 = inbuf[p];
    if (c2 == 47) {
        st[S_POS] = p + 1;
        run = 1;
        while (run == 1) {
            if (st[S_POS] >= st[S_LEN]) run = 0;
            else {
                p = st[S_POS];
                c2 = inbuf[p];
                if (c2 == 10) run = 0;
                else st[S_POS] = st[S_POS] + 1;
            }
        }
        return 1;
    }
    if (c2 == 42) {
        st[S_POS] = p + 1;
        run = 1;
        while (run == 1) {
            if (st[S_POS] >= st[S_LEN]) fatal_syn();
            p = st[S_POS];
            c2 = inbuf[p];
            st[S_POS] = st[S_POS] + 1;
            if (c2 == 42) {
                if (st[S_POS] < st[S_LEN]) {
                    p = st[S_POS];
                    c2 = inbuf[p];
                    if (c2 == 47) {
                        st[S_POS] = st[S_POS] + 1;
                        run = 0;
                    }
                }
            }
        }
        return 1;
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
            else if (c == 47) {
                if (skip_cmt() == 0) run = 0;
            }
            else run = 0;
        }
    }
    st[S_TPOS] = st[S_POS];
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
                lex_op(c);
            }
        } else {
            lex_op(c);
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
    int p;
    st[S_LEN] = 0;
    n = 1;
    while (n > 0) {
        if (st[S_LEN] >= 1024) n = 0;
        else {
            p = st[S_LEN];
            n = _sread(0, inbuf + p, 1024 - p);
            if (n < 0) return 1;
            st[S_LEN] = st[S_LEN] + n;
        }
    }
    return 0;
}

int prec_of(void) {
    if (st[S_TOK] == T_OP) {
        if (st[S_CH] == OP_SHL) return 8;
        if (st[S_CH] == OP_SHR) return 8;
        if (st[S_CH] == OP_LE) return 7;
        if (st[S_CH] == OP_GE) return 7;
        if (st[S_CH] == OP_EQ) return 6;
        if (st[S_CH] == OP_NE) return 6;
        if (st[S_CH] == OP_AND) return 2;
        if (st[S_CH] == OP_OR) return 1;
        return 0;
    }
    if (st[S_TOK] != T_PUNCT) return 0;
    if (st[S_CH] == 42) return 10;
    if (st[S_CH] == 47) return 10;
    if (st[S_CH] == 37) return 10;
    if (st[S_CH] == 43) return 9;
    if (st[S_CH] == 45) return 9;
    if (st[S_CH] == 60) return 7;
    if (st[S_CH] == 62) return 7;
    if (st[S_CH] == 38) return 5;
    if (st[S_CH] == 94) return 4;
    if (st[S_CH] == 124) return 3;
    return 0;
}

int new_label(void) {
    st[S_LAB] = st[S_LAB] + 1;
    return st[S_LAB];
}

void emit_lab(int id) {
    outz("Lc");
    put_dec(id);
    outz(":\n");
}

void emit_jmp(int id) {
    outz(" jmp Lc");
    put_dec(id);
    outz("\n");
}

void emit_jfalse(int id) {
    int sk;
    sk = new_label();
    outz(" cmp #$0000\n");
    outz(" bne Lc");
    put_dec(sk);
    outz("\n");
    emit_jmp(id);
    emit_lab(sk);
}

void emit_jtrue(int id) {
    int sk;
    sk = new_label();
    outz(" cmp #$0000\n");
    outz(" beq Lc");
    put_dec(sk);
    outz("\n");
    emit_jmp(id);
    emit_lab(sk);
}

void emit_loc(int off, int store) {
    if (store == 0) {
        outz(" lda #$");
        put_hex(off);
        outz("\n");
        outz(" jsr _fpa\n");
        outz(" tax\n");
        outz(" lda a:$0000,x\n");
    } else {
        outz(" pha\n");
        outz(" lda #$");
        put_hex(off);
        outz("\n");
        outz(" jsr _fpa\n");
        outz(" tax\n");
        outz(" pla\n");
        outz(" sta a:$0000,x\n");
    }
}

int find_loc(void) {
    int i;
    int j;
    int m;
    i = 0;
    while (i < st[S_LC]) {
        m = 1;
        j = 0;
        while (loc_names[i * 16 + j] != 0) {
            if (loc_names[i * 16 + j] != tok[j]) m = 0;
            j = j + 1;
        }
        if (tok[j] != 0) m = 0;
        if (m == 1) return i;
        i = i + 1;
    }
    return -1;
}

void emit_call(int nargs) {
    int c;
    if (st[S_NEAR] == 0) outz(" jsl _");
    else outz(" jsr _");
    outz(cname);
    outz("\n");
    outz(" tax\n");
    outz(" tsc\n");
    outz(" clc\n");
    outz(" adc #$");
    c = nargs * 2;
    put_hex(c);
    outz("\n");
    outz(" tcs\n");
    outz(" txa\n");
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
    outz(" sec\n");
    outz(" sbc #$0011\n");
    outz(" tcs\n");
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

void emit_cmp(int op) {
    int l1;
    int l2;
    int l3;
    outz(" plx\n");
    outz(" stx _tmp_rhs & $ffff\n");
    outz(" sec\n");
    outz(" sbc _tmp_rhs & $ffff\n");
    l1 = new_label();
    l2 = new_label();
    if (op == 60) {
        outz(" bmi Lc");
        put_dec(l1);
        outz("\n");
        outz(" beq Lc");
        put_dec(l1);
        outz("\n");
        outz(" lda #$0001\n");
        emit_jmp(l2);
        emit_lab(l1);
        outz(" lda #$0000\n");
        emit_lab(l2);
    } else if (op == OP_LE) {
        outz(" bmi Lc");
        put_dec(l1);
        outz("\n");
        outz(" lda #$0001\n");
        emit_jmp(l2);
        emit_lab(l1);
        outz(" lda #$0000\n");
        emit_lab(l2);
    } else if (op == 62) {
        outz(" bpl Lc");
        put_dec(l1);
        outz("\n");
        outz(" lda #$0001\n");
        emit_jmp(l2);
        emit_lab(l1);
        outz(" lda #$0000\n");
        emit_lab(l2);
    } else if (op == OP_GE) {
        l3 = new_label();
        outz(" bpl Lc");
        put_dec(l1);
        outz("\n");
        emit_jmp(l3);
        emit_lab(l1);
        outz(" beq Lc");
        put_dec(l3);
        outz("\n");
        outz(" lda #$0000\n");
        emit_jmp(l2);
        emit_lab(l3);
        outz(" lda #$0001\n");
        emit_lab(l2);
    } else if (op == OP_EQ) {
        outz(" bne Lc");
        put_dec(l1);
        outz("\n");
        outz(" lda #$0001\n");
        emit_jmp(l2);
        emit_lab(l1);
        outz(" lda #$0000\n");
        emit_lab(l2);
    } else if (op == OP_NE) {
        outz(" beq Lc");
        put_dec(l1);
        outz("\n");
        outz(" lda #$0001\n");
        emit_jmp(l2);
        emit_lab(l1);
        outz(" lda #$0000\n");
        emit_lab(l2);
    } else {
        fatal_syn();
    }
}

void emit_binop(int op) {
    if (op == 42) {
        outz(" plx\n");
        outz(" jsr _mul16\n");
    } else if (op == 47) {
        outz(" plx\n");
        outz(" jsr _divmod16s\n");
    } else if (op == 37) {
        outz(" plx\n");
        outz(" jsr _divmod16s\n");
        outz(" lda _tmp_rem & $ffff\n");
    } else if (op == OP_SHL) {
        outz(" plx\n");
        outz(" jsr _shl16\n");
    } else if (op == OP_SHR) {
        outz(" plx\n");
        outz(" jsr _shr16\n");
    } else if (op == 60) {
        emit_cmp(op);
    } else if (op == 62) {
        emit_cmp(op);
    } else if (op == OP_LE) {
        emit_cmp(op);
    } else if (op == OP_GE) {
        emit_cmp(op);
    } else if (op == OP_EQ) {
        emit_cmp(op);
    } else if (op == OP_NE) {
        emit_cmp(op);
    } else {
        outz(" plx\n");
        outz(" stx _tmp_rhs & $ffff\n");
        if (op == 43) {
            outz(" clc\n");
            outz(" adc _tmp_rhs & $ffff\n");
        } else if (op == 45) {
            outz(" sec\n");
            outz(" sbc _tmp_rhs & $ffff\n");
            outz(" eor #$FFFF\n");
            outz(" inc a\n");
        } else if (op == 38) {
            outz(" and _tmp_rhs & $ffff\n");
        } else if (op == 124) {
            outz(" ora _tmp_rhs & $ffff\n");
        } else if (op == 94) {
            outz(" eor _tmp_rhs & $ffff\n");
        } else {
            fatal_syn();
        }
    }
}

int parse_expr(int min) {
    int op;
    int pr;
    int lf;
    int le;
    parse_unary();
    pr = prec_of();
    while (pr >= min) {
        op = st[S_CH];
        next_tok();
        if (op == OP_AND) {
            lf = new_label();
            le = new_label();
            emit_jfalse(lf);
            parse_expr(pr + 1);
            emit_jfalse(lf);
            outz(" lda #$0001\n");
            emit_jmp(le);
            emit_lab(lf);
            outz(" lda #$0000\n");
            emit_lab(le);
        } else if (op == OP_OR) {
            lf = new_label();
            le = new_label();
            emit_jtrue(lf);
            parse_expr(pr + 1);
            emit_jtrue(lf);
            outz(" lda #$0000\n");
            emit_jmp(le);
            emit_lab(lf);
            outz(" lda #$0001\n");
            emit_lab(le);
        } else {
            outz(" pha\n");
            parse_expr(pr + 1);
            emit_binop(op);
        }
        pr = prec_of();
    }
    return 0;
}

int parse_unary(void) {
    int l1;
    int l2;
    if (st[S_TOK] == T_PUNCT) {
        if (st[S_CH] == 45) {
            next_tok();
            parse_unary();
            outz(" eor #$FFFF\n");
            outz(" inc a\n");
        } else if (st[S_CH] == 33) {
            next_tok();
            parse_unary();
            l1 = new_label();
            l2 = new_label();
            outz(" cmp #$0000\n");
            outz(" bne Lc");
            put_dec(l1);
            outz("\n");
            outz(" lda #$0001\n");
            emit_jmp(l2);
            emit_lab(l1);
            outz(" lda #$0000\n");
            emit_lab(l2);
        } else {
            parse_primary();
        }
    } else {
        parse_primary();
    }
    return 0;
}

int parse_primary(void) {
    int n;
    int m;
    int idx;
    int run;
    int namepos;
    int afterpos;
    if (st[S_TOK] == T_NUM) {
        outz(" lda #$");
        put_hex(st[S_NUM]);
        outz("\n");
        next_tok();
    } else if (st[S_TOK] == T_PUNCT) {
        if (st[S_CH] == 40) {
            next_tok();
            parse_expr(1);
            if (st[S_TOK] != T_PUNCT) fatal_syn();
            if (st[S_CH] != 41) fatal_syn();
            next_tok();
        } else {
            fatal_syn();
        }
    } else if (st[S_TOK] == T_IDENT) {
        namepos = st[S_TPOS];
        n = 0;
        while (tok[n] != 0) {
            if (n < 31) cname[n] = tok[n];
            n = n + 1;
        }
        if (n > 31) n = 31;
        cname[n] = 0;
        idx = find_loc();
        next_tok();
        if (st[S_TOK] == T_PUNCT) {
            if (st[S_CH] == 40) {
                next_tok();
                n = 0;
                run = 1;
                while (run == 1) {
                    if (st[S_TOK] == T_PUNCT) {
                        if (st[S_CH] == 41) {
                            next_tok();
                            run = 0;
                        }
                    }
                    if (run == 1) {
                        parse_expr(1);
                        outz(" pha\n");
                        n = n + 1;
                        if (st[S_TOK] != T_PUNCT) fatal_syn();
                        if (st[S_CH] == 44) next_tok();
                        else if (st[S_CH] == 41) {
                            next_tok();
                            run = 0;
                        } else fatal_syn();
                    }
                }
                /* argument expressions may have clobbered cname (nested
                   calls, variable args): re-lex the function name from
                   its saved source position, then restore the lexer to
                   just past the closing paren. */
                afterpos = st[S_TPOS];
                st[S_POS] = namepos;
                next_tok();
                m = 0;
                while (tok[m] != 0) {
                    if (m < 31) cname[m] = tok[m];
                    m = m + 1;
                }
                if (m > 31) m = 31;
                cname[m] = 0;
                st[S_POS] = afterpos;
                next_tok();
                emit_call(n);
            } else {
                if (idx >= 0) emit_loc(loc_offs[idx], 0);
                else fatal_syn();
            }
        } else {
            if (idx >= 0) emit_loc(loc_offs[idx], 0);
            else fatal_syn();
        }
    } else {
        fatal_syn();
    }
    return 0;
}

int parse_asgn(int term) {
    int idx;
    if (st[S_TOK] != T_IDENT) fatal_syn();
    idx = find_loc();
    if (idx < 0) fatal_syn();
    next_tok();
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 61) fatal_syn();
    next_tok();
    parse_expr(1);
    emit_loc(loc_offs[idx], 1);
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != term) fatal_syn();
    next_tok();
    return 0;
}

int parse_decl(void) {
    int n;
    int idx;
    next_tok();
    if (st[S_TOK] != T_IDENT) fatal_syn();
    if (st[S_LC] >= 16) fatal_syn();
    idx = st[S_LC];
    if (idx - st[S_NP] >= 8) fatal_syn();
    st[S_LC] = st[S_LC] + 1;
    n = 0;
    while (tok[n] != 0) {
        if (n < 15) loc_names[idx * 16 + n] = tok[n];
        n = n + 1;
    }
    if (n > 15) n = 15;
    loc_names[idx * 16 + n] = 0;
    loc_offs[idx] = 0 - 2 * (idx - st[S_NP] + 1);
    next_tok();
    if (st[S_TOK] == T_PUNCT) {
        if (st[S_CH] == 61) {
            next_tok();
            parse_expr(1);
            emit_loc(loc_offs[idx], 1);
        }
    }
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 59) fatal_syn();
    next_tok();
    return 0;
}

int parse_if(void) {
    int le;
    int lz;
    next_tok();
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 40) fatal_syn();
    next_tok();
    parse_expr(1);
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 41) fatal_syn();
    next_tok();
    lz = new_label();
    le = new_label();
    emit_jfalse(lz);
    parse_stmt();
    if (st[S_TOK] == T_IDENT) {
        if (tok_is("else")) {
            next_tok();
            emit_jmp(le);
            emit_lab(lz);
            parse_stmt();
            emit_lab(le);
            return 0;
        }
    }
    emit_lab(lz);
    return 0;
}

int parse_while(void) {
    int lt;
    int le;
    next_tok();
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 40) fatal_syn();
    next_tok();
    lt = new_label();
    le = new_label();
    emit_lab(lt);
    parse_expr(1);
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 41) fatal_syn();
    next_tok();
    emit_jfalse(le);
    parse_stmt();
    emit_jmp(lt);
    emit_lab(le);
    return 0;
}

int parse_for(void) {
    int lt;
    int le;
    int sp;
    int bp;
    int ap;
    int depth;
    next_tok();
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 40) fatal_syn();
    next_tok();
    parse_asgn(59);
    lt = new_label();
    le = new_label();
    emit_lab(lt);
    parse_expr(1);
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 59) fatal_syn();
    next_tok();
    emit_jfalse(le);
    sp = st[S_TPOS];
    bp = 0;
    depth = 0;
    while (bp == 0) {
        if (st[S_TOK] == T_END) fatal_syn();
        if (st[S_TOK] == T_PUNCT) {
            if (st[S_CH] == 40) depth = depth + 1;
            else if (st[S_CH] == 41) {
                if (depth == 0) bp = st[S_POS];
                else depth = depth - 1;
            }
        }
        if (bp == 0) next_tok();
    }
    st[S_POS] = bp;
    next_tok();
    parse_stmt();
    ap = st[S_TPOS];
    st[S_POS] = sp;
    next_tok();
    parse_asgn(41);
    emit_jmp(lt);
    emit_lab(le);
    st[S_POS] = ap;
    next_tok();
    return 0;
}

int parse_stmt(void) {
    int idx;
    int savep;
    if (st[S_TOK] == T_PUNCT) {
        if (st[S_CH] == 123) {
            parse_block();
            return 0;
        }
        if (st[S_CH] == 59) {
            next_tok();
            return 0;
        }
        fatal_syn();
    }
    if (st[S_TOK] != T_IDENT) fatal_syn();
    if (tok_is("int")) {
        parse_decl();
        return 0;
    }
    if (tok_is("return")) {
        next_tok();
        parse_expr(1);
        outz(" tax\n");
        emit_leave();
        outz(" txa\n");
        emit_ret();
        if (st[S_TOK] != T_PUNCT) fatal_syn();
        if (st[S_CH] != 59) fatal_syn();
        next_tok();
        return 0;
    }
    if (tok_is("if")) {
        parse_if();
        return 0;
    }
    if (tok_is("while")) {
        parse_while();
        return 0;
    }
    if (tok_is("for")) {
        parse_for();
        return 0;
    }
    savep = st[S_TPOS];
    idx = find_loc();
    next_tok();
    if (st[S_TOK] == T_PUNCT) {
        if (st[S_CH] == 61) {
            if (idx < 0) fatal_syn();
            next_tok();
            parse_expr(1);
            emit_loc(loc_offs[idx], 1);
            if (st[S_TOK] != T_PUNCT) fatal_syn();
            if (st[S_CH] != 59) fatal_syn();
            next_tok();
            return 0;
        }
    }
    st[S_POS] = savep;
    next_tok();
    parse_expr(1);
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 59) fatal_syn();
    next_tok();
    return 0;
}

int parse_block(void) {
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 123) fatal_syn();
    next_tok();
    while (st[S_TOK] != T_END) {
        if (st[S_TOK] == T_PUNCT) {
            if (st[S_CH] == 125) {
                next_tok();
                return 0;
            }
        }
        parse_stmt();
    }
    fatal_syn();
    return 0;
}

void emit_help1(void) {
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
    outz("_fpa:\n");
    outz(" clc\n");
    outz(" adc _fp & $ffff\n");
    outz(" rts\n");
    outz("_mul16:\n");
    outz(" stx $20\n");
    outz(" sta $22\n");
    outz(" stz $24\n");
    outz(" ldy #16\n");
    outz("m16_l:  lsr $22\n");
    outz(" bcc m16_s\n");
    outz(" lda $24\n");
    outz(" clc\n");
    outz(" adc $20\n");
    outz(" sta $24\n");
    outz("m16_s:  asl $20\n");
    outz(" dey\n");
    outz(" bne m16_l\n");
    outz(" lda $24\n");
    outz(" rts\n");
    outz("_udivmod:\n");
    outz(" sta $32\n");
    outz(" stx $30\n");
    outz(" stz $34\n");
    outz(" stz $36\n");
    outz(" stz $38\n");
    outz(" ldy #16\n");
    outz("ud_l:   asl $30\n");
    outz(" rol $34\n");
    outz(" rol $36\n");
    outz(" bcc ud_chk\n");
    outz(" bra ud_sub\n");
    outz("ud_chk: lda $36\n");
    outz(" bne ud_sub\n");
    outz(" lda $34\n");
    outz(" cmp $32\n");
    outz(" bcc ud_no\n");
    outz("ud_sub: lda $34\n");
    outz(" sec\n");
    outz(" sbc $32\n");
    outz(" sta $34\n");
    outz(" lda $36\n");
    outz(" sbc #$00\n");
    outz(" sta $36\n");
    outz(" sec\n");
    outz(" bra ud_q\n");
    outz("ud_no:  clc\n");
    outz("ud_q:   rol $38\n");
    outz(" dey\n");
    outz(" bne ud_l\n");
    outz(" lda $34\n");
    outz(" sta _tmp_rem & $ffff\n");
    outz(" lda $38\n");
    outz(" rts\n");
}

void emit_help2(void) {
    outz("_divmod16s:\n");
    outz(" stx $20\n");
    outz(" sta $22\n");
    outz(" stz $24\n");
    outz(" lda $20\n");
    outz(" bpl ds1\n");
    outz(" inc $24\n");
    outz(" eor #$FFFF\n");
    outz(" inc a\n");
    outz(" sta $20\n");
    outz("ds1:    lda $22\n");
    outz(" bpl ds2\n");
    outz(" lda $24\n");
    outz(" ora #2\n");
    outz(" sta $24\n");
    outz(" lda $22\n");
    outz(" eor #$FFFF\n");
    outz(" inc a\n");
    outz(" sta $22\n");
    outz("ds2:    ldx $20\n");
    outz(" lda $22\n");
    outz(" jsr _udivmod\n");
    outz(" sta $26\n");
    outz(" lda $24\n");
    outz(" and #3\n");
    outz(" cmp #1\n");
    outz(" beq ds_qn\n");
    outz(" cmp #2\n");
    outz(" beq ds_qn\n");
    outz(" bra ds_qok\n");
    outz("ds_qn:  lda $26\n");
    outz(" eor #$FFFF\n");
    outz(" inc a\n");
    outz(" sta $26\n");
    outz("ds_qok: lda $24\n");
    outz(" and #1\n");
    outz(" beq ds_rok\n");
    outz(" lda _tmp_rem & $ffff\n");
    outz(" eor #$FFFF\n");
    outz(" inc a\n");
    outz(" sta _tmp_rem & $ffff\n");
    outz("ds_rok: lda $26\n");
    outz(" rts\n");
    outz("_shl16:\n");
    outz(" stx $20\n");
    outz(" and #$000F\n");
    outz(" beq shl_d\n");
    outz(" tay\n");
    outz("shl_l:  asl $20\n");
    outz(" dey\n");
    outz(" bne shl_l\n");
    outz(" lda $20\n");
    outz("shl_d:  rts\n");
    outz("_shr16:\n");
    outz(" stx $20\n");
    outz(" and #$000F\n");
    outz(" beq shr_d\n");
    outz(" tay\n");
    outz("shr_l:  lsr $20\n");
    outz(" dey\n");
    outz(" bne shr_l\n");
    outz(" lda $20\n");
    outz("shr_d:  rts\n");
}

void parse_func(void) {
    int n;
    int i;
    int np;
    int run;
    if (st[S_TOK] != T_IDENT) fatal_syn();
    if (tok_is("int") == 0) fatal_syn();
    next_tok();
    if (st[S_TOK] != T_IDENT) fatal_syn();
    n = 0;
    while (tok[n] != 0) {
        if (n < 31) fname[n] = tok[n];
        n = n + 1;
    }
    if (n > 31) n = 31;
    fname[n] = 0;
    next_tok();
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 40) fatal_syn();
    next_tok();
    st[S_LC] = 0;
    np = 0;
    if (st[S_TOK] == T_IDENT) {
        if (tok_is("void")) {
            next_tok();
        } else {
            run = 1;
            while (run == 1) {
                if (st[S_TOK] != T_IDENT) fatal_syn();
                if (tok_is("int") == 0) fatal_syn();
                next_tok();
                if (st[S_TOK] != T_IDENT) fatal_syn();
                if (np >= 8) fatal_syn();
                n = 0;
                while (tok[n] != 0) {
                    if (n < 15) loc_names[np * 16 + n] = tok[n];
                    n = n + 1;
                }
                if (n > 15) n = 15;
                loc_names[np * 16 + n] = 0;
                np = np + 1;
                st[S_LC] = np;
                next_tok();
                if (st[S_TOK] != T_PUNCT) fatal_syn();
                if (st[S_CH] == 41) run = 0;
                else {
                    if (st[S_CH] != 44) fatal_syn();
                    next_tok();
                }
            }
        }
    }
    i = 0;
    while (i < np) {
        if (st[S_NEAR] == 0) loc_offs[i] = 6 + 2 * (np - 1 - i);
        else loc_offs[i] = 5 + 2 * (np - 1 - i);
        i = i + 1;
    }
    st[S_NP] = np;
    if (st[S_TOK] != T_PUNCT) fatal_syn();
    if (st[S_CH] != 41) fatal_syn();
    next_tok();
    emit_fn();
    parse_block();
    emit_leave();
    outz(" lda #$0000\n");
    emit_ret();
    st[S_LC] = 0;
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
    st[S_LAB] = 0;
    st[S_LC] = 0;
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
        parse_func();
    }
    emit_help1();
    emit_help2();
    return 0;
}
