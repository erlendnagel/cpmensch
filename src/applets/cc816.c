/* cc816.c - Slice C port of cc816.asm (D231); oracle remains unchanged.
 * Builds on-target as cc816c.x65; diffcc.js compares behavior with the
 * oracle. Slice A/B expressions, control flow, calls, and recursion are
 * retained. Slice C adds globals/zero-init, 8-bit char scalars/arrays/
 * params, int/char array indexing, and pointer address/deref/assignment.
 * Locals use the original 17-byte prologue plus bounded extra allocation;
 * frames cap at 64 bytes and params at eight word-sized ABI slots.
 * Deferred input features: strings, array initializers, structs/typedef,
 * long, void functions, and assignment-as-expression.
 * Scalar state, packed lookup tables, and shared emit strings keep the
 * MAX_SYM, MAX_VARS, MAX_SRC, and $C000 headroom budgets bounded.
 * Never use nested subscripts in this file: the oracle pp_sub path can
 * clobber the outer element type. Call names are re-lexed after args.
 * The oracle compacts its 4096-byte source window only at top-level
 * declarations, so this header and every declaration gap stay below 4 KB.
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

#define TY_INT 0
#define TY_CHAR 1
#define TY_PINT 2
#define TY_PCHAR 3
#define TY_AINT 4
#define TY_ACHAR 5
#define FRAME_CAP 64

int g_pos;
int g_len;
int g_tok;
int g_ch;
int g_num;
int g_near;
int g_lab;
int g_tpos;
int g_io_d;
int g_io_t;
int g_io_n;
int g_lx_c;
int g_lx_run;
int g_cm_c;
int g_cm_run;
int g_rd_n;
int g_em_sk;
int g_em_l1;
int g_em_l2;
int g_em_l3;
int g_vc;
int g_gc;
int g_et;
int g_dty;
int g_dg;
int g_do;
int g_fnret;
int g_frame;
int g_useptr;


char inbuf[1024];
char tok[32];
char numbuf[6];
char quot[2] = {34, 0};
char var_names[1024];
int var_offs[64];
char var_ty[64];
char var_glob[64];
char pname[32];
char s0[2] = "\n";
char s1[13] = " lda #$0000\n";
char s2[6] = " pha\n";
char s3[6] = " plx\n";
char s4[13] = " lda #$0001\n";
char s5[6] = " tax\n";
char s6[9] = " lda #$\n";
char s7[6] = " pla\n";
char s8[16] = " lda a:$0000,x\n";
char s9[16] = " sta a:$0000,x\n";
char s10[11] = " jsr _fpa\n";
char s11[11] = " sep #$20\n";
char tables[288] = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 10, 5, 0, 0, 0, 10, 9, 0, 9, 0, 10,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 7, 0, 7, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    7, 7, 6, 6, 2, 1, 8, 8, 60, 60, 6, 60, 61, 0, 62, 62,
    7, 62, 61, 1, 61, 61, 2, 33, 61, 3, 38, 38, 4, 124, 124, 5
};
char rsv[528] = {
    102, 112, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    102, 112, 97, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    116, 109, 112, 95, 114, 104, 115, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    116, 109, 112, 95, 114, 101, 109, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    115, 119, 95, 118, 97, 108, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    109, 117, 108, 49, 54, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    117, 100, 105, 118, 109, 111, 100, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    100, 105, 118, 109, 111, 100, 49, 54, 115, 0, 0, 0, 0, 0, 0, 0,
    115, 104, 108, 49, 54, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    115, 104, 114, 49, 54, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    100, 101, 114, 101, 102, 95, 119, 111, 114, 100, 0, 0, 0, 0, 0, 0,
    100, 101, 114, 101, 102, 95, 99, 104, 97, 114, 0, 0, 0, 0, 0, 0,
    115, 116, 111, 114, 101, 95, 119, 111, 114, 100, 0, 0, 0, 0, 0, 0,
    115, 116, 111, 114, 101, 95, 99, 104, 97, 114, 0, 0, 0, 0, 0, 0,
    102, 100, 101, 114, 101, 102, 95, 119, 111, 114, 100, 0, 0, 0, 0, 0,
    102, 100, 101, 114, 101, 102, 95, 99, 104, 97, 114, 0, 0, 0, 0, 0,
    102, 115, 116, 111, 114, 101, 95, 119, 111, 114, 100, 0, 0, 0, 0, 0,
    102, 115, 116, 111, 114, 101, 95, 99, 104, 97, 114, 0, 0, 0, 0, 0,
    97, 100, 100, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    115, 117, 98, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    109, 117, 108, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    117, 100, 105, 118, 109, 111, 100, 51, 50, 0, 0, 0, 0, 0, 0, 0,
    100, 105, 118, 109, 111, 100, 51, 50, 115, 0, 0, 0, 0, 0, 0, 0,
    97, 110, 100, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    111, 114, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    120, 111, 114, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    110, 101, 103, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    110, 111, 116, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    105, 110, 99, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    100, 101, 99, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    115, 104, 108, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    115, 104, 114, 51, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
};

char h1_0[635] = {
    32, 46, 115, 101, 103, 109, 101, 110, 116, 32, 34, 68, 65, 84, 65, 34,
    10, 95, 102, 112, 58, 32, 32, 32, 32, 46, 119, 111, 114, 100, 32, 48,
    10, 95, 116, 109, 112, 95, 114, 104, 115, 58, 32, 46, 119, 111, 114, 100,
    32, 48, 10, 95, 116, 109, 112, 95, 114, 101, 109, 58, 32, 46, 119, 111,
    114, 100, 32, 48, 10, 95, 115, 119, 95, 118, 97, 108, 58, 32, 46, 119,
    111, 114, 100, 32, 48, 10, 32, 46, 115, 101, 103, 109, 101, 110, 116, 32,
    34, 67, 79, 68, 69, 34, 10, 95, 102, 112, 97, 58, 10, 32, 99, 108,
    99, 10, 32, 97, 100, 99, 32, 95, 102, 112, 32, 38, 32, 36, 102, 102,
    102, 102, 10, 32, 114, 116, 115, 10, 95, 109, 117, 108, 49, 54, 58, 10,
    32, 115, 116, 120, 32, 36, 50, 48, 10, 32, 115, 116, 97, 32, 36, 50,
    50, 10, 32, 115, 116, 122, 32, 36, 50, 52, 10, 32, 108, 100, 121, 32,
    35, 49, 54, 10, 109, 49, 54, 95, 108, 58, 32, 32, 108, 115, 114, 32,
    36, 50, 50, 10, 32, 98, 99, 99, 32, 109, 49, 54, 95, 115, 10, 32,
    108, 100, 97, 32, 36, 50, 52, 10, 32, 99, 108, 99, 10, 32, 97, 100,
    99, 32, 36, 50, 48, 10, 32, 115, 116, 97, 32, 36, 50, 52, 10, 109,
    49, 54, 95, 115, 58, 32, 32, 97, 115, 108, 32, 36, 50, 48, 10, 32,
    100, 101, 121, 10, 32, 98, 110, 101, 32, 109, 49, 54, 95, 108, 10, 32,
    108, 100, 97, 32, 36, 50, 52, 10, 32, 114, 116, 115, 10, 95, 117, 100,
    105, 118, 109, 111, 100, 58, 10, 32, 115, 116, 97, 32, 36, 51, 50, 10,
    32, 115, 116, 120, 32, 36, 51, 48, 10, 32, 115, 116, 122, 32, 36, 51,
    52, 10, 32, 115, 116, 122, 32, 36, 51, 54, 10, 32, 115, 116, 122, 32,
    36, 51, 56, 10, 32, 108, 100, 121, 32, 35, 49, 54, 10, 117, 100, 95,
    108, 58, 32, 32, 32, 97, 115, 108, 32, 36, 51, 48, 10, 32, 114, 111,
    108, 32, 36, 51, 52, 10, 32, 114, 111, 108, 32, 36, 51, 54, 10, 32,
    98, 99, 99, 32, 117, 100, 95, 99, 104, 107, 10, 32, 98, 114, 97, 32,
    117, 100, 95, 115, 117, 98, 10, 117, 100, 95, 99, 104, 107, 58, 32, 108,
    100, 97, 32, 36, 51, 54, 10, 32, 98, 110, 101, 32, 117, 100, 95, 115,
    117, 98, 10, 32, 108, 100, 97, 32, 36, 51, 52, 10, 32, 99, 109, 112,
    32, 36, 51, 50, 10, 32, 98, 99, 99, 32, 117, 100, 95, 110, 111, 10,
    117, 100, 95, 115, 117, 98, 58, 32, 108, 100, 97, 32, 36, 51, 52, 10,
    32, 115, 101, 99, 10, 32, 115, 98, 99, 32, 36, 51, 50, 10, 32, 115,
    116, 97, 32, 36, 51, 52, 10, 32, 108, 100, 97, 32, 36, 51, 54, 10,
    32, 115, 98, 99, 32, 35, 36, 48, 48, 10, 32, 115, 116, 97, 32, 36,
    51, 54, 10, 32, 115, 101, 99, 10, 32, 98, 114, 97, 32, 117, 100, 95,
    113, 10, 117, 100, 95, 110, 111, 58, 32, 32, 99, 108, 99, 10, 117, 100,
    95, 113, 58, 32, 32, 32, 114, 111, 108, 32, 36, 51, 56, 10, 32, 100,
    101, 121, 10, 32, 98, 110, 101, 32, 117, 100, 95, 108, 10, 32, 108, 100,
    97, 32, 36, 51, 52, 10, 32, 115, 116, 97, 32, 95, 116, 109, 112, 95,
    114, 101, 109, 32, 38, 32, 36, 102, 102, 102, 102, 10, 32, 108, 100, 97,
    32, 36, 51, 56, 10, 32, 114, 116, 115, 10, 0
};

char h2_0[641] = {
    95, 100, 105, 118, 109, 111, 100, 49, 54, 115, 58, 10, 32, 115, 116, 120,
    32, 36, 50, 48, 10, 32, 115, 116, 97, 32, 36, 50, 50, 10, 32, 115,
    116, 122, 32, 36, 50, 52, 10, 32, 108, 100, 97, 32, 36, 50, 48, 10,
    32, 98, 112, 108, 32, 100, 115, 49, 10, 32, 105, 110, 99, 32, 36, 50,
    52, 10, 32, 101, 111, 114, 32, 35, 36, 70, 70, 70, 70, 10, 32, 105,
    110, 99, 32, 97, 10, 32, 115, 116, 97, 32, 36, 50, 48, 10, 100, 115,
    49, 58, 32, 32, 32, 32, 108, 100, 97, 32, 36, 50, 50, 10, 32, 98,
    112, 108, 32, 100, 115, 50, 10, 32, 108, 100, 97, 32, 36, 50, 52, 10,
    32, 111, 114, 97, 32, 35, 50, 10, 32, 115, 116, 97, 32, 36, 50, 52,
    10, 32, 108, 100, 97, 32, 36, 50, 50, 10, 32, 101, 111, 114, 32, 35,
    36, 70, 70, 70, 70, 10, 32, 105, 110, 99, 32, 97, 10, 32, 115, 116,
    97, 32, 36, 50, 50, 10, 100, 115, 50, 58, 32, 32, 32, 32, 108, 100,
    120, 32, 36, 50, 48, 10, 32, 108, 100, 97, 32, 36, 50, 50, 10, 32,
    106, 115, 114, 32, 95, 117, 100, 105, 118, 109, 111, 100, 10, 32, 115, 116,
    97, 32, 36, 50, 54, 10, 32, 108, 100, 97, 32, 36, 50, 52, 10, 32,
    97, 110, 100, 32, 35, 51, 10, 32, 99, 109, 112, 32, 35, 49, 10, 32,
    98, 101, 113, 32, 100, 115, 95, 113, 110, 10, 32, 99, 109, 112, 32, 35,
    50, 10, 32, 98, 101, 113, 32, 100, 115, 95, 113, 110, 10, 32, 98, 114,
    97, 32, 100, 115, 95, 113, 111, 107, 10, 100, 115, 95, 113, 110, 58, 32,
    32, 108, 100, 97, 32, 36, 50, 54, 10, 32, 101, 111, 114, 32, 35, 36,
    70, 70, 70, 70, 10, 32, 105, 110, 99, 32, 97, 10, 32, 115, 116, 97,
    32, 36, 50, 54, 10, 100, 115, 95, 113, 111, 107, 58, 32, 108, 100, 97,
    32, 36, 50, 52, 10, 32, 97, 110, 100, 32, 35, 49, 10, 32, 98, 101,
    113, 32, 100, 115, 95, 114, 111, 107, 10, 32, 108, 100, 97, 32, 95, 116,
    109, 112, 95, 114, 101, 109, 32, 38, 32, 36, 102, 102, 102, 102, 10, 32,
    101, 111, 114, 32, 35, 36, 70, 70, 70, 70, 10, 32, 105, 110, 99, 32,
    97, 10, 32, 115, 116, 97, 32, 95, 116, 109, 112, 95, 114, 101, 109, 32,
    38, 32, 36, 102, 102, 102, 102, 10, 100, 115, 95, 114, 111, 107, 58, 32,
    108, 100, 97, 32, 36, 50, 54, 10, 32, 114, 116, 115, 10, 95, 115, 104,
    108, 49, 54, 58, 10, 32, 115, 116, 120, 32, 36, 50, 48, 10, 32, 97,
    110, 100, 32, 35, 36, 48, 48, 48, 70, 10, 32, 98, 101, 113, 32, 115,
    104, 108, 95, 100, 10, 32, 116, 97, 121, 10, 115, 104, 108, 95, 108, 58,
    32, 32, 97, 115, 108, 32, 36, 50, 48, 10, 32, 100, 101, 121, 10, 32,
    98, 110, 101, 32, 115, 104, 108, 95, 108, 10, 32, 108, 100, 97, 32, 36,
    50, 48, 10, 115, 104, 108, 95, 100, 58, 32, 32, 114, 116, 115, 10, 95,
    115, 104, 114, 49, 54, 58, 10, 32, 115, 116, 120, 32, 36, 50, 48, 10,
    32, 97, 110, 100, 32, 35, 36, 48, 48, 48, 70, 10, 32, 98, 101, 113,
    32, 115, 104, 114, 95, 100, 10, 32, 116, 97, 121, 10, 115, 104, 114, 95,
    108, 58, 32, 32, 108, 115, 114, 32, 36, 50, 48, 10, 32, 100, 101, 121,
    10, 32, 98, 110, 101, 32, 115, 104, 114, 95, 108, 10, 32, 108, 100, 97,
    0
};

char h2_1[18] = {
    32, 36, 50, 48, 10, 115, 104, 114, 95, 100, 58, 32, 32, 114, 116, 115,
    10, 0
};

char hp_0[599] = {
    95, 100, 101, 114, 101, 102, 95, 119, 111, 114, 100, 58, 10, 32, 116, 97,
    120, 10, 32, 99, 112, 120, 32, 35, 36, 67, 48, 48, 48, 10, 32, 98,
    99, 115, 32, 100, 119, 95, 115, 116, 97, 99, 107, 10, 32, 108, 100, 97,
    32, 100, 58, 36, 48, 48, 48, 48, 44, 120, 10, 32, 114, 116, 115, 10,
    100, 119, 95, 115, 116, 97, 99, 107, 58, 10, 32, 116, 120, 97, 10, 32,
    97, 110, 100, 32, 35, 36, 55, 70, 70, 70, 10, 32, 116, 97, 120, 10,
    32, 108, 100, 97, 32, 97, 58, 36, 48, 48, 48, 48, 44, 120, 10, 32,
    114, 116, 115, 10, 95, 100, 101, 114, 101, 102, 95, 99, 104, 97, 114, 58,
    10, 32, 116, 97, 120, 10, 32, 99, 112, 120, 32, 35, 36, 67, 48, 48,
    48, 10, 32, 98, 99, 115, 32, 100, 99, 95, 115, 116, 97, 99, 107, 10,
    32, 115, 101, 112, 32, 35, 36, 50, 48, 10, 32, 108, 100, 97, 32, 100,
    58, 36, 48, 48, 48, 48, 44, 120, 10, 32, 114, 101, 112, 32, 35, 36,
    51, 48, 10, 32, 97, 110, 100, 32, 35, 36, 48, 48, 70, 70, 10, 32,
    114, 116, 115, 10, 100, 99, 95, 115, 116, 97, 99, 107, 58, 10, 32, 116,
    120, 97, 10, 32, 97, 110, 100, 32, 35, 36, 55, 70, 70, 70, 10, 32,
    116, 97, 120, 10, 32, 115, 101, 112, 32, 35, 36, 50, 48, 10, 32, 108,
    100, 97, 32, 97, 58, 36, 48, 48, 48, 48, 44, 120, 10, 32, 114, 101,
    112, 32, 35, 36, 51, 48, 10, 32, 97, 110, 100, 32, 35, 36, 48, 48,
    70, 70, 10, 32, 114, 116, 115, 10, 95, 115, 116, 111, 114, 101, 95, 119,
    111, 114, 100, 58, 10, 32, 99, 112, 120, 32, 35, 36, 67, 48, 48, 48,
    10, 32, 98, 99, 115, 32, 115, 119, 95, 115, 116, 97, 99, 107, 10, 32,
    115, 116, 97, 32, 100, 58, 36, 48, 48, 48, 48, 44, 120, 10, 32, 114,
    116, 115, 10, 115, 119, 95, 115, 116, 97, 99, 107, 58, 10, 32, 112, 104,
    120, 10, 32, 112, 104, 97, 10, 32, 116, 120, 97, 10, 32, 97, 110, 100,
    32, 35, 36, 55, 70, 70, 70, 10, 32, 116, 97, 120, 10, 32, 112, 108,
    97, 10, 32, 115, 116, 97, 32, 97, 58, 36, 48, 48, 48, 48, 44, 120,
    10, 32, 112, 108, 120, 10, 32, 114, 116, 115, 10, 95, 115, 116, 111, 114,
    101, 95, 99, 104, 97, 114, 58, 10, 32, 99, 112, 120, 32, 35, 36, 67,
    48, 48, 48, 10, 32, 98, 99, 115, 32, 115, 99, 95, 115, 116, 97, 99,
    107, 10, 32, 115, 101, 112, 32, 35, 36, 50, 48, 10, 32, 115, 116, 97,
    32, 100, 58, 36, 48, 48, 48, 48, 44, 120, 10, 32, 114, 101, 112, 32,
    35, 36, 51, 48, 10, 32, 114, 116, 115, 10, 115, 99, 95, 115, 116, 97,
    99, 107, 58, 10, 32, 112, 104, 120, 10, 32, 112, 104, 97, 10, 32, 116,
    120, 97, 10, 32, 97, 110, 100, 32, 35, 36, 55, 70, 70, 70, 10, 32,
    116, 97, 120, 10, 32, 112, 108, 97, 10, 32, 115, 101, 112, 32, 35, 36,
    50, 48, 10, 32, 115, 116, 97, 32, 97, 58, 36, 48, 48, 48, 48, 44,
    120, 10, 32, 114, 101, 112, 32, 35, 36, 51, 48, 10, 32, 112, 108, 120,
    10, 32, 114, 116, 115, 10, 0
};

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

void put_hex(int v) {
    int i;
    g_io_t = v;
    i = 0;
    while (i < 4) {
        g_io_d = (g_io_t >> 12) & 15;
        if (g_io_d < 10) numbuf[i] = g_io_d + 48;
        else numbuf[i] = g_io_d + 55;
        g_io_t = (g_io_t & 4095) << 4;
        i = i + 1;
    }
    _swrite(1, numbuf, 4);
}

void put_dec(int v) {
    int i;
    int neg;
    i = 0;
    neg = 0;
    g_io_n = v;
    if (g_io_n < 0) {
        neg = 1;
        g_io_n = 0 - g_io_n;
    }
    if (g_io_n == 0) {
        numbuf[0] = 48;
        i = 1;
    } else {
        while (g_io_n > 0) {
            numbuf[i] = g_io_n % 10 + 48;
            i = i + 1;
            g_io_n = g_io_n / 10;
        }
    }
    if (neg != 0) _swrite(1, "-", 1);
    while (i > 0) {
        i = i - 1;
        _swrite(1, numbuf + i, 1);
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
    int i;
    int run;
    g_ch = c;
    g_tok = T_PUNCT;
    g_pos = g_pos + 1;
    if (g_pos < g_len) {
        p = g_pos;
        i = 0;
        run = 1;
        while (run == 1) {
            if (i >= 8) run = 0;
            else {
                if (c == tables[264 + i * 3]) {
                    if (inbuf[p] == tables[265 + i * 3]) {
                        g_tok = T_OP;
                        g_ch = tables[266 + i * 3] + 256;
                        g_pos = g_pos + 1;
                        run = 0;
                    }
                }
                i = i + 1;
            }
        }
    }
}

int skip_cmt(void) {
    int p;
    /* g_pos points at '/'; returns 1 if a comment was skipped, 0 if
       this is a real division operator. */
    p = g_pos + 1;
    if (p >= g_len) return 0;
    g_cm_c = inbuf[p];
    if (g_cm_c == 47) {
        g_pos = p + 1;
        g_cm_run = 1;
        while (g_cm_run == 1) {
            if (g_pos >= g_len) g_cm_run = 0;
            else {
                p = g_pos;
                g_cm_c = inbuf[p];
                if (g_cm_c == 10) g_cm_run = 0;
                else g_pos = g_pos + 1;
            }
        }
        return 1;
    }
    if (g_cm_c == 42) {
        g_pos = p + 1;
        g_cm_run = 1;
        while (g_cm_run == 1) {
            if (g_pos >= g_len) fatal_syn();
            p = g_pos;
            g_cm_c = inbuf[p];
            g_pos = g_pos + 1;
            if (g_cm_c == 42) {
                if (g_pos < g_len) {
                    p = g_pos;
                    g_cm_c = inbuf[p];
                    if (g_cm_c == 47) {
                        g_pos = g_pos + 1;
                        g_cm_run = 0;
                    }
                }
            }
        }
        return 1;
    }
    return 0;
}

