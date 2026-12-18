/* t05struct.c — D153 Step A+B+C+D: struct definitions, globals, member access
 * Step A: struct keyword, member parsing, offset/sizeof, TY_STRUCT,
 *         struct global variable emission (.res N in DATA).
 * Step B: member access (.) for rvalues — s.member reads.
 * Step C: member access (.) for lvalues — s.member = x writes.
 * Step D: pointer-to-struct member access (->) — p->member read/write,
 *         TY_PSTRUCT declarations (global/local/param), &struct_var,
 *         pointer-to-struct members. 16-bit members only.
 * Steps E/F: struct locals/params by value, typedef.
 */

struct Point {
    int x;
    int y;
};

struct Rect {
    int left;
    int top;
    int width;
    int height;
};

struct Node {
    int value;
    struct Point *pt;
};

struct Point p;
struct Rect r;
struct Node n;
struct Point *pp;

int sum2(struct Point *q) {
    return q->x + q->y;
}

int main(void) {
    struct Point *lp;
    struct Rect *lr;
    p.x = 5;
    p.y = 7;
    r.width = 100;
    r.height = 50;
    n.value = 9;
    pp = &p;
    n.pt = pp;
    pp->x = 1;
    pp->y = 2;
    lp = &p;
    lr = &r;
    lr->width = 3;
    return p.x + p.y + r.width + r.height + n.value
         + pp->x + pp->y + lp->x + lr->width + sum2(pp);
}
