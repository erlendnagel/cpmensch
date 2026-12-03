; sh.x65 - CP/Mensch shell, Phase 2 (canvas 28, 10i, 10k)
; Entry (canvas 19): A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con,
; D = task DP page, DBR = image bank.
; v1: prompt = cwd + ">", raw line editor (echo/backspace/CR), builtins
; echo/cd/pwd/exit, external commands via PROC_NEW + PROC_WAIT (PROC_NEW
; applies PATH=/bin itself), /etc/rc.cmd runs once at boot.
; v2 (Step 2, canvas 28): redirections < > >> applied via IO_DUP around the
; command; > = O_WRONLY|O_CREAT|O_TRUNC, >> = open + read-to-EOF (append,
; kernel honors O_TRUNC since ledger D20; O_APPEND still emulated).
; v3 (Step 3, canvas 28): pipelines `a | b | c` -- each stage gets IO_PIPE
; ends dup'ed onto fd 0/1 (file redirections still override per stage),
; stages spawn via PROC_NEW and are all waited; $? = last stage status.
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
IO_PIPE    = 74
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

; ---- exec_line: linebuf -> DP line, split on '|', run stage(s) ----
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
        lda #$FFFF
        sta rsv0 & $ffff
        sta rsv1 & $ffff
        ; count stages: nstage = 1 + number of '|'
        lda #1
        sta nstage & $ffff
        ldx #0
ex_cnt: sep #$20
        lda LINE_DP,x
        beq ex_cntd
        cmp #'|'
        bne ex_cntn
        rep #$30
        inc nstage & $ffff
        sep #$20
ex_cntn: inx
        bra ex_cnt
ex_cntd: rep #$30
        lda nstage & $ffff
        cmp #5
        bcs brp_syn              ; max 4 stages (3 pipes)
        cmp #1
        beq ex_single
        jmp ex_pipe
brp_syn: jmp ex_syn
ex_single:
        lda #LINE_DP
        sta wcur & $ffff
        lda #0
        sta argi & $ffff
        sta cflag & $ffff
        ldx #0
        jsr tok_line
ex_go:  lda rerr & $ffff
        bne ex_syn
        lda rpend & $ffff
        bne ex_syn               ; operator with no path word
        jsr save01
        bcs ex_ret
        jsr apply_redirs
        bcs ex_rr                ; open failed: message printed, abort statement
        jsr run_word
        bra ex_rr
ex_syn:
        lda #1
        ldx #(errsyn & $ffff)
        ldy #errsynlen
        cop #IO_WRITE
ex_rr:  jsr restore_redirs
ex_ret:  rts

; tok_line: tokenize LINE_DP from line index X into ARGV_TBL/rop/rpath.
; Stops at NUL or '|'; on '|' sets pmore=1 and sxnext = index after the '|'
; and replaces the '|' with NUL. Always closes the pending word.
tok_line:
        rep #$30
        lda #0
        sta rpend & $ffff
        sta wpath & $ffff
        sta rcount & $ffff
        sta rerr & $ffff
        sta pmore & $ffff
        sep #$20
ex_tl:  lda LINE_DP,x
        beq ex_tend
        cmp #' '
        beq ex_sep
        cmp #'<'
        beq ex_opin
        cmp #'>'
        beq ex_opout
        cmp #'|'
        beq ex_opipe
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
        bra ex_tn
ex_opipe: jsr ex_endword
        lda #0
        sta LINE_DP,x
        inx
        rep #$30
        lda #1
        sta pmore & $ffff
        txa
        sta sxnext & $ffff
        rts
ex_tend: rep #$30
        jsr ex_endword
        rts
ex_tn:  inx
        bra ex_tl

; run_word: ARGV_TBL/argi ready -> builtin in-process or PROC_NEW.
; -> pcur = pid ($FFFF = builtin/nothing, $FFFE = not found)
; word0 is ARGV_TBL[0], not LINE_DP+0: in a pipeline stage s>0 the command
; word starts mid-line (ledger D21)
run_word:
        lda argi & $ffff
        beq rw_none
        lda #ARGV_TBL
        tax
        lda $00,x               ; dp,X: word0 DP offset
        sta w0 & $ffff
        ; builtins: compare word0 with name strings (image bank)
        lda #(eq_echo & $ffff)
        jsr streq
        bcs rw_echo
        lda #(eq_cd & $ffff)
        jsr streq
        bcs rw_cd
        lda #(eq_pwd & $ffff)
        jsr streq
        bcs rw_pwd
        lda #(eq_exit & $ffff)
        jsr streq
        bcs rw_exit
        ; external: A = name abs bank-0 (dpbase + word0), X = ARGV_TBL, Y = argc
        lda dpbase & $ffff
        clc
        adc w0 & $ffff
        ldx #ARGV_TBL
        ldy argi & $ffff
        cop #PROC_NEW
        bcs rw_enoent
        sta pcur & $ffff
        rts
