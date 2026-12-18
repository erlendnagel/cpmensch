/* t05struct.c — D153 Step A: struct definition + global declaration
 * Exercises: struct keyword, member parsing, offset/sizeof computation,
 * TY_STRUCT type, struct global variable emission (.res N in DATA).
 * Member access (. and ->) comes in Steps B/C/D.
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
    return 0;
}
