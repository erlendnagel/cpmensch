/* t05struct.c — D153 Step A+B+C+D+E: structs and member access
 * Step A: struct keyword, member parsing, offset/sizeof, TY_STRUCT,
 *         struct global variable emission (.res N in DATA).
 * Step B: member access (.) for rvalues — s.member reads.
 * Step C: member access (.) for lvalues — s.member = x writes.
 * Step D: pointer-to-struct member access (->) — p->member read/write,
 *         TY_PSTRUCT declarations (global/local/param), &struct_var,
 *         pointer-to-struct members. 16-bit members only.
 * Step E1: local struct declarations and frame-relative member access.
 * Step E2: by-value struct params and calls, including mixed scalar args.
 * Step F: typedef.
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

int main(void) {
    struct point *lp;
    struct rect *lr;
    struct point local;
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
    return p.x + p.y + r.width + r.height + n.value + local.x + local.y
         + pp->x + pp->y + lp->x + lp->y + lr->width + sum2(pp)
         + sum_point(p) + sum_point(local) + sum_rect(r)
         + mix_point(2, local, 3) + local.x;
}
