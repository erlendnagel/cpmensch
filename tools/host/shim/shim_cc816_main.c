#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "compat65816.h"

#define main cc816_applet_main
#include "cc816_protos.h"
#include "../../../src/applets/cc816.c"
#undef main
#undef int

static int cc816_failures;
static int cc816_tests;
static int cc816_leak_errors;

static void cc816_reset_state(void)
{
    g_pos = 0;
    g_len = 0;
    g_tok = 0;
    g_ch = 0;
    g_num = 0;
    g_near = 0;
    g_lab = 0;
    g_tpos = 0;
    g_io_t = 0;
    g_io_n = 0;
    g_c = 0;
    g_lx_run = 0;
    g_cm_run = 0;
    g_rd_n = 0;
    g_em_l1 = 0;
    g_em_l2 = 0;
    g_em_l3 = 0;
    g_vc = 0;
    g_gc = 0;
    g_et = 0;
    g_dty = 0;
    g_dg = 0;
    g_do = 0;
    g_fnret = 0;
    g_frame = 0;
    g_useptr = 0;
    g_ai_idx = 0;
    g_ai_ty = 0;
    g_ai_gl = 0;
    g_ai_count = 0;
    g_ai_pos = 0;
    g_ai_run = 0;
    memset(inbuf, 0, sizeof(inbuf));
    memset(tok, 0, STR_CAP + 1);
    memset(numbuf, 0, sizeof(numbuf));
    memset(var_names, 0, sizeof(var_names));
    memset(var_offs, 0, sizeof(var_offs));
    memset(var_ty, 0, sizeof(var_ty));
    memset(pname, 0, sizeof(pname));
}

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
    if (n == 0) return 1;
    if (data == NULL || len < n) return 0;
    for (i = 0; i <= len - n; i++) {
        if (memcmp(data + i, text, n) == 0) return 1;
    }
    return 0;
}

static int cc816_out(const char *text)
{
    return cc816_contains(shim_stdout_data(), shim_stdout_len(), text);
}

static cpm_int cc816_token_probe(cpm_int ac, char **av)
{
    static const char source[] = "int main(void) { return 42; }";
    (void)ac;
    (void)av;
    cc816_reset_state();
    memcpy(inbuf, source, sizeof(source));
    g_len = (cpm_int)(sizeof(source) - 1);
    g_pos = 0;
    next_tok();
    if (g_tok != T_IDENT || tok_is("int") == 0) return 10;
    next_tok();
    if (g_tok != T_IDENT || tok_is("main") == 0) return 11;
    next_tok();
    if (g_tok != T_PUNCT || g_ch != 40) return 12;
    next_tok();
    if (g_tok != T_IDENT || tok_is("void") == 0) return 13;
    next_tok();
    if (g_tok != T_PUNCT || g_ch != 41) return 14;
    next_tok();
    if (g_tok != T_PUNCT || g_ch != 123) return 15;
    next_tok();
    if (g_tok != T_IDENT || tok_is("return") == 0) return 16;
    next_tok();
    if (g_tok != T_NUM || g_num != 42) return 17;
    next_tok();
    if (g_tok != T_PUNCT || g_ch != 59) return 18;
    next_tok();
    if (g_tok != T_PUNCT || g_ch != 125) return 19;
    next_tok();
    if (g_tok != T_END) return 20;
    return 0;
}

static cpm_int cc816_run(const char *source, int near)
{
    char *av[3];
    cpm_int ac = 1;
    cpm_int rc;
    cc816_reset_state();
    shim_stdio_memory();
    if (shim_set_stdin(source, strlen(source)) != 0) return -1;
    av[0] = (char *)"cc816c";
    if (near) {
        av[1] = (char *)"-n";
        ac = 2;
    }
    rc = shim_invoke(cc816_applet_main, ac, av);
    if (shim_leak_count() != 0) cc816_leak_errors++;
    return rc;
}

