/* t05struct.c — D153 Step A+B: struct definitions, globals, member rvalues
 * Step A: struct keyword, member parsing, offset/sizeof, TY_STRUCT,
 *         struct global variable emission (.res N in DATA).
 * Step B: member access (.) for rvalues — s.member reads.
 *         Only global structs and 16-bit members supported.
 * Steps C/D/E/F: lvalue member access, ->, locals/params, typedef.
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
    return p.x + p.y;
}
