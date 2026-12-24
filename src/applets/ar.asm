; ar.asm — Phase 3 step 4: on-target .a65 archive tool.
; Archive dialect: "a65", ver u8=2, count u16, index offset u32.
; Members: u8 namelen, basename, u32 size, data (file bytes verbatim).
; Index: repeated u8 symbol length, name, u32 data offset, u32 size;
; a zero length terminates the index.
;   ar c <arch> <f1> [f2...]   create/truncate archive from files
;   ar t <arch>                list member names to stdout (CRLF each)
;   ar x <arch> [dir]          extract all members into dir (default cwd)
; Entry ABI: DP+$10 = argc, DP+$12 = argv table offset, strings at DP $70+.
; DP-page strings are read with X = DP-page offset via lda $00,x (bank 0).

        .setcpu "65816"
        .p816
        .smart  on
        .macpack longbranch

        .include "syscalls.inc"

O_RDONLY   = $0001
O_WRONLY   = $0002
O_CREAT    = $0100
O_TRUNC    = $0200
EAGAIN     = 11

IO_CHUNK   = 512
NAME_CAP   = 40
PATH_DP    = $14               ; bank-0 path scratch, before the fd table
PATH_CAP   = $40-PATH_DP

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase
        sep #$20
        lda $01
        ora #2
        sta $01
        rep #$30
        lda $0010               ; argc
        sta argc
        cmp #3
        bcs arb_037
        jmp au_usage
arb_037:
        lda $0012
        sta argv_dp
        lda #1
        sta arg_idx
        jsr get_arg_dp
        sta cmd                 ; argv[1]
        lda #2
        sta arg_idx
        jsr get_arg_dp
        sta arch                ; argv[2]
        lda cmd
        tax
        sep #$20
        rep #$10
        lda $00,x
        cmp #'c'
        bne arb_062
        jmp go_c
arb_062:
        cmp #'t'
        bne arb_066
        jmp go_t
arb_066:
        cmp #'x'
        bne arb_070
        jmp go_x
arb_070:
        rep #$30
        jmp au_usage
go_c:   rep #$30
        jsr ar_create
        bcc arb_gc
        jmp au_io
arb_gc:
        jmp au_ok
go_t:   rep #$30
        jsr ar_list
        bcc arb_gt
        jmp au_io
arb_gt:
        jmp au_ok
go_x:   rep #$30
        jsr ar_extract
        bcc arb_gx
        jmp au_io
arb_gx:
au_ok:  lda #0
        cop #PROC_EXIT

; ---- args / io ----------------------------------------------------
get_arg_dp:                     ; A = argv[arg_idx] as DP-page offset
        lda arg_idx
        asl a
        clc
        adc argv_dp
        tax
        lda $00,x
        rts

open_dp_path:                   ; A = path DP off, Y = flags -> A = fd, C=1 err
        sta op_path
        tya
        sta op_flags
        lda op_path
        clc
        adc dpbase
        tax                     ; X = bank-0 absolute path
        lda op_flags
        cop #IO_OPEN
        rts

write_all:                      ; A = fd, X = buf, Y = len; C=1 err
        sta wa_fd
        stx wa_buf
        sty wa_len
wa_l:   lda wa_len
        beq wa_d
        lda wa_fd
        ldx wa_buf
        ldy wa_len
        cop #IO_WRITE
        bcs wa_retry
        cmp #0
        beq wa_err
        sta wa_n
        clc
        adc wa_buf
        sta wa_buf
        lda wa_len
        sec
        sbc wa_n
        sta wa_len
        bra wa_l
wa_retry:
        sep #$20
        lda $00
        cmp #EAGAIN
        rep #$30
        bne wa_err
        ; The scheduler's yield path does not preserve DBR.
        phb
        cop #PROC_YIELD
        plb
        bra wa_l
wa_d:   clc
        rts
wa_err: sec
        rts

basename:                       ; A = path DP off -> A = basename DP off
        sta bn_p
        tax
        ldy #0
        stz bn_b
