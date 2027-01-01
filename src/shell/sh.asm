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
        .include "syscalls.inc"
O_RDONLY   = $0001
O_WRONLY   = $0002
O_RDWR     = $0004
O_CREAT    = $0100
O_TRUNC    = $0200
CTL_UNLINK = 4

; shell DP layout (D-relative; kernel owns $40+ in every task DP: FDTBL $40,
; cwd $60 -- the working line lives in the image bank as linedp, not here):
;   $00      errno (kernel-owned, written by kop_exit on C=1)
;   $01      IO flags (kernel-owned: bit0 stdin nonblocking, bit1 stdout)
;   $02-$3F  line copy (DP; kernel owns $40+ : FDTBL $40, cwd $60)
;   $D8-$D9  PTR: image-bank pointer scratch for (PTR),y
;   $E0-$FF  argv pointer table (u16 DP-relative line offsets)
PTR      = $D8
PTR2     = $DA
LINE_DP  = $02
ARGV_TBL = $E0
VAR_MAX  = 8
VAR_SLOT = 144
FORBUF_MAX = 191                ; forbuf is 192 B, NUL-terminated (foract follows)
VARVAL_MAX = 191                ; varval is 192 B, NUL-terminated (varlen follows)
GLOBUF_MAX = 4095               ; globuf is 4096 B (outlen follows)
WBUF_MAX   = 255                ; wbuf is 256 B (wlen follows)

        .segment "CODE"
start:
        rep #$30
        lda $10
        sta entry_argc & $ffff
        lda $12
        sta entry_argv & $ffff
        tdc
        sta dpbase & $ffff      ; absolute bank-0 address of our DP page
        sep #$20
        stz $00                 ; errno cell (kernel-owned): keep clear
        stz $01                 ; IO flags: 0 = blocking reads/writes
        rep #$30
        jsr init_tables         ; DATA .res is not zeroed by the flat loader
        lda #1
        ldx #2
        cop #IO_DUP             ; stderr = stdout = /dev/con (fd 2 arrives closed)
        jsr try_command
        jsr run_rc              ; /etc/rc.cmd once at boot
main_loop:
        stz retflag & $ffff     ; a top-level `return` ends only its own line
        jsr print_prompt
        jsr read_line           ; -> linebuf (image bank), NUL-terminated
        jsr exec_line
        bra main_loop

try_command:
        rep #$30
        lda entry_argc & $ffff
        cmp #3
        bne tc_no
        lda entry_argv & $ffff
        clc
        adc #2
        tax
        lda $00,x
        tax
        sep #$20
        lda $00,x
        cmp #'-'
        bne tc_no_8
        inx
        lda $00,x
        cmp #'c'
        bne tc_no_8
        inx
        lda $00,x
        bne tc_no_8
        rep #$30
        lda entry_argv & $ffff
        clc
        adc #4
        tax
        lda $00,x
        tax
        ldy #0
        sep #$20
tc_copy:
        lda $00,x
        sta linebuf & $ffff,y
        beq tc_run
        inx
        iny
        cpy #255
        bcc tc_copy
        rep #$30
        lda #1
        ldx #(errsyn & $ffff)
        ldy #errsynlen
        cop #IO_WRITE
        lda #1
        cop #PROC_EXIT
tc_run:
        rep #$30
        jsr exec_line
        lda lastst & $ffff
        cop #PROC_EXIT
tc_no_8:
        rep #$30
tc_no:
        rts

; init_tables: zero vars/params/pcount (DATA .res cells are uninitialized).
init_tables:
        rep #$30
        ldx #0
it_v:   stz vars & $ffff,x      ; 16-bit stz clears a byte pair
        inx
        inx
        cpx #VAR_MAX*VAR_SLOT
        bne it_v
        ldx #0
it_p:   stz params & $ffff,x
        inx
        inx
        cpx #1280
        bne it_p
        stz pcount & $ffff
        stz lastst & $ffff
        stz foract & $ffff
        stz retflag & $ffff
        stz histn & $ffff
        stz histhead & $ffff
        stz dtrace_level & $ffff
        lda #$FFFF
        sta hrecall & $ffff
        rts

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

; ---- line editor: read fd 0 byte-wise, echo, handle BS/CR/arrows ----
; line_edit: shared byte-wise editor for read_line and bi_read.
;   le_buf = u16 abs line-buffer base, le_cap = u16 max chars, le_hist = 0/1
;   (1: arrow-key recall; the caller pushes the line onto the history ring).
;   Out: line NUL-terminated at le_buf, Y = length, 16-bit mode, CRLF echoed.
read_line:
        rep #$30
        lda #(linebuf & $ffff)
        sta le_buf & $ffff
        lda #255
        sta le_cap & $ffff
        lda #1
        sta le_hist & $ffff
        jsr line_edit
        ; push non-empty line onto the 5-entry history ring
        cpy #0
        beq rl_hd
        rep #$30
        lda histhead & $ffff
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; histhead*256
        clc
        adc #(histbuf & $ffff)
        sta PTR & $ffff
        sep #$20
        ldy #0
rl_hc:  lda linebuf & $ffff,y
        sta (PTR),y
        beq rl_hd
        iny
        cpy #255                ; histbuf entries are 256 B
        bcs rl_hd
        bra rl_hc
rl_hd:  rep #$30
        lda histhead & $ffff
        inc a
        jsr mod5
        sta histhead & $ffff
        lda histn & $ffff
        cmp #5
        bcs rl_hn
        inc histn & $ffff
rl_hn:  lda #$FFFF
        sta hrecall & $ffff
        rep #$30
        rts

line_edit:
        lda le_buf & $ffff
        sta PTR2 & $ffff        ; edit-buffer base for (PTR2),y stores
        lda #0                  ; 16-bit: full clear (8-bit lda #0 keeps A hi)
        sta le_esc & $ffff
        sep #$20                ; byte-wise editor
        ldy #0
le_l:   phy
        lda #0
        ldx #(keybuf & $ffff)
        ldy #1
        cop #IO_READ
        ply
        bcs le_l                ; error: retry
        lda le_esc & $ffff
        beq le_esc_idle
        cmp #1
        beq le_esc_prefix
        lda keybuf & $ffff
        cmp #'A'
        beq le_esc_up
        cmp #'B'
        beq le_esc_down
        cmp #'C'
        beq le_esc_right
        cmp #'D'
        beq le_esc_left
        stz le_esc & $ffff
        jmp le_l
le_esc_up:
        lda #$11
        bra le_esc_code
le_esc_down:
        lda #$12
        bra le_esc_code
le_esc_right:
        lda #$13
        bra le_esc_code
le_esc_left:
        lda #$14
le_esc_code:
        sta keybuf & $ffff
        stz le_esc & $ffff
        bra le_dispatch
le_esc_prefix:
        lda keybuf & $ffff
        cmp #'['
        beq le_esc_accept
        cmp #'O'
        beq le_esc_accept
        stz le_esc & $ffff
        bra le_dispatch
le_esc_accept:
        lda #2
        sta le_esc & $ffff
        jmp le_l
le_esc_idle:
        lda keybuf & $ffff
        cmp #$1B
        bne le_dispatch
        lda #1
        sta le_esc & $ffff
        jmp le_l
le_dispatch:
        lda keybuf & $ffff
        cmp #13
        bne trx_0
        jmp le_done
        trx_0:
        cmp #10
        bne trx_1
        jmp le_done
        trx_1:
        cmp #$15                ; Ctrl-U: erase through the backspace path
        bne le_no_kill
        jmp le_kill
le_no_kill:
        cmp #$0C                ; Ctrl-L: redraw through the recall primitive
        bne le_no_redraw
        jmp rl_redraw
le_no_redraw:
        lda le_hist & $ffff
        and #$00FF
        beq le_noarw
        lda keybuf & $ffff
        cmp #$10                ; Ctrl-P: alias for Up
        bne le_no_ctrlp
        jmp rl_up
le_no_ctrlp:
        cmp #$11                ; up arrow: recall older history entry
        bne le_no_up
        jmp rl_up
le_no_up:
        cmp #$0E                ; Ctrl-N: alias for Down
        bne le_no_ctrln
        jmp rl_dn
le_no_ctrln:
        cmp #$12                ; down arrow: recall newer entry
        bne le_no_down
        jmp rl_dn
le_no_down:
le_noarw:
        lda keybuf & $ffff
        cmp #8
        beq le_bs
        cmp #127
        beq le_bs
        cmp #' '
        bcs le_printable
        jmp le_l                ; drop other control chars
le_printable:
        cpy le_cap & $ffff      ; buffer full: drop extra chars
        bcc le_room
        jmp le_l
le_room:
        lda keybuf & $ffff
        sta (PTR2),y
        iny
le_e:   lda keybuf & $ffff
        jsr emit1
        jmp le_l
le_bs:  jsr le_bs_once
        jmp le_l
le_kill:
        cpy #0
        bne le_kill_more
        jmp le_l
le_kill_more:
        jsr le_bs_once
        bra le_kill
le_bs_once:
        cpy #0
        beq le_bs_done
        dey
        lda #8
        jsr emit1
        lda #' '
        jsr emit1
        lda #8
        jsr emit1
le_bs_done:
        rts
rl_up:  lda histn & $ffff
        and #$00FF
        bne rl_up_nonempty
        jmp le_l                ; empty ring
rl_up_nonempty:
        lda hrecall & $ffff
        cmp #$FF
        bne rl_up1
        ; not recalling: start at the newest entry = (head+histn-1) mod 5
        rep #$30
        lda histhead & $ffff
        clc
        adc histn & $ffff
        sec
        sbc #1
        jsr mod5
        sta hrecall & $ffff
        sep #$20
        bra rl_rec
rl_up1: rep #$30                ; older: hrecall = (hrecall+4) mod 5
        lda hrecall & $ffff
        clc
        adc #4
        jsr mod5
        sta hrecall & $ffff
        sep #$20
        bra rl_rec
rl_dn:  lda hrecall & $ffff
        cmp #$FF
        bne trx_201             ; recalling: move to a newer entry
        jmp le_l                ; not recalling: down arrow is a no-op
trx_201:
        rep #$30
        lda hrecall & $ffff
        inc a
        jsr mod5
        sta hrecall & $ffff
        tay                     ; Y = candidate recall index
        lda histhead & $ffff
        clc
        adc histn & $ffff
        jsr mod5                 ; A = index one past the newest entry, mod 5
        sta sx & $ffff
        cpy sx & $ffff
        bne rl_dn1
        ; past the newest entry -> back to a fresh empty line
        sep #$20
        lda #$FF
        sta hrecall & $ffff
        ldy #0
        bra rl_redraw
rl_dn1: sep #$20
rl_rec: ; recall histbuf[hrecall*256] into linebuf, redraw
        rep #$30
        lda hrecall & $ffff
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; hrecall*256
        clc
        adc #(histbuf & $ffff)
        sta PTR & $ffff
        sep #$20
        ldy #0
rl_rl:  lda (PTR),y
        sta linebuf & $ffff,y
        beq rl_rd
        iny
        cpy #255                ; linebuf is 256 B
        bcs rl_rd
        bra rl_rl
rl_rd:  nop                     ; Y = line length already (8-bit)
rl_redraw:
        phy
        lda #13
        jsr emit1
        jsr print_prompt        ; cwd + "> " (returns 16-bit)
        ply
        sep #$20
        ldx #0
rl_re2: lda linebuf & $ffff,x
        bne trx_2
        jmp le_l
        trx_2:
        jsr emit1
        inx
        bra rl_re2
le_done:
        lda #0
        sta (PTR2),y
        lda #13
        jsr emit1
        lda #10
        jsr emit1
        rep #$30
        rts

; mod5: A = A mod 5 (16-bit in/out; callers hold values <= 9)
mod5:   cmp #5
        bcc m5d
        sbc #5
m5d:   rts

; emit1: write A (low byte) to fd 1; preserves A/X/Y and M/X flags
emit1:  pha
        phx
        phy
        php
        sep #$20
        sta keybuf & $ffff      ; 8-bit: 16-bit store would clobber the next cell
        rep #$30                ; 16-bit: "lda #1" in 8-bit mode keeps A's high byte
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
; Leading spaces are skipped so an indented `for (...)` still parses
; (ledger D55): Y reads linebuf (abs,Y), X writes LINE_DP (dp,X).
exec_line:
        sep #$20
        ldy #0
        ldx #0
