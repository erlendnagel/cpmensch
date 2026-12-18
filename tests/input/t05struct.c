/* t05struct.c — D153 Step A+B+C+D+E+F: structs, member access, typedef
 * Step A: struct keyword, member parsing, offset/sizeof, TY_STRUCT,
 *         struct global variable emission (.res N in DATA).
 * Step B: member access (.) for rvalues — s.member reads.
 * Step C: member access (.) for lvalues — s.member = x writes.
 * Step D: pointer-to-struct member access (->) — p->member read/write,
 *         TY_PSTRUCT declarations (global/local/param), &struct_var,
 *         pointer-to-struct members. 16-bit members only.
 * Step E1: local struct declarations and frame-relative member access.
 * Step E2: by-value struct params and calls, including mixed scalar args.
 * Step F: file-scope scalar/struct/pointer typedefs and alias chains.
 */

struct point {
    int x;
    int y;
};

struct rect {
    int left;
    int top;
    int width;
    int height;
};

struct node {
    int value;
    struct point *pt;
};

struct point p;
struct rect r;
struct node n;
struct point *pp;

typedef struct point point;
typedef struct point *point_ptr;
typedef int myint;
typedef myint myint2;
typedef int *int_ptr;
typedef struct alias_holder {
    point_ptr ptr;
    myint value;
} alias_holder;

point alias_global;
point_ptr alias_ptr;
myint2 alias_scalar;
int_ptr alias_int_ptr;
alias_holder holder;

int sum2(struct point *q) {
    return q->x + q->y;
}

int sum_point(struct point s);
int sum_rect(struct rect v);
int mix_point(int a, struct point s, int b);

int sum_point(struct point s) {
    return s.x + s.y;
}

int sum_rect(struct rect v) {
    return v.left + v.top + v.width + v.height;
}

int mix_point(int a, struct point s, int b) {
    s.x = s.x + a;
    return s.x + s.y + b;
}

myint2 alias_sum(point s, point_ptr q, myint v);
myint read_ptr(int_ptr q);

myint2 alias_sum(point s, point_ptr q, myint v) {
    return s.x + q->y + v;
}

myint read_ptr(int_ptr q) {
    return *q;
}

int main(void) {
    struct point *lp;
    struct rect *lr;
    struct point local;
    point alias_local;
    point_ptr alias_local_ptr;
    myint2 alias_value;
    int_ptr alias_int_local;
    p.x = 5;
    p.y = 7;
    r.width = 100;
    r.height = 50;
    n.value = 9;
    local.x = 11;
    local.y = 13;
    pp = &p;
    n.pt = pp;
    pp->x = 1;
    pp->y = 2;
    lp = &local;
    lr = &r;
    lr->width = 3;
    lp->x = 17;
    alias_global.x = 4;
    alias_global.y = 6;
    alias_ptr = &alias_global;
    alias_scalar = 3;
    alias_local.x = 8;
    alias_local.y = 10;
    alias_local_ptr = alias_ptr;
    alias_value = 5;
    holder.ptr = alias_ptr;
    holder.value = 7;
    alias_int_ptr = &alias_scalar;
    alias_int_local = alias_int_ptr;
    return p.x + p.y + r.width + r.height + n.value + local.x + local.y
         + pp->x + pp->y + lp->x + lp->y + lr->width + sum2(pp)
         + sum_point(p) + sum_point(local) + sum_rect(r)
         + mix_point(2, local, 3) + local.x
         + alias_sum(alias_global, alias_ptr, alias_scalar)
         + alias_sum(alias_local, alias_local_ptr, alias_value)
         + read_ptr(alias_int_ptr) + read_ptr(alias_int_local) + holder.value;
}