void next_tok(void) {
    int n;
    int p;
    g_lx_run = 1;
    while (g_lx_run == 1) {
        if (g_pos >= g_len) g_lx_run = 0;
        else {
            p = g_pos;
            g_lx_c = inbuf[p];
            if (g_lx_c == 32) g_pos = g_pos + 1;
            else if (g_lx_c == 9) g_pos = g_pos + 1;
            else if (g_lx_c == 10) g_pos = g_pos + 1;
            else if (g_lx_c == 13) g_pos = g_pos + 1;
            else if (g_lx_c == 47) {
                if (skip_cmt() == 0) g_lx_run = 0;
            }
            else g_lx_run = 0;
        }
    }
    g_tpos = g_pos;
    if (g_pos >= g_len) g_tok = T_END;
    else {
        p = g_pos;
        g_lx_c = inbuf[p];
        if (is_idst(g_lx_c) == 1) {
            g_tok = T_IDENT;
            n = 0;
            g_lx_run = 1;
            while (g_lx_run == 1) {
                if (g_pos >= g_len) g_lx_run = 0;
                else {
                    p = g_pos;
                    g_lx_c = inbuf[p];
                    if (is_idch(g_lx_c) == 1) {
                        if (n < 31) {
                            tok[n] = g_lx_c;
                            n = n + 1;
                        }
                        g_pos = g_pos + 1;
                    } else g_lx_run = 0;
                }
            }
            tok[n] = 0;
        } else if (g_lx_c >= 48) {
            if (g_lx_c <= 57) {
                g_tok = T_NUM;
                g_num = 0;
                g_lx_run = 1;
                while (g_lx_run == 1) {
                    if (g_pos >= g_len) g_lx_run = 0;
                    else {
                        p = g_pos;
                        g_lx_c = inbuf[p];
                        if (g_lx_c >= 48) {
                            if (g_lx_c <= 57) {
                                g_num = g_num * 10 + g_lx_c - 48;
                                if (g_num < 0) fatal_syn();
                                g_pos = g_pos + 1;
                            } else g_lx_run = 0;
                        } else g_lx_run = 0;
                    }
                }
            } else {
                lex_op(g_lx_c);
            }
        } else {
            lex_op(g_lx_c);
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
    g_len = 0;
    g_rd_n = 1;
    while (g_rd_n > 0) {
        if (g_len >= 1024) g_rd_n = 0;
        else {
                    g_rd_n = _sread(0, inbuf + g_len, 1024 - g_len);
            if (g_rd_n < 0) return 1;
            g_len = g_len + g_rd_n;
        }
    }
    return 0;
}

int prec_of(void) {
    if (g_tok == T_OP) return tables[g_ch];
    if (g_tok == T_PUNCT) return tables[g_ch];
    return 0;
}

int new_label(void) {
    g_lab = g_lab + 1;
    return g_lab;
}

void emit_lab(int id) {
    outz("Lc");
    put_dec(id);
    outz(":\n");
}

void emit_jmp(int id) {
    outz(" jmp Lc");
    put_dec(id);
    outz(s0);
}

void emit_jfalse(int id) {
    g_em_sk = new_label();
    outz(" cmp #$0000\n");
    outz(" bne Lc");
    put_dec(g_em_sk);
    outz(s0);
    emit_jmp(id);
    emit_lab(g_em_sk);
}

void emit_jtrue(int id) {
    g_em_sk = new_label();
    outz(" cmp #$0000\n");
    outz(" beq Lc");
    put_dec(g_em_sk);
    outz(s0);
    emit_jmp(id);
    emit_lab(g_em_sk);
}

int emit_loc(int idx, int mode) {
    int ty;
    int gl;
    ty = var_ty[idx];
    gl = var_glob[idx];
    if (mode == 2) {
        g_useptr = 1;
        if (gl != 0) {
            outz(" lda #(_");
            outz(var_names + idx * 16);
            outz(" & $ffff)\n");
        } else {
            outz(" lda #$");
            put_hex(var_offs[idx]);
            outz(s0);
            outz(s10);
        }
        return 0;
    }
    if (mode == 3) {
        g_useptr = 1;
        if (gl != 0) {
            outz(" lda #(_");
            outz(var_names + idx * 16);
            outz(" & $ffff)\n");
        } else {
            outz(" lda #$");
            put_hex(var_offs[idx]);
            outz(s0);
            outz(s10);
            outz(" ora #$8000\n");
        }
        return 0;
    }
    if (mode == 0) {
        if ((ty & 6) == 4) {
            emit_loc(idx, 3);
            g_et = ty - 2;
            return 0;
        }
        g_et = ty;
        if (gl != 0) {
            if (ty == TY_CHAR) {
                emit_loc(idx, 2);
                outz(" jsr _deref_char\n");
            } else {
                outz(" lda _");
                outz(var_names + idx * 16);
                outz(" & $ffff\n");
            }
        } else {
            if (ty == TY_CHAR) {
                emit_loc(idx, 2);
                outz(s5);
                outz(s11);
                outz(s8);
                outz(" rep #$30\n");
                outz(" and #$00FF\n");
            } else {
                outz(" lda #$");
                put_hex(var_offs[idx]);
                outz(s0);
                outz(s10);
                outz(s5);
                outz(s8);
            }
        }
        return 0;
    }
    if (gl != 0) {
        if (ty == TY_CHAR) {
            outz(s2);
            emit_loc(idx, 2);
            outz(s5);
            outz(s7);
            outz(" jsr _store_char\n");
        } else {
            outz(" sta _");
            outz(var_names + idx * 16);
            outz(" & $ffff\n");
        }
    } else {
        if (ty == TY_CHAR) {
            outz(s2);
            emit_loc(idx, 2);
            outz(s5);
            outz(s7);
            outz(s11);
            outz(s9);
            outz(" rep #$30\n");
        } else {
            outz(s2);
            outz(" lda #$");
            put_hex(var_offs[idx]);
            outz(s0);
            outz(s10);
            outz(s5);
            outz(s7);
            outz(s9);
        }
    }
    return 0;
}

void emit_ind(int ty, int gl, int store) {
    g_useptr = 1;
    if (store == 0) {
        if (gl == 0) {
            outz(s5);
            if (ty == TY_CHAR) {
                outz(s11);
                outz(s8);
                outz(" rep #$30\n");
                outz(" and #$00FF\n");
            } else outz(s8);
        } else {
            if (ty == TY_CHAR) outz(" jsr _deref_char\n");
            else outz(" jsr _deref_word\n");
        }
    } else {
        outz(s3);
        if (gl == 0) {
            if (ty == TY_CHAR) {
                outz(s11);
                outz(s9);
                outz(" rep #$30\n");
            } else outz(s9);
        } else {
            if (ty == TY_CHAR) outz(" jsr _store_char\n");
            else outz(" jsr _store_word\n");
        }
    }
}

int name_eq(char *a, char *b) {
    int i;
    i = 0;
    while (a[i] != 0) {
        if (a[i] != b[i]) return 0;
        i = i + 1;
    }
    if (b[i] != 0) return 0;
    return 1;
}

int find_name(char *name) {
    int i;
    i = 0;
    while (i < g_vc) {
        if (name_eq(var_names + i * 16, name) != 0) return i;
        i = i + 1;
    }
    return -1;
}

int check_name(char *name) {
    int i;
    int n;
    i = 0;
    while (rsv[i] != 0) {
        if (name_eq(rsv + i, name) != 0) return 1;
        i = i + 16;
    }
    if (name[0] == 115) {
        if (name[1] == 116) {
            if (name[2] == 114) {
                n = 3;
                if (name[n] >= 48) {
                    if (name[n] <= 57) {
                        while (name[n] != 0) {
                            if (name[n] < 48) return 0;
                            if (name[n] > 57) return 0;
                            n = n + 1;
                        }
                        return 1;
                    }
                }
            }
        }
    }
    return 0;
}

void set_name(void) {
    int n;
    n = 0;
    while (tok[n] != 0) {
        if (n < 31) pname[n] = tok[n];
        n = n + 1;
    }
    if (n > 31) n = 31;
    pname[n] = 0;
}

int parse_type(void) {
    int ty;
    ty = TY_INT;
    if (tok_is("int")) ty = TY_INT;
    else if (tok_is("char")) ty = TY_CHAR;
    else if (tok_is("void")) ty = TY_INT;
    else fatal_syn();
    next_tok();
    if (g_tok == T_PUNCT) {
        if (g_ch == 42) {
            ty = ty | 2;
            next_tok();
            if (g_tok == T_PUNCT) {
                if (g_ch == 42) fatal_syn();
            }
        }
    }
    g_dty = ty;
    return ty;
}

int add_var(char *name) {
    int idx;
    int n;
    if (g_vc >= 64) return -1;
    if (find_name(name) >= 0) return -1;
    if (g_dg == 1) {
        if (check_name(name) != 0) return -1;
    }
    idx = g_vc;
    n = 0;
    while (name[n] != 0) {
        if (n >= 15) return -1;
        var_names[idx * 16 + n] = name[n];
        n = n + 1;
    }
    var_names[idx * 16 + n] = 0;
    var_offs[idx] = g_do;
    var_ty[idx] = g_dty;
    var_glob[idx] = g_dg;
    g_vc = g_vc + 1;
    if (g_dg == 1) g_gc = g_gc + 1;
    return idx;
}

void emit_call(int nargs) {
    int n;
    if (g_near == 0) outz(" jsl _");
    else outz(" jsr _");
    outz(pname);
    outz(s0);
    outz(s5);
    outz(" tsc\n");
    outz(" clc\n");
    outz(" adc #$");
    n = nargs * 2;
    put_hex(n);
    outz(s0);
    outz(" tcs\n");
    outz(" txa\n");
}

void emit_head(void) {
    outz(" .setcpu ");
    outz(quot);
    outz("65816");
    outz(quot);
    outz(s0);
    outz(" .p816\n");
    outz(" .smart  on\n\n");
    outz(" .segment ");
    outz(quot);
    outz("CODE");
    outz(quot);
    outz(s0);
    if (g_near == 0) outz(" .farcalls\n");
}

void emit_fn(void) {
    outz(" .global _");
    outz(pname);
    outz("\n_");
    outz(pname);
    outz(":\n");
    outz(" lda _fp & $ffff\n");
    outz(s2);
    outz(" tsc\n");
    outz(" sta _fp & $ffff\n");
    outz(" sec\n");
    outz(" sbc #$0011\n");
    outz(" tcs\n");
}

void emit_cmp(int op) {
    outz(s3);
    outz(" stx _tmp_rhs & $ffff\n");
    outz(" sec\n");
    outz(" sbc _tmp_rhs & $ffff\n");
    g_em_l1 = new_label();
    g_em_l2 = new_label();
    if (op == OP_GE) {
        g_em_l3 = new_label();
        outz(" bpl Lc");
        put_dec(g_em_l1);
        outz(s0);
        emit_jmp(g_em_l3);
        emit_lab(g_em_l1);
        outz(" beq Lc");
        put_dec(g_em_l3);
        outz(s0);
        outz(s1);
        emit_jmp(g_em_l2);
        emit_lab(g_em_l3);
        outz(s4);
        emit_lab(g_em_l2);
    } else {
        if (op == 60) {
            outz(" bmi Lc");
            put_dec(g_em_l1);
            outz(s0);
            outz(" beq Lc");
            put_dec(g_em_l1);
            outz(s0);
        } else if (op == OP_LE) {
            outz(" bmi Lc");
            put_dec(g_em_l1);
            outz(s0);
        } else if (op == 62) {
            outz(" bpl Lc");
            put_dec(g_em_l1);
            outz(s0);
        } else if (op == OP_EQ) {
            outz(" bne Lc");
            put_dec(g_em_l1);
            outz(s0);
        } else if (op == OP_NE) {
            outz(" beq Lc");
            put_dec(g_em_l1);
            outz(s0);
        } else fatal_syn();
        outz(s4);
        emit_jmp(g_em_l2);
        emit_lab(g_em_l1);
        outz(s1);
        emit_lab(g_em_l2);
    }
}

void emit_binop(int op) {
    if ((op == 42) || (op == 47) || (op == 37) || (op == OP_SHL) || (op == OP_SHR)) {
        outz(s3);
        if (op == 42) outz(" jsr _mul16\n");
        else if (op == 47) outz(" jsr _divmod16s\n");
        else if (op == 37) {
            outz(" jsr _divmod16s\n");
            outz(" lda _tmp_rem & $ffff\n");
        } else if (op == OP_SHL) outz(" jsr _shl16\n");
        else outz(" jsr _shr16\n");
    } else if ((op == 60) || (op == 62) || ((op >= 256) && (op <= 259))) {
        emit_cmp(op);
    } else {
        outz(s3);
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
    int lt;
    int rt;
    parse_unary();
    lt = g_et;
    pr = prec_of();
    while (pr >= min) {
        op = g_ch;
        next_tok();
        if (op == OP_AND) {
            lf = new_label();
            le = new_label();
            emit_jfalse(lf);
            parse_expr(pr + 1);
            emit_jfalse(lf);
            outz(s4);
            emit_jmp(le);
            emit_lab(lf);
            outz(s1);
            emit_lab(le);
            g_et = TY_INT;
        } else if (op == OP_OR) {
            lf = new_label();
            le = new_label();
            emit_jtrue(lf);
            parse_expr(pr + 1);
            emit_jtrue(lf);
            outz(s1);
            emit_jmp(le);
            emit_lab(lf);
            outz(s4);
            emit_lab(le);
            g_et = TY_INT;
        } else {
            outz(s2);
            parse_expr(pr + 1);
            rt = g_et;
            if ((lt & 6) == 2) {
                if (op == 43) {
                    if ((rt & 6) == 2) fatal_syn();
                    if ((lt & 1) == 0) outz(" asl a\n");
                    emit_binop(op);
                    g_et = lt;
                } else if (op == 45) {
                    if ((rt & 6) == 2) {
                        emit_binop(op);
                        g_et = TY_INT;
                    } else {
                        if ((lt & 1) == 0) outz(" asl a\n");
                        emit_binop(op);
                        g_et = lt;
                    }
                } else {
                    emit_binop(op);
                    g_et = TY_INT;
                }
            } else {
                if (op == 43) {
                    if ((rt & 6) == 2) fatal_syn();
                }
                emit_binop(op);
                g_et = TY_INT;
            }
        }
        lt = g_et;
        pr = prec_of();
    }
    return 0;
}

int parse_unary(void) {
    int l1;
    int l2;
    int ty;
    int idx;
    if (g_tok == T_PUNCT) {
        if (g_ch == 45) {
            next_tok();
            parse_unary();
            outz(" eor #$FFFF\n");
            outz(" inc a\n");
            g_et = TY_INT;
        } else if (g_ch == 33) {
            next_tok();
            parse_unary();
            l1 = new_label();
            l2 = new_label();
            outz(" cmp #$0000\n");
            outz(" bne Lc");
            put_dec(l1);
            outz(s0);
            outz(s4);
            emit_jmp(l2);
            emit_lab(l1);
            outz(s1);
            emit_lab(l2);
            g_et = TY_INT;
        } else if (g_ch == 42) {
            next_tok();
            parse_unary();
            ty = g_et;
            if ((ty & 6) != 2) fatal_syn();
            emit_ind(ty & 1, 1, 0);
            g_et = ty & 1;
        } else if (g_ch == 38) {
            next_tok();
            if (g_tok != T_IDENT) fatal_syn();
            idx = find_name(tok);
            if (idx < 0) fatal_syn();
            ty = var_ty[idx];
            next_tok();
            if (g_tok == T_PUNCT) {
                if (g_ch == 91) {
                    parse_sub(idx, 0);
                    g_et = (g_dty | 2);
                    return 0;
                }
            }
            if ((ty & 6) == 4) g_et = (ty & 1) | 2;
            else g_et = ty | 2;
            emit_loc(idx, 3);
        } else {
            parse_primary();
        }
    } else {
        parse_primary();
    }
    return 0;
}

int parse_sub(int idx, int load) {
    int ty;
    int gl;
    ty = var_ty[idx];
    if ((ty & 6) != 4) {
        if ((ty & 6) != 2) fatal_syn();
    }
    if ((ty & 6) == 4) {
        gl = var_glob[idx];
        emit_loc(idx, 2);
    } else {
        gl = 1;
        emit_loc(idx, 0);
    }
    outz(s2);
    next_tok();
    parse_expr(1);
    if ((ty & 1) == 0) outz(" asl a\n");
    outz(" sta _tmp_rhs & $ffff\n");
    outz(s3);
    outz(" txa\n");
    outz(" clc\n");
    outz(" adc _tmp_rhs & $ffff\n");
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 93) fatal_syn();
    next_tok();
    g_dty = ty & 1;
    g_dg = gl;
    if (load != 0) {
        g_et = ty & 1;
        emit_ind(ty & 1, gl, 0);
    } else {
        g_et = (ty & 1) | 2;
    }
    return 0;
}

int parse_primary(void) {
    int n;
    int idx;
    int run;
    int namepos;
    int afterpos;
    if (g_tok == T_NUM) {
        outz(" lda #$");
        put_hex(g_num);
        outz(s0);
        next_tok();
        g_et = TY_INT;
    } else if (g_tok == T_PUNCT) {
        if (g_ch == 40) {
            next_tok();
            parse_expr(1);
            if (g_tok != T_PUNCT) fatal_syn();
            if (g_ch != 41) fatal_syn();
            next_tok();
        } else {
            fatal_syn();
        }
    } else if (g_tok == T_IDENT) {
        namepos = g_tpos;
        idx = find_name(tok);
        next_tok();
        if (g_tok == T_PUNCT) {
            if (g_ch == 91) {
                if (idx < 0) fatal_syn();
                parse_sub(idx, 1);
                return 0;
            }
        }
        if (g_tok == T_PUNCT) {
            if (g_ch == 40) {
                next_tok();
                n = 0;
                run = 1;
                while (run == 1) {
                    if (g_tok == T_PUNCT) {
                        if (g_ch == 41) {
                            next_tok();
                            run = 0;
                        }
                    }
                    if (run == 1) {
                        parse_expr(1);
                        outz(s2);
                        n = n + 1;
                        if (g_tok != T_PUNCT) fatal_syn();
                        if (g_ch == 44) next_tok();
                        else if (g_ch == 41) {
                            next_tok();
                            run = 0;
                        } else fatal_syn();
                    }
                }
                /* argument expressions may have clobbered pname (nested
                   calls, variable args): re-lex the function name from
                   its saved source position, then restore the lexer to
                   just past the closing paren. */
                afterpos = g_tpos;
                g_pos = namepos;
                next_tok();
                set_name();
                g_pos = afterpos;
                next_tok();
                emit_call(n);
                g_et = TY_INT;
            } else {
                if (idx >= 0) emit_loc(idx, 0);
                else fatal_syn();
            }
        } else {
            if (idx >= 0) emit_loc(idx, 0);
            else fatal_syn();
        }
    } else {
        fatal_syn();
    }
    return 0;
}

int parse_asgn(int term) {
    int idx;
    int ty;
    int gl;
    if (g_tok == T_PUNCT) {
        if (g_ch != 42) fatal_syn();
        next_tok();
        if (g_tok != T_IDENT) fatal_syn();
        idx = find_name(tok);
        if (idx < 0) fatal_syn();
        ty = var_ty[idx];
        if ((ty & 6) != 2) fatal_syn();
        next_tok();
        if (g_tok == T_PUNCT) {
            if (g_ch == 91) fatal_syn();
        }
        emit_loc(idx, 0);
        ty = ty & 1;
        gl = 1;
        outz(s2);
    } else {
        if (g_tok != T_IDENT) fatal_syn();
        idx = find_name(tok);
        if (idx < 0) fatal_syn();
        next_tok();
        if (g_tok == T_PUNCT) {
            if (g_ch == 91) {
                parse_sub(idx, 0);
                ty = g_dty;
                gl = g_dg;
                outz(s2);
            } else {
                if ((var_ty[idx] & 6) == 4) fatal_syn();
                ty = -1;
                gl = 0;
            }
        } else {
            if ((var_ty[idx] & 6) == 4) fatal_syn();
            ty = -1;
            gl = 0;
        }
    }
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 61) fatal_syn();
    next_tok();
    parse_expr(1);
    if (ty < 0) emit_loc(idx, 1);
    else emit_ind(ty, gl, 1);
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != term) fatal_syn();
    next_tok();
    return 0;
}