ex_skip: lda linebuf & $ffff,y
        beq ex_cd
        cmp #' '
        bne ex_c0
        iny
        bra ex_skip
ex_c0:  ldx #0
ex_c:   lda linebuf & $ffff,y
        beq ex_cd
        cmp #'#'                ; full-line / end-of-line comment
        beq ex_cd
        cpx #61
        bcs ex_capacity_8
        sta LINE_DP,x           ; dp,X
        inx
        iny
        bra ex_c
ex_cd:  lda #0
        sta LINE_DP,x
        rep #$30
        jsr chk_for             ; for bodies keep $name for per-iteration expand
        bcs ex_for
        jsr chk_if              ; if pipeline { } [else { }]
        bcs ex_if
        jsr expand_line         ; $name expansion before tokenizing (ledger D40)
        bcs ex_capacity
        bra exec_dp
ex_capacity_8:
        rep #$30
ex_capacity:
        lda #2
        sta lastst & $ffff
        ldx #(errcap & $ffff)
        ldy #errcaplen
        cop #IO_WRITE
        rts
ex_for: jsr do_for
        rts
ex_if:  jsr do_if
        rts

; exec_dp: execute the statement already in LINE_DP (pipeline or single).
exec_dp:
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
        lda pcur & $ffff
        cmp #$FFFE
        bcc ex_wait
        lda pcur & $ffff
        cmp #$FFFF
        beq ex_rr               ; builtin: lastst set by the builtin itself
        lda #1                  ; not found: $? = 1 (canvas 28)
        sta lastst & $ffff
        bra ex_rr
ex_wait:
        cop #PROC_WAIT          ; A = pid; Y = exit status
        bcs ex_rr
        sty lastst & $ffff
ex_rr2:  bra ex_rr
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
        jmp ex_tl               ; bra out of range after linedp move

; run_word: ARGV_TBL/argi ready -> builtin in-process or PROC_NEW.
; -> pcur = pid ($FFFF = builtin/nothing, $FFFE = not found)
; word0 is ARGV_TBL[0], not LINE_DP+0: in a pipeline stage s>0 the command
; word starts mid-line (ledger D21)
run_word:
        lda argi & $ffff
        bne rw_a1
        jmp rw_none
rw_a1:  lda #ARGV_TBL
        tax
        lda $00,x               ; dp,X: word0 DP offset
        sta w0 & $ffff
        ; builtins: compare word0 with name strings (image bank)
        lda #(eq_echo & $ffff)
        jsr streq
        bcc rw_t_rw_echo
        jmp rw_echo
rw_t_rw_echo:
        lda #(eq_cd & $ffff)
        jsr streq
        bcc rw_t_rw_cd
        jmp rw_cd
rw_t_rw_cd:
        lda #(eq_pwd & $ffff)
        jsr streq
        bcc rw_t_rw_pwd
        jmp rw_pwd
rw_t_rw_pwd:
        lda #(eq_exit & $ffff)
        jsr streq
        bcc rw_t_rw_exit
        jmp rw_exit
rw_t_rw_exit:
        lda #(eq_true & $ffff)
        jsr streq
        bcc rw_t_rw_true
        jmp rw_true
rw_t_rw_true:
        lda #(eq_false & $ffff)
        jsr streq
        bcc rw_t_rw_false
        jmp rw_false
rw_t_rw_false:
        lda #(eq_unset & $ffff)
        jsr streq
        bcc rw_t_rw_unset
        jmp rw_unset
rw_t_rw_unset:
        lda #(eq_return & $ffff)
        jsr streq
        bcc rw_t_rw_return
        jmp rw_return
rw_t_rw_return:
        lda #(eq_read & $ffff)
        jsr streq
        bcc rw_t_rw_read
        jmp rw_read
rw_t_rw_read:
        lda #(eq_let & $ffff)
        jsr streq
        bcc rw_t_rw_let
        jmp rw_let
rw_t_rw_let:
        lda #(eq_test & $ffff)
        jsr streq
        bcc rw_t_rw_test
        jmp rw_test
rw_t_rw_test:
        lda #(eq_dstrace & $ffff)
        jsr streq
        bcc rw_t_rw_dstrace
        jmp rw_dstrace
rw_t_rw_dstrace:
        ; external: canvas 28 resolution order: WORD.RC (script) -> WORD.X65
        lda dpbase & $ffff
        clc
        adc w0 & $ffff
        sta w0abs & $ffff
        ldx #ARGV_TBL
        ldy argi & $ffff
        sty argc & $ffff
        ; copy word0 (DP offset w0) into wbuf, detect '/', length -> wlen2
        sep #$30
        stz wlen2 & $ffff
        stz has_slash & $ffff
        ldy #0
rw_cp:  tya
        clc
        adc w0 & $ffff
        tax
        lda $00,x               ; dp,X: word0 byte
        beq rw_cpd
        cmp #'/'
        bne rw_ns
        lda #1
        sta has_slash & $ffff
        lda #'/'                ; restore char clobbered by the flag store
rw_ns:  cpy #255                ; wbuf is 256 B
        bcs rw_cpd
        sta wbuf & $ffff,y
        iny
        bra rw_cp
rw_cpd: lda #0
        sta wbuf & $ffff,y
        sty wlen2 & $ffff
        ; resbuf = ("/bin/" unless has_slash) + wbuf
        rep #$30
        stz ridx & $ffff
        lda has_slash & $ffff
        bne rw_np
        ldx #0
rw_pfx: lda binpfx & $ffff,x
        and #$00FF
        beq rw_pfxd
        ldy ridx & $ffff
        sep #$30
        sta resbuf & $ffff,y
        rep #$30
        inc ridx & $ffff
        inx
        bra rw_pfx
rw_pfxd: lda ridx & $ffff
        sta ridx & $ffff
rw_np:  ldx #0
        lda ridx & $ffff
        tay
rw_wc:  cpx wlen2 & $ffff
        bcs rw_wd
        lda wbuf & $ffff,x
        sep #$30
        sta resbuf & $ffff,y
        rep #$30
        inx
        iny
        bra rw_wc
rw_wd:  sty ridx & $ffff
        ; save LINE_DP (bank-0 staging area for IO_OPEN) into expbuf once
        ldx #0
rw_sv:  lda LINE_DP,x
        sta expbuf & $ffff,x
        inx
        cpx #62
        bne rw_sv
        ; word with '/': try the direct path as-is first, then path+".rc"
        lda has_slash & $ffff
        beq rw_dorc
        jsr rw_or
        bcc rw_run
        ; append ".rc" and try to open as a script
rw_dorc: ldx #0
rw_s1:  lda rcsuf & $ffff,x
        and #$00FF
        beq rw_s1d
        ldy ridx & $ffff
        sep #$30
        sta resbuf & $ffff,y
        rep #$30
        iny
        inx
        tya
        sta ridx & $ffff
        bra rw_s1
rw_s1d: jsr rw_or
        bcs rw_x65
rw_run: ; A = open fd of the .rc script; run it with $0..$n bound
        sta rfd & $ffff
        ldx #0
rw_rr:  lda expbuf & $ffff,x    ; restore the command line for ARGV_TBL words
        sta LINE_DP,x
        inx
        cpx #62
        bne rw_rr
        jsr run_script
        lda #$FFFF
        sta pcur & $ffff
        rts
; rw_or: stage resbuf[0..ridx)+NUL into LINE_DP, IO_OPEN it. C=1 fail, else A=fd
rw_or:  ldy ridx & $ffff
        sep #$20
        lda #0
        sta resbuf & $ffff,y
        rep #$30
        ldx #0
rw_st:  cpx ridx & $ffff
        bcs rw_std
        lda resbuf & $ffff,x
        sta LINE_DP,x
        inx
        bra rw_st
rw_std: lda #0
        sta LINE_DP,x
        lda dpbase & $ffff
        clc
        adc #LINE_DP
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        rts
rw_x65: ; restore LINE_DP and fall back to /bin/WORD.x65 via PROC_NEW
        ldx #0
rw_rs:  lda expbuf & $ffff,x
        sta LINE_DP,x
        inx
        cpx #62
        bne rw_rs
        lda w0abs & $ffff
        ldx #ARGV_TBL
        ldy argc & $ffff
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
rw_dstrace: jsr bi_dstrace
        bra rw_none
rw_cd:  jsr bi_cd
        bra rw_none
rw_pwd: jsr bi_pwd
        bra rw_none
rw_exit: lda #0
        cop #PROC_EXIT
rw_true: jsr bi_true
        bra rw_none
rw_false: jsr bi_false
        bra rw_none
rw_unset: jsr bi_unset
        bra rw_none
rw_return: jsr bi_return
        bra rw_none
rw_read: jsr bi_read
        bra rw_none
rw_let: jsr bi_let
        bra rw_none
rw_test: jsr bi_test
        bra rw_none

; ---- for loops + $name expansion (canvas 28 for_stmt, ledger D40) ----
; for ( var in w1 w2 ... ) { stmt; stmt }  -- single line, body stmts split on
; ';'. The loop var lives in the var table (var_set); $name expands in expand_line.
; v1: no nested for inside a body (foract blocks re-entry).

; is_namech: C=1 if A is [A-Za-z0-9_]; preserves A. 8-bit.
is_namech:
        sep #$20                ; set M so ca65 emits 8-bit immediates below
        cmp #'A'
        bcc inc_no
        cmp #'Z'+1
        bcc inc_yes
        cmp #'a'
        bcc inc_no
        cmp #'z'+1
        bcc inc_yes
        cmp #'0'
        bcc inc_no
        cmp #'9'+1
        bcc inc_yes
        cmp #'_'
        beq inc_yes
inc_no: clc
        rts
inc_yes: sec
        rts

; expand_line: full word expansion (canvas 28): "..."/'...' quoting, \X
; escapes, $name/${name}/$0-$9/$#/$?, last-component */? globbing (sorted,
; no match -> literal). LINE_DP -> globuf -> LINE_DP (cap 61). 16-bit in/out.
; set_noglob: noglob=1 if the line's first word is `let` or `test` (their
; '*'/'?' args are operators, not glob patterns). 16-bit in/out.
set_noglob:
        stz noglob & $ffff
        sep #$20
        ldx #0
sng_s:  lda LINE_DP,x
        beq sng_d
        cmp #' '
        beq sng_w
        inx
        bra sng_s
sng_w:  cpx #3
        bne sng_c4
        lda LINE_DP
        cmp #'l'
        bne sng_d
        lda LINE_DP+1
        cmp #'e'
        bne sng_d
        lda LINE_DP+2
        cmp #'t'
        bne sng_d
        bra sng_set
sng_c4: cpx #4
        bne sng_d
        lda LINE_DP
        cmp #'t'
        bne sng_d
        lda LINE_DP+1
        cmp #'e'
        bne sng_d
        lda LINE_DP+2
        cmp #'s'
        bne sng_d
        lda LINE_DP+3
        cmp #'t'
        bne sng_d
sng_set:rep #$30
        lda #1
        sta noglob & $ffff
        sep #$20
sng_d:  rep #$30
        rts

expand_line:
        rep #$30
        jsr set_noglob
        stz wlen & $ffff        ; current word length (wbuf write idx)
        stz wglb & $ffff        ; current word has an unquoted glob char
        stz outlen & $ffff      ; globuf write idx
        stz expover & $ffff
        stz dq & $ffff
        stz sq & $ffff
        sep #$30                ; 8-bit A and X/Y for the whole scan
        ldx #0                  ; LINE_DP read idx (scan cursor lives in X)
xl_l:   lda LINE_DP,x
        beq xl_flush
        cmp #'\'
        bne xl_dq
        inx
        lda LINE_DP,x
        beq xl_flush           ; trailing backslash: drop
        jsr wput                ; escaped char: literal, never a glob char
        bra xl_nx
