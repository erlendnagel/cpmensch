#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "compat65816.h"

int prec_of(void);
int new_label(void);
void emit_lab(int id);
void emit_jmp(int id);
void emit_jfalse(int id);
void emit_jtrue(int id);
void emit_loc(int off, int store);
int find_loc(void);
void emit_call(int nargs);
void emit_cmp(int op);
void emit_binop(int op);
int parse_expr(int min);
int parse_unary(void);
int parse_primary(void);
int parse_asgn(int term);
int parse_decl(void);
int parse_if(void);
int parse_while(void);
int parse_for(void);
int parse_stmt(void);
int parse_block(void);
void emit_help1(void);
void emit_help2(void);
void lex_op(int c);
int skip_cmt(void);
void put_dec(int v);

#define main cc816_applet_main
#include "../../../src/applets/cc816.c"
#undef main
#undef int

static int cc816_failures;
static int cc816_tests;

static void cc816_check(int condition, const char *name)
{
    cc816_tests++;
    if (condition) {
        printf("PASS cc816 %s\n", name);
    } else {
        fprintf(stderr, "FAIL cc816 %s\n", name);
        cc816_failures++;
    }
}

static int cc816_contains(const unsigned char *data, size_t len, const char *text)
{
    size_t n = strlen(text);
    size_t i;
    if (n == 0) {
        return 1;
    }
    if (data == NULL || len < n) {
        return 0;
    }
    for (i = 0; i <= len - n; i++) {
        if (memcmp(data + i, text, n) == 0) {
            return 1;
        }
    }
    return 0;
}

static cpm_int cc816_token_probe(cpm_int ac, char **av)
{
    static const char source[] = "int main(void) { return 42; }";
    (void)ac;
    (void)av;
    memset(st, 0, sizeof(st));
    memcpy(inbuf, source, sizeof(source));
    st[S_LEN] = (cpm_int)(sizeof(source) - 1);
    st[S_POS] = 0;
    next_tok();
    if (st[S_TOK] != T_IDENT || tok_is("int") == 0) return 10;
    next_tok();
    if (st[S_TOK] != T_IDENT || tok_is("main") == 0) return 11;
    next_tok();
    if (st[S_TOK] != T_PUNCT || st[S_CH] != 40) return 12;
    next_tok();
    if (st[S_TOK] != T_IDENT || tok_is("void") == 0) return 13;
    next_tok();
    if (st[S_TOK] != T_PUNCT || st[S_CH] != 41) return 14;
    next_tok();
    if (st[S_TOK] != T_PUNCT || st[S_CH] != 123) return 15;
    next_tok();
    if (st[S_TOK] != T_IDENT || tok_is("return") == 0) return 16;
    next_tok();
    if (st[S_TOK] != T_NUM || st[S_NUM] != 42) return 17;
    next_tok();
    if (st[S_TOK] != T_PUNCT || st[S_CH] != 59) return 18;
    next_tok();
    if (st[S_TOK] != T_PUNCT || st[S_CH] != 125) return 19;
    next_tok();
    if (st[S_TOK] != T_END) return 20;
    return 0;
}

static cpm_int cc816_run(const char *source, int near)
{
    char *av[3];
    cpm_int ac = 1;
    shim_stdio_memory();
    if (shim_set_stdin(source, strlen(source)) != 0) {
        return -1;
    }
    av[0] = (char *)"cc816c";
    if (near) {
        av[1] = (char *)"-n";
        ac = 2;
    }
    return shim_invoke(cc816_applet_main, ac, av);
}

static int cc816_self_test(void)
{
    cpm_int rc;
    shim_stdio_memory();
    rc = shim_invoke(cc816_token_probe, 0, NULL);
    cc816_check(rc == 0, "slice-A token stream");
    cc816_check(sizeof(st) / sizeof(st[0]) <= MAX_VARS, "MAX_VARS budget");
    cc816_check(sizeof(inbuf) == 1024 && sizeof(tok) == 32, "slice-A buffer budget");

    rc = cc816_run("int main(void) { return 42; }\n", 0);
    cc816_check(rc == 0, "slice-A far compile");
    cc816_check(cc816_contains(shim_stdout_data(), shim_stdout_len(), " .farcalls\n") &&
                cc816_contains(shim_stdout_data(), shim_stdout_len(), " lda #$002A\n"),
                "slice-A far emission");
    cc816_check(shim_leak_count() == 0, "far compile leak check");

    rc = cc816_run("int main(void) { return 255; }\n", 1);
    cc816_check(rc == 0 && cc816_contains(shim_stdout_data(), shim_stdout_len(), " rts\n") &&
                !cc816_contains(shim_stdout_data(), shim_stdout_len(), " .farcalls\n"),
                "-n near emission");

    rc = cc816_run("int main(void) { return 42;\n", 0);
    cc816_check(rc == 1 && cc816_contains(shim_stderr_data(), shim_stderr_len(), "syntax error"),
                "syntax-error exit");
    cc816_check(shim_leak_count() == 0, "final leak check");

    if (cc816_failures == 0) {
        printf("cc816 shim: PASS (%d tests)\n", cc816_tests);
        return 0;
    }
    fprintf(stderr, "cc816 shim: %d failures\n", cc816_failures);
    return 1;
}

int main(int argc, char **argv)
{
    cpm_int rc;
    if (argc == 2 && strcmp(argv[1], "--self-test") == 0) {
        return cc816_self_test();
    }
    shim_stdio_host();
    rc = shim_invoke(cc816_applet_main, (cpm_int)argc, argv);
    if (shim_leak_count() != 0) {
        fprintf(stderr, "cc816 shim: leaked descriptors/heap blocks: %d\n", shim_leak_count());
        return 1;
    }
    return (int)rc;
}
