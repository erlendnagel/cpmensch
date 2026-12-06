#define N 4
#ifdef N
        LDA #$0N
#else
        LDA #$00
#endif
#include "/tmp/h"
        NOP