int is_assign(void) {
    int sp;
    int run;
    int depth;
    int result;
    sp = g_tpos;
    result = 0;
    if (g_tok == T_IDENT) {
        next_tok();
        if (g_tok == T_PUNCT) {
            if (g_ch == 61) result = 1;
            else if (g_ch == 91) {
                next_tok();
                depth = 1;
                run = 1;
                while (run == 1) {
                    if (g_tok == T_END) run = 0;
                    else if (g_tok == T_PUNCT) {
                        if (g_ch == 91) {
                            depth = depth + 1;
                            next_tok();
                        } else if (g_ch == 93) {
                            depth = depth - 1;
                            next_tok();
                            if (depth == 0) {
                                if (g_tok == T_PUNCT) {
                                    if (g_ch == 61) result = 1;
                                }
                                run = 0;
                            }
                        } else next_tok();
                    } else next_tok();
                }
            }
        }
    } else if (g_tok == T_PUNCT) {
        if (g_ch == 42) {
            next_tok();
            if (g_tok == T_IDENT) {
                next_tok();
                if (g_tok == T_PUNCT) {
                    if (g_ch == 61) result = 1;
                }
            }
        }
    }
    g_pos = sp;
    next_tok();
    return result;
}

int decl_prefix(int mode) {
    int ty;
    int count;
    ty = parse_type();
    if (g_tok != T_IDENT) fatal_syn();
    set_name();
    next_tok();
    if (g_tok == T_PUNCT) {
        if (g_ch == 42) {
            if ((ty & 6) == 2) fatal_syn();
            ty = ty | 2;
            next_tok();
        }
    }
    count = 0;
    if (g_tok == T_PUNCT) {
        if (g_ch == 91) {
            if (mode == 0) {
                if ((ty & 6) == 2) fatal_syn();
                next_tok();
                if (g_tok != T_NUM) fatal_syn();
                count = g_num;
                if (count <= 0) fatal_syn();
                next_tok();
                if (g_tok != T_PUNCT) fatal_syn();
                if (g_ch != 93) fatal_syn();
                next_tok();
                ty = ty | 4;
            } else {
                next_tok();
                if (g_tok == T_NUM) next_tok();
                if (g_tok != T_PUNCT) fatal_syn();
                if (g_ch != 93) fatal_syn();
                next_tok();
                ty = (ty & 1) | 2;
            }
        }
    }
    g_dty = ty;
    if ((ty & 6) == 4) {
        g_do = count;
        if ((ty & 1) == 0) g_do = g_do * 2;
        else g_do = (count + 1) & 65534;
    } else {
        g_do = 2;
        if (ty == TY_CHAR) g_do = 1;
    }
    return ty;
}