bn_l:   lda $00,x
        and #$00FF
        beq bn_d
        cmp #'/'
        bne bn_n
        tya
        clc
        adc #1
        sta bn_b
bn_n:   inx
        iny
        bra bn_l
bn_d:   lda bn_b
        clc
        adc bn_p
        rts

; ---- ar c ----------------------------------------------------------
ar_create:
        lda arch
        ldy #O_WRONLY|O_CREAT|O_TRUNC
        jsr open_dp_path
        bcc arb_191
        jmp ac_err
arb_191:
        sta ac_fd
        lda argc
        sec
        sbc #3
        sta ac_n                ; member count = argc-3
        lda #'a'
        sta mbuf+0
        lda #'6'
        sta mbuf+1
        lda #'5'
        sta mbuf+2
        lda #2
        sta mbuf+3
        lda ac_n
        sta mbuf+4
        lda #0
        sta mbuf+6
        sta mbuf+8
        lda ac_fd
        ldx #(mbuf & $ffff)
        ldy #10
        jsr write_all
        bcc arb_212
        jmp ac_ce
arb_212:
        lda #10
        sta ac_pos
        lda #0
        sta ac_pos+2
        lda #3
        sta arg_idx
ac_l:   lda arg_idx
        cmp argc
        bcc arb_ac4
        jmp ac_d
arb_ac4:
        jsr get_arg_dp
        sta ac_f
        lda ac_f
        jsr basename
        sta ac_nm
        ; member header into mbuf: len, name
        ldy #0
        tax                     ; X = name DP off
ac_nl:  lda $00,x
        and #$00FF
        beq ac_nd
        cpy #NAME_CAP
        bcc ac_name_room
        jmp ac_ce
ac_name_room:
        sep #$20
        sta mbuf+1,y
        rep #$30
        inx
        iny
        bra ac_nl
ac_nd:  tya
        bne ac_name_ok
        jmp ac_ce
ac_name_ok:
        sta al_nl
        sep #$20
        sta mbuf               ; 8-bit: 16-bit store would zero mbuf+1 (first char)
        rep #$30
        lda al_nl
        clc
        adc #1
        clc
        adc ac_pos
        sta ac_patch
        lda ac_pos+2
        adc #0
        jcs ac_ce
        sta ac_patch+2
        lda ac_patch
        clc
        adc #4
        sta ac_pos
        lda ac_patch+2
        adc #0
        jcs ac_ce
        sta ac_pos+2
        lda al_nl
        inc a
        tay
        lda ac_fd
        ldx #(mbuf & $ffff)
        jsr write_all
        bcc arb_ac1
        jmp ac_ce
arb_ac1:
        lda #0
        sta mbuf
        sta mbuf+2
        sta ac_sz
        sta ac_sz+2
        lda ac_fd
        ldx #(mbuf & $ffff)
        ldy #4
        jsr write_all
        bcc ac_size_written
        jmp ac_ce
ac_size_written:
        lda ac_f
        ldy #O_RDONLY
        jsr open_dp_path
        bcc ac_input_open
        jmp ac_ce
ac_input_open:
        sta rf_fd
ac_copy:
        lda rf_fd
        ldx #(filebuf & $ffff)
        ldy #IO_CHUNK
        cop #IO_READ
        bcc ac_read_ok
        jmp ac_input_err
ac_read_ok:
        cmp #0
        beq ac_copy_done
        sta ac_chunk
        clc
        adc ac_sz
        sta ac_sz
        lda ac_sz+2
        adc #0
        sta ac_sz+2
        bcs ac_input_err
        lda ac_fd
        ldx #(filebuf & $ffff)
        ldy ac_chunk
        jsr write_all
        bcs ac_input_err
        bra ac_copy