rw_none: lda #$FFFF
        sta pcur & $ffff
        rts
rw_enoent:
        lda #1
        ldx #(errmsg & $ffff)
        ldy #errmsglen
        cop #IO_WRITE
        lda #$FFFE
        sta pcur & $ffff
        rts
rw_echo: jsr bi_echo
        bra rw_none
rw_cd:  jsr bi_cd
        bra rw_none
rw_pwd: jsr bi_pwd
        bra rw_none
rw_exit: lda #0
        cop #PROC_EXIT

; ---- pipelines (Step 3, canvas 28): `a | b | c` ----
; ex_pipe: nstage stages in LINE_DP separated by '|'. Pipes pr[i]/pw[i] are
; wired per stage; the parent closes its pipe cells after each stage so pipe
; EOF (OFT refcount < 2) triggers correctly; all stage pids are waited and
; lastst = last stage's exit status ($?).
ex_pipe:
        lda #0
        sta pix & $ffff
ep_mk:  lda pix & $ffff
        clc
        adc #1
        cmp nstage & $ffff
        bcs ep_sp0
        cop #IO_PIPE          ; A = read fd, Y = write fd
        bcs brp_err
        pha
        lda pix & $ffff
        asl a
        tax
        pla
        sta pr & $ffff,x
        tya
        sta pw & $ffff,x
        inc pix & $ffff
        bra ep_mk
brp_err: jmp ep_err
ep_sp0: lda #0
        sta stg & $ffff
        sta sx & $ffff
ep_l:   ; tokenize stage from line index sx
        lda #LINE_DP
        sta wcur & $ffff
        lda #0
        sta argi & $ffff
        sta cflag & $ffff
        ldx sx & $ffff
        jsr tok_line
        lda rerr & $ffff
        bne brp_fail
        lda rpend & $ffff
        bne brp_fail
        lda argi & $ffff
        beq brp_fail            ; empty stage
        jsr save01
        bcs brp_fail
        bra ep_wire
brp_fail: jmp ep_fail
ep_wire: ; wire stdin from previous pipe unless the stage has '<'
        lda stg & $ffff
        beq ep_wo
        jsr stage_hasin
        bcs ep_wo_d
        lda stg & $ffff
        sec
        sbc #1
        asl a
        tax
        lda pr & $ffff,x
        ldx #0
        cop #IO_DUP
        bcs ep_fail
ep_wo_d: ; close the parent's read end right away: children inherit only
        ; fd 0/1/2, and a raw pipe fd there would keep the pipe OFT
        ; refcount >= 2 so the reader would never see EOF (ledger D22)
        lda stg & $ffff
        beq ep_wo
        sec
        sbc #1
        asl a
        tax
        lda pr & $ffff,x
        cop #IO_CLOSE
        ; wire stdout to next pipe unless the stage has '>'/'>>'
ep_wo:  lda pmore & $ffff
        beq ep_red
        jsr stage_hasout
        bcs ep_wo_c
        lda stg & $ffff
        asl a
        tax
        lda pw & $ffff,x
        ldx #1
        cop #IO_DUP
        bcs ep_fail
ep_wo_c: ; close the parent's write end (dup'd to fd 1 above, or unused
        ; because the stage redirects stdout): the stage's fd 1 copy keeps
        ; the pipe alive until the stage exits
        lda stg & $ffff
        asl a
        tax
        lda pw & $ffff,x
        cop #IO_CLOSE
ep_red: jsr apply_redirs
        bcs ep_fail
        jsr run_word
        lda stg & $ffff
        asl a
        tax
        lda pcur & $ffff
        sta pid & $ffff,x
        jsr restore_redirs
ep_next: lda pmore & $ffff
        beq ep_wait
        ldx sxnext & $ffff
        dex
        sep #$20
        lda #'|'
        sta LINE_DP,x
        rep #$30
        lda sxnext & $ffff
        sta sx & $ffff
        inc stg & $ffff
        jmp ep_l
ep_fail: jsr restore_redirs
ep_err: ; close all created pipe cells, report, reap spawned stages
        lda #0
        sta pix2 & $ffff
ep_cl:  lda pix2 & $ffff
        cmp pix & $ffff
        bcs ep_cld
        lda pix2 & $ffff
        asl a
        tax
        lda pr & $ffff,x
        cop #IO_CLOSE
        lda pix2 & $ffff
        asl a
        tax
        lda pw & $ffff,x
        cop #IO_CLOSE
        inc pix2 & $ffff
        bra ep_cl