int parse_decl(void) {
    int ty;
    int idx;
    int size;
    int old;
    int extra;
    ty = decl_prefix(0);
    size = g_do;
    old = g_frame;
    if (old + size > FRAME_CAP) fatal_syn();
    g_frame = old + size;
    extra = 0;
    if (old >= 16) extra = size;
    else if (g_frame > 16) extra = g_frame - 16;
    g_dg = 0;
    g_do = 0 - g_frame;
    idx = add_var(pname);
    if (idx < 0) fatal_syn();
    if (extra > 0) {
        outz(" sec\n");
        outz(" sbc #$");
        put_hex(extra);
        outz(s0);
        outz(" tcs\n");
    }
    if (g_tok == T_PUNCT) {
        if (g_ch == 61) {
            if ((ty & 6) == 4) fatal_syn();
            next_tok();
            parse_expr(1);
            emit_loc(idx, 1);
        }
    }
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 59) fatal_syn();
    next_tok();
    return idx;
}

int parse_if(void) {
    int le;
    int lz;
    next_tok();
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 40) fatal_syn();
    next_tok();
    parse_expr(1);
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 41) fatal_syn();
    next_tok();
    lz = new_label();
    le = new_label();
    emit_jfalse(lz);
    parse_stmt();
    if (g_tok == T_IDENT) {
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
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 40) fatal_syn();
    next_tok();
    lt = new_label();
    le = new_label();
    emit_lab(lt);
    parse_expr(1);
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 41) fatal_syn();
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
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 40) fatal_syn();
    next_tok();
    parse_asgn(59);
    lt = new_label();
    le = new_label();
    emit_lab(lt);
    parse_expr(1);
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 59) fatal_syn();
    next_tok();
    emit_jfalse(le);
    sp = g_tpos;
    bp = 0;
    depth = 0;
    while (bp == 0) {
        if (g_tok == T_END) fatal_syn();
        if (g_tok == T_PUNCT) {
            if (g_ch == 40) depth = depth + 1;
            else if (g_ch == 41) {
                if (depth == 0) bp = g_pos;
                else depth = depth - 1;
            }
        }
        if (bp == 0) next_tok();
    }
    g_pos = bp;
    next_tok();
    parse_stmt();
    ap = g_tpos;
    g_pos = sp;
    next_tok();
    parse_asgn(41);
    emit_jmp(lt);
    emit_lab(le);
    g_pos = ap;
    next_tok();
    return 0;
}

