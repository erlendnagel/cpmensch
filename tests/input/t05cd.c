// Phase 3 step 6c sample: functions, parameters, calls (ABI per brief 4/5).
// square(6)=36, square(1)+5=6, add(36,6)=42; crt0 exits with main's return.
int square(int x) {
    return x * x;
}
int add(int a, int b) {
    return a + b;
}
int main(void) {
    int r;
    r = add(square(6), square(1) + 5);
    return r;
}