ac_copy_done:
        lda rf_fd
        cop #IO_CLOSE
        bcs ac_ce
        lda ac_pos
        clc
        adc ac_sz
        sta ac_pos
        lda ac_pos+2
        adc ac_sz+2
        sta ac_pos+2
        bcs ac_ce
        lda ac_fd
        ldx ac_patch
        ldy ac_patch+2
        cop #IO_SEEK
        bcs ac_ce
        lda ac_sz
        sta mbuf
        lda ac_sz+2
        sta mbuf+2
        lda ac_fd
        ldx #(mbuf & $ffff)
        ldy #4
        jsr write_all
        bcs ac_ce
        lda ac_fd
        ldx ac_pos
        ldy ac_pos+2
        cop #IO_SEEK
        bcs ac_ce
        lda arg_idx
        inc a
        sta arg_idx
        jmp ac_l
ac_input_err:
        lda rf_fd
        cop #IO_CLOSE
        bra ac_ce
ac_d:   jsr build_index
        bcs ac_ce
        lda ac_fd
        cop #IO_CLOSE
        rts
ac_ce:  lda ac_fd
        cop #IO_CLOSE
ac_err: sec
        rts

; Append an index of object exports, referring to absolute member data offsets.
build_index:
        lda ac_fd
        ldx #6
        ldy #0
        cop #IO_SEEK
        jcs bi_err
        lda ac_pos
        sta mbuf
        lda ac_pos+2
        sta mbuf+2
        lda ac_fd
        ldx #(mbuf & $ffff)
        ldy #4
        jsr write_all
        jcs bi_err
        lda ac_fd
        ldx ac_pos
        ldy ac_pos+2
        cop #IO_SEEK
        jcs bi_err
        jsr load_arch
        jcs bi_err
        lda ac_n
        sta idx_members
        lda #10
        sta idx_next
        lda #0
        sta idx_next+2
bi_member:
        lda idx_members
        jeq bi_done
        dec idx_members
        lda #0
        sta idx_bounds
        sta idx_valid
        lda idx_next
        sta rpos
        lda idx_next+2
        sta rpos+2
        jsr seek_input
        jcs bi_err
        jsr rd8
        jeq bi_err
        sta idx_n
bi_name:
        jsr rd8
        dec idx_n
        bne bi_name
        jsr rd32
        lda remaining
        sta idx_size
        lda remaining+2
        sta idx_size+2
        lda rpos
        sta idx_data
        clc
        adc idx_size
        sta idx_end
        sta idx_next
        lda rpos+2
        sta idx_data+2
        adc idx_size+2
        jcs bi_err
        sta idx_end+2
        sta idx_next+2
        lda idx_size+2
        bne bi_candidate
        lda idx_size
        cmp #27
        jcc bi_member
bi_candidate:
        lda #1
        sta idx_bounds
        jsr rd8
        cmp #1
        jne bi_member
        jsr rd8
        jne bi_member
        jsr rd8
        cmp #'o'
        jne bi_member
        jsr rd8
        cmp #'6'
        jne bi_member
        jsr rd8
        cmp #'5'
        jne bi_member
        jsr rd8                 ; version
        jsr rd16                ; mode
        and #$9000
        cmp #$9000
        jne bi_member
        jsr rd16                ; text base
        jsr rd16                ; text size
        sta idx_tlen
        jsr rd16                ; data base
        jsr rd16                ; data size
        clc
        adc idx_tlen
        sta idx_skip
        lda #0
        adc #0
        sta idx_skip+2
        lda idx_skip
        clc
        adc #27
        sta idx_skip
        lda idx_skip+2
        adc #0
        sta idx_skip+2
        lda idx_data
        clc
        adc idx_skip
        sta rpos
        lda idx_data+2
        adc idx_skip+2
        jcs bi_err
        sta rpos+2
        jsr seek_input
        jcs bi_err
        jsr rd16                ; undefined names
        sta idx_n
bi_undef:
        lda idx_n
        beq bi_relocs
        dec idx_n
        jsr rd8
        sta idx_len
bi_undef_name:
        lda idx_len
        beq bi_undef
        dec idx_len
        jsr rd8
        bra bi_undef_name
bi_relocs:
        lda #2
        sta idx_tables
bi_reloc:
        jsr rd8
        beq bi_reloc_end
        jsr rd8
        jsr rd8
        jsr rd8
        bra bi_reloc
bi_reloc_end:
        dec idx_tables
        bne bi_reloc
        jsr rd16
        sta idx_exports