xl_dq:  cmp #'"'
        bne xl_sq
        lda dq & $ffff
        eor #1
        sta dq & $ffff
        bra xl_nx
xl_sq:  cmp #$27               ; single quote
        bne xl_sp
        lda sq & $ffff
        eor #1
        sta sq & $ffff
        bra xl_nx
xl_sp:  cmp #' '
        bne xl_dollar
        lda dq & $ffff
        ora sq & $ffff
        bne xl_emit            ; quoted space: part of the word
        jsr flush_word
        bra xl_nx
xl_dollar:
        cmp #'$'
        bne xl_glob
        lda sq & $ffff
        bne xl_emit            ; single-quoted '$': literal
        jsr expand_param
        bra xl_nx
xl_glob: cmp #'*'
        beq xl_gl
        cmp #'?'
        bne xl_emit
xl_gl:  lda dq & $ffff
        ora sq & $ffff
        bne xl_emit            ; quoted glob char: literal
        lda #1
        sta wglb & $ffff
xl_emit: lda LINE_DP,x         ; reload: the compare branches above clobber A
        jsr wput
xl_nx:  inx
        bra xl_l
xl_flush:
        lda expover & $ffff
        bne xl_over_8
        jsr flush_word
        rep #$30
        lda expover & $ffff
        bne xl_over
        lda outlen & $ffff
        cmp #62
        bcs xl_over
        sep #$30
        ; copy globuf -> LINE_DP (cap 61: DP $02-$3F layout)
        ldx #0
xl_c:   cpx outlen & $ffff
        bcs xl_cd
        cpx #61
        bcs xl_cd
        lda globuf & $ffff,x
        sta LINE_DP,x
        inx
        bra xl_c
xl_cd:  lda #0
        sta LINE_DP,x
        rep #$30
        clc
        rts
xl_over:
        sec
        rts
xl_over_8:
        rep #$30
        sec
        rts

; wput: append A (low byte) to wbuf, bump wlen, capped at WBUF_MAX so wlen
; can never walk past the 256 B buffer (expansion paths all funnel here).
; 8-bit. Preserves Y.
wput:   phy
        ldy wlen & $ffff
        cpy wmax & $ffff
        bcs wp_over
        sta wbuf & $ffff,y
        iny
        sty wlen & $ffff
        bra wp_d
wp_over:
        sep #$20
        lda #1
        sta expover & $ffff
wp_d:   ply
        rts

; flush_word: emit wbuf as one word into globuf (globbed if wglb).
; Preserves mode (8-bit in/out).
flush_word:
        rep #$30
        stx xcur & $ffff        ; save expand_line's scan cursor (16-bit cell)
        sep #$30
        lda wlen & $ffff
        beq fw_e
        cmp #62
        bcc fw_fit
        lda #1
        sta expover & $ffff
        bra fw_clr
fw_fit:
        lda noglob & $ffff
        bne fw_emit             ; let/test line: never glob
        lda wglb & $ffff
        bne fw_glob
fw_emit:jsr emit_word
        bra fw_clr
fw_glob:
        jsr glob_word
fw_clr: rep #$30
        stz wlen & $ffff
        stz wglb & $ffff
fw_e:   rep #$30
        ldx xcur & $ffff
        sep #$30
        rts

; gput: append A to globuf at outlen (full 16-bit index), capped at
; GLOBUF_MAX so outlen can never walk past the 4096 B buffer. 16-bit in/out,
; preserves X and Y.
gput:   sta gchr & $ffff        ; save char (lo byte is what gets stored)
        phx
        lda outlen & $ffff
        cmp gmax & $ffff        ; 16-bit compare: ca65 will not widen cmp #4095
        bcs gp_d
        tax
        sep #$20
        lda gchr & $ffff
        sta globuf & $ffff,x    ; 8-bit store: one byte per outlen step
        rep #$30
        inc outlen & $ffff
        plx
        rts
gp_d:   rep #$30
        lda #1
        sta expover & $ffff
        plx
        rts

; emit_word: wbuf[0..wlen) -> globuf, leading space if outlen>0. 8-bit out.
emit_word:
        rep #$30                ; 16-bit: globuf index must not wrap at 256
        lda outlen & $ffff
        beq ew_ns
        lda #' '
        jsr gput
ew_ns:  ldx #0
ew_l:   cpx wlen & $ffff
        bcs ew_d
        lda wbuf & $ffff,x
        jsr gput
        inx
        bra ew_l
ew_d:   sep #$30
        rts

; emit_str: NUL string at (PTR) -> globuf, leading space if outlen>0. 8-bit out.
emit_str:
        rep #$30
        lda outlen & $ffff
        beq es_ns
        lda #' '
        jsr gput
es_ns:  ldy #0
es_l:   lda (PTR),y
        and #$00FF              ; 16-bit load reads 2 bytes; compare lo only
        beq es_d
        jsr gput
        iny
        bra es_l
es_d:   sep #$30
        rts

; emit_raw: NUL string at (PTR) -> globuf, no separator. 8-bit out.
emit_raw:
        rep #$30
        ldy #0
er_l:   lda (PTR),y
        and #$00FF              ; 16-bit load reads 2 bytes; compare lo only
        beq er_d
        jsr gput
        iny
        bra er_l
er_d:   sep #$30
        rts

