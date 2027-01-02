#ifndef CPM_HOST_CC816_PROTOS_H
#define CPM_HOST_CC816_PROTOS_H

void outz(char *s);
void errz(char *s);
void fatal_syn(void);
void put_hex(int v);
void put_dec(int v);
int is_idst(int c);
int is_idch(int c);
void lex_op(int c);
int skip_cmt(void);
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
void emit_head(void);
void emit_fn(void);
void emit_cmp(int op);
void emit_binop(int op);
int parse_expr(int min);
int parse_unary(void);
int parse_sub(int idx, int load);
int parse_primary(void);
int parse_asgn(int term);
int is_assign(void);
int decl_prefix(int mode);
int parse_decl(void);
int parse_if(void);
int parse_while(void);
int parse_for(void);
int parse_stmt(void);
int parse_block(void);
int emit_ptr(void);
void emit_help1(void);
void emit_help2(void);
int parse_global(void);
void parse_func(void);
int main(int ac, char **av);

#endif
