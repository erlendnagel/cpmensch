#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "compat65816.h"

#define main ld816_applet_main
#include "../../../src/applets/ld816.c"
#undef main
#undef int

static int ld816_failures;
static int ld816_tests;
static cpm_int ld816_fd;
static int ld816_symbol_full;
static int ld816_bank_over;

static void ld816_check(int condition, const char *name)
{
    ld816_tests++;
    if (condition) {
        printf("PASS ld816 %s\n", name);
    } else {
        fprintf(stderr, "FAIL ld816 %s\n", name);
        ld816_failures++;
    }
}

static int ld816_contains(const unsigned char *data, size_t len, const char *text)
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

static cpm_int ld816_bank_probe(cpm_int ac, char **av)
{
    (void)ac;
    (void)av;
    memset(st, 0, sizeof(st));
    memset(bt, 0, sizeof(bt));
    memset(bd, 0, sizeof(bd));
    st[S_C_IMAGE] = 1;
    bt[0] = ld816_bank_over ? (cpm_int)0xC000 : (cpm_int)0xBFFF;
    bd[0] = 1;
    ceilings();
    return 0;
}

static cpm_int ld816_symbol_probe(cpm_int ac, char **av)
{
    static const unsigned char bytes[] = {1, 0, 1, 'x', 2, 0, 0};
    int i;
    (void)ac;
    (void)av;
    memset(st, 0, sizeof(st));
    memset(sy_len, 0, sizeof(sy_len));
    memset(sy_name, 0, sizeof(sy_name));
    ld816_fd = shim_memfd(bytes, sizeof(bytes));
    if (ld816_fd < 0) return 90;
    st[S_LM_FD] = ld816_fd;
    st[S_LM_SIZE_LO] = (cpm_int)sizeof(bytes);
    st[S_MB_BANK] = 1;
    sym_count = ld816_symbol_full ? MAX_SYM : 0;
    for (i = 0; i < sym_count; i++) {
        sy_len[i] = 0;
    }
    return reg_exports();
}

static cpm_int ld816_patch_probe(cpm_int ac, char **av)
{
    unsigned char image[64];
    (void)ac;
    (void)av;
    memset(image, 0, sizeof(image));
    image[27] = 0x90;
    image[31] = 0x90;
    image[40] = 1;
    image[41] = RT_LONG_TXT;
    image[44] = 0;
    memset(st, 0, sizeof(st));
    ld816_fd = shim_memfd(image, sizeof(image));
    if (ld816_fd < 0) return 90;
    st[S_LM_FD] = ld816_fd;
    st[S_LM_SIZE_LO] = (cpm_int)sizeof(image);
    st[S_SOURCE_CUR_LO] = 27;
    st[S_RELOC_CUR_LO] = 40;
    st[S_SEG_LEN] = 4;
    st[S_MB_BANK] = 0;
    st[S_EO_RTREL] = 1;
    st[S_SAW_FAR] = 1;
    cur_bank = 0;
    patch_buf = CPM_PATCH_CAP;
    emit_segment();
    return 0;
}

static int ld816_self_test(void)
{
    cpm_int rc;
    uint32_t wide;
    char far_buf[4] = {1, 2, 3, 4};
    char far_out[4] = {0, 0, 0, 0};

    shim_stdio_memory();
    ld816_bank_over = 0;
    rc = shim_invoke(ld816_bank_probe, 0, NULL);
    ld816_check(rc == 0, "bank-0 $C000 boundary accepted");

    shim_stdio_memory();
    ld816_bank_over = 1;
    rc = shim_invoke(ld816_bank_probe, 0, NULL);
    ld816_check(rc == 2 && ld816_contains(shim_stderr_data(), shim_stderr_len(), "exceeds $BFFF"),
                "bank-0 overflow rejected");

    shim_stdio_memory();
    ld816_symbol_full = 1;
    rc = shim_invoke(ld816_symbol_probe, 0, NULL);
    ld816_check(rc == 1 && sym_count == MAX_SYM, "MAX_SYM cap rejected");
    if (ld816_fd >= 0) _sclose(ld816_fd);
    ld816_check(shim_leak_count() == 0, "symbol probe descriptor cleanup");

    shim_stdio_memory();
    ld816_symbol_full = 0;
    rc = shim_invoke(ld816_symbol_probe, 0, NULL);
    ld816_check(rc == 0 && sym_count == 1 && sy_len[0] == 1 && sy_name[0] == 'x',
                "symbol registration below cap");
    if (ld816_fd >= 0) _sclose(ld816_fd);

    shim_stdio_memory();
    rc = shim_invoke(ld816_patch_probe, 0, NULL);
    ld816_check(rc == 2 && ld816_contains(shim_stderr_data(), shim_stderr_len(), "patch list full"),
                "patch-list cap rejected");
    if (ld816_fd >= 0) _sclose(ld816_fd);
    ld816_check(shim_leak_count() == 0, "patch probe descriptor cleanup");

    shim_stdio_memory();
    rc = far_init();
    ld816_check(rc == 0 && far_write(0, far_buf, 4) == 0 &&
                far_read(0, far_out, 4) == 0 && memcmp(far_buf, far_out, 4) == 0,
                "far-heap read/write stub");
    ld816_check(shim_leak_count() == 1, "far-heap leak counter");
    shim_far_release();
    ld816_check(shim_leak_count() == 0, "far-heap release");

    shim_stdio_memory();
    rc = shim_reloc_word((cpm_int)0x1234);
    wide = shim_reloc_long((cpm_int)0x5678, 2);
    ld816_check(rc == 0x1234 && wide == 0x00025678u && shim_reloc_count() == 2,
                "reloc width stubs");

    if (ld816_failures == 0) {
        printf("ld816 shim: PASS (%d tests)\n", ld816_tests);
        return 0;
    }
    fprintf(stderr, "ld816 shim: %d failures\n", ld816_failures);
    return 1;
}

int main(int argc, char **argv)
{
    cpm_int rc;
    if (argc == 2 && strcmp(argv[1], "--self-test") == 0) {
        return ld816_self_test();
    }
    shim_stdio_host();
    rc = shim_invoke(ld816_applet_main, (cpm_int)argc, argv);
    if (shim_leak_count() != 0) {
        fprintf(stderr, "ld816 shim: leaked descriptors/heap blocks: %d\n", shim_leak_count());
        return 1;
    }
    return (int)rc;
}
