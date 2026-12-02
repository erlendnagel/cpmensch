; sh.x65 - CP/Mensch shell, Phase 2 (canvas 28, 10i, 10k)
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con,
; D = task DP page, DBR = image bank.
; v1: prompt = cwd + ">", raw line editor (echo/backspace/CR), builtins
; echo/cd/pwd/exit, external commands via PROC_NEW + PROC_WAIT (PROC_NEW
; applies PATH=/bin itself), /etc/rc.cmd runs once at boot.
;
; Addressing conventions (applets link at $020000 but run at the region
; bank with DBR = bank; also the 65816 has no dp,Y opcode):
;   - image-bank (DATA) cells/buffers: "sym & $ffff" (abs/abs,X/abs,Y,
;     all DBR-off). Indexed image-bank buffers may use ,x or ,y.
;   - DP cells: plain dp or dp,X only ("lda $60,x", "sta $00,x") - never ,y
;   - a 16-bit image-bank pointer is dereferenced by copying it to DP cell
;     PTR, then lda (PTR),y (dpIndY, DBR bank)
;   - byte loops run under sep #$20; 16-bit cell math under rep #$30
        .setcpu "65816"
        .p816
        .smart  on

; COP signatures (canvas 10d)
PROC_NEW   = 0
PROC_WAIT  = 2
PROC_EXIT  = 4
IO_OPEN    = 60
IO_CLOSE   = 62
IO_READ    = 64
IO_WRITE   = 66
IO_CHDIR   = 76
O_RDONLY   = $0001

; shell DP layout (D-relative):
;   $18-$19  PTR: image-bank pointer scratch for (PTR),y
;   $20-$DF  line copy / argv strings / path scratch
;   $E0-$FF  argv pointer table (u16 DP-relative offsets)
PTR      = $18
ARGV_TBL = $E0
LINE_DP  = $20

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase & $ffff      ; absolute bank-0 address of our DP page
        jsr run_rc              ; /etc/rc.cmd once at boot
main_loop:
        jsr print_prompt
        jsr read_line           ; -> linebuf (image bank), NUL-terminated
        jsr exec_line
        bra main_loop

; ---- prompt: cwd path (kernel keeps it at DP $60) + "> " ----
print_prompt:
        sep #$20
        ldx #0
pp_l:   lda $60,x               ; dp,X: D-relative cwd path
        sta pathbuf & $ffff,x   ; abs,X: image bank
        beq pp_d
        inx
        cpx #120
        bne pp_l
pp_d:   lda #'>'
        sta pathbuf & $ffff,x
        inx
        lda #' '
        sta pathbuf & $ffff,x
        inx
        rep #$30
        txa
        sta pathlen & $ffff
        lda #1                  ; fd 1 = stdout
        ldx #(pathbuf & $ffff)
        ldy pathlen & $ffff
        cop #IO_WRITE
        rts

; ---- line editor: read fd 0 byte-wise into linebuf, echo, handle BS/CR ----
read_line:
        sep #$20                ; byte-wise editor
        ldy #0
rl_l:   phy
        lda #0
        ldx #(keybuf & $ffff)
        ldy #1
        cop #IO_READ
        ply
        bcs rl_l                ; error: retry
        lda keybuf & $ffff
        cmp #13
        beq rl_done
        cmp #10
        beq rl_done
        cmp #8
        beq rl_bs
        cmp #127
        beq rl_bs
        cmp #' '
        bcc rl_l                ; drop other control chars
        sta linebuf & $ffff,y
        iny
        bne rl_e
        dey                     ; 256-byte buffer full
rl_e:   lda keybuf & $ffff
        jsr emit1
        bra rl_l
rl_bs:  cpy #0
        beq rl_l
        dey
        lda #8
        jsr emit1
        lda #' '
        jsr emit1
        lda #8
        jsr emit1
        bra rl_l
rl_done:
        lda #0
        sta linebuf & $ffff,y
        lda #13
        jsr emit1
        lda #10
        jsr emit1
        rep #$30
        rts

; emit1: write A (low byte) to fd 1; preserves A/X/Y and M/X flags
emit1:  pha
        phx
        phy
        php
        sep #$20
        sta keybuf & $ffff
        lda #1
        ldx #(keybuf & $ffff)
        ldy #1
        cop #IO_WRITE
        plp
        ply
        plx
        pla
        rts

