/* cc816.c - Slice D port of cc816.asm (D232); oracle remains unchanged.
 * Builds on-target as cc816c.x65; diffcc.js compares behavior with the
 * oracle. Slice A/B expressions, control flow, calls, and recursion are
 * retained. Slice C adds globals/zero-init, 8-bit char scalars/arrays/
 * params, int/char array indexing, and pointer address/deref/assignment.
 * Slice D adds literal escapes, string pooling, static expressions, and
 * scalar/pointer/array initializers with char truncation and zero-fill.
 * Locals use the original 17-byte prologue plus bounded extra allocation;
 * frames cap at 64 bytes and params at eight word-sized ABI slots.
 * Deferred input features: structs/typedef, long, void functions, and
 * assignment-as-expression.
 * Scalar state, packed lookup tables, and shared emit strings keep the
 * MAX_SYM, MAX_VARS, MAX_SRC, and $C000 headroom budgets bounded. The
 * cc816c executable uses near calls; its input programs still default to
 * far JSL/RTL. Direct branch tests and shared numeric emitters limit the
 * oracle's code expansion without changing generated output.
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
#define T_STRING 5
#define T_CHARLIT 6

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
#define STR_CAP 127
#define POOL_CAP 32

int g_pos;
int g_len;
int g_tok;
int g_ch;
int g_num;
int g_near;
int g_lab;
int g_tpos;
int g_io_t;
int g_io_n;
int g_c;
int g_lx_run;
int g_cm_run;
int g_rd_n;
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
int g_ai_idx;
int g_ai_ty;
int g_ai_gl;
int g_ai_count;
int g_ai_pos;
int g_ai_run;


char inbuf[1024];
char tok[352] = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    102, 112, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    102, 112, 97, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    116, 109, 112, 95, 114, 104, 115, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    116, 109, 112, 95, 114, 101, 109, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    109, 117, 108, 49, 54, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    117, 100, 105, 118, 109, 111, 100, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    100, 105, 118, 109, 111, 100, 49, 54, 115, 0, 0, 0, 0, 0, 0, 0,
    115, 104, 108, 49, 54, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    115, 104, 114, 49, 54, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    100, 101, 114, 101, 102, 95, 119, 111, 114, 100, 0, 0, 0, 0, 0, 0,
    100, 101, 114, 101, 102, 95, 99, 104, 97, 114, 0, 0, 0, 0, 0, 0,
    115, 116, 111, 114, 101, 95, 119, 111, 114, 100, 0, 0, 0, 0, 0, 0,
    115, 116, 111, 114, 101, 95, 99, 104, 97, 114, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
};
char var_names[1024];
int var_offs[96];
char var_ty[128];
char pname[32];
char quot[2] = {34, 0};
char segd[18] = " .segment \"DATA\"\n";
char segc[18] = " .segment \"CODE\"\n";
char numbuf[6];
char s0[2] = "\n";
char s2[6] = " pha\n";
char s5[6] = " tax\n";
char semit[92] = {
    32, 108, 100, 97, 32, 35, 36, 48, 48, 48, 48, 10, 0, 32, 112, 108,
    120, 10, 0, 32, 108, 100, 97, 32, 35, 36, 48, 48, 48, 49, 10, 0,
    32, 112, 108, 97, 10, 0, 32, 108, 100, 97, 32, 97, 58, 36, 48, 48,
    48, 48, 44, 120, 10, 0, 32, 115, 116, 97, 32, 97, 58, 36, 48, 48,
    48, 48, 44, 120, 10, 0, 32, 106, 115, 114, 32, 95, 102, 112, 97, 10,
    0, 32, 115, 101, 112, 32, 35, 36, 50, 48, 10, 0
};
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
char h1_0[618] = {
    32, 46, 115, 101, 103, 109, 101, 110, 116, 32, 34, 68, 65, 84, 65, 34,
    10, 95, 102, 112, 58, 32, 32, 32, 32, 46, 119, 111, 114, 100, 32, 48,
    10, 95, 116, 109, 112, 95, 114, 104, 115, 58, 32, 46, 119, 111, 114, 100,
    32, 48, 10, 95, 116, 109, 112, 95, 114, 101, 109, 58, 32, 46, 119, 111,
    114, 100, 32, 48, 10, 32, 46, 115, 101, 103, 109, 101, 110, 116, 32, 34,
    67, 79, 68, 69, 34, 10, 95, 102, 112, 97, 58, 10, 32, 99, 108, 99,
    10, 32, 97, 100, 99, 32, 95, 102, 112, 32, 38, 32, 36, 102, 102, 102,
    102, 10, 32, 114, 116, 115, 10, 95, 109, 117, 108, 49, 54, 58, 10, 32,
    115, 116, 120, 32, 36, 50, 48, 10, 32, 115, 116, 97, 32, 36, 50, 50,
    10, 32, 115, 116, 122, 32, 36, 50, 52, 10, 32, 108, 100, 121, 32, 35,
    49, 54, 10, 109, 49, 54, 95, 108, 58, 32, 32, 108, 115, 114, 32, 36,
    50, 50, 10, 32, 98, 99, 99, 32, 109, 49, 54, 95, 115, 10, 32, 108,
    100, 97, 32, 36, 50, 52, 10, 32, 99, 108, 99, 10, 32, 97, 100, 99,
    32, 36, 50, 48, 10, 32, 115, 116, 97, 32, 36, 50, 52, 10, 109, 49,
    54, 95, 115, 58, 32, 32, 97, 115, 108, 32, 36, 50, 48, 10, 32, 100,
    101, 121, 10, 32, 98, 110, 101, 32, 109, 49, 54, 95, 108, 10, 32, 108,
    100, 97, 32, 36, 50, 52, 10, 32, 114, 116, 115, 10, 95, 117, 100, 105,
    118, 109, 111, 100, 58, 10, 32, 115, 116, 97, 32, 36, 51, 50, 10, 32,
    115, 116, 120, 32, 36, 51, 48, 10, 32, 115, 116, 122, 32, 36, 51, 52,
    10, 32, 115, 116, 122, 32, 36, 51, 54, 10, 32, 115, 116, 122, 32, 36,
    51, 56, 10, 32, 108, 100, 121, 32, 35, 49, 54, 10, 117, 100, 95, 108,
    58, 32, 32, 32, 97, 115, 108, 32, 36, 51, 48, 10, 32, 114, 111, 108,
    32, 36, 51, 52, 10, 32, 114, 111, 108, 32, 36, 51, 54, 10, 32, 98,
    99, 99, 32, 117, 100, 95, 99, 104, 107, 10, 32, 98, 114, 97, 32, 117,
    100, 95, 115, 117, 98, 10, 117, 100, 95, 99, 104, 107, 58, 32, 108, 100,
    97, 32, 36, 51, 54, 10, 32, 98, 110, 101, 32, 117, 100, 95, 115, 117,
    98, 10, 32, 108, 100, 97, 32, 36, 51, 52, 10, 32, 99, 109, 112, 32,
    36, 51, 50, 10, 32, 98, 99, 99, 32, 117, 100, 95, 110, 111, 10, 117,
    100, 95, 115, 117, 98, 58, 32, 108, 100, 97, 32, 36, 51, 52, 10, 32,
    115, 101, 99, 10, 32, 115, 98, 99, 32, 36, 51, 50, 10, 32, 115, 116,
    97, 32, 36, 51, 52, 10, 32, 108, 100, 97, 32, 36, 51, 54, 10, 32,
    115, 98, 99, 32, 35, 36, 48, 48, 10, 32, 115, 116, 97, 32, 36, 51,
    54, 10, 32, 115, 101, 99, 10, 32, 98, 114, 97, 32, 117, 100, 95, 113,
    10, 117, 100, 95, 110, 111, 58, 32, 32, 99, 108, 99, 10, 117, 100, 95,
    113, 58, 32, 32, 32, 114, 111, 108, 32, 36, 51, 56, 10, 32, 100, 101,
    121, 10, 32, 98, 110, 101, 32, 117, 100, 95, 108, 10, 32, 108, 100, 97,
    32, 36, 51, 52, 10, 32, 115, 116, 97, 32, 95, 116, 109, 112, 95, 114,
    101, 109, 32, 38, 32, 36, 102, 102, 102, 102, 10, 32, 108, 100, 97, 32,
    36, 51, 56, 10, 32, 114, 116, 115, 10, 0
};

char h2_0[658] = {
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
    while (s[n]) n = n + 1;
    _swrite(g_io_t, s, n);
}

void fatal_syn(void) {
    g_io_t = 2;
    outz("cc816c: syntax error\n");
    _sexit(1);
}

void put_hex(int v) {
    int i;
    g_io_n = v;
    i = 0;
    while (i - 4) {
        g_c = (g_io_n >> 12) & 15;
        if (g_c < 10) numbuf[i] = g_c + 48;
        else numbuf[i] = g_c + 55;
        g_io_n = (g_io_n & 4095) << 4;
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
    if ((g_io_n & 32768)) {
        neg = 1;
        g_io_n = 0 - g_io_n;
    }
    if (!g_io_n) {
        numbuf[0] = 48;
        i = 1;
    } else {
        while (g_io_n) {
            numbuf[i] = g_io_n % 10 + 48;
            i = i + 1;
            g_io_n = g_io_n / 10;
        }
    }
    if (neg) _swrite(1, "-", 1);
    while (i) {
        i = i - 1;
        _swrite(1, numbuf + i, 1);
    }
}

void emit_num(char *s, int v, int hx) {
    outz(s);
    if (hx) put_hex(v);
    else put_dec(v);
    outz(s0);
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
        while (run) {
            if (i >= 8) run = 0;
            else {
                if (c - tables[264 + i * 3]) ; else {
                    if (inbuf[p] - tables[265 + i * 3]) ; else {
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
    if (p - g_len) ; else return 0;
    g_c = inbuf[p];
    if (g_c - 47) ; else {
        g_pos = p + 1;
        g_cm_run = 1;
        while (g_cm_run) {
            if (g_pos >= g_len) g_cm_run = 0;
            else {
                p = g_pos;
                g_c = inbuf[p];
                if (g_c - 10) g_pos = g_pos + 1; else g_cm_run = 0;
            }
        }
        return 1;
    }
    if (g_c - 42) ; else {
        g_pos = p + 1;
        g_cm_run = 1;
        while (g_cm_run) {
            if (g_pos >= g_len) fatal_syn();
            p = g_pos;
            g_c = inbuf[p];
            g_pos = g_pos + 1;
            if (g_c - 42) ; else {
                if (g_pos < g_len) {
                    p = g_pos;
                    g_c = inbuf[p];
                    if (g_c - 47) ; else {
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

int esc_ch(int c) {
    if (c - 110) ; else return 10;
    if (c - 116) ; else return 9;
    if (c - 48) ; else return 0;
    return c;
}

void lex_lit(void) {
    g_lx_run = g_c;
    g_pos = g_pos + 1;
    g_io_n = 0;
    if (g_lx_run - 39) ; else {
        if (g_pos >= g_len) fatal_syn();
        g_ch = inbuf[g_pos];
        g_pos = g_pos + 1;
        if (g_ch - 92) ; else {
            if (g_pos >= g_len) fatal_syn();
            g_ch = inbuf[g_pos];
            g_pos = g_pos + 1;
            g_ch = esc_ch(g_ch);
        }
        if (g_pos >= g_len) fatal_syn();
        if ((inbuf[g_pos] - 39)) fatal_syn();
        g_pos = g_pos + 1;
        g_num = g_ch;
        g_tok = T_CHARLIT;
        return;
    }
    g_tok = T_STRING;
    while (g_io_n - (STR_CAP + 1)) {
        if (g_pos >= g_len) fatal_syn();
        g_ch = inbuf[g_pos];
        g_pos = g_pos + 1;
        if (g_ch - 34) ; else {
            tok[g_io_n] = 0;
            g_num = g_io_n;
            return;
        }
        if (g_ch - 92) ; else {
            if (g_pos >= g_len) fatal_syn();
            g_ch = inbuf[g_pos];
            g_pos = g_pos + 1;
            g_ch = esc_ch(g_ch);
        }
        if (g_io_n - STR_CAP) ; else fatal_syn();
        tok[g_io_n] = g_ch;
        g_io_n = g_io_n + 1;
    }
    fatal_syn();
}

void next_tok(void) {
    int n;
    int p;
    g_lx_run = 1;
    while (g_lx_run) {
        if (g_pos >= g_len) g_lx_run = 0;
        else {
            p = g_pos;
            g_c = inbuf[p];
            if (g_c - 32) if (g_c - 9) if (g_c - 10) if (g_c - 13) if (g_c - 47) g_lx_run = 0; else {
                if (!skip_cmt()) g_lx_run = 0;
            } else g_pos = g_pos + 1; else g_pos = g_pos + 1; else g_pos = g_pos + 1; else g_pos = g_pos + 1;
        }
    }
    g_tpos = g_pos;
    if (g_pos >= g_len) g_tok = T_END;
    else {
        p = g_pos;
        g_c = inbuf[p];
        if ((g_c == 34) || (g_c == 39)) {
            lex_lit();
        } else if ((g_c == 95) || ((g_c >= 97) && (g_c <= 122))) {
            g_tok = T_IDENT;
            n = 0;
            g_lx_run = 1;
            while (g_lx_run) {
                if (g_pos >= g_len) g_lx_run = 0;
                else {
                    p = g_pos;
                    g_c = inbuf[p];
                    if ((g_c == 95) || ((g_c >= 97) && (g_c <= 122)) ||
                        ((g_c >= 48) && (g_c <= 57))) {
                        if (n < 31) {
                            tok[n] = g_c;
                            n = n + 1;
                        }
                        g_pos = g_pos + 1;
                    } else g_lx_run = 0;
                }
            }
            tok[n] = 0;
        } else if (g_c >= 48) {
            if (g_c <= 57) {
                g_tok = T_NUM;
                g_num = 0;
                g_lx_run = 1;
                while (g_lx_run) {
                    if (g_pos >= g_len) g_lx_run = 0;
                    else {
                        p = g_pos;
                        g_c = inbuf[p];
                        if (g_c >= 48) {
                            if (g_c <= 57) {
                                g_num = g_num * 10 + g_c - 48;
                                if ((g_num & 32768)) fatal_syn();
                                g_pos = g_pos + 1;
                            } else g_lx_run = 0;
                        } else g_lx_run = 0;
                    }
                }
            } else {
                lex_op(g_c);
            }
        } else {
            lex_op(g_c);
        }
    }
}

int tok_is(char *s) {
    int i;
    i = 0;
    while (s[i]) {
        if ((tok[i] - s[i])) return 0;
        i = i + 1;
    }
    if (tok[i]) return 0;
    return 1;
}

int rd_all(void) {
    g_len = 0;
    g_rd_n = 1;
    while (g_rd_n) {
        if (!(g_len - 1024)) g_rd_n = 0;
        else {
                    g_rd_n = _sread(0, inbuf + g_len, 1024 - g_len);
            if ((g_rd_n & 32768)) return 1;
            g_len = g_len + g_rd_n;
        }
    }
    return 0;
}

int prec_of(void) {
    if (g_tok - T_OP) ; else return tables[g_ch];
    if (g_tok - T_PUNCT) ; else return tables[g_ch];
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
    emit_num(" jmp Lc", id, 0);
}

void emit_jfalse(int id) {
    g_em_l1 = new_label();
    outz(" cmp #$0000\n");
    emit_num(" bne Lc", g_em_l1, 0);
    emit_jmp(id);
    emit_lab(g_em_l1);
}

void emit_jtrue(int id) {
    g_em_l1 = new_label();
    outz(" cmp #$0000\n");
    emit_num(" beq Lc", g_em_l1, 0);
    emit_jmp(id);
    emit_lab(g_em_l1);
}

int emit_loc(int idx, int mode) {
    int ty;
    int gl;
    int off;
    char *name;
    ty = var_ty[idx];
    gl = var_ty[64 + idx];
    off = var_offs[idx];
    name = var_names + idx * 16;
    if (mode - 2) ; else {
        g_useptr = 1;
        if (gl) {
            outz(" lda #(_");
            outz(name);
            outz(" & $ffff)\n");
        } else {
            emit_num(" lda #$", off, 1);
            outz(semit + 70);
        }
        return 0;
    }
    if (mode - 3) ; else {
        g_useptr = 1;
        if (gl) {
            outz(" lda #(_");
            outz(name);
            outz(" & $ffff)\n");
        } else {
            emit_num(" lda #$", off, 1);
            outz(semit + 70);
            outz(" ora #$8000\n");
        }
        return 0;
    }
    if (!mode) {
        if ((ty & 6) - 4) ; else {
            emit_loc(idx, 3);
            g_et = ty - 2;
            return 0;
        }
        g_et = ty;
        if (gl) {
            if (ty - TY_CHAR) {
                outz(" lda _");
                outz(name);
                outz(" & $ffff\n");
            } else {
                emit_loc(idx, 2);
                outz(" jsr _deref_char\n");
            }
        } else {
            if (ty - TY_CHAR) {
                emit_num(" lda #$", off, 1);
                outz(semit + 70);
                outz(s5);
                outz(semit + 38);
            } else {
                emit_loc(idx, 2);
                outz(s5);
                outz(semit + 81);
                outz(semit + 38);
                outz(" rep #$30\n");
                outz(" and #$00FF\n");
            }
        }
        return 0;
    }
    if (gl) {
        if (ty - TY_CHAR) {
            outz(" sta _");
            outz(name);
            outz(" & $ffff\n");
        } else {
            outz(s2);
            emit_loc(idx, 2);
            outz(s5);
            outz(semit + 32);
            outz(" jsr _store_char\n");
        }
    } else {
        if (ty - TY_CHAR) {
            outz(s2);
            emit_num(" lda #$", off, 1);
            outz(semit + 70);
            outz(s5);
            outz(semit + 32);
            outz(semit + 54);
        } else {
            outz(s2);
            emit_loc(idx, 2);
            outz(s5);
            outz(semit + 32);
            outz(semit + 81);
            outz(semit + 54);
            outz(" rep #$30\n");
        }
    }
    return 0;
}

void emit_ind(int ty, int gl, int store) {
    g_useptr = 1;
    if (!store) {
        if (!gl) {
            outz(s5);
            if (ty - TY_CHAR) outz(semit + 38); else {
                outz(semit + 81);
                outz(semit + 38);
                outz(" rep #$30\n");
                outz(" and #$00FF\n");
            }
        } else {
            if (ty - TY_CHAR) outz(" jsr _deref_word\n"); else outz(" jsr _deref_char\n");
        }
    } else {
        outz(semit + 13);
        if (!gl) {
            if (ty - TY_CHAR) outz(semit + 54); else {
                outz(semit + 81);
                outz(semit + 54);
                outz(" rep #$30\n");
            }
        } else {
            if (ty - TY_CHAR) outz(" jsr _store_word\n"); else outz(" jsr _store_char\n");
        }
    }
}

int name_eq(char *a, char *b) {
    int i;
    i = 0;
    while (a[i]) {
        if ((a[i] - b[i])) return 0;
        i = i + 1;
    }
    if (b[i]) return 0;
    return 1;
}

int find_name(char *name) {
    int i;
    i = 0;
    while (i - g_vc) {
        if (name_eq(var_names + i * 16, name)) return i;
        i = i + 1;
    }
    return -1;
}

int check_name(char *name) {
    int i;
    int n;
    i = 0;
    while (tok[128 + i]) {
        if (name_eq(tok + 128 + i, name)) return 1;
        i = i + 16;
    }
    if (name[0] - 115) ; else {
        if (name[1] - 116) ; else {
            if (name[2] - 114) ; else {
                n = 3;
                if (name[n] >= 48) {
                    if (name[n] <= 57) {
                        while (name[n]) {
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
    while (tok[n]) {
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
    if (g_tok - T_PUNCT) ; else {
        if (g_ch - 42) ; else {
            ty = ty | 2;
            next_tok();
            if (g_tok - T_PUNCT) ; else {
                if (g_ch - 42) ; else fatal_syn();
            }
        }
    }
    g_dty = ty;
    return ty;
}

int add_var(char *name) {
    int idx;
    int n;
    if (g_vc - 64) ; else return -1;
    if (!(find_name(name) & 32768)) return -1;
    if (g_dg) {
        if (check_name(name)) return -1;
    }
    idx = g_vc;
    n = 0;
    while (name[n]) {
        if (n - 15) ; else return -1;
        var_names[idx * 16 + n] = name[n];
        n = n + 1;
    }
    var_names[idx * 16 + n] = 0;
    var_offs[idx] = g_do;
    var_ty[idx] = g_dty;
    var_ty[64 + idx] = g_dg;
    g_vc = g_vc + 1;
    if (g_dg) g_gc = g_gc + 1;
    return idx;
}

void emit_call(int nargs) {
    int n;
    if (!g_near) outz(" jsl _");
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

void emit_cmp(int op) {
    outz(semit + 13);
    outz(" stx _tmp_rhs & $ffff\n");
    outz(" sec\n");
    outz(" sbc _tmp_rhs & $ffff\n");
    g_em_l1 = new_label();
    g_em_l2 = new_label();
    if (op - OP_GE) {
        if (op - 60) if (op - OP_LE) if (op - 62) if (op - OP_EQ) if (op - OP_NE) fatal_syn(); else {
            emit_num(" beq Lc", g_em_l1, 0);
        } else {
            emit_num(" bne Lc", g_em_l1, 0);
        } else {
            emit_num(" bpl Lc", g_em_l1, 0);
        } else {
            emit_num(" bmi Lc", g_em_l1, 0);
        } else {
            emit_num(" bmi Lc", g_em_l1, 0);
            emit_num(" beq Lc", g_em_l1, 0);
        }
        outz(semit + 19);
        emit_jmp(g_em_l2);
        emit_lab(g_em_l1);
        outz(semit + 0);
        emit_lab(g_em_l2);
    } else {
        g_em_l3 = new_label();
        emit_num(" bpl Lc", g_em_l1, 0);
        emit_jmp(g_em_l3);
        emit_lab(g_em_l1);
        emit_num(" beq Lc", g_em_l3, 0);
        outz(semit + 0);
        emit_jmp(g_em_l2);
        emit_lab(g_em_l3);
        outz(semit + 19);
        emit_lab(g_em_l2);
    }
}

void emit_binop(int op) {
    if ((op == 42) || (op == 47) || (op == 37) || (op == OP_SHL) || (op == OP_SHR)) {
        outz(semit + 13);
        if (op - 42) if (op - 47) if (op - 37) if (op - OP_SHL) outz(" jsr _shr16\n"); else outz(" jsr _shl16\n"); else {
            outz(" jsr _divmod16s\n");
            outz(" lda _tmp_rem & $ffff\n");
        } else outz(" jsr _divmod16s\n"); else outz(" jsr _mul16\n");
    } else if ((op == 60) || (op == 62) || ((op >= 256) && (op <= 259))) {
        emit_cmp(op);
    } else {
        outz(semit + 13);
        outz(" stx _tmp_rhs & $ffff\n");
        if (op - 43) if (op - 45) if (op - 38) if (op - 124) if (op - 94) {
            fatal_syn();
        } else {
            outz(" eor _tmp_rhs & $ffff\n");
        } else {
            outz(" ora _tmp_rhs & $ffff\n");
        } else {
            outz(" and _tmp_rhs & $ffff\n");
        } else {
            outz(" sec\n");
            outz(" sbc _tmp_rhs & $ffff\n");
            outz(" eor #$FFFF\n");
            outz(" inc a\n");
        } else {
            outz(" clc\n");
            outz(" adc _tmp_rhs & $ffff\n");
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
        if (op - OP_AND) if (op - OP_OR) {
            outz(s2);
            parse_expr(pr + 1);
            rt = g_et;
            if ((lt & 6) - 2) {
                if (op - 43) ; else {
                    if ((rt & 6) - 2) ; else fatal_syn();
                }
                emit_binop(op);
                g_et = TY_INT;
            } else {
                if (op - 43) if (op - 45) {
                    emit_binop(op);
                    g_et = TY_INT;
                } else {
                    if ((rt & 6) - 2) {
                        if (!(lt & 1)) outz(" asl a\n");
                        emit_binop(op);
                        g_et = lt;
                    } else {
                        emit_binop(op);
                        g_et = TY_INT;
                    }
                } else {
                    if ((rt & 6) - 2) ; else fatal_syn();
                    if (!(lt & 1)) outz(" asl a\n");
                    emit_binop(op);
                    g_et = lt;
                }
            }
        } else {
            lf = new_label();
            le = new_label();
            emit_jtrue(lf);
            parse_expr(pr + 1);
            emit_jtrue(lf);
            outz(semit + 0);
            emit_jmp(le);
            emit_lab(lf);
            outz(semit + 19);
            emit_lab(le);
            g_et = TY_INT;
        } else {
            lf = new_label();
            le = new_label();
            emit_jfalse(lf);
            parse_expr(pr + 1);
            emit_jfalse(lf);
            outz(semit + 19);
            emit_jmp(le);
            emit_lab(lf);
            outz(semit + 0);
            emit_lab(le);
            g_et = TY_INT;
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
    if (g_tok - T_PUNCT) {
        parse_primary();
    } else {
        if (g_ch - 45) if (g_ch - 33) if (g_ch - 42) if (g_ch - 38) {
            parse_primary();
        } else {
            next_tok();
            if ((g_tok - T_IDENT)) fatal_syn();
            idx = find_name(tok);
            if ((idx & 32768)) fatal_syn();
            ty = var_ty[idx];
            next_tok();
            if (g_tok - T_PUNCT) ; else {
                if (g_ch - 91) ; else {
                    parse_sub(idx, 0);
                    g_et = (g_dty | 2);
                    return 0;
                }
            }
            if ((ty & 6) - 4) g_et = ty | 2; else g_et = (ty & 1) | 2;
            emit_loc(idx, 3);
        } else {
            next_tok();
            parse_unary();
            ty = g_et;
            if (((ty & 6) - 2)) fatal_syn();
            emit_ind(ty & 1, 1, 0);
            g_et = ty & 1;
        } else {
            next_tok();
            parse_unary();
            l1 = new_label();
            l2 = new_label();
            outz(" cmp #$0000\n");
            emit_num(" bne Lc", l1, 0);
            outz(semit + 19);
            emit_jmp(l2);
            emit_lab(l1);
            outz(semit + 0);
            emit_lab(l2);
            g_et = TY_INT;
        } else {
            next_tok();
            parse_unary();
            outz(" eor #$FFFF\n");
            outz(" inc a\n");
            g_et = TY_INT;
        }
    }
    return 0;
}

int parse_sub(int idx, int load) {
    int ty;
    int gl;
    ty = var_ty[idx];
    if (((ty & 6) - 4)) {
        if (((ty & 6) - 2)) fatal_syn();
    }
    if ((ty & 6) - 4) {
        gl = 1;
        emit_loc(idx, 0);
    } else {
        gl = var_ty[64 + idx];
        emit_loc(idx, 2);
    }
    outz(s2);
    next_tok();
    parse_expr(1);
    if (!(ty & 1)) outz(" asl a\n");
    outz(" sta _tmp_rhs & $ffff\n");
    outz(semit + 13);
    outz(" txa\n");
    outz(" clc\n");
    outz(" adc _tmp_rhs & $ffff\n");
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 93)) fatal_syn();
    next_tok();
    g_dty = ty & 1;
    g_dg = gl;
    if (load) {
        g_et = ty & 1;
        emit_ind(ty & 1, gl, 0);
    } else {
        g_et = (ty & 1) | 2;
    }
    return 0;
}

int pool_str(void) {
    g_cm_run = -1;
    g_em_l1 = 0;
    while ((g_em_l1 - g_rd_n) && (g_cm_run & 32768)) {
        g_em_l2 = var_offs[64 + g_em_l1] + 1;
        g_lx_run = 0;
        g_c = 1;
        while (g_c) {
            g_em_l3 = inbuf[g_em_l2];
            g_em_l2 = g_em_l2 + 1;
            if (g_em_l3 - 34) {
                if (g_em_l3 - 92) ; else {
                    g_em_l3 = inbuf[g_em_l2];
                    g_em_l2 = g_em_l2 + 1;
                    g_em_l3 = esc_ch(g_em_l3);
                }
                if (!(g_lx_run - g_num)) g_c = 0;
                else if ((g_em_l3 - tok[g_lx_run])) g_c = 0;
                g_lx_run = g_lx_run + 1;
            } else {
                if (g_lx_run - g_num) ; else g_cm_run = g_em_l1;
                g_c = 0;
            }
        }
        g_em_l1 = g_em_l1 + 1;
    }
    if ((g_cm_run & 32768)) {
        g_cm_run = g_rd_n;
        if (g_cm_run - POOL_CAP) ; else fatal_syn();
        var_offs[64 + g_cm_run] = g_tpos;
        g_rd_n = g_cm_run + 1;
        outz(segd);
        outz("_str");
        put_dec(g_cm_run);
        outz(":\n .byte ");
        g_lx_run = 0;
        while (g_lx_run - g_num) {
            g_em_l3 = tok[g_lx_run] & 255;
            put_dec(g_em_l3);
            g_lx_run = g_lx_run + 1;
            if (g_lx_run - g_num) outz(",");
        }
        if (g_num) outz(",");
        outz("0\n");
        outz(segc);
    }
    if (g_dg) {
        outz(" lda #(_str");
        put_dec(g_cm_run);
        outz(" & $ffff)\n");
    }
    return g_cm_run;
}

int parse_primary(void) {
    int n;
    int idx;
    int run;
    int namepos;
    int afterpos;
    if (g_tok - T_STRING) if ((g_tok == T_NUM) || (g_tok == T_CHARLIT)) {
        emit_num(" lda #$", g_num, 1);
        next_tok();
        g_et = TY_INT;
    } else if (g_tok - T_PUNCT) if (g_tok - T_IDENT) {
        fatal_syn();
    } else {
        namepos = g_tpos;
        idx = find_name(tok);
        next_tok();
        if (g_tok - T_PUNCT) ; else {
            if (g_ch - 91) ; else {
                if ((idx & 32768)) fatal_syn();
                parse_sub(idx, 1);
                return 0;
            }
        }
        if (g_tok - T_PUNCT) {
            if (!(idx & 32768)) emit_loc(idx, 0);
            else fatal_syn();
        } else {
            if (g_ch - 40) {
                if (!(idx & 32768)) emit_loc(idx, 0);
                else fatal_syn();
            } else {
                next_tok();
                n = 0;
                run = 1;
                while (run) {
                    if (g_tok - T_PUNCT) ; else {
                        if (g_ch - 41) ; else {
                            next_tok();
                            run = 0;
                        }
                    }
                    if (run) {
                        parse_expr(1);
                        outz(s2);
                        n = n + 1;
                        if ((g_tok - T_PUNCT)) fatal_syn();
                        if (g_ch - 44) if (g_ch - 41) fatal_syn(); else {
                            next_tok();
                            run = 0;
                        } else next_tok();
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
            }
        }
    } else {
        if (g_ch - 40) {
            fatal_syn();
        } else {
            next_tok();
            parse_expr(1);
            if ((g_tok - T_PUNCT)) fatal_syn();
            if ((g_ch - 41)) fatal_syn();
            next_tok();
        }
    } else {
        g_dg = 1;
        pool_str();
        next_tok();
        g_et = TY_PCHAR;
    }
    return 0;
}

int parse_asgn(int term) {
    int idx;
    int ty;
    int gl;
    if (g_tok - T_PUNCT) {
        if ((g_tok - T_IDENT)) fatal_syn();
        idx = find_name(tok);
        if ((idx & 32768)) fatal_syn();
        next_tok();
        if (g_tok - T_PUNCT) {
            if ((var_ty[idx] & 6) - 4) ; else fatal_syn();
            ty = -1;
            gl = 0;
        } else {
            if (g_ch - 91) {
                if ((var_ty[idx] & 6) - 4) ; else fatal_syn();
                ty = -1;
                gl = 0;
            } else {
                parse_sub(idx, 0);
                ty = g_dty;
                gl = g_dg;
                outz(s2);
            }
        }
    } else {
        if ((g_ch - 42)) fatal_syn();
        next_tok();
        if ((g_tok - T_IDENT)) fatal_syn();
        idx = find_name(tok);
        if ((idx & 32768)) fatal_syn();
        ty = var_ty[idx];
        if (((ty & 6) - 2)) fatal_syn();
        next_tok();
        if (g_tok - T_PUNCT) ; else {
            if (g_ch - 91) ; else fatal_syn();
        }
        emit_loc(idx, 0);
        ty = ty & 1;
        gl = 1;
        outz(s2);
    }
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 61)) fatal_syn();
    next_tok();
    parse_expr(1);
    if ((ty & 32768)) emit_loc(idx, 1);
    else emit_ind(ty, gl, 1);
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - term)) fatal_syn();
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
    if (g_tok - T_IDENT) if (g_tok - T_PUNCT) ; else {
        if (g_ch - 42) ; else {
            next_tok();
            if (g_tok - T_IDENT) ; else {
                next_tok();
                if (g_tok - T_PUNCT) ; else {
                    if (g_ch - 61) ; else result = 1;
                }
            }
        }
    } else {
        next_tok();
        if (g_tok - T_PUNCT) ; else {
            if (g_ch - 61) if (g_ch - 91) ; else {
                next_tok();
                depth = 1;
                run = 1;
                while (run) {
                    if (!g_tok) run = 0;
                    else if (g_tok - T_PUNCT) next_tok(); else {
                        if (g_ch - 91) if (g_ch - 93) next_tok(); else {
                            depth = depth - 1;
                            next_tok();
                            if (!depth) {
                                if (g_tok - T_PUNCT) ; else {
                                    if (g_ch - 61) ; else result = 1;
                                }
                                run = 0;
                            }
                        } else {
                            depth = depth + 1;
                            next_tok();
                        }
                    }
                }
            } else result = 1;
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
    if ((g_tok - T_IDENT)) fatal_syn();
    set_name();
    next_tok();
    if (g_tok - T_PUNCT) ; else {
        if (g_ch - 42) ; else {
            if ((ty & 6) - 2) ; else fatal_syn();
            ty = ty | 2;
            next_tok();
        }
    }
    count = 0;
    if (g_tok - T_PUNCT) ; else {
        if (g_ch - 91) ; else {
            if (!mode) {
                if ((ty & 6) - 2) ; else fatal_syn();
                next_tok();
                if ((g_tok - T_NUM)) fatal_syn();
                count = g_num;
                if (!count) fatal_syn();
                next_tok();
                if ((g_tok - T_PUNCT)) fatal_syn();
                if ((g_ch - 93)) fatal_syn();
                next_tok();
                ty = ty | 4;
            } else {
                next_tok();
                if (g_tok - T_NUM) ; else next_tok();
                if ((g_tok - T_PUNCT)) fatal_syn();
                if ((g_ch - 93)) fatal_syn();
                next_tok();
                ty = (ty & 1) | 2;
            }
        }
    }
    g_dty = ty;
    if ((ty & 6) - 4) {
        g_do = 2;
        if (ty - TY_CHAR) ; else g_do = 1;
    } else {
        g_do = count;
    }
    return ty;
}

int init_expr(int min) {
    int val;
    val = 0;
    if ((g_tok == T_NUM) || (g_tok == T_CHARLIT)) {
        val = g_num;
        next_tok();
    } else if (g_tok - T_PUNCT) fatal_syn(); else {
        if (g_ch - 40) if (g_ch - 45) if (g_ch - 43) fatal_syn(); else {
            next_tok();
            val = init_expr(11);
        } else {
            next_tok();
            val = 0 - init_expr(11);
        } else {
            next_tok();
            val = init_expr(1);
            if ((g_tok - T_PUNCT)) fatal_syn();
            if ((g_ch - 41)) fatal_syn();
            next_tok();
        }
    }
    while (prec_of() >= min) {
        if (g_ch - 42) if (g_ch - 43) if (g_ch - 45) fatal_syn(); else {
            next_tok();
            val = val - init_expr(10);
        } else {
            next_tok();
            val = val + init_expr(10);
        } else {
            next_tok();
            val = val * init_expr(11);
        }
    }
    return val;
}

void emit_global_val(void) {
    if ((g_ai_ty == TY_CHAR) || (g_ai_ty == TY_ACHAR)) {
        emit_num(" .byte ", g_io_n & 255, 0);
    } else {
        emit_num(" .word ", g_io_n, 0);
    }
}

void emit_local_store(void) {
    g_dty = g_ai_ty;
    g_em_l1 = var_offs[g_ai_idx];
    if (g_dty - TY_AINT) g_em_l1 = g_em_l1 + g_ai_pos; else g_em_l1 = g_em_l1 + g_ai_pos + g_ai_pos;
    if (g_dg) {
        emit_num(" lda #$", g_io_n, 1);
    }
    outz(s2);
    emit_num(" lda #$", g_em_l1, 1);
    outz(semit + 70);
    outz(s5);
    outz(semit + 32);
    if (g_dty - TY_ACHAR) outz(semit + 54); else {
        outz(semit + 81);
        outz(semit + 54);
        outz(" rep #$30\n");
    }
}

int parse_array_init(void) {
    g_ai_pos = 0;
    if (g_tok - T_STRING) {
        if ((g_tok - T_PUNCT)) fatal_syn();
        if ((g_ch - 123)) fatal_syn();
        next_tok();
        if (g_tok - T_PUNCT) ; else {
            if (g_ch - 125) ; else fatal_syn();
        }
        g_ai_run = 1;
        while (g_ai_run) {
            if (g_ai_pos - g_ai_count) ; else fatal_syn();
            if (g_ai_gl) {
                g_io_n = init_expr(1);
                emit_global_val();
            } else {
                parse_expr(1);
                g_dg = 0;
                emit_local_store();
            }
            g_ai_pos = g_ai_pos + 1;
            if ((g_tok - T_PUNCT)) fatal_syn();
            if (g_ch - 125) if (g_ch - 44) fatal_syn(); else {
                next_tok();
                if (g_tok - T_PUNCT) ; else {
                    if (g_ch - 125) ; else g_ai_run = 0;
                }
            } else g_ai_run = 0;
        }
        next_tok();
    } else {
        if ((g_ai_ty - TY_ACHAR)) fatal_syn();
        if (g_num > g_ai_count) fatal_syn();
        while (g_ai_pos - g_num) {
            g_io_n = tok[g_ai_pos] & 255;
            if (g_ai_gl) emit_global_val();
            else {
                g_dg = 1;
                emit_local_store();
            }
            g_ai_pos = g_ai_pos + 1;
        }
        next_tok();
    }
    while (g_ai_pos - g_ai_count) {
        g_io_n = 0;
        if (g_ai_gl) emit_global_val();
        else {
            g_dg = 1;
            emit_local_store();
        }
        g_ai_pos = g_ai_pos + 1;
    }
    if (g_ai_gl) {
        if (g_ai_ty - TY_ACHAR) ; else {
            if ((g_ai_count & 1)) {
                g_io_n = 0;
                emit_global_val();
            }
        }
    }
    return 0;
}

int parse_decl(void) {
    int ty;
    int idx;
    int size;
    int old;
    int extra;
    ty = decl_prefix(0);
    g_ai_count = g_do;
    size = g_ai_count;
    if ((ty & 6) - 4) ; else {
        if (!(ty & 1)) size = g_ai_count * 2;
        else size = (g_ai_count + 1) & 65534;
    }
    old = g_frame;
    if (old + size > FRAME_CAP) fatal_syn();
    g_frame = old + size;
    extra = 0;
    if (old >= 16) extra = size;
    else if (g_frame > 16) extra = g_frame - 16;
    g_dg = 0;
    g_do = 0 - g_frame;
    idx = add_var(pname);
    if ((idx & 32768)) fatal_syn();
    if (extra) {
        outz(" sec\n");
        emit_num(" sbc #$", extra, 1);
        outz(" tcs\n");
    }
    if (g_tok - T_PUNCT) ; else {
        if (g_ch - 61) ; else {
            next_tok();
            if ((ty & 6) - 4) {
                parse_expr(1);
                emit_loc(idx, 1);
            } else {
                g_ai_idx = idx;
                g_ai_ty = ty;
                g_ai_gl = 0;
                parse_array_init();
            }
        }
    }
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 59)) fatal_syn();
    next_tok();
    return idx;
}

int parse_cond(int kind) {
    int le;
    int lz;
    int lt;
    next_tok();
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 40)) fatal_syn();
    next_tok();
    if (kind) {
        lt = new_label();
        le = new_label();
        emit_lab(lt);
    }
    parse_expr(1);
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 41)) fatal_syn();
    next_tok();
    if (kind) {
        emit_jfalse(le);
        parse_stmt();
        emit_jmp(lt);
        emit_lab(le);
        return 0;
    }
    lz = new_label();
    le = new_label();
    emit_jfalse(lz);
    parse_stmt();
    if (g_tok - T_IDENT) ; else {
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

int parse_for(void) {
    int lt;
    int le;
    int sp;
    int bp;
    int ap;
    int depth;
    next_tok();
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 40)) fatal_syn();
    next_tok();
    parse_asgn(59);
    lt = new_label();
    le = new_label();
    emit_lab(lt);
    parse_expr(1);
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 59)) fatal_syn();
    next_tok();
    emit_jfalse(le);
    sp = g_tpos;
    bp = 0;
    depth = 0;
    while (!bp) {
        if (!g_tok) fatal_syn();
        if (g_tok - T_PUNCT) ; else {
            if (g_ch - 40) if (g_ch - 41) ; else {
                if (!depth) bp = g_pos;
                else depth = depth - 1;
            } else depth = depth + 1;
        }
        if (!bp) next_tok();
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
    if (g_tok - T_PUNCT) ; else {
        if (g_ch - 123) ; else {
            parse_block();
            return 0;
        }
        if (g_ch - 59) ; else {
            next_tok();
            return 0;
        }
        if ((g_ch - 42)) {
            if ((g_ch - 38)) fatal_syn();
        }
    }
    if (g_tok - T_IDENT) ; else {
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
            if (g_fnret - TY_CHAR) ; else outz(" and #$00FF\n");
            outz(s5);
            outz(" lda _fp & $ffff\n");
            outz(" tcs\n");
            outz(semit + 32);
            outz(" sta _fp & $ffff\n");
            outz(" txa\n");
            if (!g_near) outz(" rtl\n");
            else outz(" rts\n");
            if ((g_tok - T_PUNCT)) fatal_syn();
            if ((g_ch - 59)) fatal_syn();
            next_tok();
            return 0;
        }
        if (tok_is("if")) {
            parse_cond(0);
            return 0;
        }
        if (tok_is("while")) {
            parse_cond(1);
            return 0;
        }
        if (tok_is("for")) {
            parse_for();
            return 0;
        }
    }
    if (is_assign()) {
        parse_asgn(59);
        return 0;
    }
    if ((g_tok - T_IDENT)) {
        if ((g_tok - T_PUNCT)) fatal_syn();
    }
    parse_expr(1);
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 59)) fatal_syn();
    next_tok();
    return 0;
}

int parse_block(void) {
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 123)) fatal_syn();
    next_tok();
    while (g_tok) {
        if (g_tok - T_PUNCT) ; else {
            if (g_ch - 125) ; else {
                next_tok();
                return 0;
            }
        }
        parse_stmt();
    }
    fatal_syn();
    return 0;
}

int parse_global(void) {
    g_ai_ty = decl_prefix(0);
    g_ai_count = g_do;
    g_dty = g_ai_ty;
    g_dg = 1;
    g_do = 0;
    g_ai_idx = add_var(pname);
    if ((g_ai_idx & 32768)) fatal_syn();
    g_ai_gl = 1;
    g_dg = -1;
    if (g_tok - T_PUNCT) ; else {
        if (g_ch - 61) ; else {
            g_em_l3 = g_tpos;
            next_tok();
            if (g_ai_ty - TY_PCHAR) {
                g_pos = g_em_l3;
                next_tok();
            } else {
                if (g_tok - T_STRING) {
                    g_pos = g_em_l3;
                    next_tok();
                } else {
                    g_dg = 0;
                    g_dg = pool_str();
                }
            }
        }
    }
    outz(segd);
    outz("_");
    outz(var_names + g_ai_idx * 16);
    outz(":\n");
    if (!(g_dg & 32768)) {
        emit_num(" .word _str", g_dg, 0);
        next_tok();
    } else if (g_tok - T_PUNCT) ; else {
        if (g_ch - 61) {
            if ((g_ai_ty & 6) - 4) {
                g_io_n = 0;
                emit_global_val();
            } else {
                g_em_l1 = g_ai_count;
                if (!(g_ai_ty & 1)) g_em_l1 = g_ai_count * 2;
                else g_em_l1 = (g_ai_count + 1) & 65534;
                emit_num(" .res ", g_em_l1, 0);
            }
        } else {
            next_tok();
            if ((g_ai_ty & 6) - 4) if ((g_ai_ty & 6) - 2) {
                g_io_n = init_expr(1);
                emit_global_val();
            } else {
                if (g_tok - T_PUNCT) {
                    g_io_n = init_expr(1);
                    emit_global_val();
                } else {
                    if (g_ch - 38) {
                        g_io_n = init_expr(1);
                        emit_global_val();
                    } else {
                        next_tok();
                        if ((g_tok - T_IDENT)) fatal_syn();
                        g_em_l2 = find_name(tok);
                        if ((g_em_l2 & 32768)) fatal_syn();
                        if (!var_ty[64 + g_em_l2]) fatal_syn();
                        outz(" .word _");
                        outz(var_names + g_em_l2 * 16);
                        outz(s0);
                        next_tok();
                    }
                }
            } else parse_array_init();
        }
    }
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 59)) fatal_syn();
    next_tok();
    outz(segc);
    return g_ai_idx;
}

void parse_func(void) {
    int i;
    int np;
    int slot;
    int run;
    g_fnret = parse_type();
    if ((g_tok - T_IDENT)) fatal_syn();
    set_name();
    if (check_name(pname)) fatal_syn();
    next_tok();
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 40)) fatal_syn();
    next_tok();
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
    g_vc = g_gc;
    g_frame = 0;
    np = 0;
    run = 1;
    if (g_tok - T_IDENT) ; else {
        if (tok_is("void")) next_tok();
        else {
            while (run) {
                if (np - 8) ; else fatal_syn();
                decl_prefix(1);
                g_dg = 0;
                g_do = 0;
                if ((add_var(pname) & 32768)) fatal_syn();
                np = np + 1;
                if ((g_tok - T_PUNCT)) fatal_syn();
                if (g_ch - 41) {
                    if ((g_ch - 44)) fatal_syn();
                    next_tok();
                } else run = 0;
            }
        }
    }
    if ((g_tok - T_PUNCT)) fatal_syn();
    if ((g_ch - 41)) fatal_syn();
    next_tok();
    i = 0;
    while (i - np) {
        slot = g_gc + i;
        if (!g_near) var_offs[slot] = 6 + 2 * (np - 1 - i);
        else var_offs[slot] = 5 + 2 * (np - 1 - i);
        i = i + 1;
    }
    parse_block();
    outz(" lda _fp & $ffff\n");
    outz(" tcs\n");
    outz(semit + 32);
    outz(" sta _fp & $ffff\n");
    outz(semit + 0);
    if (!g_near) outz(" rtl\n");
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
    g_io_t = 1;
    i = 1;
    while (i - ac) {
        s = av[i];
        result = 0;
        if (s[0] - 45) ; else {
            if (s[1] - 110) ; else {
                if (!s[2]) result = 1;
            }
        }
        if (result) g_near = 1;
        else {
            g_io_t = 2;
            outz("usage: cc816c [-n]\n");
            outz("  < in.c > out.s\n");
            _sexit(1);
        }
        i = i + 1;
    }
    if (rd_all()) {
        g_io_t = 2;
        outz("cc816c: i/o error\n");
        _sexit(1);
    }
    g_rd_n = 0;
    g_pos = 0;
    outz(" .setcpu ");
    outz(quot);
    outz("65816");
    outz(quot);
    outz(s0);
    outz(" .p816\n");
    outz(" .smart  on\n\n");
    outz(segc);
    if (!g_near) outz(" .farcalls\n");
    next_tok();
    while (g_tok) {
        sp = g_tpos;
        next_tok();
        run = 1;
        while (run) {
            if (g_tok - T_PUNCT) run = 0; else {
                if (g_ch - 42) run = 0; else next_tok();
            }
        }
        result = 0;
        if (g_tok - T_IDENT) ; else {
            next_tok();
            if (g_tok - T_PUNCT) ; else {
                if (g_ch - 40) ; else result = 1;
            }
        }
        g_pos = sp;
        next_tok();
        if (result) parse_func();
        else parse_global();
    }
    outz(h1_0);
    outz(h2_0);
    if (g_useptr) outz(hp_0);
    return 0;
}