int parse_stmt(void) {
    if (g_tok == T_PUNCT) {
        if (g_ch == 123) {
            parse_block();
            return 0;
        }
        if (g_ch == 59) {
            next_tok();
            return 0;
        }
        if (g_ch != 42) {
            if (g_ch != 38) fatal_syn();
        }
    }
    if (g_tok == T_IDENT) {
        if (tok_is("int")) {
            parse_decl();
            return 0;
        }
        if (tok_is("char")) {
            parse_decl();
            return 0;
        }
        if (tok_is("return")) {
            next_tok();
            parse_expr(1);
            if (g_fnret == TY_CHAR) outz(" and #$00FF\n");
            outz(s5);
            outz(" lda _fp & $ffff\n");
            outz(" tcs\n");
            outz(s7);
            outz(" sta _fp & $ffff\n");
            outz(" txa\n");
            if (g_near == 0) outz(" rtl\n");
            else outz(" rts\n");
            if (g_tok != T_PUNCT) fatal_syn();
            if (g_ch != 59) fatal_syn();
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
    }
    if (is_assign() != 0) {
        parse_asgn(59);
        return 0;
    }
    if (g_tok != T_IDENT) {
        if (g_tok != T_PUNCT) fatal_syn();
    }
    parse_expr(1);
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 59) fatal_syn();
    next_tok();
    return 0;
}