bi_export:
        lda idx_exports
        jeq bi_member
        dec idx_exports
        jsr rd8
        beq bi_err
        sta idx_len
        sep #$20
        sta mbuf
        rep #$30
        ldy #0
bi_export_name:
        jsr rd8
        sep #$20
        sta mbuf+1,y
        rep #$30
        iny
        cpy idx_len
        bcc bi_export_name
        jsr rd8                 ; segment
        jsr rd16                ; value
        lda idx_len
        inc a
        tax
        lda idx_data
        sta mbuf,x
        lda idx_data+2
        sta mbuf+2,x
        lda idx_size
        sta mbuf+4,x
        lda idx_size+2
        sta mbuf+6,x
        lda idx_len
        clc
        adc #9
        tay
        lda ac_fd
        ldx #(mbuf & $ffff)
        jsr write_all
        bcs bi_err
        jmp bi_export
bi_done:
        lda #0
        sta mbuf
        lda ac_fd
        ldx #(mbuf & $ffff)
        ldy #1
        jsr write_all
        php
        lda la_fd
        cop #IO_CLOSE
        plp
        rts
bi_err: sec
        rts

seek_input:
        lda la_fd
        ldx rpos
        ldy rpos+2
        cop #IO_SEEK
        rts

; ---- archive parse -------------------------------------------------
load_arch:
        lda arch
        ldy #O_RDONLY
        jsr open_dp_path
        bcs la_err
        sta la_fd
        lda #0
        sta rpos
        sta rpos+2
        sta idx_bounds
        sta idx_valid
        clc
        rts
la_err: sec
        rts

; Read one header byte, preserving Y. A short read is a malformed archive.
rd8:    sty rd_y
        lda idx_bounds
        jeq rd_read
        lda rpos+2
        cmp idx_end+2
        bcc rd_in_bounds
        jne rd_bad
        lda rpos
        cmp idx_end
        jcs rd_bad
rd_in_bounds:
        lda idx_valid
        beq rd_index_refill
        lda rpos+2
        cmp idx_cache_base+2
        bne rd_index_refill
        lda rpos
        cmp idx_cache_base
        bcc rd_index_refill
        sec
        sbc idx_cache_base
        cmp idx_cache_len
        bcc rd_index_cached
rd_index_refill:
        lda rpos
        sta idx_cache_base
        lda rpos+2
        sta idx_cache_base+2
        lda #1
        sta idx_valid
        lda idx_end
        sec
        sbc rpos
        sta idx_cache_len
        lda idx_end+2
        sbc rpos+2
        bne rd_index_full
        lda idx_cache_len
        cmp #IO_CHUNK
        bcc rd_index_size
rd_index_full:
        lda #IO_CHUNK
rd_index_size:
        sta idx_cache_len
        lda la_fd
        ldx rpos
        ldy rpos+2
        cop #IO_SEEK
        bcs rd_bad
        lda la_fd
        ldx #(idx_cache & $ffff)
        ldy idx_cache_len
        cop #IO_READ
        bcs rd_bad
        cmp #0
        beq rd_bad
        sta idx_cache_len
rd_index_cached:
        lda rpos
        sec
        sbc idx_cache_base
        tax
        sep #$20
        lda idx_cache,x
        sta rd_byte
        rep #$30
        bra rd_increment
rd_read:
        lda la_fd
        ldx #(rd_byte & $ffff)
        ldy #1
        cop #IO_READ
        bcs rd_bad
        cmp #1
        bne rd_bad
rd_increment:
        inc rpos
        bne rd_advanced
        inc rpos+2
        beq rd_bad
rd_advanced:
        ldy rd_y
        lda rd_byte
        and #$00FF
        rts
rd_bad: jmp au_malformed
rd16:   jsr rd8
        sta r16_lo
        jsr rd8
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc r16_lo
        rts
rd32:   jsr rd16
        sta remaining
        jsr rd16
        sta remaining+2
        rts

