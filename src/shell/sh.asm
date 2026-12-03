; sh.x65 - CP/Mensch shell, Phase 2 (canvas 28, 10i, 10k)
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con,
; D = task DP page, DBR = image bank.
; v1: prompt = cwd + ">", raw line editor (echo/backspace/CR), builtins
; echo/cd/pwd/exit, external commands via PROC_NEW + PROC_WAIT (PROC_NEW
; applies PATH=/bin itself), /etc/rc.cmd runs once at boot.
; v2 (Step 2, canvas 28): redirections < > >> applied via IO_DUP around the
; command; > = O_WRONLY|O_CREAT|O_TRUNC, >> = open + read-to-EOF (append,
; kernel honors O_TRUNC since ledger D20; O_APPEND still emulated).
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
IO_CTL     = 70
IO_DUP     = 72
O_RDONLY   = $0001
O_WRONLY   = $0002
O_RDWR     = $0004
O_CREAT    = $0100
O_TRUNC    = $0200
CTL_UNLINK = 4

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
        lda #0
        sta rpend & $ffff
        sta wpath & $ffff
        sta rcount & $ffff
        sta rerr & $ffff
ex_tl:  lda LINE_DP,x
        beq ex_tend
        cmp #' '
        beq ex_sep
        cmp #'<'
        beq ex_opin
        cmp #'>'
        beq ex_opout
        lda cflag & $ffff
        bne ex_tn
        txa                     ; word starts at line index x -> DP offset
        clc
        adc #LINE_DP
        sta wcur & $ffff
        lda #1
        sta cflag & $ffff
        lda rpend & $ffff
        beq ex_tn
        lda #1                 ; pending redir op: this word is its path
        sta wpath & $ffff
        bra ex_tn
ex_sep: lda #0
        sta LINE_DP,x
        jsr ex_endword
        bra ex_tn
ex_opin: jsr ex_endword
        lda #1
        sta rpend & $ffff
        bra ex_tn
ex_opout: jsr ex_endword
        lda #2
        sta rpend & $ffff
        lda LINE_DP+1,x
        cmp #'>'
        bne ex_tn
        lda #3                 ; ">>"
        sta rpend & $ffff
        inx
ex_tn:  inx
        bra ex_tl
ex_tend: rep #$30
        jsr ex_endword
ex_go:  lda rerr & $ffff
        bne ex_syn
        lda rpend & $ffff
        bne ex_syn               ; operator with no path word
        jsr apply_redirs
        bcs ex_ret               ; open failed: message printed, abort statement
        lda argi & $ffff
        beq ex_rr                ; redirections only: nothing to run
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
        bra ex_rr
ex_is_cd:
        jsr bi_cd
        bra ex_rr
ex_is_pwd:
        jsr bi_pwd
        bra ex_rr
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
        bra ex_rr
ex_enoent:
        lda #1
        ldx #(errmsg & $ffff)
        ldy #errmsglen
        cop #IO_WRITE
        bra ex_rr
ex_syn:
        lda #1
        ldx #(errsyn & $ffff)
        ldy #errsynlen
        cop #IO_WRITE
ex_rr:  jsr restore_redirs
ex_ret:  rts

; ex_endword: close the current word (if any): argv word or redir path.
; Called from 8-bit (ex_sep/ex_op*) and 16-bit (ex_tend) contexts: pin the
; mode explicitly (ca65 .smart assembles immediates per the static mode, so
; a mode-agnostic body must set its own -- ledger D8).
ex_endword:
        php
        rep #$30
        lda cflag & $ffff
        beq yew_done
        lda #0
        sta cflag & $ffff
        lda wpath & $ffff
        bne yew_redir
        jsr rec_word
        bra yew_done
yew_redir:
        jsr rec_redir
        lda #0
        sta wpath & $ffff
        sta rpend & $ffff
yew_done: plp
        rts

; rec_redir: rpend + wcur -> rop[rcount], rpath[rcount]; rcount++
rec_redir:
        php
        rep #$30
        phx
        lda rcount & $ffff
        cmp #4
        bcs rr_over
        tax
        sep #$20
        lda rpend & $ffff
        sta rop & $ffff,x
        rep #$30
        txa
        asl a
        clc
        adc #(rpath & $ffff)
        sta PTR
        ldy #0
        lda wcur & $ffff
        sta (PTR),y
        inc rcount & $ffff
        bra rr_x
rr_over:
        lda #1
        sta rerr & $ffff
rr_x:   plx
        plp
        rts

; apply_redirs: save fd 0/1, apply rop/rpath list via IO_OPEN + IO_DUP.
; C=1 on error (message printed, fds restored). C=0 ok.
apply_redirs:
        lda rcount & $ffff
        beq ar_none
        lda #$FFFF
        sta rsv0 & $ffff
        sta rsv1 & $ffff
        lda #0
        ldx #$00FF
        cop #IO_DUP
        bcs ar_fail
        sta rsv0 & $ffff
        lda #1
        ldx #$00FF
        cop #IO_DUP
        bcs ar_fail
        sta rsv1 & $ffff
        lda #0
        sta rix & $ffff
ar_l:   lda rix & $ffff
        cmp rcount & $ffff
        bcs ar_ok
        jsr do_redir
        bcs ar_fail
        inc rix & $ffff
        bra ar_l
ar_ok:  clc
        rts
ar_none: clc
        rts
ar_fail: jsr restore_redirs
        sec
        rts