int parse_block(void) {
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 123) fatal_syn();
    next_tok();
    while (g_tok != T_END) {
        if (g_tok == T_PUNCT) {
            if (g_ch == 125) {
                next_tok();
                return 0;
            }
        }
        parse_stmt();
    }
    fatal_syn();
    return 0;
}

int emit_ptr(void) {
    if (g_useptr == 0) return 0;
    outz(hp_0);
    return 0;
}

void emit_help1(void) {
    outz(h1_0);
}

void emit_help2(void) {
    outz(h2_0);
    outz(h2_1);
}

int parse_global(void) {
    int ty;
    int idx;
    int size;
    int val;
    int sign;
    ty = decl_prefix(0);
    size = g_do;
    g_dty = ty;
    g_dg = 1;
    g_do = 0;
    idx = add_var(pname);
    if (idx < 0) fatal_syn();
    val = 0;
    sign = 1;
    if (g_tok == T_PUNCT) {
        if (g_ch == 61) {
            if ((ty & 6) == 4) fatal_syn();
            next_tok();
            if (g_tok == T_PUNCT) {
                if (g_ch == 45) {
                    sign = -1;
                    next_tok();
                } else if (g_ch == 43) next_tok();
            }
            if (g_tok != T_NUM) fatal_syn();
            val = g_num * sign;
            next_tok();
        }
    }
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 59) fatal_syn();
    next_tok();
    outz(" .segment ");
    outz(quot);
    outz("DATA");
    outz(quot);
    outz(s0);
    outz("_");
    outz(pname);
    outz(":\n");
    if ((ty & 6) == 4) {
        outz(" .res ");
        put_dec(size);
        outz(s0);
    } else if (ty == TY_CHAR) {
        outz(" .byte ");
        put_dec(val & 255);
        outz(s0);
    } else {
        outz(" .word ");
        put_dec(val);
        outz(s0);
    }
    outz(" .segment ");
    outz(quot);
    outz("CODE");
    outz(quot);
    outz(s0);
    return idx;
}