arch_ok:
        jsr rd8
        cmp #'a'
        bne aok_no
        jsr rd8
        cmp #'6'
        bne aok_no
        jsr rd8
        cmp #'5'
        bne aok_no
        jsr rd8
        cmp #1
        beq aok_version
        cmp #2
        bne aok_no
aok_version:
        sta arch_version
        clc
        rts
aok_no: jmp au_malformed
        rts

; Copy or discard a u32 member length from la_fd. A zero destination discards.
copy_member:
cm_loop:
        lda remaining
        ora remaining+2
        beq cm_done
        lda #IO_CHUNK
        ldx remaining+2
        bne cm_read
        cmp remaining
        bcc cm_read
        lda remaining
cm_read:
        tay
        lda la_fd
        ldx #(filebuf & $ffff)
        cop #IO_READ
        bcs cm_err
        cmp #0
        beq cm_err
        sta ac_chunk
        lda remaining
        sec
        sbc ac_chunk
        sta remaining
        lda remaining+2
        sbc #0
        sta remaining+2
        lda copy_fd
        beq cm_loop
        ldx #(filebuf & $ffff)
        ldy ac_chunk
        jsr write_all
        bcc cm_loop
cm_err: sec
        rts
cm_done: clc
        rts

; ---- ar t ----------------------------------------------------------
ar_list:
        jsr load_arch
        bcs al_done
        jsr arch_ok
        bcs al_done
        jsr rd16
        sta al_n
        lda arch_version
        cmp #2
        bne al_l
        jsr rd32
al_l:   lda al_n
        beq al_ok
        dec al_n
        jsr rd8
        sta al_nl
        beq al_bad
        cmp #(NAME_CAP+1)
        bcs al_bad
        ldy #0
al_c:   cpy al_nl
        bcs al_cd
        jsr rd8
        sta namebuf,y
        iny
        bra al_c
al_cd:  sep #$20
lda #13
        sta namebuf,y
        iny
        lda #10
        sta namebuf,y
rep #$30
        iny
        lda #1
        ldx #(namebuf & $ffff)
        jsr write_all           ; Y still = name len + 2
        bcs al_done
        jsr rd32
        lda #0
        sta copy_fd
        jsr copy_member
        bcc al_l
al_bad: sec
        rts
al_ok:  lda la_fd
        cop #IO_CLOSE
al_done: rts

; ---- ar x ----------------------------------------------------------
ar_extract:
        jsr load_arch
        bcc arb_417
        jmp ax_done
arb_417:
        jsr arch_ok
        bcc arb_419
        jmp ax_done
arb_419:
        jsr rd16
        sta ax_n
        lda arch_version
        cmp #2
        bne ax_version_done
        jsr rd32
ax_version_done:
        lda #0
        sta ax_dir
        lda argc
        cmp #4
        bcc ax_nod
        lda #3
        sta arg_idx
        jsr get_arg_dp
        sta ax_dir
ax_nod:
ax_l:   lda ax_n
        bne arb_435
        jmp ax_ok
arb_435:
        dec ax_n
        jsr rd8
        sta al_nl
        bne ax_name_nonempty
        jmp ax_tool
ax_name_nonempty:
        cmp #(NAME_CAP+1)
        bcc ax_name_ok
        jmp ax_tool
ax_name_ok:
        ldy #0
ax_c:   cpy al_nl
        bcs ax_cd
        jsr rd8
        beq ax_name_bad
        cmp #'/'
        beq ax_name_bad
        sep #$20
        sta namebuf,y
        rep #$30
        iny
        bra ax_c
ax_name_bad:
        jmp ax_tool
ax_cd:  tya
        sta ax_nl
        cmp #1
        bne ax_check_dotdot
        lda namebuf
        and #$00FF
        cmp #'.'
        beq ax_name_bad
ax_check_dotdot:
        lda ax_nl
        cmp #2
        bne ax_name_safe
        lda namebuf
        cmp #$2E2E
        beq ax_name_bad
ax_name_safe:
        jsr rd32
        ; The kernel reads OPEN paths from bank 0, not the applet DATA bank.
        ldy #0
        lda ax_dir
        beq ax_pn
        tax                     ; X = dir DP off