; do_redir: rix-th redirection. C=1 on error (message printed).
do_redir:
        php
        rep #$30
        lda rix & $ffff
        asl a
        clc
        adc #(rpath & $ffff)
        sta PTR
        ldy #0
        lda (PTR),y
        sta rpathp & $ffff
        lda rix & $ffff
        tax
        sep #$20
        lda rop & $ffff,x
        sta ropc & $ffff
        rep #$30
        lda dpbase & $ffff
        clc
        adc rpathp & $ffff
        sta rpathabs & $ffff
        lda ropc & $ffff
        cmp #1
        beq dr_in
        cmp #2
        beq dr_trunc
        cmp #3
        beq dr_app
        jmp dr_ok
        ; < path : O_RDONLY -> fd 0
dr_in:  lda #O_RDONLY
        ldx rpathabs & $ffff
        cop #IO_OPEN
        bcs dr_err
        sta rfd & $ffff
        lda #0
        sta rtgt & $ffff
        bra dr_dup
        ; > path : O_WRONLY|O_CREAT|O_TRUNC -> fd 1
dr_trunc:
        lda #O_WRONLY|O_CREAT|O_TRUNC
        ldx rpathabs & $ffff
        cop #IO_OPEN
        bcs dr_err
        sta rfd & $ffff
        lda #1
        sta rtgt & $ffff
        bra dr_dup
        ; >> path : O_RDWR|O_CREAT, read to EOF, -> fd 1
dr_app: lda #O_RDWR|O_CREAT
        ldx rpathabs & $ffff
        cop #IO_OPEN
        bcs dr_err
        sta rfd & $ffff
dr_appl:
        lda rfd & $ffff
        ldx #(filebuf & $ffff)
        ldy #512
        cop #IO_READ
        bcs dr_err
        cmp #0
        bne dr_appl
        lda #1
        sta rtgt & $ffff
dr_dup: lda rfd & $ffff
        ldx rtgt & $ffff
        cop #IO_DUP
        bcs dr_err
        lda rfd & $ffff
        cop #IO_CLOSE
dr_ok:  plp                     ; restore caller mode FIRST, then set C
        clc                     ; (plp would wipe a sec/clc done before it)
        rts
dr_err: jsr pr_open_err
        plp
        sec
        rts

; restore_redirs: undo fd 0/1 from rsv0/rsv1, clear rcount
restore_redirs:
        lda rcount & $ffff
        beq rs_none
        lda rsv0 & $ffff
        cmp #$FFFF
        beq rs_1
        ldx #0
        cop #IO_DUP
        lda rsv0 & $ffff
        cop #IO_CLOSE
rs_1:   lda rsv1 & $ffff
        cmp #$FFFF
        beq rs_d
        ldx #1
        cop #IO_DUP
        lda rsv1 & $ffff
        cop #IO_CLOSE
rs_d:   lda #0
        sta rcount & $ffff
rs_none: rts

; pr_open_err: "sh: cannot open <path> (<errno>)" CRLF to fd 1 (canvas 13a)
pr_open_err:
        sep #$20
        ldx #0
pe_h:   lda perr1 & $ffff,x
        sta pathbuf & $ffff,x
        inx
        cpx #perr1len
        bne pe_h
        ldx rpathp & $ffff
        ldy #perr1len         ; path continues after the prefix
pe_pl:  lda $00,x             ; dp,X: path byte in the DP line copy
        beq pe_pd
        sta pathbuf & $ffff,y
        iny
        inx
        bra pe_pl
pe_pd:  lda #' '
        sta pathbuf & $ffff,y
        iny
        lda #'('
        sta pathbuf & $ffff,y
        iny
        lda $00               ; errno cell (caller DP $00); print as 2 hex digits
        pha
        and #$0F
        jsr pe_hex
        sta pathbuf & $ffff,y
        iny
        pla
        lsr a
        lsr a
        lsr a
        lsr a
        jsr pe_hex
        sta pathbuf & $ffff,y
        iny
        lda #')'
        sta pathbuf & $ffff,y
        iny
        lda #13
        sta pathbuf & $ffff,y
        iny
        lda #10
        sta pathbuf & $ffff,y
        iny
        rep #$30
        tya
        sta pathlen & $ffff
        lda #1
        ldx #(pathbuf & $ffff)
        ldy pathlen & $ffff
        cop #IO_WRITE
        rts

; pe_hex: A = nibble 0-15 -> A = ASCII hex digit (pins 8-bit mode; called
; from pr_open_err's 8-bit context -- ca65 .smart needs the sep in source)
pe_hex: php
        sep #$20
        cmp #$0A
        bcc pe_h1
        clc
        adc #7                 ; 'A'-'0'-10 = 7
pe_h1:  clc
        adc #'0'
        plp
        rts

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
rcount:  .word 0
rix:     .word 0
rpend:   .word 0
wpath:   .word 0
rerr:    .word 0
rsv0:    .word 0
rsv1:    .word 0
rpathp:  .word 0
rpathabs: .word 0
ropc:    .word 0
rtgt:    .word 0
rop:     .res 4
rpath:   .res 8
keybuf:  .byte 0
linebuf: .res 256
pathbuf: .res 128
filebuf: .res 4096
rcpath:  .byte "/etc/rc.cmd",0
errmsg:  .byte "sh: not found",13,10
errmsglen = *-errmsg
errnf:   .byte "sh: no such dir",13,10
errnflen = *-errnf
errsyn:  .byte "sh: syntax error",13,10
errsynlen = *-errsyn
perr1:   .byte "sh: cannot open "
perr1len = *-perr1
eq_echo: .byte "echo",0
eq_cd:   .byte "cd",0
eq_pwd:  .byte "pwd",0
eq_exit: .byte "exit",0
