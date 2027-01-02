#ifndef CPM_HOST_CC816_PROTOS_H
#define CPM_HOST_CC816_PROTOS_H

void outz(char *s);
void fatal_syn(void);
void put_hex(int v);
void put_dec(int v);
void emit_num(char *s, int v, int hx);
void lex_op(int c);
int skip_cmt(void);
int esc_ch(int c);
void lex_lit(void);
void next_tok(void);
int tok_is(char *s);
int rd_all(void);
int prec_of(void);
int new_label(void);
void emit_lab(int id);
void emit_jmp(int id);
void emit_jfalse(int id);
void emit_jtrue(int id);
int emit_loc(int idx, int mode);
void emit_ind(int ty, int gl, int store);
int name_eq(char *a, char *b);
int find_name(char *name);
int check_name(char *name);
void set_name(void);
int parse_type(void);
int add_var(char *name);
void emit_call(int nargs);
void emit_cmp(int op);
void emit_binop(int op);
int parse_expr(int min);
int parse_unary(void);
int parse_sub(int idx, int load);
int pool_str(void);
int parse_primary(void);
int parse_asgn(int term);
int is_assign(void);
int decl_prefix(int mode);
int init_expr(int min);
void emit_global_val(void);
void emit_local_store(void);
int parse_array_init(void);
int parse_decl(void);
int parse_cond(int kind);
int parse_for(void);
int parse_stmt(void);
int parse_block(void);
int parse_global(void);
void parse_func(void);
int main(int ac, char **av);

#endif