ep_cld: lda #1
        ldx #(errsyn & $ffff)
        ldy #errsynlen
        cop #IO_WRITE
ep_wait: lda #0
        sta stg & $ffff
        sta lastst & $ffff
ep_wl:  lda stg & $ffff
        cmp nstage & $ffff
        bcs ep_done
        asl a
        tax
        lda pid & $ffff,x
        cmp #$FFFF
        bcs ep_wn               ; builtin stage: no pid
        cmp #$FFFE
        bcs ep_wn               ; not-found stage
        cop #PROC_WAIT          ; A = pid
        bcs ep_wn
        sty lastst & $ffff      ; Y = exit status
ep_wn:  inc stg & $ffff
        bra ep_wl
ep_done: rts

; stage_hasin: C=1 if any rop[0..rcount-1] == 1 ('<')  (16-bit mode)
stage_hasin:
        ldx #0
shi_l:  cpx rcount & $ffff
        bcs shi_no
        lda rop & $ffff,x
        and #$00FF
        cmp #1
        beq shi_yes
        inx
        bra shi_l
shi_yes: sec
        rts
shi_no: clc
        rts
; stage_hasout: C=1 if any rop[] == 2 or 3 ('>' '>>')  (16-bit mode)
stage_hasout:
        ldx #0
sho_l:  cpx rcount & $ffff
        bcs sho_no
        lda rop & $ffff,x
        and #$00FF
        cmp #2
        beq sho_yes
        cmp #3
        beq sho_yes
        inx
        bra sho_l
sho_yes: sec
        rts
sho_no: clc
        rts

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

; save01: rsv0/rsv1 = dup(fd 0,$FF), dup(fd 1,$FF). C=1 on error.
save01: lda #$FFFF
        sta rsv0 & $ffff
        sta rsv1 & $ffff
        lda #0
        ldx #$00FF
        cop #IO_DUP
        bcs s01_fail
        sta rsv0 & $ffff
        lda #1
        ldx #$00FF
        cop #IO_DUP
        bcs s01_fail
        sta rsv1 & $ffff
        clc
        rts
s01_fail: sec
        rts

; apply_redirs: apply rop/rpath list via IO_OPEN + IO_DUP (save01 must have
; run). C=1 on error (message printed; caller runs restore_redirs).
apply_redirs:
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
ar_fail: sec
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

; restore_redirs: undo fd 0/1 from rsv0/rsv1, clear rcount. Idempotent
; (rsv cells reset to $FFFF), so error paths can call it unconditionally.
restore_redirs:
        lda rsv0 & $ffff
        cmp #$FFFF
        beq rs_1
        ldx #0
        cop #IO_DUP
        lda rsv0 & $ffff
        cop #IO_CLOSE
        lda #$FFFF
        sta rsv0 & $ffff
rs_1:   lda rsv1 & $ffff
        cmp #$FFFF
        beq rs_d
        ldx #1
        cop #IO_DUP
        lda rsv1 & $ffff
        cop #IO_CLOSE
        lda #$FFFF
        sta rsv1 & $ffff
rs_d:   lda #0
        sta rcount & $ffff
        rts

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

; streq: A = image-bank address of NUL-terminated name; compare with the DP
; word at w0 (word0 of the current stage). C=1 if equal (16-bit in/out)
streq:  sta namep & $ffff
        ldx #0
st_l:   stx xidx & $ffff        ; name index (X gets reused for the line addr)
        txa
        clc
        adc namep & $ffff
        sta PTR
        sep #$20
        ldy #0
        lda (PTR),y             ; name byte (dpIndY, DBR = image bank)
        beq st_z
        pha                     ; name byte
        ldx xidx & $ffff
        txa
        clc
        adc w0 & $ffff          ; 8-bit: w0 low byte (DP offsets < 256)
        tax
        pla
        cmp $00,x               ; dp,X: line byte at w0+x
        bne st_no
        ldx xidx & $ffff
        inx
        rep #$30
        bra st_l
st_z:   ldx xidx & $ffff
        txa
        clc
        adc w0 & $ffff
        tax
        lda $00,x               ; dp,X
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
nstage:  .word 0
stg:     .word 0
sx:      .word 0
sxnext:  .word 0
pix:     .word 0
pix2:    .word 0
pmore:   .word 0
pcur:    .word 0
lastst:  .word 0
w0:      .word 0
xidx:    .word 0
rop:     .res 4
rpath:   .res 8
pr:      .res 6                ; pipe read fds, up to 3
pw:      .res 6                ; pipe write fds
pid:     .res 8                ; stage pids, up to 4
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