ax_dl:  lda $00,x
        and #$00FF
        beq ax_dd
        cpy #(PATH_CAP-1)
        bcs ax_tool
        stx ax_src
        tyx
        sep #$20
        sta PATH_DP,x
        rep #$30
        ldx ax_src
        inx
        iny
        bra ax_dl
ax_dd:  cpy #(PATH_CAP-1)
        bcs ax_tool
tyx
        sep #$20
        lda #'/'
sta PATH_DP,x
        rep #$30
        iny
ax_pn:  ldx #0
ax_pl:  cpx ax_nl
        bcs ax_pd
        cpy #(PATH_CAP-1)
        bcs ax_tool
        sep #$20
        lda namebuf,x
        stx ax_src
        tyx
        sta PATH_DP,x
        rep #$30
        ldx ax_src
        inx
        iny
        bra ax_pl
ax_pd:  tyx
        sep #$20
        lda #0
        sta PATH_DP,x
        rep #$30
        lda #PATH_DP
        ldy #O_WRONLY|O_CREAT|O_TRUNC
        jsr open_dp_path
        bcs ax_done
        sta ax_fd
        sta copy_fd
        jsr copy_member
        php
        lda ax_fd
        cop #IO_CLOSE
        bcc ax_closed
        plp
        sec
        rts
ax_closed:
        plp
        bcs ax_done
        jmp ax_l
ax_ok:  lda la_fd
        cop #IO_CLOSE
ax_done: rts
ax_tool: sec
        rts

; ---- fatals --------------------------------------------------------
au_usage:
        lda #(msg_usage & $ffff)
        ldx #msg_usage_len
        jsr write_err
        lda #1
        cop #PROC_EXIT
au_io:  lda #(msg_io & $ffff)
        ldx #msg_io_len
        jsr write_err
        lda #3
        cop #PROC_EXIT
au_malformed:
        lda #(msg_malformed & $ffff)
        ldx #msg_malformed_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

write_err:
        stx t1
        pha
        ldy t1
        plx
        lda #2
        cop #IO_WRITE
        rts

        .segment "DATA"
dpbase:      .res 2
argc:        .res 2
argv_dp:     .res 2
arg_idx:     .res 2
cmd:         .res 2
arch:        .res 2
op_path:     .res 2
op_flags:    .res 2
rf_fd:       .res 2
wa_fd:       .res 2
wa_buf:      .res 2
wa_len:      .res 2
wa_n:        .res 2
bn_b:        .res 2
bn_p:        .res 2
ac_fd:       .res 2
ac_n:        .res 2
ac_f:        .res 2
ac_sz:       .res 4
ac_pos:      .res 4
ac_patch:    .res 4
ac_chunk:    .res 2
ac_nm:       .res 2
la_fd:       .res 2
arch_version: .res 2
rpos:        .res 4
idx_bounds:  .res 2
idx_valid:   .res 2
idx_cache_base: .res 4
idx_cache_len: .res 2
idx_members: .res 2
idx_next:    .res 4
idx_data:    .res 4
idx_size:    .res 4
idx_end:     .res 4
idx_tlen:    .res 2
idx_skip:    .res 4
idx_n:       .res 2
idx_len:     .res 2
idx_tables:  .res 2
idx_exports: .res 2
rd_y:        .res 2
rd_byte:     .res 2
r16_lo:      .res 2
remaining:   .res 4
copy_fd:     .res 2
al_n:        .res 2
al_nl:       .res 2
ax_nl:       .res 2
ax_n:        .res 2
ax_dir:      .res 2
ax_fd:       .res 2
ax_src:      .res 2
t1:          .res 2
filebuf:     .res IO_CHUNK
idx_cache:   .res IO_CHUNK
mbuf:        .res 264
namebuf:     .res NAME_CAP+4

msg_usage:  .byte "ar: usage: ar c|t|x ...",13,10
msg_usage_len = *-msg_usage
msg_io:     .byte "ar: i/o error",13,10
msg_io_len = *-msg_io
msg_malformed:
        .byte "ar: malformed object",13,10
msg_malformed_len = *-msg_malformed