static void cc816_self_test(void)
{
    cpm_int rc;
    char source[2048];
    char line[64];
    int i;
    char byte;

    shim_stdio_memory();
    rc = shim_invoke(cc816_token_probe, 0, NULL);
    cc816_check(rc == 0, "token stream");
    cc816_check(sizeof(inbuf) == 1024 && sizeof(tok) == 352 && STR_CAP == 127,
                "input and string buffer caps");
    cc816_check(sizeof(var_names) == 1024 && sizeof(var_offs) / sizeof(var_offs[0]) == 96,
                "variable table caps");
    cc816_check(FRAME_CAP == 64, "frame cap");

    rc = cc816_run("int g; char c; int a[2]; int main(void) { return g + c + a[1]; }\n", 0);
    cc816_check(rc == 0 && cc816_out("_g:\n .word 0\n") && cc816_out("_c:\n .byte 0\n") &&
                cc816_out("_a:\n .res 4\n"), "global zero initialization");
    rc = cc816_run("int main(void) { return 7; }\n", 0);
    cc816_check(rc == 0 && !cc816_out("_g:") && !cc816_out("_deref_word:"),
                "state reset between invocations");

    rc = cc816_run("char c = 300; int main(void) { return c; }\n", 0);
    cc816_check(rc == 0 && cc816_out(".byte 44\n"), "char initializer 300 to 44");
    rc = cc816_run("char c = -1; int main(void) { return c; }\n", 0);
    cc816_check(rc == 0 && cc816_out(".byte 255\n"), "char initializer -1 to 0xff");
    rc = cc816_run("int main(void) { char c; c = 200; return c; }\n", 0);
    cc816_check(rc == 0 && cc816_out("lda #$00C8") && cc816_out("and #$00FF"),
                "char store truncation and zero extension");

    rc = cc816_run("int f(char c) { return c; } int main(void) { return f(200); }\n", 0);
    cc816_check(rc == 0 && cc816_out("lda #$0006\n jsr _fpa") && cc816_out("and #$00FF") &&
                cc816_out("adc #$0002"), "far char parameter word slot");
    rc = cc816_run("int f(char c) { return c; } int main(void) { return f(200); }\n", 1);
    cc816_check(rc == 0 && cc816_out("lda #$0005\n jsr _fpa") && cc816_out(" rts\n") &&
                !cc816_out(" .farcalls\n"), "near char parameter word slot");

    rc = cc816_run("int a[3]; char b[3]; int main(void) { return 0; }\n", 0);
    cc816_check(rc == 0 && cc816_out("_a:\n .res 6\n") && cc816_out("_b:\n .res 4\n"),
                "word and byte array packing");
    rc = cc816_run("int main(void) { char b[2]; int x; x = 300; b[1] = x; return b[1]; }\n", 0);
    cc816_check(rc == 0 && cc816_out("sep #$20\n sta a:$0000,x") && cc816_out("and #$00FF"),
                "array destination element type");
    rc = cc816_run("int main(void) { int a[12]; return 0; }\n", 0);
    cc816_check(rc == 0 && cc816_out("sbc #$0008"), "bounded extra frame allocation");
    rc = cc816_run("int main(void) { int a[40]; return 0; }\n", 0);
    cc816_check(rc != 0, "frame overflow rejection");

    rc = cc816_run("int main(void) { int a[2]; int b[2]; int i; i = 1; a[0] = 5; a[1] = 6; b[1] = 1; return a[b[i]]; }\n", 0);
    cc816_check(rc == 0, "nested subscript compilation");

    rc = cc816_run("int g; char c; int main(void) { int x; char d; int *p; char *q; x = 4; d = 200; g = 8; c = 300; p = &x; q = &d; *p = *p + 3; *q = *q + 1; p = &g; q = &c; return *p + *q; }\n", 0);
    cc816_check(rc == 0 && cc816_out("_deref_word:") && cc816_out("_deref_char:") &&
                cc816_out("_store_word:") && cc816_out("_store_char:") &&
                cc816_out("d:$0000,x") && cc816_out("a:$0000,x") &&
                cc816_out("and #$7FFF") && cc816_out("ora #$8000"),
                "pointer DBR and tagged-stack emission");
    cc816_check(shim_leak_count() == 0 && shim_far_block_count() == 0,
                "pointer compile leak and far-heap check");

    rc = cc816_run("int fp; int main(void) { return 0; }\n", 0);
    cc816_check(rc != 0, "reserved helper name");
    rc = cc816_run("int str12; int main(void) { return 0; }\n", 0);
    cc816_check(rc != 0, "reserved string-label name");
    rc = cc816_run("int str12x; int main(void) { return 0; }\n", 0);
    cc816_check(rc == 0, "non-digit string-label suffix");
    rc = cc816_run("int abcdefghijklmno; int main(void) { return abcdefghijklmno; }\n", 0);
    cc816_check(rc == 0, "15-character variable name");
    rc = cc816_run("int abcdefghijklmnop; int main(void) { return 0; }\n", 0);
    cc816_check(rc != 0, "16-character variable name rejection");

    rc = cc816_run("int main(void) { char *p; p = \"A\\n\\t\\\"\\\\\\0\"; return p[4]; }\n", 0);
    cc816_check(rc == 0 && cc816_out("_str0:\n .byte 65,10,9,34,92,0,0\n"), "string escape decoding");
    rc = cc816_run("int main(void) { char *p; char *q; p = \"\"; q = \"\"; return p == q; }\n", 0);
    cc816_check(rc == 0 && cc816_out("_str0:\n .byte 0\n") && !cc816_out("_str1:\n"), "empty string pool dedup");
    rc = cc816_run("int main(void) { char *p; char *q; p = \"a\\0b\"; q = \"a\\0c\"; return p == q; }\n", 0);
    cc816_check(rc == 0 && cc816_out("_str0:\n .byte 97,0,98,0\n") && cc816_out("_str1:\n .byte 97,0,99,0\n"), "embedded NUL distinct strings");
    rc = cc816_run("int main(void) { char *p; char *q; p = \"a\\0b\"; q = \"a\\0b\"; return p == q; }\n", 0);
    cc816_check(rc == 0 && cc816_out("_str0:\n .byte 97,0,98,0\n") && !cc816_out("_str1:\n"), "embedded NUL pool dedup");
    rc = cc816_run("char a[5] = \"Hi\"; int main(void) { return a[4]; }\n", 0);
    cc816_check(rc == 0 && cc816_out("_a:\n .byte 72\n .byte 105\n .byte 0\n .byte 0\n .byte 0\n .byte 0\n"), "string array zero fill and padding");
    rc = cc816_run("char a[2] = \"abc\"; int main(void) { return 0; }\n", 0);
    cc816_check(rc != 0, "string array excess rejection");
    source[0] = 0;
    strcat(source, "int main(void) { char *p; p = \"");
    for (i = 0; i < 127; i++) strcat(source, "x");
    strcat(source, "\"; return p[126]; }\n");
    rc = cc816_run(source, 0);
    cc816_check(rc == 0, "127-byte string accepted");
    source[0] = 0;
    strcat(source, "int main(void) { char *p; p = \"");
    for (i = 0; i < 128; i++) strcat(source, "x");
    strcat(source, "\"; return 0; }\n");
    rc = cc816_run(source, 0);
    cc816_check(rc != 0, "128-byte string rejection");
    source[0] = 0;
    strcat(source, "int main(void) { char *p; ");
    for (i = 0; i < 32; i++) {
        sprintf(line, "p = \"s%d\"; ", i);
        strcat(source, line);
    }
    strcat(source, "return 0; }\n");
    rc = cc816_run(source, 0);
    cc816_check(rc == 0 && cc816_out("_str31:\n"), "32-entry string pool accepted");
    source[0] = 0;
    strcat(source, "int main(void) { char *p; ");
    for (i = 0; i < 33; i++) {
        sprintf(line, "p = \"s%d\"; ", i);
        strcat(source, line);
    }
    strcat(source, "return 0; }\n");
    rc = cc816_run(source, 0);
    cc816_check(rc != 0, "33-entry string pool rejection");

    source[0] = 0;
    for (i = 0; i < 65; i++) {
        sprintf(line, "int v%d;\n", i);
        strcat(source, line);
    }
    strcat(source, "int main(void) { return 0; }\n");
    rc = cc816_run(source, 0);
    cc816_check(rc != 0, "MAX_VARS global ceiling");

    shim_stdio_memory();
    byte = 7;
    cc816_check(far_init() == 0, "far-heap allocation");
    cc816_check(far_write(65535, &byte, 2) < 0 && far_read(65535, &byte, 2) < 0,
                "far-heap bounds rejection");
    shim_far_release();
    cc816_check(shim_leak_count() == 0, "far-heap release");
    cc816_check(cc816_leak_errors == 0, "all compiler invocation leak checks");

    if (cc816_failures == 0) {
        printf("cc816 shim: PASS (%d tests)\n", cc816_tests);
    } else {
        fprintf(stderr, "cc816 shim: %d failures\n", cc816_failures);
    }
}

int main(int argc, char **argv)
{
    cpm_int rc;
    if (argc == 2 && strcmp(argv[1], "--self-test") == 0) {
        cc816_self_test();
        return cc816_failures != 0;
    }
    cc816_reset_state();
    shim_stdio_host();
    rc = shim_invoke(cc816_applet_main, (cpm_int)argc, argv);
    if (shim_leak_count() != 0) {
        fprintf(stderr, "cc816 shim: leaked descriptors/heap blocks: %d\n", shim_leak_count());
        return 1;
    }
    return (int)rc;
}