; ---- exec_line: linebuf -> DP line, tokenize, builtin or PROC_NEW+WAIT ----
exec_line:
        sep #$20
        ldx #0
ex_c:   lda linebuf & $ffff,x
        beq ex_cd
        sta LINE_DP,x           ; dp,X
        inx
        cpx #191
        bne ex_c
ex_cd:  lda #0
        sta LINE_DP,x
        rep #$30
        ; tokenize DP line in place into ARGV_TBL (X = line index)
        lda #LINE_DP
        sta wcur & $ffff
        lda #0
        sta argi & $ffff
        sta cflag & $ffff
        ldx #0
ex_t:   sep #$20
ex_tl:  lda LINE_DP,x
        beq ex_tend
        cmp #' '
        bne ex_tw
        lda #0
        sta LINE_DP,x
        lda cflag & $ffff
        beq ex_tn
        jsr rec_word
        lda #0
        sta cflag & $ffff
        bra ex_tn
ex_tw:  lda cflag & $ffff
        bne ex_tn
        txa                     ; word starts at line index x -> DP offset
        clc
        adc #LINE_DP
        sta wcur & $ffff
        lda #1
        sta cflag & $ffff
ex_tn:  inx
        bra ex_tl
ex_tend: rep #$30
        lda cflag & $ffff
        beq ex_go
        jsr rec_word
ex_go:  lda argi & $ffff
        beq ex_ret               ; empty line
        ; builtins: compare word0 (DP LINE_DP) with name strings (image bank)
        lda #(eq_echo & $ffff)
        jsr streq
        bcs ex_is_echo
        lda #(eq_cd & $ffff)
        jsr streq
        bcs ex_is_cd
        lda #(eq_pwd & $ffff)
        jsr streq
        bcs ex_is_pwd
        lda #(eq_exit & $ffff)
        jsr streq
        bcs ex_is_exit
        ; external: A = name abs bank-0, X = ARGV_TBL, Y = argc
        bra ex_ext
ex_is_echo:
        jsr bi_echo
        bra ex_ret
ex_is_cd:
        jsr bi_cd
        bra ex_ret
ex_is_pwd:
        jsr bi_pwd
        bra ex_ret
ex_is_exit:
        lda #0
        cop #PROC_EXIT
ex_ext:
        lda dpbase & $ffff
        clc
        adc #LINE_DP
        ldx #ARGV_TBL
        ldy argi & $ffff
        cop #PROC_NEW
        bcs ex_enoent
        cop #PROC_WAIT          ; A = pid still
        bra ex_ret
ex_enoent:
        lda #1
        ldx #(errmsg & $ffff)
        ldy #errmsglen
        cop #IO_WRITE
ex_ret:  rts

; rec_word: ARGV_TBL[argi] = wcur; argi++ (preserves A? no - clobbers A;
; preserves X/Y and M/X flags; table cells u16)
rec_word:
        php
        rep #$30
        phx
        phy
        lda argi & $ffff
        asl a
        clc
        adc #ARGV_TBL
        tax                     ; X = DP offset of table entry
        lda wcur & $ffff
        sta $00,x               ; dp,X: 16-bit store into DP
        inc argi & $ffff
        ply
        plx
        plp
        rts

; streq: A = image-bank address of NUL-terminated name; compare with DP LINE_DP
; C=1 if equal (entry/exit in 16-bit mode)
streq:  sta namep & $ffff
        ldx #0
st_l:   txa
        clc
        adc namep & $ffff
        sta PTR
        sep #$20
        ldy #0
        lda (PTR),y             ; name byte (dpIndY, DBR = image bank)
        beq st_z
        cmp LINE_DP,x           ; dp,X: line byte
        bne st_no
        inx
        rep #$30
        bra st_l
st_z:   lda LINE_DP,x
        bne st_no
        rep #$30
        sec
        rts
st_no:  rep #$30
        clc
        rts

; bi_echo: print argv[1..] space-separated + CRLF
bi_echo:
        lda #1
        sta i & $ffff