void parse_func(void) {
    int i;
    int np;
    int slot;
    int run;
    g_fnret = parse_type();
    if (g_tok != T_IDENT) fatal_syn();
    set_name();
    if (check_name(pname) != 0) fatal_syn();
    next_tok();
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 40) fatal_syn();
    next_tok();
    emit_fn();
    g_vc = g_gc;
    g_frame = 0;
    np = 0;
    run = 1;
    if (g_tok == T_IDENT) {
        if (tok_is("void")) next_tok();
        else {
            while (run == 1) {
                if (np >= 8) fatal_syn();
                decl_prefix(1);
                g_dg = 0;
                g_do = 0;
                if (add_var(pname) < 0) fatal_syn();
                np = np + 1;
                if (g_tok != T_PUNCT) fatal_syn();
                if (g_ch == 41) run = 0;
                else {
                    if (g_ch != 44) fatal_syn();
                    next_tok();
                }
            }
        }
    }
    if (g_tok != T_PUNCT) fatal_syn();
    if (g_ch != 41) fatal_syn();
    next_tok();
    i = 0;
    while (i < np) {
        slot = g_gc + i;
        if (g_near == 0) var_offs[slot] = 6 + 2 * (np - 1 - i);
        else var_offs[slot] = 5 + 2 * (np - 1 - i);
        i = i + 1;
    }
    parse_block();
    outz(" lda _fp & $ffff\n");
    outz(" tcs\n");
    outz(s7);
    outz(" sta _fp & $ffff\n");
    outz(s1);
    if (g_near == 0) outz(" rtl\n");
    else outz(" rts\n");
    g_vc = g_gc;
    g_frame = 0;
}

