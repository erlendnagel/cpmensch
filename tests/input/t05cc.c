// Phase 3 step 6a sample: constant expression, folded by cc816 stage 1a.
// 6*9 - 8/4 - (2+2) = 54 - 2 - 4 = 48; crt0 exits with main's return value.
int main(void) {
    return 6*9 - 8/4 - (2+2);
}