be_l:   lda i & $ffff
        cmp argi & $ffff
        bcs be_cr
        lda i & $ffff
        asl a
        clc
        adc #ARGV_TBL
        tax
        lda $00,x               ; dp,X: word DP offset
        sta wcur & $ffff
        ldy #0
be_w:   tya
        clc
        adc wcur & $ffff
        tax                     ; X = DP offset of word byte
        sep #$20
        lda $00,x               ; dp,X: D-relative byte of word
        rep #$30
        beq be_we
        jsr emit1
        iny
        bra be_w
be_we:  inc i & $ffff
        lda i & $ffff
        cmp argi & $ffff
        bcs be_cr
        lda #' '
        jsr emit1
        bra be_l
be_cr:  lda #13
        jsr emit1
        lda #10
        jsr emit1
        rts

; bi_cd: IO_CHDIR argv[1] (abs bank-0 = dpbase + table[1])
bi_cd:  lda argi & $ffff
        cmp #2
        bcs bc_go
        rts
bc_go:  lda #(ARGV_TBL+2)
        tax
        lda $00,x
        clc
        adc dpbase & $ffff
        tax
        cop #IO_CHDIR
        bcc bc_ok
        lda #1
        ldx #(errnf & $ffff)
        ldy #errnflen
        cop #IO_WRITE
bc_ok:  rts

; bi_pwd: print DP $60 + CRLF
bi_pwd:
        sep #$20
        ldx #0
bp_l:   lda $60,x
        sta pathbuf & $ffff,x
        beq bp_d
        inx
        cpx #120
        bne bp_l
bp_d:   lda #13
        sta pathbuf & $ffff,x
        inx
        lda #10
        sta pathbuf & $ffff,x
        inx
        rep #$30
        txa
        sta pathlen & $ffff
        lda #1
        ldx #(pathbuf & $ffff)
        ldy pathlen & $ffff
        cop #IO_WRITE
        rts

; ---- run_rc: open /etc/rc.cmd, execute each line ----
run_rc: lda #(rcpath & $ffff)
        sta namep & $ffff
        ldx #0
rr_p:   txa
        clc
        adc namep & $ffff
        sta PTR
        sep #$20
        ldy #0
        lda (PTR),y
        sta LINE_DP,x           ; dp,X
        beq rr_pd
        inx
        rep #$30
        bra rr_p
rr_pd:  rep #$30
        lda dpbase & $ffff
        clc
        adc #LINE_DP
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs rr_done
        sta rfd & $ffff
        lda rfd & $ffff
        ldx #(filebuf & $ffff)
        ldy #4096
        cop #IO_READ
        bcs rr_done
        sta flen & $ffff
        lda rfd & $ffff
        cop #IO_CLOSE
        ldy #0
rr_l:   cpy flen & $ffff
        bcs rr_done
        ldx #0
rr_c:   cpy flen & $ffff
        bcs rr_endl
        sep #$20
        lda filebuf & $ffff,y
        cmp #10
        beq rr_nl
        cmp #13
        beq rr_nl
        sta linebuf & $ffff,x
        iny
        inx
        rep #$30
        bra rr_c
rr_nl:  sep #$20
        iny
rr_endl:
        sep #$20
        lda #0
        sta linebuf & $ffff,x
        rep #$30
        sty pathlen & $ffff     ; exec_line clobbers Y; keep the file cursor
        jsr exec_line
        ldy pathlen & $ffff
        bra rr_l
rr_done: rts

        .segment "DATA"
dpbase:  .word 0
wcur:    .word 0
argi:    .word 0
i:       .word 0
cflag:   .word 0
namep:   .word 0
rfd:     .word 0
flen:    .word 0
pathlen: .word 0
keybuf:  .byte 0
linebuf: .res 256
pathbuf: .res 128
filebuf: .res 4096
rcpath:  .byte "/etc/rc.cmd",0
errmsg:  .byte "sh: not found",13,10
errmsglen = *-errmsg
errnf:   .byte "sh: no such dir",13,10
errnflen = *-errnf
eq_echo: .byte "echo",0
eq_cd:   .byte "cd",0
eq_pwd:  .byte "pwd",0
eq_exit: .byte "exit",0