int main(int ac, char **av) {
    int i;
    int sp;
    int result;
    int run;
    char *s;
    i = 1;
    while (i < ac) {
        s = av[i];
        result = 0;
        if (s[0] == 45) {
            if (s[1] == 110) {
                if (s[2] == 0) result = 1;
            }
        }
        if (result == 1) g_near = 1;
        else {
            errz("usage: cc816c [-n]\n");
            errz("  < in.c > out.s\n");
            _sexit(1);
        }
        i = i + 1;
    }
    if (rd_all() != 0) {
        errz("cc816c: i/o error\n");
        _sexit(1);
    }
    g_pos = 0;
    emit_head();
    next_tok();
    while (g_tok != T_END) {
        sp = g_tpos;
        next_tok();
        run = 1;
        while (run == 1) {
            if (g_tok == T_PUNCT) {
                if (g_ch == 42) next_tok();
                else run = 0;
            } else run = 0;
        }
        result = 0;
        if (g_tok == T_IDENT) {
            next_tok();
            if (g_tok == T_PUNCT) {
                if (g_ch == 40) result = 1;
            }
        }
        g_pos = sp;
        next_tok();
        if (result != 0) parse_func();
        else parse_global();
    }
    emit_help1();
    emit_help2();
    emit_ptr();
    return 0;
}