; expand_param: LINE_DP,x == '$'. Appends expansion to wbuf. 8-bit in/out.
; On return X is on the LAST char of the $ construct (caller's inx moves on).
expand_param:
        sep #$30
        inx
        lda LINE_DP,x
        beq ep_dollar
        cmp #'?'
        beq ep_status
        cmp #'#'
        beq ep_count
        cmp #'{'
        beq ep_brace
        cmp #'0'
        bcc ep_dollar
        cmp #'9'+1
        bcs ep_name
        and #$0F                ; $digit: positional param
        sta pnum & $ffff
        cmp pcount & $ffff
        bcs ep_rts              ; beyond $# -> empty
        lda pnum & $ffff
        jsr emit_param
        bra ep_rts
ep_dollar:                      ; keep near the dispatch (branch range)
        lda #'$'
        jsr wput
        dex                     ; X back onto '$' so the next char is not skipped
        rts
ep_status:
        lda lastst & $ffff
        jsr wput_dec
        bra ep_rts
ep_count:
        lda pcount & $ffff
        jsr wput_dec
        bra ep_rts
ep_brace:
        inx                     ; past '{'
        ldy #0
ep_bl:  lda LINE_DP,x
        beq ep_nend
        cmp #'}'
        beq ep_bend
        jsr is_namech
        bcc ep_nend
        cpy #15                 ; vartmp is 16 B: keep room for the NUL
        bcs ep_bend
        sta vartmp & $ffff,y
        iny
        inx
        bra ep_bl
ep_bend:                        ; X at '}': last char of the construct
        lda #0
        sta vartmp & $ffff,y
        tya
        beq ep_dollar
        bra ep_lookup
ep_name:
        ldy #0
ep_nl:  lda LINE_DP,x
        beq ep_nend
        cmp #' '
        beq ep_nend
        jsr is_namech
        bcc ep_nend
        cpy #15                 ; vartmp is 16 B: keep room for the NUL
        bcs ep_nend
        sta vartmp & $ffff,y
        iny
        inx
        bra ep_nl
ep_nend:
        lda #0
        sta vartmp & $ffff,y
        tya
        beq ep_dollar
        dex                     ; X onto the last name char
ep_lookup:
        jsr var_lookup
        bcc ep_rts              ; unknown var -> empty
        lda vslot & $ffff
        jsr emit_var
        bra ep_rts
ep_rts:  rts

; wput_dec: append A as decimal (u16, high assumed 0) to wbuf. 8-bit in.
wput_dec:
        rep #$30
        sta decv & $ffff
        stz decv+1 & $ffff
        sep #$30
        ldy #0
wd_l:   jsr div10               ; decv /= 10, A = remainder
        sep #$30                ; div10 sets 8-bit X/Y at runtime; keep ca65 in sync
        clc
        adc #'0'
        sta decbuf & $ffff,y
        iny
        lda decv & $ffff
        ora decv+1 & $ffff
        bne wd_l
wd_e:   dey
        lda decbuf & $ffff,y
        jsr wput
        cpy #0
        bne wd_e
        sep #$30
        rts

; div10: decv (u16) /= 10, A = remainder. Repeated subtraction (small values).
div10:  sep #$30
        stz rem & $ffff
d10_l:  lda decv & $ffff
        cmp #10
        bcc d10_d
        sec
        sbc #10
        sta decv & $ffff
        lda decv+1 & $ffff
        sbc #0
        sta decv+1 & $ffff
        inc rem & $ffff
        bra d10_l
d10_d:  lda decv & $ffff        ; remainder
        pha
        lda rem & $ffff
        sta decv & $ffff        ; decv = quotient
        stz decv+1 & $ffff
        pla
        rts

; vslot_addr: A = slot index -> PTR = vars + A*VAR_SLOT (image-bank). 16-bit.
vslot_addr:
        rep #$30
        pha
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; slot*128
        sta vaddr & $ffff
        pla
        asl a
        asl a
        asl a
        asl a                   ; slot*16
        clc
        adc vaddr & $ffff
        clc
        adc #(vars & $ffff)
        sta PTR & $ffff
        rts

; var_lookup: vartmp = NUL name. C=1 + vslot = slot if found. 16-bit in,
; 8-bit out. Slot counter lives in vcur (vcmp_slot clobbers Y).
var_lookup:
        rep #$30
        stz vcur & $ffff
vl_l:   lda vcur & $ffff
        cmp #VAR_MAX
        bcs vl_no
        lda vcur & $ffff
        tay                     ; Y = slot for vcmp_slot
        jsr vcmp_slot
        bcs vl_yes
        inc vcur & $ffff
        bra vl_l
vl_yes: lda vcur & $ffff
        sta vslot & $ffff
        sep #$30
        sec
        rts
vl_no:  sep #$30
        clc
        rts

; vcmp_slot: Y = slot; C=1 if vars[Y*VAR_SLOT] name == vartmp. 16-bit in/out.
vcmp_slot:
        tya
        jsr vslot_addr          ; PTR = slot name addr
        sep #$30
        ldy #0
vc_l:   lda (PTR),y
        cmp vartmp & $ffff,y
        bne vc_no
        cmp #0
        beq vc_yes
        iny
        bra vc_l
vc_yes: rep #$30
        sec
        rts
vc_no:  rep #$30
        clc
        rts

; var_set: vartmp = name, varval = value (NUL). Find-or-create, copy. 16-bit.
var_set:
        rep #$30
        jsr var_lookup
        rep #$30                ; var_lookup exits 8-bit; re-pin before 16-bit code
        bcs vs_go
        stz vcur & $ffff
vs_f:   lda vcur & $ffff
        cmp #VAR_MAX
        bcs vs_rts              ; table full: drop silently
        lda vcur & $ffff
        jsr vslot_addr          ; PTR = slot name (vcur)
        sep #$30
        ldy #0
        lda (PTR),y
        rep #$30
        bne vs_fn
        lda vcur & $ffff
        sta vslot & $ffff
        bra vs_go
vs_fn:  inc vcur & $ffff
        bra vs_f
vs_go:  rep #$30
        lda vslot & $ffff
        jsr vslot_addr          ; PTR = slot name
        sep #$30
        ldy #0
vsn_l:  lda vartmp & $ffff,y
        sta (PTR),y
        beq vsn_d
        iny
        cpy #15                 ; slot name field is 16 B
        bcs vsn_d
        bra vsn_l
vsn_d:  rep #$30
        lda PTR & $ffff
        clc
        adc #16
        sta PTR2 & $ffff        ; PTR2 = slot value addr
        sep #$30
        ldy #0
vsv_l:  lda varval & $ffff,y
        sta (PTR2),y
        beq vsv_d
        iny
        cpy #127
        bcs vsv_d
        bra vsv_l
vsv_d:  rep #$30
vs_rts:  rts

; emit_var: vslot -> append slot value to wbuf. 8-bit.
emit_var:
        rep #$30
        lda vslot & $ffff
        jsr vslot_addr
        lda PTR & $ffff
        clc
        adc #16
        sta PTR & $ffff
        sep #$30
        ldy #0
ev_l:   lda (PTR),y
        beq ev_d
        jsr wput
        iny
        bra ev_l
ev_d:   rts

; emit_param: pnum -> append params[pnum*128] to wbuf. 8-bit.
emit_param:
        rep #$30
        lda pnum & $ffff
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; pnum*128
        clc
        adc #(params & $ffff)
        sta PTR & $ffff
        sep #$30
        ldy #0
ep2_l:  lda (PTR),y
        beq ep2_d
        jsr wput
        iny
        bra ep2_l
ep2_d:  rts

; mslot_addr: A = match index -> PTR = matchbuf + A*32. 16-bit.
mslot_addr:
        rep #$30
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(matchbuf & $ffff)
        sta PTR & $ffff
        rts

; glob_word: glob wbuf (wglb set) into globuf. Saves LINE_DP + scan cursor
; (expbuf/exsav) because READDIR dirents land at DP $08. 8-bit in/out.
glob_word:
        rep #$30
        stz mcount & $ffff
        lda #$FFFF
        sta gslash & $ffff
        sep #$30
        ldx #0
gws_l:  lda LINE_DP,x
        sta expbuf & $ffff,x
        inx
        cpx #62
        bne gws_l
        ; last '/' in wbuf
        ldy #0
gw_sl:  cpy wlen & $ffff
        bcs gw_sld
        lda wbuf & $ffff,y
        cmp #'/'
        bne gw_sln
        rep #$30                ; 16-bit store: gslash is a .word, the 8-bit sty
        sty gslash & $ffff      ; left the $FF high byte and 16-bit readers saw
        sep #$30                ; garbage (e.g. patlen) past wlen
gw_sln: iny
        bra gw_sl
gw_sld: rep #$30                ; reached from 8-bit loop; pin 16-bit
        lda gslash & $ffff
        cmp #$FFFF
        beq gw_pall
        inc a
        sta pidx & $ffff        ; pattern start in wbuf
        lda wlen & $ffff
        sec
        sbc pidx & $ffff
        sta patlen & $ffff
        bra gw_pd
gw_pall:
        stz pidx & $ffff
        lda wlen & $ffff
        sta patlen & $ffff
gw_pd:  sep #$30
        ldy #0
gw_pc:  cpy patlen & $ffff
        bcs gw_pcd
        rep #$30
        tya
        clc
        adc pidx & $ffff
        tax
        sep #$30
        lda wbuf & $ffff,x
        sta patbuf & $ffff,y
        iny
        bra gw_pc
gw_pcd: lda #0
        sta patbuf & $ffff,y
        ; build dir path into LINE_DP (bank-0 DP, needed by IO_OPEN)
        rep #$30
        lda gslash & $ffff
        cmp #$FFFF
        bne gw_dp1
        sep #$30
        ldx #0
gw_cd:  lda $60,x               ; cwd
        sta LINE_DP,x
        beq gw_dpd
        inx
        bra gw_cd
gw_dp1: rep #$30                ; reached from the 16-bit compare above
        cmp #0
        bne gw_dp2
        sep #$30
        lda #'/'
        sta LINE_DP
        lda #0
        sta LINE_DP+1
        bra gw_dpd
gw_dp2: sep #$30
        ldx #0
gw_dl:  cpx gslash & $ffff
        bcs gw_dld
        lda wbuf & $ffff,x
        sta LINE_DP,x
        inx
        bra gw_dl
gw_dld: lda #0
        sta LINE_DP,x
gw_dpd: rep #$30
        lda dpbase & $ffff
        clc
        adc #LINE_DP
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs gw_nom
        sta gfd & $ffff
        lda gfd & $ffff
        ldy #2                  ; REWIND
        cop #IO_CTL
gw_rl:  rep #$30                ; loop head: pin 16-bit (ldy #3/cmp #0 widths)
        lda gfd & $ffff
        ldy #3                  ; READDIR: dirent -> DP $08 (len), $0C (name)
        cop #IO_CTL
        bcs gw_rend
        cmp #0
        beq gw_rend
        sep #$30
        lda $08
        sta nlen & $ffff
        ldx #0
gw_nc:  cpx nlen & $ffff
        bcs gw_ncd
        lda $0C,x
        sta namebuf & $ffff,x
        inx
        bra gw_nc
gw_ncd: lda #0
        sta namebuf & $ffff,x
        jsr wildmatch
        sep #$30                ; wildmatch exits 8-bit X/Y; keep ca65 in sync
        bcc gw_rl2
        rep #$30
        lda mcount & $ffff
        cmp #32
        bcs gw_rl2
        jsr mslot_addr          ; A = mcount -> PTR = matchbuf + mcount*32
        sep #$30
        ldy #0
gw_mc:  lda namebuf & $ffff,y
        sta (PTR),y
        beq gw_mcd
        iny
        bra gw_mc
gw_mcd: rep #$30
        inc mcount & $ffff
gw_rl2: bra gw_rl
gw_rend: rep #$30
        lda gfd & $ffff
        cop #IO_CLOSE
gw_nom: rep #$30                ; restore LINE_DP (dirents clobbered DP $08-$27)
        ldx #0
gw_rs:  lda expbuf & $ffff,x
        sta LINE_DP,x
        inx
        cpx #62
        bne gw_rs
        lda mcount & $ffff
        bne gw_em
        sep #$30
        jsr emit_word           ; no match: literal word passes through
        sep #$30
        rts
gw_em:  jsr sort_matches
        rep #$30
        stz gidx & $ffff
gw_el:  rep #$30
        lda gidx & $ffff
        cmp mcount & $ffff
        bcs gw_ed
        lda outlen & $ffff
        beq gw_ns
        lda #' '
        jsr gput                ; separator, capped
gw_ns:  rep #$30                ; dir prefix wbuf[0..gslash] ("/" if gslash==0)
        lda gslash & $ffff
        cmp #$FFFF
        beq gw_pfxd
        cmp #0
        bne gw_pfxw
        lda #'/'
        jsr gput
        bra gw_pfxd
gw_pfxw: lda gslash & $ffff
        inc a                   ; include the '/' itself in the prefix
        sta patlen & $ffff
        ldx #0
gw_pfx: cpx patlen & $ffff
        bcs gw_pfxd
        lda wbuf & $ffff,x
        jsr gput
        inx
        bra gw_pfx
gw_pfxd: rep #$30
        lda gidx & $ffff
        jsr mslot_addr          ; PTR = matchbuf + gidx*32
        sep #$30
        jsr emit_raw            ; match name, no separator
        rep #$30
        inc gidx & $ffff
        jmp gw_el
gw_ed:  sep #$30
        rts

; wildmatch: C=1 if patbuf (pattern) matches namebuf. 8-bit in/out.
wildmatch:
        rep #$30
        stz pidx & $ffff
        stz nidx & $ffff
        lda #$FFFF
        sta starp & $ffff
        sep #$30
wm_l:   ldx pidx & $ffff
        lda patbuf & $ffff,x
        beq wm_pe
        cmp #'*'
        beq wm_star
        cmp #'?'
        beq wm_q
        ldy nidx & $ffff
        cmp namebuf & $ffff,y
        bne wm_bt
        rep #$30
        inc pidx & $ffff
        inc nidx & $ffff
        sep #$30
        jmp wm_l
wm_q:   ldy nidx & $ffff
        lda namebuf & $ffff,y
        beq wm_bt
        rep #$30
        inc pidx & $ffff
        inc nidx & $ffff
        sep #$30
        bra wm_l
wm_star:
        rep #$30
        inc pidx & $ffff
        sep #$30
        ldx pidx & $ffff
        lda patbuf & $ffff,x
        cmp #'*'
        beq wm_star
        cmp #0
        beq wm_yes              ; trailing '*'
        rep #$30
        lda pidx & $ffff
        sta starp & $ffff
        lda nidx & $ffff
        sta starn & $ffff
        sep #$30
        bra wm_l
wm_pe:  ldy nidx & $ffff
        lda namebuf & $ffff,y
        beq wm_yes
wm_bt:  rep #$30
        lda starp & $ffff
        cmp #$FFFF
        beq wm_no
        sta pidx & $ffff
        lda starn & $ffff
        clc
        adc #1
        sta starn & $ffff
        sta nidx & $ffff
        sep #$30
        jmp wm_l
wm_yes: sep #$30
        sec
        rts
wm_no:  sep #$30
        clc
        rts

; gstrcmp: PTR/PTR2 = two NUL strings; C=1 if (PTR) > (PTR2). 8-bit.
gstrcmp:
        sep #$30
        ldy #0
gs_l:   lda (PTR),y
        cmp (PTR2),y
        bne gs_d
        cmp #0
        beq gs_eq
        iny
        bra gs_l
gs_d:   bcs gs_gt
        clc
        rts
gs_gt:  sec
        rts
gs_eq:  clc
        rts

; sort_matches: insertion sort of matchbuf[0..mcount) 32B slots. 16-bit.
sort_matches:
        rep #$30
        lda #1
        sta gidx & $ffff
sm_o:   lda gidx & $ffff
        cmp mcount & $ffff
        bcc sm_oc
        jmp sm_done
sm_oc:
        lda gidx & $ffff
        jsr mslot_addr          ; PTR = slot[gidx]
        sep #$30
        ldy #0
sm_k:   lda (PTR),y
        sta srtkey & $ffff,y
        iny
        cpy #32
        bne sm_k
        rep #$30
        lda gidx & $ffff
        sec
        sbc #1
        sta gjn & $ffff
sm_w:   lda gjn & $ffff
        cmp #$FFFF
        beq sm_ins
        lda gjn & $ffff
        jsr mslot_addr          ; PTR = slot[j]
        lda #(srtkey & $ffff)
        sta PTR2 & $ffff
        sep #$30
        jsr gstrcmp             ; C=1 if slot[j] > key
        rep #$30
        bcc sm_ins
        ; slot[j+1] = slot[j]
        lda gjn & $ffff
        jsr mslot_addr          ; PTR = slot[j] (src)
        lda PTR & $ffff
        sta PTR2 & $ffff        ; PTR2 = src
        lda gjn & $ffff
        inc a
        jsr mslot_addr          ; PTR = slot[j+1] (dest)
        sep #$30
        ldy #0
sm_m:   lda (PTR2),y
        sta (PTR),y
        iny
        cpy #32
        bne sm_m
        rep #$30
        dec gjn & $ffff
        bra sm_w
sm_ins: lda gjn & $ffff
        inc a
        jsr mslot_addr          ; PTR = slot[j+1] (dest)
        lda #(srtkey & $ffff)
        sta PTR2 & $ffff
        sep #$30
        ldy #0
sm_i:   lda (PTR2),y
        sta (PTR),y
        iny
        cpy #32
        bne sm_i
        rep #$30
        inc gidx & $ffff
        jmp sm_o
sm_done: rts

; chk_for: C=1 if LINE_DP starts with "for" + boundary and foract==0. Any mode.
chk_for:
        lda foract & $ffff
        and #$00FF
        bne cf_no
        sep #$20
        lda LINE_DP
        cmp #'f'
        bne cf_no
        lda LINE_DP+1
        cmp #'o'
        bne cf_no
        lda LINE_DP+2
        cmp #'r'
        bne cf_no
        lda LINE_DP+3
        cmp #' '
        beq cf_yes
        cmp #'('
        beq cf_yes
cf_no:  rep #$30
        clc
        rts
cf_yes: rep #$30
        sec
        rts

; do_for: LINE_DP = "for ( name in words ) { body }".  Enters/exits 16-bit.
; X = line index (DP cells are dp/dp,X only - never ,y), Y = scratch write
; index. Positions saved in cells.
do_for: sep #$20
        bra df_syn_t0
df_syn_t: jmp df_syn
df_syn_t0:
        ldx #3                  ; past "for"
df_sp1: lda LINE_DP,x
        beq df_syn_t
        cmp #' '
        beq df_sp1n
        cmp #'('
        bne df_syn_t
        bra df_paren
df_sp1n: inx
        bra df_sp1
df_paren: inx
df_sp2: lda LINE_DP,x
        beq df_syn_t
        cmp #' '
        beq df_sp2n
        bra df_name
df_sp2n: inx
        bra df_sp2
df_name: ldy #0
df_nl:  lda LINE_DP,x
        beq df_syn_t
        cmp #' '
        beq df_nend
        cmp #')'
        beq df_nend
        cpy #15                 ; vartmp is 16 B: keep room for the NUL
        bcs df_nend
        sta vartmp & $ffff,y
        iny
        inx
        bra df_nl
df_nend: lda #0
        sta vartmp & $ffff,y
df_sp3: lda LINE_DP,x
        beq df_syn_t
        cmp #' '
        beq df_sp3n
        bra df_in
df_sp3n: inx
        bra df_sp3
df_in:  lda LINE_DP,x
        cmp #'i'
        bne df_syn_t
        lda LINE_DP+1,x
        cmp #'n'
        bne df_syn_t
        lda LINE_DP+2,x
        cmp #' '
        beq df_inok
        cmp #0
        beq df_syn_t
        bra df_syn_t
df_inok: inx
        inx
df_sp4: lda LINE_DP,x
        cmp #' '
        beq df_sp4n
        cmp #')'
        beq df_list
        cmp #0
        beq df_syn_t
        bra df_list
df_sp4n: inx
        bra df_sp4
df_syn_t2: jmp df_syn
df_list: stx liststart & $ffff  ; x = first word of the list
        ; scan to ')' -> closep
        lda #0
        sta i & $ffff
df_sc:  lda LINE_DP,x
        beq df_syn_t2
        cmp #')'
        beq df_gotclose
        inx
        bra df_sc
df_gotclose:
        stx closep & $ffff
        inx
df_sp5: lda LINE_DP,x
        beq df_syn_t2
        cmp #' '
        beq df_sp5n
        cmp #'{'
        bne df_syn_t2
        bra df_body
df_sp5n: inx
        bra df_sp5
df_body: inx
        stx bodystart & $ffff
        lda #1
        sta i & $ffff           ; brace depth
df_bd:  lda LINE_DP,x
        beq df_syn_t2
        cmp #'{'
        bne df_bd1
        inc i & $ffff
df_bd1: cmp #'}'
        bne df_bd2
        dec i & $ffff
        lda i & $ffff
        beq df_bend
df_bd2: inx
        bra df_bd
df_bend: stx bodyend & $ffff   ; x = index of matching '}'
        ; copy body [bodystart, bodyend) into forbuf, NUL-terminated
        ldx bodystart & $ffff   ; read idx
        ldy #0                  ; forbuf write idx
df_bc:  cpx bodyend & $ffff
        beq df_bcd
        cpy #FORBUF_MAX         ; forbuf ceiling: NUL goes at forbuf[y]
        bcs df_bcd
        lda LINE_DP,x
        sta forbuf & $ffff,y
        inx
        iny
        bra df_bc
df_bcd: lda #0
        sta forbuf & $ffff,y
        ; run: for each word in [liststart, closep): set varval, run body
        lda #1
        sta foract & $ffff
        ; align linebuf with LINE_DP (exec_line stripped leading spaces into
        ; LINE_DP): liststart/closep are LINE_DP offsets, so df_wl must index
        ; a linebuf with identical content (df_runbody rewrites LINE_DP)
        ldx #0
df_al:  lda LINE_DP,x
        sta linebuf & $ffff,x
        inx
        cpx #62
        bne df_al
        ldx liststart & $ffff
df_wl:  lda linebuf & $ffff,x   ; word list scanned from linebuf: df_runbody rewrites LINE_DP
        beq df_wdone
        cmp #')'
        beq df_wdone
        cmp #' '
        beq df_wln
        ldy #0
df_wc:  lda linebuf & $ffff,x
        beq df_wend
        cmp #')'
        beq df_wend
        cmp #' '
        beq df_wend
        sta varval & $ffff,y
        inx
        iny
        bra df_wc
df_wend: lda #0
        sta varval & $ffff,y
        sty varlen & $ffff
        stx fxsav & $ffff       ; df_runbody clobbers X
        rep #$30
        jsr var_set             ; bind loop var in the var table
        sep #$20
        jsr df_runbody
        ldx fxsav & $ffff
        bra df_wl
df_wln:  inx
        bra df_wl
df_wdone: lda #0
        sta foract & $ffff
        rep #$30
        rts

df_syn: rep #$30
        lda #1
        ldx #(errsyn & $ffff)
        ldy #errsynlen
        cop #IO_WRITE
        rts

; df_runbody: run forbuf (stmts separated by ';') with the current varval.
; 8-bit in/out.
df_runbody:
        sep #$20                ; set M so ca65 emits 8-bit immediates below
        ldy #0
df_bl:  ldx #0
df_bc2: lda forbuf & $ffff,y
        beq df_bend2
        cmp #';'
        beq df_bend2
        sta LINE_DP,x
        inx
        iny
        bra df_bc2
df_bend2:
        lda #0
        sta LINE_DP,x
        cpx #0
        beq df_bnext
        phy
        rep #$30
        jsr expand_line
        bcs df_cap
        jsr exec_dp
        sep #$20
        ply
        bra df_bnext
df_cap: jsr ex_capacity
        sep #$20
        ply
        rts
df_bnext:
        lda forbuf & $ffff,y
        beq df_bdone
        iny                     ; skip ';'
        bra df_bl
df_bdone: rts

; ---- Step 7: if/else + builtins true/false/unset/return/read/let/test ----

; chk_if: LINE_DP starts with "if " or "if(" -> C=1
chk_if: sep #$20
        lda LINE_DP
        cmp #'i'
        bne cif_no
        lda LINE_DP+1
        cmp #'f'
        bne cif_no
        lda LINE_DP+2
        cmp #' '
        beq cif_yes
        cmp #'('
        beq cif_yes
cif_no: rep #$30
        clc
        rts
cif_yes: rep #$30
        sec
        rts

; do_if: LINE_DP = "if <cond> { then } [else { else }]". Blocks are saved to
; forbuf/expbuf, cond is compacted to LINE_DP start and run via exec_dp.
do_if:  sep #$20
        ldx #2
di_sp:  lda LINE_DP,x
        bne trx_3
        jmp di_syn
        trx_3:
        cmp #' '
        beq di_spn
        bra di_cs
di_spn: inx
        bra di_sp
di_cs:  stx liststart & $ffff    ; cond start
di_sc:  lda LINE_DP,x
        bne trx_4
        jmp di_syn
        trx_4:
        cmp #'{'
        beq di_cb
        inx
        bra di_sc
di_cb:  stx closep & $ffff       ; x = then '{'
        inx
        stx bodystart & $ffff    ; then-block start
        lda #1
        sta i & $ffff           ; brace depth
di_bd:  lda LINE_DP,x
        bne trx_5
        jmp di_syn
        trx_5:
        cmp #'{'
        bne di_bd1
        inc i & $ffff
di_bd1: cmp #'}'
        bne di_bd2
        dec i & $ffff
        lda i & $ffff
        and #$00FF
        beq di_bend
di_bd2: inx
        bra di_bd
di_bend: stx bodyend & $ffff     ; x = then '}'
        ; optional else { ... }
        lda #$FF
        sta elsest & $ffff
        inx
di_sp2: lda LINE_DP,x
        beq di_nelse
        cmp #' '
        beq di_sp2n
        cmp #'e'
        bne di_nelse
        lda LINE_DP+1,x
        cmp #'l'
        bne di_nelse
        lda LINE_DP+2,x
        cmp #'s'
        bne di_nelse
        lda LINE_DP+3,x
        cmp #'e'
        bne di_nelse
        inx
        inx
        inx
        inx
di_sp3: lda LINE_DP,x
        bne trx_6
        jmp di_syn
        trx_6:
        cmp #' '
        beq di_sp3n
        cmp #'{'
        beq di_eth
        jmp di_syn
di_sp3n: inx
        bra di_sp3
di_sp2n: inx
        bra di_sp2
di_eth:  ; x at else '{'
        inx
        stx elsest & $ffff
        lda #1
        sta i & $ffff
di_ebd: lda LINE_DP,x
        bne trx_8
        jmp di_syn
        trx_8:
        cmp #'{'
        bne di_ebd1
        inc i & $ffff
di_ebd1: cmp #'}'
        bne di_ebd2
        dec i & $ffff
        lda i & $ffff
        and #$00FF
        beq di_ebend
di_ebd2: inx
        bra di_ebd
di_ebend: stx elseend & $ffff
        bra di_copy
di_nelse:
di_copy:
        ; save then-block -> forbuf
        ldx bodystart & $ffff
        ldy #0
di_ct: cpx bodyend & $ffff
        beq di_ctd
        lda LINE_DP,x
        sta forbuf & $ffff,y
        inx
        iny
        bra di_ct
di_ctd: lda #0
        sta forbuf & $ffff,y
        ; save else-block -> expbuf if present
        lda elsest & $ffff
        cmp #$FF
        beq di_cc
        ldx elsest & $ffff
        ldy #0
di_ce: cpx elseend & $ffff
        beq di_ced
        lda LINE_DP,x
        sta expbuf & $ffff,y
        inx
        iny
        bra di_ce
di_ced: lda #0
        sta expbuf & $ffff,y
        ; compact cond [liststart, closep) to LINE_DP, trimming trailing spaces
di_cc:  ; copy cond [liststart, closep) into linebuf (exec_line stages it to LINE_DP)
        ldx liststart & $ffff
        ldy #0
di_cp:  cpx closep & $ffff
        beq di_cpd
        cpy #255                ; linebuf is 256 B
        bcs di_cpd
        lda LINE_DP,x           ; dp,X: bank-0 line
        sta linebuf & $ffff,y   ; abs,Y: image bank
        inx
        iny
        bra di_cp
di_cpd: lda #0
        sta linebuf & $ffff,y
        dey
di_tr:  cpy #$FF
        beq di_run
        lda linebuf & $ffff,y
        cmp #' '
        bne di_run
        lda #0
        sta linebuf & $ffff,y
        dey
        bra di_tr
di_run: rep #$30
        jsr exec_line           ; cond pipeline -> lastst
        sep #$20
        lda lastst & $ffff
        and #$00FF
        bne di_else
        ; run then-block (forbuf)
        jsr df_runbody
        rep #$30
        rts
di_else:
        sep #$20                ; reached from 8-bit mode: pin before the cmp
        lda elsest & $ffff
        cmp #$FF
        beq di_nel
        ; copy expbuf (else-block) -> forbuf, then run
        ldx #0
di_ec: cpx #FORBUF_MAX         ; forbuf ceiling: else block must fit + NUL
        bcs di_ecn
        lda expbuf & $ffff,x
        sta forbuf & $ffff,x
        beq di_ecd
        inx
        bra di_ec
di_ecn: lda #0
        sta forbuf & $ffff,x
di_ecd: jsr df_runbody
di_nel: rep #$30
        rts
di_syn: rep #$30
        lda #1
        ldx #(errsyn & $ffff)
        ldy #errsynlen
        cop #IO_WRITE
        rts

; ---- Step 7 builtins: true/false/unset/return/read/let/test ----

; arg_to_buf: append ARGV_TBL[i]-th word (DP offset into LINE_DP) at (PTR2)[nlen].
; 8-bit in/out; i = arg index, nlen = write cursor.
arg_to_buf:
        sep #$30
        lda i & $ffff
        asl a
        clc
        adc #ARGV_TBL
        tax
        lda $00,x               ; dp,X: DP offset of the word
        tax                     ; X = source cursor
atb_l:  lda $00,x
        ldy nlen & $ffff
        cpy #15                 ; callers point PTR2 at vartmp (16 B)
        bcs atb_nul
        sta (PTR2),y
        cmp #0                  ; A = byte just stored (sta does not set flags)
        beq atb_d
        iny
        sty nlen & $ffff
        inx
        bra atb_l
atb_nul: lda #0
        sta (PTR2),y           ; truncated: force NUL within the buffer
atb_d:  rts

; dec_parse: decimal string at (PTR) -> A = u16. 16-bit in/out.
dec_parse:
        rep #$30
        stz decv & $ffff
        ldy #0
dp_l:   sep #$20
        lda (PTR),y
        beq dp_d
        cmp #'0'
        bcc dp_d
        cmp #'9'+1
        bcs dp_d
        and #$0F
        rep #$30
        and #$00FF              ; 8-bit and #$0F keeps A's stale hi byte
        sta drem & $ffff        ; own scratch: callers keep operands in sx/rem
        lda decv & $ffff
        asl a
        sta dtmp & $ffff        ; *2
        asl a
        asl a                   ; *8
        clc
        adc dtmp & $ffff        ; *10
        clc
        adc drem & $ffff
        sta decv & $ffff
        iny
        bra dp_l
dp_d:   rep #$30
        lda decv & $ffff
        rts

; dec_emit: decv -> decimal ASCII at varval (NUL). 16-bit in/out.
dec_emit:
        rep #$30
        lda decv & $ffff
        stz decv+1 & $ffff
        stz varlen & $ffff
        sep #$30
        ldy #0
de_l:   jsr div10               ; decv /= 10, A = digit
        sep #$30
        clc
        adc #'0'
        sta decbuf & $ffff,y
        iny
        lda decv & $ffff
        ora decv+1 & $ffff
        bne de_l
de_e:   dey
        lda decbuf & $ffff,y
        phy
        ldy varlen & $ffff
        sta varval & $ffff,y
        inc varlen & $ffff
        ply
        cpy #0
        bne de_e
        ldy varlen & $ffff
        lda #0
        sta varval & $ffff,y
        rep #$30
        rts

bi_true:
        rep #$30
        stz lastst & $ffff
        rts
bi_false:
        rep #$30
        lda #1
        sta lastst & $ffff
        rts

; bi_unset: unset varname -> free the var slot
bi_unset:
        rep #$30
        lda #1
        sta i & $ffff
        cmp argi & $ffff
        bcs biu_ok
        lda #(vartmp & $ffff)
        sta PTR2
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf
        rep #$30
        jsr var_lookup
        bcc biu_ok
        rep #$30
        lda vslot & $ffff
        jsr vslot_addr          ; PTR = slot name addr
        sep #$20
        ldy #0
        lda #0
        sta (PTR),y
biu_ok: rep #$30
        stz lastst & $ffff
        rts

; bi_return: retflag=1; with arg, $? = arg
bi_return:
        rep #$30
        lda #1
        sta retflag & $ffff
        lda #1
        sta i & $ffff
        cmp argi & $ffff
        bcs bir_d
        lda #(varval & $ffff)
        sta PTR
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf
        rep #$30
        jsr dec_parse
        sta lastst & $ffff
bir_d:  rts

; bi_read: read var <- one line from stdin (echoed), no history push
bi_read:
        rep #$30
        lda #1
        sta i & $ffff
        cmp argi & $ffff
        bcs bire
        lda #(vartmp & $ffff)
        sta PTR2
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf          ; vartmp = var name
        rep #$30
        lda #(varval & $ffff)
        sta le_buf & $ffff
        lda #VARVAL_MAX
        sta le_cap & $ffff
        stz le_hist & $ffff     ; plain line: no arrows, no history push
        jsr line_edit           ; varval = NUL-terminated line
        rep #$30
        jsr var_set
        rep #$30
        stz lastst & $ffff
bire:   rts

; bi_let: `let name = expr...` — join expr words, evaluate u16, bind name
bi_let:  rep #$30
        lda #1
        sta i & $ffff
        cmp argi & $ffff
        bcc trx_9
        jmp blet_err
        trx_9:
        lda #(vartmp & $ffff)
        sta PTR2
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf          ; vartmp = name
        rep #$30
        lda #2
        sta i & $ffff
        cmp argi & $ffff
        bcc trx_10
        jmp blet_err
        trx_10:
        lda #(expbuf & $ffff)
        sta PTR2
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf
        lda expbuf & $ffff
        cmp #'='
        bne blet_err
        lda expbuf+1 & $ffff
        bne blet_err
        ; join args 3.. into forbuf with spaces
        rep #$30
        lda #3
        sta i & $ffff
        lda #(forbuf & $ffff)
        sta PTR2
        stz nlen & $ffff
blet_j: lda i & $ffff
        cmp argi & $ffff
        bcs blet_ev
        lda nlen & $ffff
        beq blet_ns
        lda #' '
        sep #$20
        ldy nlen & $ffff
        sta forbuf & $ffff,y
        iny
        sty nlen & $ffff
        rep #$30
blet_ns: sep #$30
        jsr arg_to_buf
        rep #$30
        inc i & $ffff
        bra blet_j
blet_ev: rep #$30
        lda nlen & $ffff
        beq blet_err
        sep #$20
        ldy nlen & $ffff
        lda #0
        sta forbuf & $ffff,y
        rep #$30
        lda #(forbuf & $ffff)
        sta PTR2
        stz expi & $ffff
        jsr ev_expr
        bcs blet_err
        sta decv & $ffff
        jsr dec_emit
        rep #$30
        jsr var_set
        rep #$30
        stz lastst & $ffff
        rts
blet_err:
        rep #$30
        lda #1
        sta lastst & $ffff
        rts

; ev_skip: advance expi past spaces in (PTR2). 16-bit in/out.
ev_skip:
        rep #$30
evs_l:  lda expi & $ffff
        tay
        sep #$20
        lda (PTR2),y
        cmp #' '
        bne evs_d
        rep #$30
        inc expi & $ffff
        bra evs_l
evs_d:  rep #$30
        rts

; ev_expr: term (('+'|'-') term)* -> A, C=1 on error. 16-bit in/out.
ev_expr:
        rep #$30
        jsr ev_skip
        jsr ev_term
        bcs evx_e
        sta eacc & $ffff
evx_l:  jsr ev_skip
        lda expi & $ffff
        tay
        sep #$20
        lda (PTR2),y
        beq evx_d8
        cmp #'+'
        beq evx_a
        cmp #'-'
        beq evx_s
        jmp evx_d8              ; any other char ends the expression (e.g. ')')
evx_a:  rep #$30
        inc expi & $ffff
        jsr ev_term
        bcs evx_e
        clc
        adc eacc & $ffff
        sta eacc & $ffff
        bra evx_l
evx_s:  rep #$30
        inc expi & $ffff
        jsr ev_term
        bcs evx_e
        sta rem & $ffff
        lda eacc & $ffff
        sec
        sbc rem & $ffff
        sta eacc & $ffff
        bra evx_l
evx_d8: rep #$30
evx_d:  lda eacc & $ffff
        clc
        rts
evx_e8: rep #$30
evx_e:  sec
        rts

; ev_term: factor (('*'|'/') factor)* -> A, C=1 on error (incl. div by zero)
ev_term:
        rep #$30
        jsr ev_skip
        jsr ev_factor
        bcs evt_e
        sta tacc & $ffff
evt_l:  jsr ev_skip
        lda expi & $ffff
        tay
        sep #$20
        lda (PTR2),y
        beq evt_d8
        cmp #'*'
        beq evt_m
        cmp #'/'
        beq evt_v
        jmp evt_d8              ; any other char ends the term (e.g. '+' or ')')
evt_m:  rep #$30
        inc expi & $ffff
        jsr ev_factor
        bcs evt_e
        sta rem & $ffff
        lda tacc & $ffff
        jsr mul16
        sta tacc & $ffff
        bra evt_l
evt_v:  rep #$30
        inc expi & $ffff
        jsr ev_factor
        bcs evt_e
        sta rem & $ffff
        lda rem & $ffff
        beq evt_e              ; div by zero
        lda tacc & $ffff
        jsr div16
        sta tacc & $ffff
        bra evt_l
evt_d8: rep #$30
evt_d:  lda tacc & $ffff
        clc
        rts
evt_e8: rep #$30
evt_e:  sec
        rts

; ev_factor: number | name | '(' expr ')' | '-' factor -> A, C=1 on error
ev_factor:
        rep #$30
        jsr ev_skip
        lda expi & $ffff
        tay
        sep #$20
        lda (PTR2),y
        bne trx_11
        jmp evf_e8
        trx_11:
        cmp #'('
        beq evf_p
        cmp #'-'
        beq evf_neg
        cmp #'0'
        bcs trx_12
        jmp evf_nm
        trx_12:
        cmp #'9'+1
        bcc trx_12b             ; digit -> evf_num
        jmp evf_nm
        trx_12b:
        jmp evf_num
evf_p:  rep #$30
        inc expi & $ffff
        lda eacc & $ffff
        sta psave & $ffff       ; inner ev_expr reuses eacc: save the outer one
        jsr ev_expr
        bcc trx_13
        jmp evf_e
        trx_13:
        sta facc & $ffff
        lda psave & $ffff
        sta eacc & $ffff        ; restore outer accumulator
        jsr ev_skip
        lda expi & $ffff
        tay
        sep #$20
        lda (PTR2),y
        cmp #')'
        beq trx_14
        jmp evf_e8
        trx_14:
        rep #$30
        inc expi & $ffff
        lda facc & $ffff
        clc
        rts
evf_neg:
        rep #$30
        inc expi & $ffff
        jsr ev_factor
        bcc trx_15
        jmp evf_e
        trx_15:
        eor #$FFFF
        inc a
        clc
        rts
evf_num:
        rep #$30
        stz decv & $ffff
evf_nl: lda expi & $ffff
        tay
        sep #$20
        lda (PTR2),y
        cmp #'0'
        bcc evf_nd
        cmp #'9'+1
        bcs evf_nd
        and #$0F
        rep #$30
        and #$00FF              ; 8-bit and #$0F keeps A's stale hi byte
        sta rem & $ffff
        lda decv & $ffff
        asl a
        sta sx & $ffff
        asl a
        asl a
        clc
        adc sx & $ffff
        clc
        adc rem & $ffff
        sta decv & $ffff
        inc expi & $ffff
        bra evf_nl
evf_nd: rep #$30
        lda decv & $ffff
        clc
        rts
evf_nm:  ; variable name -> vartmp -> lookup -> decimal value (unset = 0)
        rep #$30
        lda #(vartmp & $ffff)
        sta PTR
        stz nlen & $ffff
evf_nc: lda expi & $ffff
        tay
        sep #$20
        lda (PTR2),y
        jsr is_namech
        bcc evf_nd2
        ldy nlen & $ffff
        cpy #15                 ; vartmp is 16 B: keep room for the NUL
        bcs evf_nd2
        sta (PTR),y
        iny
        sty nlen & $ffff
        rep #$30
        inc expi & $ffff
        bra evf_nc
evf_nd2:
        rep #$30
        lda nlen & $ffff
        beq evf_e
        sep #$20
        ldy nlen & $ffff
        lda #0
        sta vartmp & $ffff,y
        rep #$30
        jsr var_lookup
        bcc evf_zero
        rep #$30
        lda vslot & $ffff
        jsr vslot_addr
        lda PTR
        clc
        adc #16
        sta PTR
        jsr dec_parse
        clc
        rts
evf_zero:
        rep #$30
        lda #0
        clc
        rts
evf_e8: rep #$30
evf_e:  sec
        rts

; mul16: A * rem -> A. 16-bit in/out.
mul16:  sta sx & $ffff
        stz decv & $ffff
        lda rem & $ffff
        sta sxnext & $ffff
        ldy #16
mul_l:  lda sxnext & $ffff
        and #1
        beq mul_n
        lda decv & $ffff
        clc
        adc sx & $ffff
        sta decv & $ffff
mul_n:  lda sx & $ffff
        asl a
        sta sx & $ffff
        lda sxnext & $ffff
        lsr a
        sta sxnext & $ffff
        dey
        bne mul_l
        lda decv & $ffff
        rts

; div16: A / rem -> A (u16 quotient). 16-bit in/out; rem must be != 0.
; Restoring division: R = (R<<1)|dividend_bit; if R>=divisor {R-=divisor; Q bit 1}
div16:  sta sx & $ffff          ; dividend, shifted out MSB first
        lda rem & $ffff
        sta sxnext & $ffff      ; divisor
        stz drem & $ffff        ; remainder
        stz decv & $ffff        ; quotient
        ldy #16
dv_l:   lda sx & $ffff
        rol a                   ; next dividend bit -> C
        sta sx & $ffff
        lda drem & $ffff
        rol a                   ; R = (R<<1) | C
        sta drem & $ffff
        sec
        sbc sxnext & $ffff      ; R - divisor
        bcc dv_no
        sta drem & $ffff        ; R -= divisor
        lda decv & $ffff
        rol a                   ; Q = (Q<<1) | 1 (C=1 from successful sbc)
        sta decv & $ffff
        bra dv_n
dv_no:  lda decv & $ffff
        asl a                   ; Q = Q<<1 (C=0 from the borrow)
        sta decv & $ffff
dv_n:   dey
        bne dv_l
        lda decv & $ffff
        rts

; bufcmp: C=1 if expbuf == forbuf (NUL-terminated). 8-bit in/out.
bufcmp: ldy #0
bc_l:   lda expbuf & $ffff,y
        cmp forbuf & $ffff,y
        bne bc_no
        cmp #0
        beq bc_yes
        iny
        bra bc_l
bc_yes: sec
        rts
bc_no:  clc
        rts

; bt_file: file test on path in forbuf; A(low) = mode 'e'/'f'/'d'/'s' -> C=1 pass.
; 8-bit in/out. Stages path via LINE_DP (bank-0), saves/restores it in wbuf.
bt_file:
        sta rem & $ffff         ; mode char
        ldx #0
bf_sv:  lda LINE_DP,x
        sta wbuf & $ffff,x
        inx
        cpx #62
        bne bf_sv
        ldx #0
bf_cp:  lda forbuf & $ffff,x
        sta LINE_DP,x
        beq bf_cd
        inx
        bra bf_cp
bf_cd:  rep #$30
        lda dpbase & $ffff
        clc
        adc #LINE_DP
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs bf_rsclc
        sta gfd & $ffff
        sep #$20
        lda rem & $ffff
        cmp #'e'
        beq bf_pass
        cmp #'f'
        beq bf_isfile
        cmp #'d'
        beq bf_isdir
        cmp #'s'
        beq bf_size
        bra bf_fail
bf_isdir:
        rep #$30
        lda gfd & $ffff
        ldy #2
        cop #IO_CTL
        lda gfd & $ffff
        ldy #3
        cop #IO_CTL              ; READDIR: C set = not a directory
        bcs bf_fail
        bra bf_pass
bf_isfile:
        rep #$30
        lda gfd & $ffff
        ldy #2
        cop #IO_CTL
        lda gfd & $ffff
        ldy #3
        cop #IO_CTL
        bcs bf_pass             ; READDIR failed -> regular file
        bra bf_fail
bf_size:
        rep #$30
        lda gfd & $ffff
        ldx #(keybuf & $ffff)
        ldy #1
        cop #IO_READ
        bcs bf_fail
        cmp #0
        beq bf_fail
        bra bf_pass
bf_pass:
        lda gfd & $ffff
        cop #IO_CLOSE
        bra bf_rssec
bf_fail:
        lda gfd & $ffff
        cop #IO_CLOSE
bf_rsclc:
        ldx #0
bf_rs:  lda wbuf & $ffff,x
        sta LINE_DP,x
        inx
        cpx #62
        bne bf_rs
        sep #$20
        clc
        rts
bf_rssec:
        ldx #0
bf_rs2: lda wbuf & $ffff,x
        sta LINE_DP,x
        inx
        cpx #62
        bne bf_rs2
        sep #$20
        sec
        rts

; bi_test: sets $? only. test w | test -z/-n w | test -e/-f/-d/-s f | test a OP b
bi_test:
        rep #$30
        lda argi & $ffff
        cmp #2
        bne bt_n2
        lda #1
        sta i & $ffff
        rep #$30
        lda #(expbuf & $ffff)
        sta PTR2
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf
        lda expbuf & $ffff
        rep #$30
        beq trx_16
        jmp bt_true
        trx_16:
        jmp bt_false
bt_n2:  rep #$30
        cmp #3
        bne bt_n3
        lda #1
        sta i & $ffff
        lda #(expbuf & $ffff)
        sta PTR2
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf
        rep #$30
        lda #2
        sta i & $ffff
        lda #(forbuf & $ffff)
        sta PTR2
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf
        sep #$20
        lda expbuf & $ffff
        cmp #'-'
        beq trx_18
        jmp bt_syn
        trx_18:
        lda expbuf+1 & $ffff
        cmp #'z'
        beq bt_z
        cmp #'n'
        beq bt_n
        cmp #'e'
        beq bt_fe
        cmp #'f'
        beq bt_fe
        cmp #'d'
        beq bt_fe
        cmp #'s'
        beq bt_fe
        jmp bt_syn
bt_z:   lda forbuf & $ffff
        bne trx_20
        jmp bt_true
        trx_20:
        jmp bt_false
bt_n:   lda forbuf & $ffff
        beq trx_22
        jmp bt_true
        trx_22:
        jmp bt_false
bt_fe:  lda expbuf+1 & $ffff
        jsr bt_file
        bcc trx_24
        jmp bt_true
        trx_24:
        jmp bt_false
bt_n3:  rep #$30
        cmp #4
        beq trx_26
        jmp bt_syn
trx_26: rep #$30
        lda #1
        sta i & $ffff
        lda #(expbuf & $ffff)
        sta PTR2
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf
        rep #$30
        lda #2
        sta i & $ffff
        lda #(vartmp & $ffff)
        sta PTR2
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf
        rep #$30
        lda #3
        sta i & $ffff
        lda #(forbuf & $ffff)
        sta PTR2
        stz nlen & $ffff
        sep #$30
        jsr arg_to_buf
        sep #$20
        lda vartmp & $ffff
        cmp #'='
        beq bt_eq
        cmp #'!'
        beq bt_neck
        cmp #'-'
        beq bt_numop
        jmp bt_syn
bt_neck:
        lda vartmp+1 & $ffff
        cmp #'='
        beq trx_28
        jmp bt_syn
        trx_28:
        jsr bufcmp
        bcc trx_29
        jmp bt_false
        trx_29:
        jmp bt_true
bt_eq:  jsr bufcmp
        bcc trx_31
        jmp bt_true
        trx_31:
        jmp bt_false
bt_numop:
        rep #$30
        lda #(expbuf & $ffff)
        sta PTR
        jsr dec_parse
        sta sx & $ffff
        lda #(forbuf & $ffff)
        sta PTR
        jsr dec_parse
        sta rem & $ffff
        sep #$20
        lda vartmp+1 & $ffff
        cmp #'e'
        beq bt_cmp_eq
        cmp #'n'
        beq bt_cmp_ne
        cmp #'l'
        beq bt_cmp_l
        cmp #'g'
        beq bt_cmp_g
        bra bt_syn
bt_cmp_eq:
        rep #$30
        lda sx & $ffff
        cmp rem & $ffff
        beq bt_true
        bra bt_false
bt_cmp_ne:
        rep #$30
        lda sx & $ffff
        cmp rem & $ffff
        bne bt_true
        bra bt_false
bt_cmp_l:
        sep #$20                ; reached from 8-bit mode: pin before 8-bit cmp
        lda vartmp+2 & $ffff
        cmp #'t'
        beq bt_cmp_lt
        bra bt_cmp_le
bt_cmp_g:
        sep #$20
        lda vartmp+2 & $ffff
        cmp #'t'
        beq bt_cmp_gt
        bra bt_cmp_ge
bt_cmp_lt:
        rep #$30
        lda sx & $ffff
        cmp rem & $ffff
        bcc bt_true
        bra bt_false
bt_cmp_le:
        rep #$30
        lda sx & $ffff
        cmp rem & $ffff
        bcc bt_true
        beq bt_true
        bra bt_false
bt_cmp_gt:
        rep #$30
        lda rem & $ffff
        cmp sx & $ffff
        bcc bt_true
        bra bt_false
bt_cmp_ge:
        rep #$30
        lda rem & $ffff
        cmp sx & $ffff
        bcc bt_true
        beq bt_true
        bra bt_false
bt_true:
        rep #$30
        stz lastst & $ffff
        rts
bt_false:
        rep #$30
        lda #1
        sta lastst & $ffff
        rts
bt_syn: rep #$30
        lda #2
        sta lastst & $ffff
        rts

; ---- pipelines (Step 3, canvas 28): `a | b | c` ----
; ex_pipe: nstage stages in LINE_DP separated by '|'. Pipes pr[i]/pw[i] are
; wired per stage; the parent closes its pipe cells after each stage so pipe
; EOF becomes visible when the final writer OFT closes; all stage pids are
; waited and lastst = last stage's exit status ($?).
ex_pipe:
        rep #$30                ; entered via jmp from 16-bit code; pin the mode
        lda #0
        sta pix & $ffff
        ldx #0                   ; clear parent's open-pipe flags (D88)
ep_zo:  stz pr_open & $ffff,x
        stz pw_open & $ffff,x
        inx
        inx
        cpx #6
        bcc ep_zo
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
        lda #1
        sta pr_open & $ffff,x   ; parent holds both ends right after IO_PIPE
        sta pw_open & $ffff,x
        inc pix & $ffff
        bra ep_mk
brp_err: jmp ep_err
ep_sp0: lda #0
        sta stg & $ffff
        sta sx & $ffff
ep_l:   ; tokenize stage from line index sx
        lda dtrace_level & $ffff
        beq ep_l_trace_done
        lda #2
        ldx #(msg_pipe_trace & $ffff)
        ldy #msg_pipe_trace_len
        cop #IO_WRITE
ep_l_trace_done:
        rep #$30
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
        stz pr_open & $ffff,x   ; parent's read end is gone (D88)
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
        stz pw_open & $ffff,x   ; parent's write end is gone (D88)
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
        lda pr_open & $ffff,x   ; close only ends the parent still holds:
        beq ep_clp               ; fd numbers get reused, so an unconditional
        lda pr & $ffff,x         ; close could hit a live pipe fd (D88)
        cop #IO_CLOSE
        stz pr_open & $ffff,x
ep_clp: lda pix2 & $ffff
        asl a
        tax
        lda pw_open & $ffff,x
        beq ep_cln
        lda pw & $ffff,x
        cop #IO_CLOSE
        stz pw_open & $ffff,x
ep_cln: inc pix2 & $ffff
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
        bcs rs_1                ; dup-back failed: keep rsv0 open (D88)
        lda rsv0 & $ffff
        cop #IO_CLOSE
        lda #$FFFF
        sta rsv0 & $ffff
rs_1:   lda rsv1 & $ffff
        cmp #$FFFF
        beq rs_d
        ldx #1
        cop #IO_DUP
        bcs rs_d                ; dup-back failed: keep rsv1 open (D88)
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
        ldy #perr1len         ; pathbuf write idx
        ldx rpathp & $ffff    ; X = DP offset of path byte (loop index)
pe_pl:  sep #$20
        lda $00,x              ; dp,X: path byte (DP page lives in bank 0)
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
        lsr a
        lsr a
        lsr a
        lsr a
        jsr pe_hex
        sta pathbuf & $ffff,y
        iny
        pla
        and #$0F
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

; streq: A = image-bank address of NUL-terminated name; compare with the
; line word at w0 (image-bank address, word0 of the current stage). 16-bit in/out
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
bi_dstrace:
        lda argi & $ffff
        cmp #2
        bcc bd_off
        lda #ARGV_TBL+2
        tax
        lda $00,x               ; DP offset of argv[1]
        tax
        lda $00,x               ; first character
        and #$00FF
        cmp #'+'
        beq bd_plus
        cmp #'1'
        beq bd_plus
        cmp #'2'
        beq bd_two
bd_off:
        lda #1
        ldy #11
        bra bd_ctl
bd_plus:
        lda #1
        sta dtrace_level & $ffff
        lda #1
        ldy #12
        bra bd_ctl
bd_two:
        lda #2
        sta dtrace_level & $ffff
        lda #1
        ldy #13
bd_ctl:
        ldx #1
        cop #IO_CTL
        lda #0
        sta lastst & $ffff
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
        lda $00,x               ; dp,X: word image-bank offset from ARGV_TBL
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
be_we:  rep #$30                ; keep ca65's M tracking in step with runtime
        inc i & $ffff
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

; ---- run_file_lines: execute each line of filebuf[0..flen) via linebuf ----
; 16-bit in/out. Stops early if retflag is set (step 7 `return`).
run_file_lines:
        rep #$30
        ldy #0
rfl_l:  cpy flen & $ffff
        bcs rfl_d
        lda retflag & $ffff
        bne rfl_d
        ldx #0
        sep #$20                ; 8-bit A only: Y stays 16-bit for file offsets > 255
rfl_c:  cpy flen & $ffff
        bcs rfl_endl
        cpx #255                ; linebuf is 256 B: cap line length
        bcs rfl_nl
        lda filebuf & $ffff,y
        cmp #10
        beq rfl_nl
        cmp #13
        beq rfl_nl
        sta linebuf & $ffff,x
        iny
        inx
        bra rfl_c
rfl_nl: iny
rfl_endl:
        lda #0
        sta linebuf & $ffff,x
        rep #$30
        sty fcur & $ffff        ; exec_line clobbers Y; keep the file cursor
        jsr exec_line
        ldy fcur & $ffff
        bra rfl_l
rfl_d:  rts

; ---- run_script: rfd = open .rc fd, resbuf = script path. Binds $0-$n from
; ARGV_TBL/argc, saves+restores cwd and the param table, runs the lines ----
run_script:
        rep #$30                ; rfd already stored by the caller (rw_run)
        ; save outer script file state (re-entrancy: this load clobbers filebuf)
        lda flen & $ffff
        sta flensv & $ffff
        lda fcur & $ffff
        sta fcursv & $ffff
        lda rfd & $ffff
        sta rfdsav & $ffff
        ldx #0
rs_fsv: lda filebuf & $ffff,x
        sta filebufsv & $ffff,x
        inx
        cpx #4096
        bne rs_fsv
        ; save cwd (DP $60, 128 B) and params
        ldx #0
rs_csv: lda $60,x
        sta cwdsv & $ffff,x
        inx
        cpx #128
        bne rs_csv
        ldx #0
rs_psv: lda params & $ffff,x
        sta paramssv & $ffff,x
        inx
        cpx #1280
        bne rs_psv
        lda pcount & $ffff
        sta pcountsv & $ffff
        ; read the file, close
        lda rfd & $ffff
        ldx #(filebuf & $ffff)
        ldy #4096
        cop #IO_READ
        bcs rs_rdok
        sta flen & $ffff
rs_rdok: lda rfd & $ffff
        cop #IO_CLOSE
        ; bind $0 = script path, $1.. = argv[1..]; $# = argc
        lda argc & $ffff
        sta pcount & $ffff
        ldx #0
        lda #(resbuf & $ffff)
        sta PTR & $ffff
        sep #$20
rs_p0:  ldy #0
rs_p0l: lda (PTR),y
        beq rs_p0d
        cpx #127
        bcs rs_p0d
        sta params & $ffff,x
        inx
        iny
        bra rs_p0l
rs_p0d: lda #0
        sta params & $ffff,x
        rep #$30
        ; $i (i>=1) = ARGV_TBL[i] word (DP offset into LINE_DP)
        lda #1
        sta i & $ffff
rs_parg:
        lda i & $ffff
        cmp argc & $ffff
        bcs rs_prun
        ; PTR2 = params + i*128 (slot i holds $i; $0 = script path in slot 0)
        lda i & $ffff
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(params & $ffff)
        sta PTR2 & $ffff
        ; w0 = ARGV_TBL[i] (DP offset of the arg word in LINE_DP)
        lda i & $ffff
        asl a
        clc
        adc #ARGV_TBL
        tax
        lda $00,x
        sta w0 & $ffff
        sep #$30
        stz nlen & $ffff
        lda w0 & $ffff
        tax                     ; X = source cursor, starts at the arg word
rs_ac:  lda $00,x               ; dp,X: arg word byte
        ldy nlen & $ffff
        cpy #127
        bcs rs_ad
        sta (PTR2),y
        iny
        sty nlen & $ffff
        inx
        cmp #0
        bne rs_ac
rs_ad:  lda #0
        ldy nlen & $ffff
        sta (PTR2),y
        rep #$30
        inc i & $ffff
        bra rs_parg
rs_prun:
        ; run the script lines
        jsr run_file_lines
        ; restore outer script file state
        ldx #0
rs_frs: lda filebufsv & $ffff,x
        sta filebuf & $ffff,x
        inx
        cpx #4096
        bne rs_frs
        lda flensv & $ffff
        sta flen & $ffff
        lda fcursv & $ffff
        sta fcur & $ffff
        lda rfdsav & $ffff
        sta rfd & $ffff
        ; restore cwd + params
        ldx #0
rs_crs: lda cwdsv & $ffff,x
        sta $60,x
        inx
        cpx #128
        bne rs_crs
        ldx #0
rs_prs: lda paramssv & $ffff,x
        sta params & $ffff,x
        inx
        cpx #1280
        bne rs_prs
        lda pcountsv & $ffff
        sta pcount & $ffff
        rts

; ---- run_rc: /etc/rc.cmd once at boot; $0 = path, $# = 0 ----
run_rc: lda #(rcpath & $ffff)
        sta PTR & $ffff
        ldx #0
rr_p:   txa
        clc
        adc PTR & $ffff
        sta PTR2 & $ffff
        sep #$30
        ldy #0
        lda (PTR2),y
        sta LINE_DP,x
        beq rr_pd
        inx
        rep #$30
        bra rr_p
rr_pd:  rep #$30
        ; save outer script file state (re-entrancy via run_rc's lines)
        lda flen & $ffff
        sta flensv & $ffff
        lda fcur & $ffff
        sta fcursv & $ffff
        lda rfd & $ffff
        sta rfdsav & $ffff
        ldx #0
rr_fsv: lda filebuf & $ffff,x
        sta filebufsv & $ffff,x
        inx
        cpx #4096
        bne rr_fsv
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
        bcs rr_cl
        sta flen & $ffff
rr_cl:  lda rfd & $ffff
        cop #IO_CLOSE
        ; $0 = rc path, $# = 0
        ldx #0
        lda #(rcpath & $ffff)
        sta PTR & $ffff
        sep #$20
rr_p0:  ldy #0
rr_p0l: lda (PTR),y
        beq rr_p0d
        sta params & $ffff,x
        inx
        iny
        bra rr_p0l
rr_p0d: lda #0
        sta params & $ffff,x
        rep #$30
        stz pcount & $ffff
        jsr run_file_lines
        ; restore outer script file state
        ldx #0
rr_frs: lda filebufsv & $ffff,x
        sta filebuf & $ffff,x
        inx
        cpx #4096
        bne rr_frs
        lda flensv & $ffff
        sta flen & $ffff
        lda fcursv & $ffff
        sta fcur & $ffff
        lda rfdsav & $ffff
        sta rfd & $ffff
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
fcur:    .word 0               ; run_file_lines file cursor (pathlen is IO_WRITE scratch)
histn:   .word 0               ; history ring: entries used (max 5)
histhead: .word 0              ; next ring slot to overwrite
hrecall: .word 0               ; recall cursor ($FFFF = editing a fresh line)
dtrace_level: .word 0          ; 0 off, 1 summary, 2 pipe-per-stage
histbuf: .res 1280             ; 5 x 256 B history lines (interactive only)
elsest:  .word 0               ; do_if else-block start ($FFFF = no else)
elseend: .word 0               ; do_if else-block end
expi:    .word 0               ; let expression cursor
acc:     .word 0               ; let expression accumulator (ev_factor scratch)
eacc:    .word 0               ; ev_expr accumulator (own cell: ev_term nests)
tacc:    .word 0               ; ev_term accumulator (own cell: ev_expr nests)
psave:   .word 0               ; evf_p saves outer eacc across nested ev_expr
facc:    .word 0               ; evf_p inner result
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
le_buf:   .word 0
le_cap:   .word 0
le_hist:  .word 0
le_esc:   .word 0
sxnext:  .word 0
pix:     .word 0
pix2:    .word 0
pmore:   .word 0
pcur:    .word 0
lastst:  .word 0
entry_argc: .res 2
entry_argv: .res 2
w0:      .word 0
xidx:    .word 0
rop:     .res 4
rpath:   .res 8
pr:      .res 6                ; pipe read fds, up to 3
pw:      .res 6                ; pipe write fds
pr_open: .res 6                ; 1 per pipe while the PARENT still holds pr[i]
pw_open: .res 6                ; 1 per pipe while the PARENT still holds pw[i]
pid:     .res 8                ; stage pids, up to 4
keybuf:  .byte 0
varval:  .res 192
varlen:  .word 0
vars:    .res VAR_MAX*VAR_SLOT  ; 8 slots x (16 B name + 128 B value)
vartmp:  .res 16
ch:      .byte 0
expbuf:  .res 256
forbuf:  .res 192
foract:  .byte 0
fxsav:   .word 0               ; do_for word-cursor saved across df_runbody
wlen:    .word 0
wlen2:   .word 0
xcur:    .word 0
wglb:    .word 0
noglob:  .word 0               ; set by set_noglob for let/test lines
outlen:  .word 0
expover: .word 0
dq:      .word 0
sq:      .word 0
pnum:    .word 0
pcount:  .word 0
vslot:   .word 0
vcur:    .word 0
vaddr:   .word 0
gslash:  .word 0
pidx:    .word 0
patlen:  .word 0
nlen:    .word 0
mcount:  .word 0
gfd:     .word 0
gidx:    .word 0
gjn:     .word 0
nidx:    .word 0
starp:   .word 0
starn:   .word 0
decv:    .word 0
rem:     .word 0
drem:    .word 0               ; div16 remainder / dec_parse digit scratch
dtmp:    .word 0               ; dec_parse *2 scratch
wbuf:    .res 256
globuf:  .res 4096
wmax:    .word WBUF_MAX          ; 16-bit cap cell for wput's compare
gmax:    .word GLOBUF_MAX        ; 16-bit cap cell for gput's compare
gchr:    .word 0                 ; gput char scratch (16-bit store at gput entry)
matchbuf: .res 1024
patbuf:  .res 64
namebuf: .res 32
srtkey:  .res 32
decbuf:  .res 16
params:  .res 1280             ; $0-$9, 128 B each
w0abs:   .word 0
argc:    .word 0
has_slash: .word 0
ridx:    .word 0
resbuf:  .res 128
cwdsv:   .res 128
paramssv: .res 1280
pcountsv: .word 0
retflag: .word 0
binpfx:  .byte "/bin/",0
rcsuf:   .byte ".rc",0
exsav:   .word 0               ; expand_line line-cursor saved across $name compare
liststart: .word 0
closep:  .word 0
bodystart: .word 0
bodyend: .word 0
linebuf: .res 256
pathbuf: .res 128
filebuf: .res 4096
; run_script/run_rc re-entrancy: a script line may invoke another .rc, so the
; outer script's file state is saved/restored around the nested run
flensv:  .word 0
fcursv:  .word 0
rfdsav:  .word 0
filebufsv: .res 4096
rcpath:  .byte "/etc/rc.cmd",0
errmsg:  .byte "sh: not found",13,10
errmsglen = *-errmsg
errnf:   .byte "sh: no such dir",13,10
errnflen = *-errnf
errsyn:  .byte "sh: syntax error",13,10
errsynlen = *-errsyn
errcap:  .byte "sh: command line too long",13,10
errcaplen = *-errcap
msg_pipe_trace: .byte "sh: pipe trace",13,10
msg_pipe_trace_len = *-msg_pipe_trace
perr1:   .byte "sh: cannot open "
perr1len = *-perr1
eq_echo: .byte "echo",0
eq_cd:   .byte "cd",0
eq_pwd:  .byte "pwd",0
eq_exit: .byte "exit",0
eq_true:  .byte "true",0
eq_false: .byte "false",0
eq_unset: .byte "unset",0
eq_return: .byte "return",0
eq_read:  .byte "read",0
eq_let:   .byte "let",0
eq_test:  .byte "test",0
eq_dstrace: .byte "dstrace",0
