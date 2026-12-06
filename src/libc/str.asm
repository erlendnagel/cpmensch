; libc/str.asm - String handling library for cpmensch
; Compatible with asm816 assembler and ld816 linker (.o65 object format).
; Assumes 16-bit A/X/Y on entry unless temporarily switched using SEP #$20.
; All string functions operate on bank-0 / DBR-relative 16-bit pointers.

        .setcpu "65816"
        .p816
        .smart  on

        .segment "CODE"

        .global strlen
        .global strcpy
        .global strncpy
        .global strcat
        .global strcmp
        .global strncmp
        .global strchr
        .global strrchr

; -------------------------------------------------------------------
; strlen: Computes the length of a null-terminated string.
; Inputs:  X = str pointer (16-bit DBR offset)
; Outputs: A = length (excluding null byte)
; -------------------------------------------------------------------
strlen:
        phx
        phy
        ldy #0
@loop:
        sep #$20
        lda $0000,x
        rep #$30
        beq @done
        inx
        iny
        bra @loop
@done:
        tya
        ply
        plx
        rts

; -------------------------------------------------------------------
; strcpy: Copies null-terminated string src to dst.
; Inputs:  X = dst pointer, Y = src pointer
; Outputs: A = dst pointer (original X)
; -------------------------------------------------------------------
strcpy:
        phx
        phy
        phx                     ; save dst on stack for return value
@loop:
        sep #$20
        lda $0000,y
        sta $0000,x
        rep #$30
        beq @done
        inx
        iny
        bra @loop
@done:
        pla                     ; A = original dst ptr
        ply
        plx
        rts

; -------------------------------------------------------------------
; strncpy: Copies up to count bytes from src to dst, padding with nulls.
; Inputs:  X = dst pointer, Y = src pointer, A = count
; Outputs: A = dst pointer (original X)
; -------------------------------------------------------------------
strncpy:
        phx
        phy
        pha                     ; push count on stack
        phx                     ; push original dst on stack
        lda $03,s               ; load count
        beq @finish             ; count == 0, return immediately
@copy_loop:
        sep #$20
        lda $0000,y
        sta $0000,x
        rep #$30
        beq @pad_start
        inx
        iny
        dec $03,s
        bne @copy_loop
        bra @finish
@pad_start:
        inx
        dec $03,s
        beq @finish
@pad_loop:
        sep #$20
        lda #0
        sta $0000,x
        rep #$30
        inx
        dec $03,s
        bne @pad_loop
@finish:
        pla                     ; A = original dst
        pla                     ; discard count cell
        ply
        plx
        rts

; -------------------------------------------------------------------
; strcat: Appends null-terminated string src to dst.
; Inputs:  X = dst pointer, Y = src pointer
; Outputs: A = dst pointer (original X)
; -------------------------------------------------------------------
strcat:
        phx
        phy
        phx                     ; push original dst on stack
@find_end:
        sep #$20
        lda $0000,x
        rep #$30
        beq @copy_loop
        inx
        bra @find_end
@copy_loop:
        sep #$20
        lda $0000,y
        sta $0000,x
        rep #$30
        beq @done
        inx
        iny
        bra @copy_loop
@done:
        pla                     ; A = original dst
        ply
        plx
        rts

; -------------------------------------------------------------------
; strcmp: Compares two null-terminated strings s1 and s2.
; Inputs:  X = s1 pointer, Y = s2 pointer
; Outputs: A = 0 if s1 == s2
;          A = positive (difference) if s1 > s2
;          A = negative ($FFFF mask) if s1 < s2
; -------------------------------------------------------------------
strcmp:
        phx
        phy
@loop:
        sep #$20
        lda $0000,x
        cmp $0000,y
        bne @diff
        cmp #0
        rep #$30
        beq @equal
        inx
        iny
        bra @loop
@equal:
        lda #0
        bra @done
@diff:
        bcc @less
        rep #$30
        and #$00FF
        sec
        sbc #0                  ; keep positive byte diff in A
        sep #$20
        lda $0000,y
        and #$00FF
        sta str_tmp & $ffff
        rep #$30
        lda $0000,x
        and #$00FF
        sec
        sbc str_tmp & $ffff
        bra @done
@less:
        rep #$30
        lda #$FFFF              ; -1 for s1 < s2
@done:
        ply
        plx
        rts

; -------------------------------------------------------------------
; strncmp: Compares up to count bytes of strings s1 and s2.
; Inputs:  X = s1 pointer, Y = s2 pointer, A = count
; Outputs: A = 0 if equal, non-zero if different
; -------------------------------------------------------------------
strncmp:
        phx
        phy
        pha                     ; push count on stack
        lda $01,s
        beq @match
@loop:
        sep #$20
        lda $0000,x
        cmp $0000,y
        bne @diff
        cmp #0
        rep #$30
        beq @match
        inx
        iny
        dec $01,s
        bne @loop
@match:
        rep #$30
        lda #0
        bra @done
@diff:
        bcc @less
        rep #$30
        lda #1
        bra @done
@less:
        rep #$30
        lda #$FFFF
@done:
        pla                     ; discard count
        ply
        plx
        rts

; -------------------------------------------------------------------
; strchr: Locates the first occurrence of character C in string s.
; Inputs:  X = s pointer, A = character C (low byte)
; Outputs: A = pointer to byte in s (or 0 if not found)
; -------------------------------------------------------------------
strchr:
        phx
        phy
        and #$00FF
        sta str_tmp & $ffff
@loop:
        sep #$20
        lda $0000,x
        cmp str_tmp & $ffff
        beq @found
        cmp #0
        rep #$30
        beq @not_found
        inx
        bra @loop
@found:
        rep #$30
        txa
        bra @done
@not_found:
        rep #$30
        lda #0
@done:
        ply
        plx
        rts

; -------------------------------------------------------------------
; strrchr: Locates the last occurrence of character C in string s.
; Inputs:  X = s pointer, A = character C (low byte)
; Outputs: A = pointer to last match in s (or 0 if not found)
; -------------------------------------------------------------------
strrchr:
        phx
        phy
        and #$00FF
        sta str_tmp & $ffff
        ldy #0                  ; Y stores candidate pointer (0 = none)
@loop:
        sep #$20
        lda $0000,x
        cmp str_tmp & $ffff
        bne @chk_end
        txy                     ; Y = candidate match address
@chk_end:
        cmp #0
        rep #$30
        beq @done
        inx
        bra @loop
@done:
        tya                     ; A = last matched address (or 0)
        ply
        plx
        rts

        .segment "DATA"
str_tmp: .word 0
