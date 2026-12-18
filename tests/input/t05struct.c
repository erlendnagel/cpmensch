/* t05struct.c — D153 Step A+B+C: struct definitions, globals, member rvalues
 * Step A: struct keyword, member parsing, offset/sizeof, TY_STRUCT,
 *         struct global variable emission (.res N in DATA).
 * Step B: member access (.) for rvalues — s.member reads.
 * Step C: member access (.) for lvalues — s.member = x writes.
 *         Only global structs and 16-bit members supported.
 * Steps D/E/F: ->, locals/params, typedef.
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

struct Point p;
struct Rect r;

int main(void) {
    p.x = 5;
    p.y = 7;
    r.width = 100;
    r.height = 50;
    return p.x + p.y + r.width + r.height;
}
