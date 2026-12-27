; asm816.asm — Native 65816 assembler emitting .o65 format
; Reads input from fd 0 (stdin), writes .o65 image to fd 1 (stdout).

        .setcpu "65816"
        .p816
        .smart  on

        .include "syscalls.inc"
EAGAIN    = 11
EEXIST    = 17
PATH_DP   = $14
INPUT_CHUNK = 512

PTR       = $10                 ; scratch dp cell for match_name

MAX_SRC   = 4096                ; maximum individual source line
MAX_SYM   = 4096
OUT_CHUNK = 512
MAX_REL   = 256
MAX_TREL  = 8192
TREL_BYTES = MAX_TREL * 5
TREL_TYPE = MAX_TREL * 2
TREL_SYM  = MAX_TREL * 3
SYM_LEN   = 32
SYM_SEG   = MAX_SYM * 2
SYM_FLAGS = MAX_SYM * 3
SYM_UND   = MAX_SYM * 4
SYM_META_BYTES = MAX_SYM * 6
SYM_PADDING = 65536 - TREL_BYTES
O65_TAIL_LEN = 512

        .segment "CODE"
start:
        clc
        xce
        rep #$30
        tdc
        sta dpbase & $ffff
        stx trace_argv & $ffff
        sty trace_argc & $ffff
        stz trace_level & $ffff
        lda trace_argc & $ffff
        cmp #2
        bcc trace_done
        ldx trace_argv & $ffff
        lda $02,x               ; argv[1] DP offset
        tax
        lda $0000,x             ; '-'
        and #$00FF
        cmp #'-'
        bne trace_done
        lda $0001,x             ; 'v'
        and #$00FF
        cmp #'v'
        bne trace_done
        lda #1
        sta trace_level & $ffff
        lda $0002,x
        and #$00FF
        cmp #'2'
        bne trace_done
        lda #2
        sta trace_level & $ffff
trace_done:
        sep #$20
        lda $01
        ora #3                  ; nonblocking stdin and stdout
        sta $01
        rep #$30

        stz src_len & $ffff
        stz src_pos & $ffff
        stz code_len & $ffff
        stz sym_cnt & $ffff
        stz pass_num & $ffff
        stz obj_mode & $ffff
        stz last_sym & $ffff
        stz undef_cnt & $ffff
        stz trel_cnt & $ffff
        stz drel_cnt & $ffff
        stz spool_dir_created & $ffff
        stz spool_open & $ffff
        stz spool_file_possible & $ffff
        stz output_open & $ffff
        stz output_file_possible & $ffff
        stz output_len & $ffff
        stz trel_allocated & $ffff
        stz local_bank & $ffff
        stz trel_bank & $ffff
        stz sym_allocated & $ffff
        stz capacity_error & $ffff
        lda trace_level & $ffff
        beq trace_start_done
        lda #(msg_trace & $ffff)
        ldx #msg_trace_len
        jsr write_err
        lda trace_level & $ffff
        clc
        adc #$30
        ldx #1
        sep #$20
        sta trace_digit & $ffff
        rep #$30
        lda #(trace_digit & $ffff)
        ldx #1
        jsr write_err
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
trace_start_done:
        phb
        sep #$20
        pla
        sta local_bank & $ffff
        rep #$30
        lda #5                  ; relocation, names-low, names-high, values, metadata banks
        cop #MEM_SBRK
        bcs trel_alloc_fail
        sta trel_bank & $ffff
        inc a
        sta sym_names_bank & $ffff
        inc a
        sta sym_names_bank_hi & $ffff
        inc a
        sta sym_vals_bank & $ffff
        inc a
        sta sym_meta_bank & $ffff
        bra trel_alloc_ok
trel_alloc_fail:
        lda #(msg_trel_nomem & $ffff)
        ldx #msg_trel_nomem_len
        jsr write_alloc_err
        lda #2
        jmp asm_exit
trel_alloc_ok:
        lda #1
        sta trel_allocated & $ffff
        jsr sym_patch_banks
        bra sym_alloc_ok
sym_alloc_fail:
        lda #(msg_sym_nomem & $ffff)
        ldx #msg_sym_nomem_len
        jsr write_alloc_err
        lda #2
        jmp asm_exit
sym_alloc_ok:

        jsr read_source
        bcc LBR1
        jmp fail_io
LBR1:

        ; Pass 1: collect labels and compute instruction/data sizes
        lda #1
        sta pass_num & $ffff
        lda #0                  ; 16-bit clear: emulator STZ stores one byte only
        sta src_pos & $ffff
        sta code_len & $ffff
        sta data_len & $ffff
        sta seg_mode & $ffff
        sta code_base & $ffff
        jsr run_pass
        bcc LBR2
        jmp fail_err
LBR2:
        lda code_len & $ffff
        clc
        adc data_len & $ffff
        bcc total_fits
        jmp fail_err
total_fits:

        ; DATA bytes are stored at [code_base..] in pass 2; DATA-segment
        ; labels were stored relative to the DATA start, so add the final
        ; CODE length to make all symbols text-relative
        lda code_len & $ffff
        sta code_base & $ffff
        ldx #0
LBR952: cpx sym_cnt & $ffff
        bcs LBR955
        stx tmp_off & $ffff     ; keep symbol index; X is clobbered below
        sep #$20
        jsr sym_lda_seg
        rep #$30
        beq LBR954
        ldx tmp_off & $ffff
        txa
        asl a
        tax
        jsr sym_lda_vals
        clc
        adc code_len & $ffff
        jsr sym_sta_vals
LBR954: ldx tmp_off & $ffff
        inx
        jmp LBR952
LBR955:

        ; Pass 2: emit machine code bytes into the output spool
        jsr spool_rewind
        bcc spool_pass2
        jmp fail_io
spool_pass2:
        jsr output_create
        bcc output_created
        jmp fail_io
output_created:
        lda #2
        sta pass_num & $ffff
        lda #0                  ; 16-bit clear: emulator STZ stores one byte only
        sta src_pos & $ffff
        sta code_len & $ffff
        sta data_len & $ffff
        sta seg_mode & $ffff
        jsr run_pass
        bcc LBR3
        jmp fail_err
LBR3:
        jsr output_flush
        bcc output_flushed
        jmp fail_io
output_flushed:
        jsr emit_o65
        bcc LBR4
        jmp fail_io
LBR4:
        jsr spool_cleanup
        bcc spool_cleaned
        jmp fail_io
spool_cleaned:
        lda #0
        jmp asm_exit

fail_io:
        jsr spool_cleanup_report
        lda #(msg_io & $ffff)
        ldx #msg_io_len
        jsr write_err
        lda #3
        jmp asm_exit

fail_line:
        jsr spool_cleanup_report
        lda #(msg_long_line & $ffff)
        ldx #msg_long_line_len
        jsr write_err
        lda #2
        jmp asm_exit

fail_sym_full:
        jsr spool_cleanup_report
        lda #(msg_sym_full & $ffff)
        ldx #msg_sym_full_len
        jsr write_err
        lda #(tok_buf & $ffff)
        ldx tok_len & $ffff
        jsr write_err
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        lda #2
        jmp asm_exit

fail_trel_full:
        lda code_len & $ffff
        sta overflow_site & $ffff
        lda #(msg_trel_full & $ffff)
        ldx #msg_trel_full_len
        bra fail_reloc_full
fail_drel_full:
        lda code_base & $ffff
        clc
        adc data_len & $ffff
        sta overflow_site & $ffff
        lda #(msg_drel_full & $ffff)
        ldx #msg_drel_full_len
fail_reloc_full:
        pha
        phx
        jsr spool_cleanup_report
        plx
        pla
        jsr write_err
        stz hex_ix & $ffff
        lda overflow_site & $ffff
        jsr hex4
        lda #(hexbuf & $ffff)
        ldx #4
        jsr write_err
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        lda #2
        jmp asm_exit

asm_exit:
        pha
        pla
        cop #PROC_EXIT

fail_err:
        jsr spool_cleanup_report
        lda capacity_error & $ffff
        beq fc_ok
        jmp fail_capacity
fc_ok:
        lda #(msg_asm & $ffff)
        ldx #msg_asm_len
        jsr write_err
        lda #(msg_line & $ffff)
        ldx #msg_line_len
        jsr write_err
        stz hex_ix & $ffff
        lda cur_line & $ffff
        jsr hex4
        lda #2
        ldx #(hexbuf & $ffff)
        ldy #4
        cop #IO_WRITE
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        jsr err_show_line
        lda #(msg_pass & $ffff)
        ldx #msg_pass_len
        jsr write_err
        lda pass_num & $ffff
        and #$00FF
        clc
        adc #$30
        ldx #0
        sep #$20
        sta hexbuf & $ffff,x
        rep #$30
        lda #2
        ldx #(hexbuf & $ffff)
        ldy #1
        cop #IO_WRITE
        lda #(msg_tok & $ffff)
        ldx #msg_tok_len
        jsr write_err
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcc LBR950
        lda src_len & $ffff
LBR950: clc
        pha
        adc #(src_buf & $ffff)
        tax                     ; X = src_buf + src_pos
        pla
        sta scan_pos & $ffff
        lda src_len & $ffff
        sec
        sbc scan_pos & $ffff
        cmp #40
        bcc LBR951
        lda #40
LBR951: tay                     ; Y = count
        lda #2
        cop #IO_WRITE
        lda #(msg_sl & $ffff)
        ldx #msg_sl_len
        jsr write_err
        stz hex_ix & $ffff
        lda src_len & $ffff
        jsr hex4
        lda #2
        ldx #(hexbuf & $ffff)
        ldy #4
        cop #IO_WRITE
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        lda #1
        jmp asm_exit
fail_capacity:
        lda #(msg_capacity & $ffff)
        ldx #msg_capacity_len
        jsr write_err
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        lda #2
        jmp asm_exit

; The current line is retained in src_buf for diagnostics.
err_show_line:
        stz scan_pos & $ffff
esl_print:
        ; copy chars of the line into hexbuf (max 48)
        stz hex_ix & $ffff
esl_c:  lda scan_pos & $ffff
        cmp src_len & $ffff
        bcs esl_wr
        ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$000A
        beq esl_wr
        cmp #$000D
        beq esl_wr
        ldx hex_ix & $ffff
        cpx #48
        bcs esl_wr
        sep #$20
        sta hexbuf & $ffff,x
        rep #$30
        inc hex_ix & $ffff
        inc scan_pos & $ffff
        jmp esl_c
esl_wr: lda #2
        ldx #(hexbuf & $ffff)
        ldy hex_ix & $ffff
        cop #IO_WRITE
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        rts

; hex4: A = u16 -> four hex digits at hexbuf (hex_ix indexes)
hex4:   sta tmp_byte & $ffff
        lda tmp_byte+1 & $ffff
        lsr a
        lsr a
        lsr a
        lsr a
        and #$000f
        jsr hexdig
        lda tmp_byte+1 & $ffff
        and #$0F
        jsr hexdig
        lda tmp_byte & $ffff
        lsr a
        lsr a
        lsr a
        lsr a
        and #$000f
        jsr hexdig
        lda tmp_byte & $ffff
        and #$0F
        jsr hexdig
        rts
hexdig: ; A = low nibble -> ASCII at hexbuf[hex_ix++]
        cmp #10
        bcc LBR640
        clc
        adc #7
LBR640: clc
        adc #$30
        ldx hex_ix & $ffff
        sep #$20
        sta hexbuf & $ffff,x
        rep #$30
        inc hex_ix & $ffff
        rts

; -------------------------------------------------------------------
; Spool stdin into a private directory. mkdir is atomic; never truncate or
; remove a pre-existing path, even if a previous assembler left it behind.
; -------------------------------------------------------------------
read_source:
        cop #PROC_GETPID
        bcc rs_pid_ok
        jmp rs_err
rs_pid_ok:
        sta spool_id & $ffff
        ldy #9
rs_pid:
        lda spool_id & $ffff
        and #$000f
        tax
        sep #$20
        lda spool_digits & $ffff,x
        sta spool_path & $ffff,y
        rep #$30
        lsr spool_id & $ffff
        lsr spool_id & $ffff
        lsr spool_id & $ffff
        lsr spool_id & $ffff
        dey
        cpy #5
        bne rs_pid
        stz spool_attempt & $ffff
rs_mkdir:
        ldx spool_attempt & $ffff
        sep #$20
        lda spool_digits & $ffff,x
        sta spool_path+10 & $ffff
        stz spool_path+11 & $ffff
        rep #$30
        jsr spool_path_dp
        sta $02
        lda #0
        ldy #5                  ; mkdir
        cop #IO_CTL
        bcc rs_created
        sep #$20
        lda $00
        cmp #EEXIST
        rep #$30
        beq rs_collision
        jmp rs_err
rs_collision:
        inc spool_attempt & $ffff
        lda spool_attempt & $ffff
        cmp #16
        bcc rs_mkdir
        jmp rs_err
rs_created:
        lda #1
        sta spool_dir_created & $ffff
        sep #$20
        lda #'/'
        sta spool_path+11 & $ffff
        rep #$30
        jsr spool_path_dp
        tax
        lda #1
        sta spool_file_possible & $ffff
        lda #$0104              ; O_CREAT | O_RDWR
        cop #IO_OPEN
        bcs rs_err
        sta spool_fd & $ffff
        lda #1
        sta spool_open & $ffff
rs_read:
        lda #0
        ldx #(spool_chunk & $ffff)
        ldy #INPUT_CHUNK
        cop #IO_READ
        bcc rs_read_ok
        sep #$20
        lda $00
        cmp #EAGAIN
        rep #$30
        beq rs_read
        bra rs_err
rs_read_ok:
        cmp #0
        beq spool_rewind
        sta spool_left & $ffff
        lda #(spool_chunk & $ffff)
        sta spool_ptr & $ffff
rs_write:
        lda spool_fd & $ffff
        ldx spool_ptr & $ffff
        ldy spool_left & $ffff
        cop #IO_WRITE
        bcc rs_written
        sep #$20
        lda $00
        cmp #EAGAIN
        rep #$30
        beq rs_write
        bra rs_err
rs_written:
        cmp #0
        beq rs_err
        sta spool_written & $ffff
        clc
        adc spool_ptr & $ffff
        sta spool_ptr & $ffff
        lda spool_left & $ffff
        sec
        sbc spool_written & $ffff
        sta spool_left & $ffff
        beq rs_read
        bra rs_write
rs_err:
        sec
        rts

spool_rewind:
        lda spool_fd & $ffff
        ldx #0
        ldy #0
        cop #IO_SEEK
        bcs sr_err
        stz spool_count & $ffff
        stz spool_index & $ffff
        stz src_len & $ffff
        stz src_pos & $ffff
        clc
sr_err: rts

; Copy the current path to the task's bank-zero DP scratch.
spool_path_dp:
        ldx #0
spd_loop:
        sep #$20
        lda spool_path & $ffff,x
        sta $14,x
        beq spd_done
        rep #$30
        inx
        bra spd_loop
spd_done:
        rep #$30
        tdc
        clc
        adc #PATH_DP
        rts

; Close and unlink only resources created by this invocation.
spool_cleanup:
        stz spool_cleanup_error & $ffff
        lda output_open & $ffff
        beq sc_output_file
        stz output_open & $ffff
        lda output_fd & $ffff
        cop #IO_CLOSE
        bcc sc_output_file
        inc spool_cleanup_error & $ffff
sc_output_file:
        lda output_file_possible & $ffff
        beq sc_source_file
        stz output_file_possible & $ffff
        sep #$20
        lda #'o'
        sta spool_path+12 & $ffff
        rep #$30
        jsr spool_path_dp
        sta $02
        lda #0
        ldy #4
        cop #IO_CTL
        bcc sc_source_file
        sep #$20
        lda $00
        cmp #2
        rep #$30
        beq sc_source_file
        inc spool_cleanup_error & $ffff
sc_source_file:
        sep #$20
        lda #'s'
        sta spool_path+12 & $ffff
        rep #$30
        lda spool_open & $ffff
        beq sc_file
        stz spool_open & $ffff
        lda spool_fd & $ffff
        cop #IO_CLOSE
        bcc sc_file
        inc spool_cleanup_error & $ffff
sc_file:
        lda spool_file_possible & $ffff
        beq sc_dir
        stz spool_file_possible & $ffff
        jsr spool_path_dp
        sta $02
        lda #0
        ldy #4                  ; unlink
        cop #IO_CTL
        bcc sc_dir
        sep #$20
        lda $00
        cmp #2                  ; creation may have failed before the file existed
        rep #$30
        beq sc_dir
        inc spool_cleanup_error & $ffff
sc_dir:
        lda spool_dir_created & $ffff
        beq sc_done
        stz spool_dir_created & $ffff
        sep #$20
        stz spool_path+11 & $ffff
        rep #$30
        jsr spool_path_dp
        sta $02
        lda #0
        ldy #6                  ; rmdir
        cop #IO_CTL
        bcc sc_done
        inc spool_cleanup_error & $ffff
sc_done:
        lda spool_cleanup_error & $ffff
        beq sc_ok
        sec
        rts
sc_ok:  clc
        rts

spool_cleanup_report:
        jsr spool_cleanup
        bcc scr_done
        lda #(msg_cleanup & $ffff)
        ldx #msg_cleanup_len
        jsr write_err
scr_done:
        rts

; A separate seekable output spool preserves CODE/DATA ordering even when the
; source switches segments repeatedly.
output_create:
        sep #$20
        lda #'o'
        sta spool_path+12 & $ffff
        rep #$30
        jsr spool_path_dp
        tax
        lda #1
        sta output_file_possible & $ffff
        lda #$0104
        cop #IO_OPEN
        bcs oc_done
        sta output_fd & $ffff
        lda #1
        sta output_open & $ffff
        clc
oc_done:
        rts

; Write the pending contiguous output chunk at its 16-bit image offset.
output_flush:
        lda output_len & $ffff
        beq of_done
        lda output_fd & $ffff
        ldx output_start & $ffff
        ldy #0
        cop #IO_SEEK
        bcs of_err
        lda #(output_buf & $ffff)
        sta output_ptr & $ffff
        lda output_len & $ffff
        sta output_left & $ffff
of_loop:
        lda output_fd & $ffff
        ldx output_ptr & $ffff
        ldy output_left & $ffff
        cop #IO_WRITE
        bcc of_written
        sep #$20
        lda $00
        cmp #EAGAIN
        rep #$30
        beq of_loop
        bra of_err
of_written:
        cmp #0
        beq of_err
        sta output_n & $ffff
        clc
        adc output_ptr & $ffff
        sta output_ptr & $ffff
        lda output_left & $ffff
        sec
        sbc output_n & $ffff
        sta output_left & $ffff
        bne of_loop
        stz output_len & $ffff
of_done:
        clc
        rts
of_err:
        sec
        rts

; Emit spooled CODE followed by DATA, handling short reads and writes.
output_copy:
        lda output_fd & $ffff
        ldx #0
        ldy #0
        cop #IO_SEEK
        bcs oc_error
        lda code_len & $ffff
        clc
        adc data_len & $ffff
        sta output_total & $ffff
oc_read:
        lda output_total & $ffff
        beq oc_ok
        cmp #OUT_CHUNK
        bcc oc_size
        lda #OUT_CHUNK
oc_size:
        tay
        lda output_fd & $ffff
        ldx #(output_buf & $ffff)
        cop #IO_READ
        bcs oc_error
        cmp #0
        beq oc_error
        sta output_left & $ffff
        sta output_n & $ffff
        lda output_total & $ffff
        sec
        sbc output_n & $ffff
        sta output_total & $ffff
        ldx #(output_buf & $ffff)
        ldy output_left & $ffff
        jsr output_write
        bcs oc_error
        bra oc_read
oc_ok:  clc
        rts
oc_error:
        sec
        rts

; Write the entire X/Y buffer to stdout, including short pipe writes.
output_write:
        stx output_ptr & $ffff
        sty output_left & $ffff
ow_loop:
        lda output_left & $ffff
        beq ow_done
        lda #1
        ldx output_ptr & $ffff
        ldy output_left & $ffff
        cop #IO_WRITE
        bcc ow_written
        sep #$20
        lda $00
        cmp #EAGAIN
        rep #$30
        beq ow_loop
        bra ow_error
ow_written:
        cmp #0
        beq ow_error
        sta output_n & $ffff
        clc
        adc output_ptr & $ffff
        sta output_ptr & $ffff
        lda output_left & $ffff
        sec
        sbc output_n & $ffff
        sta output_left & $ffff
        bra ow_loop
ow_done:
        clc
        rts
ow_error:
        sec
        rts

; Load one complete line, retaining the line for error reporting.
source_line:
        stz src_len & $ffff
        stz src_pos & $ffff
sl_next:
        lda spool_index & $ffff
        cmp spool_count & $ffff
        bcc sl_byte
sl_read:
        lda spool_fd & $ffff
        ldx #(spool_chunk & $ffff)
        ldy #INPUT_CHUNK
        cop #IO_READ
        bcc sl_read_ok
        sep #$20
        lda $00
        cmp #EAGAIN
        rep #$30
        beq sl_read
        jmp fail_io
sl_read_ok:
        sta spool_count & $ffff
        stz spool_index & $ffff
        cmp #0
        beq sl_done
sl_byte:
        lda src_len & $ffff
        cmp #MAX_SRC
        bcc sl_room
        jmp fail_line
sl_room:
        ldx spool_index & $ffff
        sep #$20
        lda spool_chunk & $ffff,x
        ldx src_len & $ffff
        sta src_buf & $ffff,x
        rep #$30
        and #$00ff
        inc spool_index & $ffff
        inc src_len & $ffff
        cmp #10
        beq sl_done
        bra sl_next
sl_done:
        ldx src_len & $ffff
        sep #$20
        stz src_buf & $ffff,x
        rep #$30
        lda src_len & $ffff
        rts

; -------------------------------------------------------------------
; run_pass: scans src_buf line by line.
; -------------------------------------------------------------------
run_pass:
        lda #$0001
        sta m16_flag & $ffff
        sta x16_flag & $ffff
        stz cur_line & $ffff

rp_line:
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcc LBR9
        jsr source_line
        bne LBR9
        jmp rp_done
LBR9:

        jsr skip_ws_inline
        jsr peek_byte
        bcs LBR10
        jmp rp_have_ch
LBR10:
        jmp rp_done

rp_have_ch:
        cmp #$000A
        bne LBR12
        jmp rp_next_line
LBR12:
        cmp #$000D
        bne LBR13
        jmp rp_next_line
LBR13:
        cmp #$003B              ; ';' comment
        bne LBR14
        jmp rp_skip_to_eol
LBR14:

        jsr try_label_def
        bcc LBR15
        jmp rp_err
LBR15:
        bne LBR16
        jmp rp_after_label
LBR16:
rp_stmt:
        jsr parse_token
        bne LBR17
        jmp rp_next_line
LBR17:

        jsr dispatch_stmt
        bcc LBR18
        jmp rp_err
LBR18:
        jmp rp_skip_to_eol

rp_after_label:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR20
        jmp rp_done
LBR20:
        cmp #$000A
        bne LBR21
        jmp rp_next_line
LBR21:
        cmp #$000D
        bne LBR22
        jmp rp_next_line
LBR22:
        cmp #$003B
        bne LBR23
        jmp rp_skip_to_eol
LBR23:
        jmp rp_stmt               ; label + statement on one line

rp_skip_to_eol:
        jsr peek_byte
        bcc LBR25
        jmp rp_done
LBR25:
        cmp #$000A
        bne LBR26
        jmp rp_next_line
LBR26:
        inc src_pos & $ffff
        jmp rp_skip_to_eol

rp_next_line:
        inc src_pos & $ffff
        inc cur_line & $ffff
        jmp rp_line

rp_err:
        sec
        rts

rp_done:
        clc
        rts

; -------------------------------------------------------------------
; dispatch_stmt: matches current token in tok_buf and emits opcode +
; operands for supported instructions and .byte.
; -------------------------------------------------------------------
dispatch_stmt:
        stz op_grp & $ffff      ; default ALU group for the mode emitter
        stz sr_op & $ffff       ; 0 = instruction has no dp,S form
        stz tab_ix & $ffff
dst_l:  lda tab_ix & $ffff
        asl a
        asl a                   ; mnem_tab entry = 4 B: name ptr, handler ptr
        tax
        lda mnem_tab & $ffff,x
        beq dst_none            ; 0 name = end of table
        sta $10
        ldx $10
        jsr match_name          ; A = 0 on match
        bne dst_next
        lda tab_ix & $ffff
        asl a
        asl a
        clc
        adc #2
        tax
        lda mnem_tab & $ffff,x  ; handler address
        pha                     ; 16-bit push (M=0); emulator jmp-indirect is
        rts                     ; absolute-only, so tail-call via the stack
dst_next:
        inc tab_ix & $ffff
        jmp dst_l
dst_none:
        sec
        rts

ds_dot_word:
        jsr skip_ws_inline
        jsr eval_expr
        bcc dww1
        jmp dsw_fail
dww1:   jsr record_rel
        bcc dww2
        jmp dsw_fail
dww2:   lda op_val & $ffff
        jsr emit_byte_val
        bcc dww3
        jmp dsw_fail
dww3:   lda op_val+1 & $ffff
        jsr emit_byte_val
        bcc dww4
        jmp dsw_fail
dww4:   jsr skip_ws_inline
        jsr peek_byte
        bcs dsw_done
        cmp #$002C
        bne dsw_done
        inc src_pos & $ffff
        jmp ds_dot_word
dsw_done:
        clc
        rts

ds_dot_dword:
        jsr skip_ws_inline
        jsr eval_expr
        bcc dwd1
        jmp dsw_fail
dwd1:   jsr record_rel
        bcc dwd2
        jmp dsw_fail
dwd2:   lda op_val & $ffff
        jsr emit_byte_val
        bcc dwd3
        jmp dsw_fail
dwd3:   lda op_val+1 & $ffff
        jsr emit_byte_val
        bcc dwd4
        jmp dsw_fail
dwd4:   lda #0
        jsr emit_byte_val
        bcc dwd5
        jmp dsw_fail
dwd5:   lda #0
        jsr emit_byte_val
        bcc dwd6
        jmp dsw_fail
dwd6:   jsr skip_ws_inline
        jsr peek_byte
        bcs dsw_done
        cmp #$002C
        bne dsw_done
        inc src_pos & $ffff
        jmp ds_dot_dword

ds_dot_res:
        jsr skip_ws_inline
        jsr eval_expr
        bcs dsw_fail
        lda op_val & $ffff
        sta res_cnt & $ffff
dsw_l:   lda res_cnt & $ffff
        beq dsw_done
        lda #0
        jsr emit_byte_val
        bcs dsw_fail
        dec res_cnt & $ffff
        jmp dsw_l

ds_dot_ascii:
        jsr skip_ws_inline
        jsr peek_byte
        bcs dsw_fail
        cmp #$0022              ; '"'
        bne dsw_fail
        inc src_pos & $ffff
dsa_l:  jsr peek_byte
        bcs dsa_done
        cmp #$0022
        beq dsa_done
        cmp #$000A
        beq dsw_fail
        sta tmp_byte & $ffff
        inc src_pos & $ffff
        lda tmp_byte & $ffff
        jsr emit_byte_val
        bcs dsw_fail
        jmp dsa_l
dsw_fail:
        jmp ds_fail
dsa_done:
        inc src_pos & $ffff
        clc
        rts

ds_noop:
        clc                     ; accepted-and-ignored directive (args skipped by caller)
        rts

; ds_dot_segment: .segment "CODE"/"DATA" selects the emission segment;
; CODE bytes land at [0..code_len), DATA bytes at [code_len..code_len+data_len)
ds_dot_segment:
        jsr skip_ws_inline
        jsr peek_byte
        bcs dseg_fail
        cmp #$0022              ; '"'
        bne dseg_fail
        inc src_pos & $ffff
        stz tok_len & $ffff
dseg_l: jsr peek_byte
        bcs dseg_chk
        cmp #$0022
        beq dseg_chk
        cmp #$0061              ; uppercase a-z
        bcc dseg_st
        cmp #$007B
        bcs dseg_st
        sec
        sbc #$0020
dseg_st:
        ldx tok_len & $ffff
        cpx #8
        bcs dseg_fail
        sep #$20
        sta tok_buf & $ffff,x
        rep #$30
        inc tok_len & $ffff
        inc src_pos & $ffff
        jmp dseg_l
dseg_chk:
        lda tok_len & $ffff
        cmp #4
        bne dseg_fail
        ldx #0
        sep #$20
dseg_c: lda tok_buf & $ffff,x
        cmp dseg_code & $ffff,x
        bne dseg_try_data
        inx
        cpx #4
        bcc dseg_c
        rep #$30
        lda #0
        sta seg_mode & $ffff
        clc
        rts
dseg_try_data:
        ldx #0
        sep #$20
dseg_c2: lda tok_buf & $ffff,x
        cmp dseg_data & $ffff,x
        bne dseg_fail
        inx
        cpx #4
        bcc dseg_c2
        rep #$30
        lda #1
        sta seg_mode & $ffff
        clc
        rts
dseg_fail:
        sec
        rts

ds_nop:
        lda #$00EA
        jmp emit_byte_val
ds_rts:
        lda #$0060
        jmp emit_byte_val
ds_clc:
        lda #$0018
        jmp emit_byte_val
ds_sec:
        lda #$0038
        jmp emit_byte_val
ds_pha:
        lda #$0048
        jmp emit_byte_val
ds_phx:
        lda #$00DA
        jmp emit_byte_val
ds_phy:
        lda #$005A
        jmp emit_byte_val
ds_pla:
        lda #$0068
        jmp emit_byte_val
ds_plx:
        lda #$00FA
        jmp emit_byte_val
ds_ply:
        lda #$007A
        jmp emit_byte_val

ds_inc:
        lda #3                  ; INCDEC group
        sta op_grp & $ffff
        lda #$001A
        sta acc_op & $ffff
        lda #$00EE
        sta abs_op & $ffff
        lda #1
        sta width16_cur & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR410
        jmp ds_inc_acc
LBR410:
        cmp #$000A
        bne LBR411
        jmp ds_inc_acc
LBR411:
        cmp #$000D
        bne LBR412
        jmp ds_inc_acc
LBR412:
        cmp #$003B
        bne LBR60
        jmp ds_inc_acc
LBR60:
        cmp #$0041              ; 'A'
        beq ds_inc_chk
        cmp #$0061              ; 'a'
        beq ds_inc_chk
        jmp emit_m_or_x_arg
ds_inc_chk:
        jsr peek_next_ident     ; 'A' followed by an ident char is a symbol (D148)
        bcs ds_inc_sym
        jmp ds_inc_a
ds_inc_a:
        inc src_pos & $ffff
ds_inc_acc:
        lda acc_op & $ffff      ; INC A (impl)
        jmp emit_byte_val
ds_inc_sym:
        jmp emit_m_or_x_arg
ds_inc_err:
        sec
        rts

ds_cop:
        jsr parse_imm_val
        bcc LBR63
        jmp ds_fail
LBR63:
        pha
        lda #$0002
        jsr emit_byte_val
        pla
        jmp emit_byte_val

ds_sep:
        jsr parse_imm_val
        bcc LBR64
        jmp ds_fail
LBR64:
        sta op_val & $ffff
        and #$0020
        bne LBR65
        jmp ds_sep_chk_x
LBR65:
        stz m16_flag & $ffff
ds_sep_chk_x:
        lda op_val & $ffff
        and #$0010
        bne LBR66
        jmp ds_sep_emit
LBR66:
        stz x16_flag & $ffff
ds_sep_emit:
        lda #$00E2
        jsr emit_byte_val
        bcc LBR67
        jmp ds_fail
LBR67:
        lda op_val & $ffff
        jmp emit_byte_val

ds_rep:
        jsr parse_imm_val
        bcc LBR68
        jmp ds_fail
LBR68:
        sta op_val & $ffff
        and #$0020
        bne LBR69
        jmp ds_rep_chk_x
LBR69:
        lda #$0001
        sta m16_flag & $ffff
ds_rep_chk_x:
        lda op_val & $ffff
        and #$0010
        bne LBR70
        jmp ds_rep_emit
LBR70:
        lda #$0001
        sta x16_flag & $ffff
ds_rep_emit:
        lda #$00C2
        jsr emit_byte_val
        bcc LBR71
        jmp ds_fail
LBR71:
        lda op_val & $ffff
        jmp emit_byte_val

ds_lda:
        lda #$00A9              ; LDA #imm
        sta imm_op & $ffff
        lda #$00AD              ; LDA abs
        sta abs_op & $ffff
        lda #$00A3              ; LDA dp,S
        sta sr_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_and:
        lda #$0029              ; AND #imm
        sta imm_op & $ffff
        lda #$002D              ; AND abs
        sta abs_op & $ffff
        lda #$0023              ; AND dp,S
        sta sr_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_ora:
        lda #$0009              ; ORA #imm
        sta imm_op & $ffff
        lda #$000D              ; ORA abs
        sta abs_op & $ffff
        lda #$0003              ; ORA dp,S
        sta sr_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_ldx:
        lda #1                  ; XY group
        sta op_grp & $ffff
        lda #$00A2              ; LDX #imm
        sta imm_op & $ffff
        lda #$00AE              ; LDX abs
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_ldy:
        lda #1
        sta op_grp & $ffff
        lda #$00A0              ; LDY #imm
        sta imm_op & $ffff
        lda #$00AC              ; LDY abs
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_sta:
        lda #$0089              ; STA #imm (unused, no imm form)
        sta imm_op & $ffff
        lda #$008D              ; STA abs
        sta abs_op & $ffff
        lda #$0083              ; STA dp,S
        sta sr_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_stz:
        lda #4                  ; STZ group (64 dp / 9C abs / 74 dpX / 9E absX)
        sta op_grp & $ffff
        lda #$009C
        sta abs_op & $ffff
        lda #$0064
        sta acc_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg

ds_jsr:
        jsr parse_operand_addr
        bcc LBR74
        jmp ds_fail
LBR74:
        lda #$0020              ; JSR abs
        jmp emit_op_addr16

ds_bne:
        lda #$00D0
        jmp emit_rel8
ds_beq:
        lda #$00F0
        jmp emit_rel8
ds_bcs:
        lda #$00B0
        jmp emit_rel8
ds_bcc:
        lda #$0090
        jmp emit_rel8
ds_bra:
        lda #$0080
        jmp emit_rel8
ds_bmi:
        lda #$0030
        jmp emit_rel8
ds_bpl:
        lda #$0010
        jmp emit_rel8
ds_bvc:
        lda #$0050
        jmp emit_rel8
ds_bvs:
        lda #$0070
        jmp emit_rel8

ds_adc:
        lda #$0069              ; ADC #imm
        sta imm_op & $ffff
        lda #$006D              ; ADC abs
        sta abs_op & $ffff
        lda #$0063              ; ADC dp,S
        sta sr_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_sbc:
        lda #$00E9
        sta imm_op & $ffff
        lda #$00ED
        sta abs_op & $ffff
        lda #$00E3              ; SBC dp,S
        sta sr_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_cmp:
        lda #$00C9
        sta imm_op & $ffff
        lda #$00CD
        sta abs_op & $ffff
        lda #$00C3              ; CMP dp,S
        sta sr_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_eor:
        lda #$0049
        sta imm_op & $ffff
        lda #$004D
        sta abs_op & $ffff
        lda #$0043              ; EOR dp,S
        sta sr_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_bit:
        lda #$0089
        sta imm_op & $ffff
        lda #$002C
        sta abs_op & $ffff
        lda m16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_cpx:
        lda #1
        sta op_grp & $ffff
        lda #$00E0
        sta imm_op & $ffff
        lda #$00EC
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_cpy:
        lda #1
        sta op_grp & $ffff
        lda #$00C0
        sta imm_op & $ffff
        lda #$00CC
        sta abs_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_stx:
        lda #1
        sta op_grp & $ffff
        lda #$008E
        sta abs_op & $ffff
        sta imm_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_sty:
        lda #1
        sta op_grp & $ffff
        lda #$008C
        sta abs_op & $ffff
        sta imm_op & $ffff
        lda x16_flag & $ffff
        sta width16_cur & $ffff
        jmp emit_m_or_x_arg
ds_jmp:
        jsr skip_ws_inline
        jsr peek_byte
        bcc jmp_ck
        jmp sx_fail
jmp_ck: cmp #$0028              ; '(' -> JMP (abs) $6C / JMP (abs,X) $7C
        beq jmp_ind
        jsr parse_operand_addr
        bcs sx_fail
        lda #$004C              ; JMP abs
        jmp emit_op_addr16
jmp_ind:
        inc src_pos & $ffff     ; past '('
        jsr eval_expr
        bcs sx_fail
        jsr skip_ws_inline
        jsr peek_byte
        bcc jmp_i1
        jmp sx_fail
jmp_i1: cmp #$002C              ; ',' inside parens: (abs,X)
        beq jmp_ix
        cmp #$0029              ; ')': (abs)
        bne sx_fail
        inc src_pos & $ffff
        lda #$006C              ; JMP (abs)
        bra jmp_i3
jmp_ix: inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc jmp_i5
        jmp sx_fail
jmp_i5: cmp #$0058              ; 'X'
        beq jmp_ix2
        cmp #$0078              ; 'x'
        bne sx_fail
jmp_ix2:
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc jmp_i6
        jmp sx_fail
jmp_i6: cmp #$0029              ; ')'
        bne sx_fail
        inc src_pos & $ffff
        lda #$007C              ; JMP (abs,X)
jmp_i3: jsr emit_byte_val
        bcs sx_fail
        lda op_val & $ffff
        jsr emit_byte_val
        bcs sx_fail
        lda op_val+1 & $ffff
        jmp emit_byte_val

sx_fail:
        jmp ds_fail
ds_inx:
        lda #$00E8
        jmp emit_byte_val
ds_iny:
        lda #$00C8
        jmp emit_byte_val
ds_dex:
        lda #$00CA
        jmp emit_byte_val
ds_dey:
        lda #$0088
        jmp emit_byte_val
ds_tax:
        lda #$00AA
        jmp emit_byte_val
ds_txa:
        lda #$008A
        jmp emit_byte_val
ds_tay:
        lda #$00A8
        jmp emit_byte_val
ds_tya:
        lda #$0098
        jmp emit_byte_val
ds_tsx:
        lda #$00BA
        jmp emit_byte_val
ds_txs:
        lda #$009A
        jmp emit_byte_val
ds_clv:
        lda #$00B8
        jmp emit_byte_val
ds_cld:
        lda #$00D8
        jmp emit_byte_val
ds_sed:
        lda #$00F8
        jmp emit_byte_val
ds_cli:
        lda #$0058
        jmp emit_byte_val
ds_sei:
        lda #$0078
        jmp emit_byte_val
ds_tdc:
        lda #$007B
        jmp emit_byte_val
ds_tcd:
        lda #$005B
        jmp emit_byte_val
ds_tsc:
        lda #$003B
        jmp emit_byte_val
ds_tcs:
        lda #$001B
        jmp emit_byte_val
ds_xce:
        lda #$00FB
        jmp emit_byte_val
ds_xba:
        lda #$00EB
        jmp emit_byte_val
ds_phb:
        lda #$008B
        jmp emit_byte_val
ds_plb:
        lda #$00AB
        jmp emit_byte_val
ds_phd:
        lda #$000B
        jmp emit_byte_val
ds_pld:
        lda #$002B
        jmp emit_byte_val
ds_php:
        lda #$0008
        jmp emit_byte_val
ds_plp:
        lda #$0028
        jmp emit_byte_val
ds_rti:
        lda #$0040
        jmp emit_byte_val

; ds_acc_or_abs: 'A' -> acc opcode in imm_op, else abs opcode in abs_op
ds_dec:
        jmp dec_lookup               ; tail: acc_or_abs emits and returns
ds_asl:
        jmp asl_lookup               ; tail: acc_or_abs emits and returns
ds_lsr:
        jmp lsr_lookup               ; tail: acc_or_abs emits and returns
ds_rol:
        jmp rol_lookup               ; tail: acc_or_abs emits and returns
ds_ror:
        jmp ror_lookup               ; tail: acc_or_abs emits and returns

; acc_or_abs pattern: A-operand -> acc opcode, else full operand modes.
; X=acc op, Y=abs op; caller sets op_grp (2=shift, 3=incdec) and width16_cur.
acc_or_abs:
        stx acc_op & $ffff
        sty abs_op & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcs aoa_acc
        cmp #$0041              ; 'A'
        beq aoa_chk
        cmp #$0061              ; 'a'
        beq aoa_chk
        jmp emit_m_or_x_arg
aoa_chk:
        jsr peek_next_ident     ; 'A' followed by an ident char is a symbol (D148)
        bcs aoa_sym
aoa_acc:
        lda acc_op & $ffff
        jmp emit_byte_val
aoa_sym:
        jmp emit_m_or_x_arg
aoa_err:
        sec
        rts
dec_lookup:
        lda #3
        sta op_grp & $ffff
        lda #1
        sta width16_cur & $ffff
        ldx #$003A              ; DEC A
        ldy #$00CE              ; DEC abs
        jsr acc_or_abs
        rts
asl_lookup:
        lda #2
        sta op_grp & $ffff
        lda #1
        sta width16_cur & $ffff
        ldx #$000A
        ldy #$000E
        jsr acc_or_abs
        rts
lsr_lookup:
        lda #2
        sta op_grp & $ffff
        lda #1
        sta width16_cur & $ffff
        ldx #$004A
        ldy #$004E
        jsr acc_or_abs
        rts
rol_lookup:
        lda #2
        sta op_grp & $ffff
        lda #1
        sta width16_cur & $ffff
        ldx #$002A
        ldy #$002E
        jsr acc_or_abs
        rts
ror_lookup:
        lda #2
        sta op_grp & $ffff
        lda #1
        sta width16_cur & $ffff
        ldx #$006A
        ldy #$006E
        jsr acc_or_abs
        rts

ds_dot_byte:
        jsr skip_ws_inline
        jsr peek_byte
        bcs LBR75c
        cmp #$0022              ; '"' -> string literal
        bne LBR75n
        inc src_pos & $ffff
dsb_s:  jsr peek_byte
        bcs ds_fail
        cmp #$0022
        beq dsb_sd
        cmp #$000A
        beq ds_fail
        jsr emit_byte_val
        bcs ds_fail
        inc src_pos & $ffff
        jmp dsb_s
dsb_sd: inc src_pos & $ffff
        jmp dsb_cont
LBR75n:
        jsr eval_expr
        bcs ds_fail
        lda op_val & $ffff
        jsr emit_byte_val
        bcs ds_fail
dsb_cont:
        jsr skip_ws_inline
        jsr peek_byte
        bcs LBR75c
        cmp #$002C              ; ',' -> another value
        bne LBR75c
        inc src_pos & $ffff
        jmp ds_dot_byte
LBR75c:
        clc
        rts

ds_fail:
        sec
        rts

; -------------------------------------------------------------------
; emit_m_or_x_arg: full operand emitter. Handlers set imm_op/abs_op (and
; acc_op + op_grp for shift/inc-dec/xy groups) plus width16_cur, then jump
; here. Modes: #imm, abs, abs,X, abs,Y, dp, dp,X, dp,Y, (dp),Y.
; dp is chosen iff the operand was one plain numeric literal < $100 and the
; mode/group supports dp (pass-independent, so pass-1 sizes match pass-2).
; -------------------------------------------------------------------
emit_m_or_x_arg:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR76
        jmp emx_err
LBR76:
        cmp #$0023              ; '#'
        beq LBR901
        jmp emx_notimm
LBR901:
        inc src_pos & $ffff
        jsr eval_expr
        bcc LBR701
        jmp emx_err
LBR701:
        lda imm_op & $ffff
        jsr emit_byte_val
        bcc LBR702
        jmp emx_err
LBR702:
        jsr record_rel          ; reloc site = operand start (after opcode)
        bcc LBR702b
        jmp emx_err
LBR702b:
        lda op_val & $ffff
        jsr emit_byte_val
        bcc LBR703
        jmp emx_err
LBR703:
        lda width16_cur & $ffff
        bne LBR902
        jmp emx_done
LBR902:
        lda op_val+1 & $ffff
        jsr emit_byte_val
        bcc LBR801
        jmp emx_err
LBR801:
        jmp emx_done

emx_notimm:
        cmp #$0028              ; '(' -> (dp) / (dp),Y / (dp,S),Y
        beq LBR904
        cmp #$005B              ; '[' -> [dp] / [dp],Y
        bne emx_nlb
        jmp emx_lbrk
emx_nlb:
        jmp emx_addr
LBR904:
        inc src_pos & $ffff
        jsr eval_expr
        bcc LBR802
        jmp emx_err
LBR802:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR803
        jmp emx_err
LBR803:
        cmp #$002C              ; ',' -> maybe ,S),Y stack-relative
        beq emxss1
        cmp #$0029              ; ')'
        beq LBR804
        jmp emx_err
emxss1: inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc emxss2
        jmp emx_err
emxss2: cmp #$0053              ; 'S'
        beq emxss3
        cmp #$0073              ; 's'
        beq emxss3
        jmp emx_err
emxss3: inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc emxss4
        jmp emx_err
emxss4: cmp #$0029              ; ')'
        bne emxssE
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc emxss5
        jmp emx_err
emxss5: cmp #$002C              ; ','
        bne emxssE
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc emxss6
        jmp emx_err
emxss6: cmp #$0059              ; 'Y'
        beq emx_dpsy
        cmp #$0079              ; 'y'
        beq emx_dpsy
        jmp emx_err
emx_dpsy:
        inc src_pos & $ffff
        lda sr_op & $ffff
        bne emxss7
        jmp emx_err              ; instruction has no (dp,S),Y form
emxss7: clc
        adc #$0010              ; (dp,S),Y = dp,S opcode + $10
        jsr emit_byte_val
        bcc emxss8
        jmp emx_err
emxss8: lda op_val & $ffff
        jmp emit_byte_val       ; 8-bit dp operand
emxssE: jmp emx_err
LBR804:
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcs emx_dpi0           ; line ends after ')' -> plain (dp)
LBR805:
        cmp #$002C              ; ','
        beq LBR806
        bra emx_dpind           ; no ',' after ')' -> plain (dp)
emx_dpi0:
        bra emx_dpind
LBR806:
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR807
        jmp emx_err
LBR807:
        cmp #$0059              ; 'Y'
        beq emx_indy
        cmp #$0079              ; 'y'
        beq emx_indy
        jmp emx_err
emx_indy:
        inc src_pos & $ffff
        lda imm_op & $ffff
        clc
        adc #8                  ; (dp),Y = imm opcode + 8 (ALU group)
        jsr emit_byte_val
        bcc LBR808
        jmp emx_err
LBR808:
        lda op_val & $ffff
        jmp emit_byte_val       ; 8-bit dp operand

; plain (dp): ALU group only, (dp) = imm opcode + 9, 8-bit dp operand
emx_dpind:
        lda op_grp & $ffff
        beq emx_dpi1
        jmp emx_err             ; only the ALU group has a (dp) form
emx_dpi1:
        lda op_val & $ffff
        cmp #$0100
        bcc emx_dpi2
        jmp emx_err             ; dp indirect operand must be < $100
emx_dpi2:
        lda imm_op & $ffff
        clc
        adc #9
        jsr emit_byte_val
        bcc emx_dpi3
        jmp emx_err
emx_dpi3:
        lda op_val & $ffff
        jmp emit_byte_val

; long indirect [dp] = imm opcode - 2, [dp],Y = imm opcode + $0E
emx_lbrk:
        inc src_pos & $ffff
        jsr eval_expr
        bcc emx_lb1
        jmp emx_err
emx_lb1:
        jsr skip_ws_inline
        jsr peek_byte
        bcc emx_lb2
        jmp emx_err
emx_lb2:
        cmp #$005D              ; ']'
        beq emx_lb2y
        jmp emx_err
emx_lb2y:
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcs emx_lbd             ; line ends after ']' -> [dp]
        cmp #$002C              ; ','
        beq emx_lb3i
        bra emx_lbd             ; no ',' after ']' -> [dp]
emx_lb3i:
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc emx_lb3
        jmp emx_err
emx_lb3:
        cmp #$0059              ; 'Y'
        beq emx_lbdy
        cmp #$0079              ; 'y'
        beq emx_lbdy
        jmp emx_err
emx_lbd:
        lda op_grp & $ffff
        beq emx_lbdg
        jmp emx_err             ; only the ALU group has [dp] forms
emx_lbdg:
        lda op_val & $ffff
        cmp #$0100
        bcc emx_lbd2
        jmp emx_err
emx_lbd2:
        lda imm_op & $ffff
        sec
        sbc #2
        jsr emit_byte_val
        bcc emx_lbd3
        jmp emx_err
emx_lbd3:
        lda op_val & $ffff
        jmp emit_byte_val
emx_lbdy:
        inc src_pos & $ffff
        lda op_grp & $ffff
        beq emx_lbdyg
        jmp emx_err
emx_lbdyg:
        lda op_val & $ffff
        cmp #$0100
        bcc emx_lbdy2
        jmp emx_err
emx_lbdy2:
        lda imm_op & $ffff
        clc
        adc #$000E
        jsr emit_byte_val
        bcc emx_lbdy3
        jmp emx_err
emx_lbdy3:
        lda op_val & $ffff
        jmp emit_byte_val

emx_addr:
        ; optional prefixes: 'a:'/'A:' -> 24-bit long operand (bank-forced),
        ; 'd:'/'D:' -> force absolute (DBR-relative), never direct page
        stz long_mode & $ffff
        stz dbr_mode & $ffff
        jsr skip_ws_inline
        sep #$20
        ldx src_pos & $ffff
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$0061              ; 'a'
        beq emx_lp
        cmp #$0041              ; 'A'
        beq emx_lp
        cmp #$0064              ; 'd'
        beq emx_lpd
        cmp #$0044              ; 'D'
        bne emx_nolp
emx_lpd:
        lda #1
        sta dbr_mode & $ffff
        bra emx_lp
emx_lp: inx
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003A              ; ':'
        bne emx_nolp
        rep #$30
        lda dbr_mode & $ffff
        bne emx_lpd2
        lda #1
        sta long_mode & $ffff
emx_lpd2:
        lda src_pos & $ffff
        clc
        adc #2
        sta src_pos & $ffff
emx_nolp:
        jsr eval_expr
        bcc LBR809
        jmp emx_err
LBR809:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR905
        jmp emx_plain
LBR905:
        cmp #$002C              ; ','
        beq LBR906
        jmp emx_plain
LBR906:
        inc src_pos & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR810
        jmp emx_err
LBR810:
        cmp #$0058              ; 'X'
        beq emx_ix
        cmp #$0078              ; 'x'
        beq emx_ix
        cmp #$0059              ; 'Y'
        beq emx_iy
        cmp #$0079              ; 'y'
        beq emx_iy
        cmp #$0053              ; 'S' -> dp,S stack-relative
        beq emx_is
        cmp #$0073              ; 's'
        beq emx_is
        jmp emx_err
emx_is: inc src_pos & $ffff
        lda sr_op & $ffff
        bne emx_is_ok
        jmp emx_err              ; instruction has no sr,S form
emx_is_ok:
        jsr emit_byte_val
        bcc LBR837
        jmp emx_err
LBR837:
        lda op_val & $ffff
        jmp emit_byte_val       ; 8-bit dp,S operand
emx_ix: inc src_pos & $ffff
        lda #1
        sta mode_idx & $ffff
        bra emx_mode
emx_iy: inc src_pos & $ffff
        lda #2
        sta mode_idx & $ffff
        bra emx_mode
emx_plain:
        stz mode_idx & $ffff
emx_mode:
        ; dp iff plain numeric literal < $100, and dp,Y only exists for XY group
        stz use_dp & $ffff
        lda long_mode & $ffff
        bne emx_calc            ; long mode never uses dp
        lda dbr_mode & $ffff
        bne emx_calc            ; d: prefix forces absolute (DBR-relative)
        lda plain_num & $ffff
        bne LBR907
        jmp emx_calc
LBR907:
        lda op_val & $ffff
        cmp #$0100
        bcs emx_calc
        lda mode_idx & $ffff
        cmp #2
        bne emx_setdp
        lda op_grp & $ffff
        cmp #1
        beq emx_setdp
        bra emx_calc
emx_setdp:
        lda #1
        sta use_dp & $ffff
emx_calc:
        jsr calc_mode_opcode
        lda final_op & $ffff
        jsr emit_byte_val
        bcc LBR811
        jmp emx_err
LBR811:
        lda use_dp & $ffff
        bne emx_dpbyte
        jsr record_rel
        bcs emx_err
        lda long_mode & $ffff
        bne emx_long24
        lda op_val & $ffff
        jsr emit_byte_val
        bcc LBR812
        jmp emx_err
LBR812:
        lda op_val+1 & $ffff
        jsr emit_byte_val
        bcc LBR813
        jmp emx_err
LBR813:
        bra emx_done
emx_long24:
        lda op_val & $ffff
        jsr emit_byte_val
        bcc LBR815
        jmp emx_err
LBR815:
        lda op_val+1 & $ffff
        jsr emit_byte_val
        bcc LBR816
        jmp emx_err
LBR816:
        lda #0                  ; long operand bank byte: a:$xxxx,x is bank 0
        jsr emit_byte_val
        bcc LBR817
        jmp emx_err
LBR817:
        bra emx_done
emx_dpbyte:
        lda op_val & $ffff
        jsr emit_byte_val
        bcc LBR814
        jmp emx_err
LBR814:
emx_done:
        clc
        rts
emx_err:
        sec
        rts

; calc_mode_opcode: op_grp/mode_idx/use_dp in -> final_op out.
; groups: 0=ALU, 1=XY (ldx/ldy/stx/sty/cpx/cpy), 2=shift, 3=inc/dec
calc_mode_opcode:
        lda long_mode & $ffff
        bne cmo_long
        lda use_dp & $ffff
        bne LBR908
        jmp cmo_abs
cmo_long:
        ; ALU only: long = abs+2, long,X = abs,X+2 (long,Y unsupported here)
        lda op_grp & $ffff
        bne emx_err
        lda mode_idx & $ffff
        bne cmo_longx
        lda abs_op & $ffff
        clc
        adc #2
        sta final_op & $ffff
        rts
cmo_longx:
        lda abs_op & $ffff
        clc
        adc #$12
        sta final_op & $ffff
        rts
LBR908:
        lda op_grp & $ffff
        cmp #4
        bne LBR909
        jmp cmo_dp_stz
LBR909:
        cmp #1
        bne LBR910
        jmp cmo_dp_xy
LBR910:
        cmp #2
        bne LBR911
        jmp cmo_dp_shift
LBR911:
        cmp #3
        bne LBR912
        jmp cmo_dp_incdec
LBR912:
        ; ALU: dp = abs-8, dpX = abs+8
        lda mode_idx & $ffff
        cmp #1
        bne cmo_dp_alu
        lda abs_op & $ffff
        clc
        adc #8
        sta final_op & $ffff
        rts
cmo_dp_alu:
        lda abs_op & $ffff
        sec
        sbc #8
        sta final_op & $ffff
        rts
cmo_dp_stz:
        lda mode_idx & $ffff
        cmp #1
        bne cmo_dp_stz_plain
        lda acc_op & $ffff
        clc
        adc #$10
        sta final_op & $ffff
        rts
cmo_dp_stz_plain:
        lda acc_op & $ffff
        sta final_op & $ffff
        rts
cmo_dp_xy:
        lda mode_idx & $ffff
        cmp #1
        bne cmo_dp_xy_plain
        lda abs_op & $ffff
        clc
        adc #8
        sta final_op & $ffff
        rts
cmo_dp_xy_plain:
        lda abs_op & $ffff
        sec
        sbc #8
        sta final_op & $ffff
        rts
cmo_dp_shift:
        lda mode_idx & $ffff
        cmp #1
        bne cmo_dp_shift_plain
        lda acc_op & $ffff
        clc
        adc #$0C
        sta final_op & $ffff
        rts
cmo_dp_shift_plain:
        lda acc_op & $ffff
        sec
        sbc #4
        sta final_op & $ffff
        rts
cmo_dp_incdec:
        lda mode_idx & $ffff
        cmp #1
        bne cmo_dp_incdec_plain
        lda abs_op & $ffff
        clc
        adc #8
        sta final_op & $ffff
        rts
cmo_dp_incdec_plain:
        lda abs_op & $ffff
        sec
        sbc #8
        sta final_op & $ffff
        rts
cmo_abs:
        lda mode_idx & $ffff
        bne LBR913
        jmp cmo_abs_plain
LBR913:
        cmp #1
        bne cmo_absy
        lda op_grp & $ffff
        cmp #4
        bne cmo_absx_other
        lda #$009e              ; STZ abs,X
        sta final_op & $ffff
        rts
cmo_absx_other:
        lda abs_op & $ffff
        clc
        adc #$10
        sta final_op & $ffff
        rts
cmo_absy:
        lda op_grp & $ffff
        cmp #1
        beq cmo_absy_xy
        lda imm_op & $ffff      ; ALU abs,Y = imm+0x10
        clc
        adc #$10
        sta final_op & $ffff
        rts
cmo_absy_xy:
        lda abs_op & $ffff
        clc
        adc #$10
        sta final_op & $ffff
        rts
cmo_abs_plain:
        lda abs_op & $ffff
        sta final_op & $ffff
        rts

; -------------------------------------------------------------------
; parse_imm_val: skips whitespace, expects '#', parses number into A.
; -------------------------------------------------------------------
parse_imm_val:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR84
        jmp piv_err
LBR84:
        cmp #$0023              ; '#'
        beq LBR85
        jmp piv_err
LBR85:
        inc src_pos & $ffff
        jsr eval_expr
        bcs piv_err
        lda op_val & $ffff
        rts
piv_err:
        sec
        rts

; -------------------------------------------------------------------
; parse_operand_addr: parses an expression (number/label/expr) into op_val.
; In pass 1, forward labels resolve to 0 so code sizes match pass 2.
; -------------------------------------------------------------------
parse_operand_addr:
        stz fwd_ref & $ffff
        jsr skip_ws_inline
        jsr eval_expr
        rts

; -------------------------------------------------------------------
; emit_op_addr16: emits opcode in A followed by 16-bit LE op_val.
; -------------------------------------------------------------------
emit_op_addr16:
        jsr emit_byte_val
        bcc LBR90
        jmp eoa_err
LBR90:
        jsr record_rel
        bcs eoa_err
        lda op_val & $ffff
        jsr emit_byte_val
        bcc LBR91
        jmp eoa_err
LBR91:
        lda op_val+1 & $ffff
        jmp emit_byte_val
eoa_err:
        sec
        rts

; -------------------------------------------------------------------
; emit_rel8: parses target label/number, computes signed offset from
; (code_len + 2), and emits opcode in A + offset byte.
; -------------------------------------------------------------------
emit_rel8:
        sta rel_op & $ffff
        jsr parse_operand_addr
        bcc LBR92
        jmp er_err
LBR92:

        lda op_val & $ffff
        sec
        sbc code_len & $ffff
        sec
        sbc #2
        sta op_val & $ffff

        ; signed 8-bit displacement range check [-128..+127]; in pass 1 it
        ; is skipped for unresolved forward labels (they resolve to 0, so a
        ; far forward branch would false-positive; pass-1 sizes are fixed
        ; 2 B, and pass 2 re-checks with real values)
        lda pass_num & $ffff
        cmp #1
        bne er_chk
        lda fwd_ref & $ffff
        bne er_ok
er_chk: lda op_val & $ffff
        bit #$0080
        bne er_neg                ; Z=0 -> bit 7 set -> negative displacement
er_pos: lda op_val & $ffff
        and #$FF00
        bne er_err                ; out of range (> +127)
        bra er_ok
er_neg: lda op_val & $ffff
        and #$FF00
        cmp #$FF00
        bne er_err                ; out of range (< -128)
er_ok:  lda rel_op & $ffff
        jsr emit_byte_val
        bcc LBR93
        jmp er_err
LBR93:
        lda op_val & $ffff
        jmp emit_byte_val
er_err:
        sec
        rts

; -------------------------------------------------------------------
; emit_byte_val: append to the current segment and advance its 16-bit length.
; -------------------------------------------------------------------
emit_byte_val:
        sta tmp_byte & $ffff
        lda seg_mode & $ffff
        bne ebv_data
        ldx code_len & $ffff
        cpx #$ffff
        bcc LBR94
        jmp ebv_full
LBR94:
        jmp ebv_go
ebv_data:
        ldx data_len & $ffff
        cpx #$ffff
        bcs ebv_full
        lda code_base & $ffff
        clc
        adc data_len & $ffff
        bcc LBR956
        jmp ebv_full
LBR956:
        tax

ebv_go:
        lda pass_num & $ffff
        cmp #2
        beq LBR95
        jmp ebv_inc
LBR95:
        stx output_pos & $ffff
        lda output_len & $ffff
        beq ebv_start
        clc
        adc output_start & $ffff
        cmp output_pos & $ffff
        bne ebv_flush
        lda output_len & $ffff
        cmp #OUT_CHUNK
        bcc ebv_store
ebv_flush:
        jsr output_flush
        bcc ebv_start
        jmp fail_io
ebv_start:
        lda output_pos & $ffff
        sta output_start & $ffff
ebv_store:
        ldx output_len & $ffff
        sep #$20
        lda tmp_byte & $ffff
        sta output_buf & $ffff,x
        rep #$30
        inc output_len & $ffff

ebv_inc:
        lda seg_mode & $ffff
        bne LBR957
        inc code_len & $ffff
        bra ebv_done
LBR957: inc data_len & $ffff
ebv_done:
        clc
        rts
ebv_full:
        lda #1
        sta capacity_error & $ffff
        sec
        rts

; -------------------------------------------------------------------
; try_label_def / add_symbol / lookup_symbol
; -------------------------------------------------------------------
try_label_def:
        lda src_pos & $ffff
        sta scan_pos & $ffff
        stz tok_len & $ffff

tl_scan:
        lda scan_pos & $ffff
        cmp src_len & $ffff
        bcc LBR96
        jmp tl_not_label
LBR96:

        ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF

        cmp #$003A              ; ':'
        bne LBR97
        jmp tl_found_colon
LBR97:
        cmp #$003D              ; '=' -> equate (name = expr)
        bne LBR98
        jmp tl_found_equals
LBR98:
        cmp #$0020
        bne LBR99
        jmp tl_chk_eq
LBR99:
        cmp #$0009
        bne LBR620
        jmp tl_chk_eq
LBR620:
        cmp #$000A
        bne LBR100
        jmp tl_not_label
LBR100:
        cmp #$000D
        bne LBR101
        jmp tl_not_label
LBR101:
        cmp #$003B
        bne LBR102
        jmp tl_not_label
LBR102:

        lda tok_len & $ffff
        cmp #(SYM_LEN - 1)
        bcc LBR103
        jmp tl_err
LBR103:

        ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        cmp #$0061              ; uppercase a-z so labels match parse_token's tok_buf
        bcc tl_up_st
        cmp #$007B
        bcs tl_up_st
        sec
        sbc #$0020
tl_up_st:
        ldx tok_len & $ffff
        sta tok_buf & $ffff,x
        rep #$30
        inc tok_len & $ffff
        inc scan_pos & $ffff
        jmp tl_scan

tl_chk_eq:
        ; at whitespace: equate iff next non-ws char is '='
        lda scan_pos & $ffff
        sta tmp_off & $ffff
tce_l:  inc scan_pos & $ffff
        lda scan_pos & $ffff
        cmp src_len & $ffff
        bcc tce_c
        jmp tl_not_label
tce_c:  ldx scan_pos & $ffff
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$0020
        beq tce_l
        cmp #$0009
        beq tce_l
        cmp #$003D
        bne tce_no
        jmp tl_found_equals
tce_no: jmp tl_not_label

tl_found_equals:
        lda tok_len & $ffff
        bne tfe_ok
        jmp tl_err
tfe_ok:
        ; save the name: eval_expr's parse_token clobbers tok_buf/tok_len
        ldx #0
tfe_sav: cpx tok_len & $ffff
        bcs tfe_savd
        sep #$20
        lda tok_buf & $ffff,x
        sta name_sav & $ffff,x
        rep #$30
        inx
        jmp tfe_sav
tfe_savd:
        sep #$20
        lda #0
        sta name_sav & $ffff,x
        rep #$30
        lda tok_len & $ffff
        sta name_sav_len & $ffff
        inc scan_pos & $ffff          ; past '='
        lda scan_pos & $ffff
        sta src_pos & $ffff
        jsr eval_expr
        bcc LBR621
        jmp tl_err
LBR621:
        lda pass_num & $ffff
        cmp #1
        bne LBR622
        ; restore the name for add_sym_val
        ldx #0
tfe_rst: cpx name_sav_len & $ffff
        bcs tfe_rstd
        sep #$20
        lda name_sav & $ffff,x
        sta tok_buf & $ffff,x
        rep #$30
        inx
        jmp tfe_rst
tfe_rstd:
        sep #$20
        lda #0
        sta tok_buf & $ffff,x
        rep #$30
        lda name_sav_len & $ffff
        sta tok_len & $ffff
        jsr add_sym_val
        bcc LBR622
        jmp tl_dup_equate
LBR622:
        clc
        lda #0
        rts

tl_found_colon:
        lda tok_len & $ffff
        bne LBR105
        jmp tl_err
LBR105:

        lda pass_num & $ffff
        cmp #1
        beq LBR106
        jmp tl_adv
LBR106:

        jsr add_symbol
        bcc LBR107
        jmp tl_dup_label
LBR107:

tl_adv:
        inc scan_pos & $ffff
        lda scan_pos & $ffff
        sta src_pos & $ffff
        clc
        lda #0
        rts

tl_not_label:
        clc
        lda #1
        rts
tl_err:
        sec
        rts
tl_dup_label:
        jsr spool_cleanup_report
        lda #(msg_duplicate_label & $ffff)
        ldx #msg_duplicate_label_len
        jsr write_err
        lda #(tok_buf & $ffff)
        ldx tok_len & $ffff
        jsr write_err
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        lda #1
        jmp asm_exit
tl_dup_equate:
        jsr spool_cleanup_report
        lda #(msg_duplicate_equate & $ffff)
        ldx #msg_duplicate_equate_len
        jsr write_err
        lda #(tok_buf & $ffff)
        ldx tok_len & $ffff
        jsr write_err
        lda #(msg_crlf & $ffff)
        ldx #msg_crlf_len
        jsr write_err
        lda #1
        jmp asm_exit

; sym_x32: A = A * SYM_LEN (32); 16-bit mode, caller has index in A
sym_x32:
        asl a
        asl a
        asl a
        asl a
        asl a
        rts

; sym_off: A = symbol index -> X = A * SYM_LEN (byte offset into sym_names)
sym_off:
        cmp #2048
        bcc sym_off_low
        sec
        sbc #2048
        pha
        sep #$20
        lda sym_names_bank_hi & $ffff
        sta sym_lda_names+3 & $ffff
        sta sym_sta_names+3 & $ffff
        rep #$30
        pla
        bra sym_off_shift
sym_off_low:
        pha
        sep #$20
        lda sym_names_bank & $ffff
        sta sym_lda_names+3 & $ffff
        sta sym_sta_names+3 & $ffff
        rep #$30
        pla
sym_off_shift:
        jsr sym_x32
        tax
        rts

; Patch the bank byte of the long-indexed symbol operations once at startup.
sym_patch_banks:
        sep #$20
        lda sym_names_bank & $ffff
        sta sym_lda_names+3 & $ffff
        sta sym_sta_names+3 & $ffff
        lda sym_vals_bank & $ffff
        sta sym_lda_vals+3 & $ffff
        sta sym_sta_vals+3 & $ffff
        lda sym_meta_bank & $ffff
        sta sym_lda_seg+3 & $ffff
        sta sym_sta_seg+3 & $ffff
        sta sym_lda_flags+3 & $ffff
        sta sym_sta_flags+3 & $ffff
        sta sym_lda_und+3 & $ffff
        sta sym_sta_und+3 & $ffff
        rep #$30
        rts

sym_lda_names: .byte $bf
        .word 0
        .byte 0
        rts
sym_sta_names: .byte $9f
        .word 0
        .byte 0
        rts
sym_lda_vals: .byte $bf
        .word 0
        .byte 0
        rts
sym_sta_vals: .byte $9f
        .word 0
        .byte 0
        rts
sym_lda_seg: .byte $bf
        .word SYM_SEG
        .byte 0
        rts
sym_sta_seg: .byte $9f
        .word SYM_SEG
        .byte 0
        rts
sym_lda_flags: .byte $bf
        .word SYM_FLAGS
        .byte 0
        rts
sym_sta_flags: .byte $9f
        .word SYM_FLAGS
        .byte 0
        rts
sym_lda_und: .byte $bf
        .word SYM_UND
        .byte 0
        rts
sym_sta_und: .byte $9f
        .word SYM_UND
        .byte 0
        rts

sym_zero_seg:
        php
        sep #$20
        pha
        lda #0
        jsr sym_sta_seg
        pla
        plp
        rts
sym_zero_vals:
        php
        rep #$20
        pha
        lda #0
        jsr sym_sta_vals
        pla
        plp
        rts
sym_zero_und:
        php
        rep #$20
        pha
        lda #0
        jsr sym_sta_und
        pla
        plp
        rts

add_symbol:
        jsr lookup_symbol
        bcc as_dup                ; C=0 = found: duplicate label
        lda sym_cnt & $ffff
        cmp #MAX_SYM
        bcc LBR108
        jmp as_full
as_dup:
        ; a .global/.import-declared symbol (flag bit2) may be defined later;
        ; bit3 (DEFINED) means pass 2 re-defines it -- same value, no error
        lda sym_idx & $ffff
        tax
        sep #$20
        jsr sym_lda_flags
        and #$04
        rep #$30
        beq as_dup_err
        lda sym_idx & $ffff
        asl a
        tax
        lda seg_mode & $ffff
        bne as_dup_d
        lda code_len & $ffff
        bra as_dup_v
as_dup_d:
        lda data_len & $ffff
as_dup_v:
        jsr sym_sta_vals
        lda sym_idx & $ffff
        tax
        sep #$20
        lda seg_mode & $ffff
        jsr sym_sta_seg
        jsr sym_lda_flags
        and #$FA               ; clear EXTERNAL(bit0) + DECL(bit2), keep EXPORT
        jsr sym_sta_flags
        rep #$30
        clc
        rts
as_dup_err:
        sec                       ; C=1 signals symbol error
        rts
LBR108:

        jsr sym_off               ; X = sym index * SYM_LEN
        stx tmp_off & $ffff

        ldx #0
as_copy:
        cpx tok_len & $ffff
        bcc LBR109
        jmp as_pad
LBR109:

        sep #$20
        lda tok_buf & $ffff,x
        phx
        pha                     ; keep data byte: txa below clobbers A
        rep #$30
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
        pla
        jsr sym_sta_names
        plx
        rep #$30
        jmp as_next

as_pad:
        phx                     ; 16-bit push (caller is 16-bit): plx below must match
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
        lda #0
        jsr sym_sta_names
        rep #$30
        plx

as_next:
        inx
        cpx #SYM_LEN
        bcs LBR111
        jmp as_copy
LBR111:

        ldx sym_cnt & $ffff
        txa
        asl a
        tax
        lda seg_mode & $ffff
        bne as_data
        lda code_len & $ffff
        bra as_store
as_data:
        lda data_len & $ffff
as_store:
        jsr sym_sta_vals
        ldx sym_cnt & $ffff
        sep #$20
        lda seg_mode & $ffff
        jsr sym_sta_seg
        lda #0
        jsr sym_sta_flags
        rep #$30
        lda sym_cnt & $ffff
        asl a
        tax
        jsr sym_zero_und
        inc sym_cnt & $ffff
        clc
        rts
as_full:
        jmp fail_sym_full

; add_sym_val: like add_symbol but stores op_val (constant) instead of code_len
add_sym_val:
        jsr lookup_symbol
        bcc asv_dup               ; C=0 = found: duplicate constant
        lda sym_cnt & $ffff
        cmp #MAX_SYM
        bcc LBR630
        jmp asv_full
asv_dup:
        sec
        rts
LBR630:
        jsr sym_off               ; X = sym index * SYM_LEN
        stx tmp_off & $ffff
        ldx #0
asv_copy:
        cpx tok_len & $ffff
        bcc LBR631
        jmp asv_pad
LBR631:
        sep #$20
        lda tok_buf & $ffff,x
        phx
        pha
        rep #$30
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
        pla
        jsr sym_sta_names
        plx
        rep #$30
        jmp asv_next
asv_pad:
        phx                     ; 16-bit push (caller is 16-bit): plx below must match
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
        lda #0
        jsr sym_sta_names
        rep #$30
        plx
asv_next:
        inx
        cpx #SYM_LEN
        bcs LBR632
        jmp asv_copy
LBR632:
        ldx sym_cnt & $ffff
        txa
        asl a
        tax
        lda op_val & $ffff
        jsr sym_sta_vals
        ldx sym_cnt & $ffff
        sep #$20
        jsr sym_zero_seg   ; equates are constants, not segment-relative
        lda #$08
        jsr sym_sta_flags ; bit3 = EQUATE: constant, never a reloc target (D146)
        rep #$30
        lda sym_cnt & $ffff
        asl a
        tax
        jsr sym_zero_und
        inc sym_cnt & $ffff
        clc
        rts
asv_full:
        jmp fail_sym_full

lookup_symbol:
        stz sym_idx & $ffff
ls_loop:
        lda sym_idx & $ffff
        cmp sym_cnt & $ffff
        bcc LBR112
        jmp ls_miss
LBR112:

        jsr sym_off               ; X = sym index * SYM_LEN
        stx tmp_off & $ffff

        ldx #0
ls_cmp:
        cpx tok_len & $ffff
        bne LBR113
        jmp ls_check_end
LBR113:

        sep #$20
        lda tok_buf & $ffff,x
        phx
        pha                     ; keep data byte: txa below clobbers A
        rep #$30
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
        pla
        pha
        jsr sym_lda_names
        sta sym_scratch & $ffff
        pla
        cmp sym_scratch & $ffff
        beq LBR114              ; test before plx: PLX sets Z from pulled X
        plx
        rep #$30
        jmp ls_next
LBR114:
        plx
        rep #$30
        inx
        jmp ls_cmp

ls_check_end:
        rep #$30
        txa
        clc
        adc tmp_off & $ffff     ; 16-bit: tmp_off can exceed $FF
        tax
        sep #$20
        jsr sym_lda_names
        rep #$30
        and #$00FF
        beq LBR116
        jmp ls_next
LBR116:

        ldx sym_idx & $ffff
        txa
        asl a
        tax
        jsr sym_lda_vals
        clc
        rts

ls_next:
        inc sym_idx & $ffff
        jmp ls_loop
ls_miss:
        sec
        rts

; -------------------------------------------------------------------
; parse_token & parse_num
; -------------------------------------------------------------------
parse_token:
        stz tok_len & $ffff
pt_loop:
        jsr peek_byte
        bcc LBR118
        jmp pt_end
LBR118:
        cmp #$0021
        bcs LBR119
        jmp pt_end
LBR119:
        cmp #$003B
        bne LBR120
        jmp pt_end
LBR120:
        ; operator/separator chars end a token (expressions like nl+2)
        cmp #$002B              ; '+'
        beq pt_end
        cmp #$002D              ; '-'
        beq pt_end
        cmp #$0026              ; '&'
        beq pt_end
        cmp #$002A              ; '*'
        beq pt_end
        cmp #$002F              ; '/'
        beq pt_end
        cmp #$002C              ; ','
        beq pt_end
        cmp #$0028              ; '('
        beq pt_end
        cmp #$0029              ; ')'
        beq pt_end
        cmp #$003C              ; '<'
        beq pt_end
        cmp #$003E              ; '>'
        beq pt_end
        cmp #$003D              ; '='
        beq pt_end
        cmp #$007C              ; '|'
        beq pt_end
        cmp #$005E              ; '^'
        beq pt_end

        cmp #$0061
        bcs LBR121
        jmp pt_store
LBR121:
        cmp #$007B
        bcc LBR122
        jmp pt_store
LBR122:
        sec
        sbc #$0020

pt_store:
        ldx tok_len & $ffff
        cpx #(SYM_LEN - 1)
        bcc LBR123
        jmp pt_adv
LBR123:
        sep #$20
        sta tok_buf & $ffff,x
        rep #$30
        inc tok_len & $ffff

pt_adv:
        inc src_pos & $ffff
        jmp pt_loop

pt_end:
        ldx tok_len & $ffff
        sep #$20
        lda #0
        sta tok_buf & $ffff,x
        rep #$30
        lda tok_len & $ffff
        rts

; -------------------------------------------------------------------
; eval_expr: expression evaluator -> op_val (u16), C=0 on success.
;   expr   := term (('+'|'-'|'&') term)*
;   term   := factor (('*'|'/') factor)*
;   factor := ['-'|'<'|'>'] primary
;   primary:= '(' expr ')' | '*' | number | 'c' | symbol
; plain_num cell = 1 iff the whole expression was one numeric/char literal
; (drives the dp-vs-abs choice; pass-independent so pass 1 sizes match).
; -------------------------------------------------------------------
eval_expr:
        stz plain_num & $ffff
        stz last_sym & $ffff
        jsr eval_term
        bcc LBR860
        jmp ee_err
LBR860:
        lda plain_num & $ffff
        sta expr_plain & $ffff
ee_loop:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR914
        jmp ee_done
LBR914:
        cmp #$002B              ; '+'
        bne ee_m
        inc src_pos & $ffff
        lda op_val & $ffff
        sta expr_acc & $ffff
        jsr eval_term
        bcc LBR861
        jmp ee_err
LBR861:
        lda plain_num & $ffff
        and expr_plain & $ffff
        sta expr_plain & $ffff
        sta plain_num & $ffff

        lda op_val & $ffff
        clc
        adc expr_acc & $ffff
        sta op_val & $ffff
        jmp ee_loop
ee_m:   cmp #$002D              ; '-'
        bne ee_a
        inc src_pos & $ffff
        lda op_val & $ffff
        sta expr_acc & $ffff
        jsr eval_term
        bcc LBR862
        jmp ee_err
LBR862:
        lda plain_num & $ffff
        and expr_plain & $ffff
        sta expr_plain & $ffff
        sta plain_num & $ffff

        lda expr_acc & $ffff
        sec
        sbc op_val & $ffff
        sta op_val & $ffff
        jmp ee_loop
ee_a:   cmp #$0026              ; '&'
        bne ee_o
        inc src_pos & $ffff
        lda op_val & $ffff
        sta expr_acc & $ffff
        jsr eval_term
        bcc LBR818
        jmp ee_err
LBR818:
        lda plain_num & $ffff
        and expr_plain & $ffff
        sta expr_plain & $ffff
        sta plain_num & $ffff

        lda op_val & $ffff
        and expr_acc & $ffff
        sta op_val & $ffff
        jmp ee_loop
ee_o:   cmp #$007C              ; '|'
        bne ee_x
        inc src_pos & $ffff
        lda op_val & $ffff
        sta expr_acc & $ffff
        jsr eval_term
        bcc LBR835
        jmp ee_err
LBR835:
        lda plain_num & $ffff
        and expr_plain & $ffff
        sta expr_plain & $ffff
        sta plain_num & $ffff

        lda op_val & $ffff
        ora expr_acc & $ffff
        sta op_val & $ffff
        jmp ee_loop
ee_x:   cmp #$005E              ; '^'
        bne ee_done
        inc src_pos & $ffff
        lda op_val & $ffff
        sta expr_acc & $ffff
        jsr eval_term
        bcc LBR836
        jmp ee_err
LBR836:
        lda plain_num & $ffff
        and expr_plain & $ffff
        sta expr_plain & $ffff
        sta plain_num & $ffff

        lda op_val & $ffff
        eor expr_acc & $ffff
        sta op_val & $ffff
        jmp ee_loop
ee_done: clc
        rts
ee_err: sec
        rts

eval_term:
        jsr eval_factor
        bcc LBR819
        jmp et_err
LBR819:
        lda plain_num & $ffff
        sta term_plain & $ffff
        lda num_acc & $ffff
        sta op_val & $ffff
et_loop:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR915
        jmp et_done
LBR915:
        cmp #$002A              ; '*'
        bne et_d
        inc src_pos & $ffff
        jsr eval_factor
        bcc LBR820
        jmp et_err
LBR820:
        lda plain_num & $ffff
        and term_plain & $ffff
        sta term_plain & $ffff
        sta plain_num & $ffff

        jsr mul16
        jmp et_loop
et_d:   cmp #$002F              ; '/'
        bne et_done
        inc src_pos & $ffff
        jsr eval_factor
        bcc LBR821
        jmp et_err
LBR821:
        lda plain_num & $ffff
        and term_plain & $ffff
        sta term_plain & $ffff
        sta plain_num & $ffff

        lda num_acc & $ffff
        beq et_err              ; div by zero
        jsr div16
        jmp et_loop
et_done: clc
        rts
et_err: sec
        rts

eval_factor:
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR822
        jmp ef_err
LBR822:
        cmp #$0028              ; '('
        beq LBR916
        jmp ef_un
LBR916:
        inc src_pos & $ffff
        jsr eval_expr
        bcc LBR823
        jmp ef_err
LBR823:
        lda op_val & $ffff
        sta num_acc & $ffff
        stz plain_num & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc LBR824
        jmp ef_err
LBR824:
        cmp #$0029              ; ')'
        beq LBR825
        jmp ef_err
LBR825:
        inc src_pos & $ffff
        clc
        rts
ef_un:  cmp #$002D              ; '-'
        bne ef_lo
        inc src_pos & $ffff
        jsr eval_factor
        bcc LBR826
        jmp ef_err
LBR826:
        lda plain_num & $ffff
        and term_plain & $ffff
        sta term_plain & $ffff
        sta plain_num & $ffff

        lda #0
        sec
        sbc num_acc & $ffff
        sta num_acc & $ffff
        clc
        rts
ef_lo:  cmp #$003C              ; '<' low byte
        bne ef_hi
        inc src_pos & $ffff
        jsr eval_factor
        bcc LBR827
        jmp ef_err
LBR827:
        lda plain_num & $ffff
        and term_plain & $ffff
        sta term_plain & $ffff
        sta plain_num & $ffff

        lda num_acc & $ffff
        and #$00FF
        sta num_acc & $ffff
        clc
        rts
ef_hi:  cmp #$003E              ; '>' high byte
        bne ef_prim
        inc src_pos & $ffff
        jsr eval_factor
        bcc LBR828
        jmp ef_err
LBR828:
        lda plain_num & $ffff
        and term_plain & $ffff
        sta term_plain & $ffff
        sta plain_num & $ffff

        lda num_acc+1 & $ffff
        sta num_acc & $ffff
        stz num_acc+1 & $ffff
        clc
        rts
ef_prim:
        jsr peek_byte
        bcc LBR829
        jmp ef_err
LBR829:
        cmp #$002A              ; '*' location counter
        bne ef_num
        inc src_pos & $ffff
        lda code_len & $ffff
        sta num_acc & $ffff
        stz plain_num & $ffff
        clc
        rts
ef_num:
        cmp #$0027              ; '\'' char literal
        beq LBR917
        jmp ef_try_num
LBR917:
        inc src_pos & $ffff
        jsr peek_byte
        bcc LBR830
        jmp ef_err
LBR830:
        and #$00FF
        sta num_acc & $ffff
        inc src_pos & $ffff
        jsr peek_byte
        bcc LBR831
        jmp ef_err
LBR831:
        cmp #$0027
        beq LBR832
        jmp ef_err
LBR832:
        inc src_pos & $ffff
        lda #1
        sta plain_num & $ffff
        clc
        rts
ef_try_num:
        lda src_pos & $ffff
        sta scan_pos & $ffff
        jsr parse_num
        bcs LBR918
        jmp ef_have_num
LBR918:
        lda scan_pos & $ffff
        sta src_pos & $ffff
        jsr parse_token
        bne LBR833
        jmp ef_err
LBR833:
        jsr lookup_symbol
        bcs ef_fwd
        sta num_acc & $ffff
        lda sym_idx & $ffff
        tax
        sep #$20
        jsr sym_lda_flags
        rep #$30
        and #$08
        bne LBR833_equ          ; equate (D146): keep op_val, emit no reloc
        lda sym_idx & $ffff
        inc a
        sta last_sym & $ffff
        bra LBR833_done
LBR833_equ:
        stz last_sym & $ffff
LBR833_done:
        stz plain_num & $ffff
        clc
        rts
ef_fwd: lda pass_num & $ffff
        cmp #1
        beq LBR834
        jsr mark_external       ; pass 2: undefined symbol = external ref
        bcs ef_err
        clc
        rts
LBR834:
        lda #1
        sta fwd_ref & $ffff      ; unresolved forward label in pass 1
        stz num_acc & $ffff
        stz plain_num & $ffff
        clc
        rts
ef_have_num:
        sta num_acc & $ffff
        lda #1
        sta plain_num & $ffff
        clc
        rts
ef_err: sec
        rts

; mul16: op_val * num_acc -> op_val (low 16 bits)
mul16:  lda op_val & $ffff
        sta mul_a & $ffff
        stz mul_r & $ffff
        lda #16
        sta mul_n & $ffff
mul_l:  lsr num_acc & $ffff
        bcc mul_nb
        lda mul_r & $ffff
        clc
        adc mul_a & $ffff
        sta mul_r & $ffff
mul_nb: asl mul_a & $ffff
        dec mul_n & $ffff
        bne mul_l
        lda mul_r & $ffff
        sta op_val & $ffff
        rts

; div16: op_val / num_acc -> op_val (num_acc must be nonzero)
div16:  lda op_val & $ffff
        sta div_d & $ffff
        stz div_r & $ffff
        stz div_q & $ffff
        lda #16
        sta div_n & $ffff
div_l:  asl div_d & $ffff
        rol div_r & $ffff
        rol div_q & $ffff
        lda div_r & $ffff
        sec
        sbc num_acc & $ffff
        bcc div_no
        sta div_r & $ffff
        inc div_q & $ffff
div_no: dec div_n & $ffff
        bne div_l
        lda div_q & $ffff
        sta op_val & $ffff
        rts

parse_num:
        lda #0                  ; 16-bit clear: emulator STZ stores one byte only
        sta num_acc & $ffff
        sta num_digits & $ffff

        jsr peek_byte
        bcc LBR125
        jmp pn_fail
LBR125:
        cmp #$0024              ; '$' hex
        beq LBR126
        jmp pn_dec_loop
LBR126:

        inc src_pos & $ffff
pn_hex_loop:
        jsr peek_byte
        bcc LBR127
        jmp pn_check_cnt
LBR127:
        cmp #$0030
        bcs LBR128
        jmp pn_check_cnt
LBR128:
        cmp #$003A
        bcs LBR129
        jmp pn_hex_0_9
LBR129:
        cmp #$0041
        bcs LBR130
        jmp pn_check_cnt
LBR130:
        cmp #$0047
        bcs LBR131
        jmp pn_hex_A_F
LBR131:
        cmp #$0061
        bcs LBR132
        jmp pn_check_cnt
LBR132:
        cmp #$0067
        bcc LBR133
        jmp pn_check_cnt
LBR133:
        sec
        sbc #$0057
        jmp pn_hex_add
pn_hex_A_F:
        sec
        sbc #$0037
        jmp pn_hex_add
pn_hex_0_9:
        sec
        sbc #$0030
pn_hex_add:
        phx
        pha
        lda num_acc & $ffff
        asl a
        asl a
        asl a
        asl a
        sta num_acc & $ffff
        pla
        ora num_acc & $ffff
        sta num_acc & $ffff
        plx
        inc num_digits & $ffff
        inc src_pos & $ffff
        jmp pn_hex_loop

pn_dec_loop:
        jsr peek_byte
        bcc LBR137
        jmp pn_check_cnt
LBR137:
        cmp #$0030
        bcs LBR138
        jmp pn_check_cnt
LBR138:
        cmp #$003A
        bcc LBR139
        jmp pn_check_cnt
LBR139:
        sec
        sbc #$0030
        phx
        pha
        lda num_acc & $ffff
        asl a
        sta tmp_off & $ffff
        asl a
        asl a
        clc
        adc tmp_off & $ffff
        sta num_acc & $ffff
        pla
        clc
        adc num_acc & $ffff
        sta num_acc & $ffff
        plx
        inc num_digits & $ffff
        inc src_pos & $ffff
        jmp pn_dec_loop

pn_check_cnt:
        lda num_digits & $ffff
        bne LBR141
        jmp pn_fail
LBR141:
        lda num_acc & $ffff
        clc
        rts
pn_fail:
        sec
        rts

; -------------------------------------------------------------------
; Mnemonic & directive matchers (Z=1 on match, Z=0 otherwise)
; -------------------------------------------------------------------

; match_name: X = name ptr (DATA, null-terminated). A=0 on match, 1 else.
match_name:
        stx $10                 ; dp cell
        ldy #0
        sep #$20
mnm_l:  lda (PTR),y
        beq mnm_end
        cpy tok_len & $ffff
        bcs mnm_no
        cmp tok_buf & $ffff,y
        bne mnm_no
        iny
        jmp mnm_l
mnm_end:
        cpy tok_len & $ffff
        bne mnm_no
        rep #$30
        lda #0
        rts
mnm_no: rep #$30
        lda #1
        rts


; -------------------------------------------------------------------
; mark_external: pass-2 undefined symbol -> external ref (undef table).
; Appends the symbol, flags it EXTERNAL, assigns its undef index.
; -------------------------------------------------------------------
mark_external:
        jsr add_symbol
        bcs me_err
        lda sym_cnt & $ffff
        dec a                   ; index of the new symbol
        pha
        tax
        sep #$20
        lda #$01
        jsr sym_sta_flags
        rep #$30
        pla
        asl a
        tax
        jsr sym_zero_vals  ; external refs carry no value: zero it, else later
                                ; pass-2 refs load the stale code_len as op_val and the
                                ; site word becomes a bogus addend (D148)
        lda undef_cnt & $ffff
        inc a                   ; 1-based undef index (0 = none)
        jsr sym_sta_und
        inc undef_cnt & $ffff
        lda #1
        sta obj_mode & $ffff
        lda sym_cnt & $ffff
        sta last_sym & $ffff
        lda #0
        sta num_acc & $ffff
        stz plain_num & $ffff
        clc
        rts
me_err: sec
        rts

; -------------------------------------------------------------------
; record_rel: pass 2 only; if the last operand was a symbol reference
; (last_sym != 0), append a WORD reloc (type $80 external / $82 text /
; $83 data) at the current emission offset to the text/data reloc table.
; -------------------------------------------------------------------
record_rel:
        lda pass_num & $ffff
        cmp #2
        beq NX1
        jmp rr_done
NX1:
        lda obj_mode & $ffff
        bne rr_object
        jmp rr_done
rr_object:
        lda last_sym & $ffff
        bne NX2
        jmp rr_done
NX2:
        dec a
        sta rr_idx & $ffff
        ; object mode, pass 2: emit addend-only at the reloc site
        ; (op_val -= sym value), so ld816 can use classic base+symref+addend
        ; semantics (D141). In exec mode (obj_mode=0) there is no linker, so
        ; the site must keep the full resolved value.
        lda obj_mode & $ffff
        beq rr_noadj
        lda rr_idx & $ffff
        tax
        sep #$20
        jsr sym_lda_flags
        rep #$30
        and #$0001
        bne rr_noadj            ; external syms have no pass-2 value; site = addend as-is
        lda rr_idx & $ffff
        asl a
        tax
        lda op_val & $ffff
        sec
        pha
        jsr sym_lda_vals
        sta sym_scratch & $ffff
        pla
        sbc sym_scratch & $ffff
        sta op_val & $ffff
rr_noadj:
        lda rr_idx & $ffff
        lda seg_mode & $ffff
        bne rr_data
        lda trel_cnt & $ffff
        cmp #MAX_TREL
        bcc NX3
        jmp fail_trel_full
NX3:
        sta rr_cnt & $ffff
        lda code_len & $ffff
        bra rr_store
rr_data:
        lda drel_cnt & $ffff
        cmp #MAX_REL
        bcc NX4
        jmp fail_drel_full
NX4:
        sta rr_cnt & $ffff
        lda code_base & $ffff
        clc
        adc data_len & $ffff
rr_store:
        sta rr_off & $ffff
        lda rr_idx & $ffff
        tax
        sep #$20
        jsr sym_lda_flags
        and #$01
        bne rr_ext
        rep #$30
        lda rr_idx & $ffff
        tax
        jsr sym_lda_seg
        and #$00FF
        bne rr_dat
        lda #$82                ; WORD text-local
        bra rr_type
rr_dat: lda #$83                ; WORD data-local
        bra rr_type
rr_ext: rep #$30
        lda #$80                ; WORD external
rr_type: sta rr_typ & $ffff
        lda rr_idx & $ffff
        tax
        sep #$20
        jsr sym_lda_flags
        rep #$30
        and #$0001
        bne rr_extref
        lda rr_idx & $ffff
        tax
        sep #$20
        jsr sym_lda_seg       ; sym_seg is a packed byte array: index as-is
        rep #$30
        and #$00FF
        bne rr_datsym
        lda rr_idx & $ffff
        asl a
        tax
        jsr sym_lda_vals      ; sym_vals is u16 cells: index * 2
        bra rr_symref
rr_datsym:
        lda rr_idx & $ffff
        asl a
        tax
        jsr sym_lda_vals
        sec
        sbc code_base & $ffff
        bra rr_symref
rr_extref:
        lda rr_idx & $ffff
        asl a
        tax
        jsr sym_lda_und
        dec a                   ; back to 0-based undef index
rr_symref:
        sta rr_ref & $ffff
        ; store off/type/ref into trel or drel at rr_cnt
        lda seg_mode & $ffff
        bne rr_stored
        lda rr_cnt & $ffff
        asl a
        tax
        lda rr_off & $ffff
        jsr trel_store16
        lda rr_cnt & $ffff
        asl a
        clc
        adc #TREL_SYM
        tax
        lda rr_ref & $ffff
        jsr trel_store16
        lda rr_cnt & $ffff
        clc
        adc #TREL_TYPE
        tax
        lda rr_typ & $ffff
        jsr trel_store8
        inc trel_cnt & $ffff
        bra rr_done
rr_stored:
        lda rr_cnt & $ffff
        asl a
        tax
        lda rr_off & $ffff
        sta drel_off & $ffff,x
        lda rr_cnt & $ffff
        asl a
        tax
        lda rr_ref & $ffff
        sta drel_sym & $ffff,x
        lda rr_cnt & $ffff
        tax
        sep #$20
        lda rr_typ & $ffff
        sta drel_type & $ffff,x
        rep #$30
        inc drel_cnt & $ffff
rr_done: clc
        rts

; X is an offset in the bank reserved by MEM_SBRK.
trel_store16:
        phb
        pha
        sep #$20
        lda trel_bank & $ffff
        pha
        plb
        rep #$30
        pla
        .byte $9d
        .word $0000
        plb
        rts
trel_store8:
        phb
        pha
        sep #$20
        lda trel_bank & $ffff
        pha
        plb
        rep #$30
        pla
        sep #$20
        .byte $9d
        .word $0000
        rep #$30
        plb
        rts

; -------------------------------------------------------------------
; .global / .import directive handlers (comma-separated symbol list)
; -------------------------------------------------------------------
ds_dot_global:
        lda #2                  ; EXPORT flag
        bra dssl
ds_dot_import:
        lda #1                  ; EXTERNAL flag
dssl:   sta ds_flag & $ffff
dssl_loop:
        jsr skip_ws_inline
        jsr peek_byte
        bcc dssl_lc
        jmp dssl_done
dssl_lc:
        cmp #$000A
        beq dssl_lx
        cmp #$000D
        beq dssl_lx
        cmp #$003B
        beq dssl_lx
        jsr parse_token
        bne dssl_have
        jmp ds_fail
dssl_lx:
        jmp dssl_done
dssl_have:
        jsr lookup_symbol
        bcs dssl_add
        lda sym_idx & $ffff
        bra dssl_set
dssl_add:
        jsr add_symbol
        bcc NX5
        jmp ds_fail
NX5:
        lda sym_cnt & $ffff
        dec a
dssl_set:
        sta dssl_ix & $ffff
        tax
        sep #$20
        lda ds_flag & $ffff
        and #$00FF
        ora #$04                ; DECL: declared here, defined later (maybe)
        pha
        jsr sym_lda_flags
        sta sym_scratch & $ffff
        pla
        ora sym_scratch & $ffff
        jsr sym_sta_flags
        rep #$30
        lda ds_flag & $ffff
        and #1
        beq dssl_nound
        lda dssl_ix & $ffff
        asl a
        tax
        jsr sym_lda_und
        bne dssl_nound
        lda undef_cnt & $ffff
        inc a
        jsr sym_sta_und
        inc undef_cnt & $ffff
        lda #1
        sta obj_mode & $ffff
dssl_nound:
        lda #1
        sta obj_mode & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcs dssl_done
        cmp #$002C
        bne dssl_done
        inc src_pos & $ffff
        jmp dssl_loop
dssl_done:
        clc
        rts

; emit_o65: writes 26-byte header + 7-byte TLV OS header + text bytes.
; -------------------------------------------------------------------
emit_o65:
        lda obj_mode & $ffff
        beq eo_flat
        jmp emit_o65_obj
eo_flat:
        ldx #0
eo_zero_hdr:
        stz o65_hdr & $ffff,x
        inx
        inx
        cpx #32
        bcs LBR256
        jmp eo_zero_hdr
LBR256:

        sep #$20
        lda #$01
        sta o65_hdr+0 & $ffff
        lda #$00
        sta o65_hdr+1 & $ffff
        lda #'o'
        sta o65_hdr+2 & $ffff
        lda #'6'
        sta o65_hdr+3 & $ffff
        lda #'5'
        sta o65_hdr+4 & $ffff
        lda #$00
        sta o65_hdr+5 & $ffff
        lda #$00
        sta o65_hdr+6 & $ffff
        lda #$8A                ; mode word hi: CPU65816(bit15) | simple(bit11) | bsszero(bit9)
        sta o65_hdr+7 & $ffff
        rep #$30

        lda code_len & $ffff
        clc
        adc data_len & $ffff
        sta o65_hdr+$0A & $ffff

        sep #$20
        lda #$04
        sta o65_tlv+0 & $ffff
        lda #$01
        sta o65_tlv+1 & $ffff
        rep #$30
        lda #$0400
        sta o65_tlv+2 & $ffff
        lda #$0000
        sta o65_tlv+4 & $ffff
        sep #$20
        lda #$00
        sta o65_tlv+6 & $ffff
        rep #$30

        ldx #(o65_hdr & $ffff)
        ldy #26
        jsr output_write
        bcc LBR257
        jmp eo_err
LBR257:

        ldx #(o65_tlv & $ffff)
        ldy #7
        jsr output_write
        bcc LBR258
        jmp eo_err
LBR258:
        jsr output_copy
        bcc eo_ok
        jmp eo_err

eo_ok:
        clc
        rts
eo_err:
        sec
        rts

; -------------------------------------------------------------------
; -------------------------------------------------------------------
; emit_o65_obj: obj-mode (0x9A00) variant — separate text/data segments,
; undef table, delta-encoded text/data reloc tables, exports table.
; The trailer (undef+relocs+exports) is built in o65_tail
; and streamed out in O65_TAIL_LEN chunks.
; -------------------------------------------------------------------
emit_o65_obj:
        ldx #0
eoo_zhdr:
        stz o65_hdr & $ffff,x
        inx
        inx
        cpx #32
        bcs eoo_h
        jmp eoo_zhdr
eoo_h:
        sep #$20
        lda #$01
        sta o65_hdr+0 & $ffff
        lda #'o'
        sta o65_hdr+2 & $ffff
        lda #'6'
        sta o65_hdr+3 & $ffff
        lda #'5'
        sta o65_hdr+4 & $ffff
        lda #$9A
        sta o65_hdr+7 & $ffff
        rep #$30
        lda code_len & $ffff
        sta o65_hdr+$0A & $ffff
        lda data_len & $ffff
        sta o65_hdr+$0E & $ffff
        lda #$0400
        sta o65_hdr+$18 & $ffff
        ldx #(o65_hdr & $ffff)
        ldy #26
        jsr output_write
        bcc eoo_tlv
        jmp eo_err
eoo_tlv:
        sep #$20
        stz o65_tlv & $ffff
        rep #$30
        ldx #(o65_tlv & $ffff)
        ldy #1
        jsr output_write
        bcc eoo_txt
        jmp eo_err
eoo_txt:
        jsr output_copy
        bcc eoo_tail
        jmp eo_err

; build trailer in o65_tail, flushing a chunk whenever it fills
eoo_tail:
        stz eoo_tp & $ffff
        lda undef_cnt & $ffff
        jsr eoo_tw16
        stz eoo_i & $ffff
eoo_unl:
        lda eoo_i & $ffff
        cmp sym_cnt & $ffff
        bcs eoo_trel
        lda eoo_i & $ffff
        tax
        sep #$20
        jsr sym_lda_flags
        and #$01
        beq eoo_unn
        rep #$30
        lda eoo_i & $ffff
        jsr eoo_tname
        rep #$30
        bra eoo_unn
eoo_unn:
        rep #$30
        inc eoo_i & $ffff
        jmp eoo_unl

; text reloc table, then data reloc table
eoo_trel:
        rep #$30                ; eoo_unl's sym_flags probe left M=8-bit
        lda trel_cnt & $ffff
        sta eoo_cnt & $ffff
        lda trel_bank & $ffff
        sta eoo_bank & $ffff
        lda #0
        sta eoo_off & $ffff
        lda #TREL_TYPE
        sta eoo_typ & $ffff
        lda #TREL_SYM
        sta eoo_sym & $ffff
        jsr eoo_trelx
        stz eoo_prev & $ffff
        stz eoo_i & $ffff
        lda drel_cnt & $ffff
        sta eoo_cnt & $ffff
        lda local_bank & $ffff
        sta eoo_bank & $ffff
        lda #(drel_off & $ffff)
        sta eoo_off & $ffff
        lda #(drel_type & $ffff)
        sta eoo_typ & $ffff
        lda #(drel_sym & $ffff)
        sta eoo_sym & $ffff
        jsr eoo_trelx
        ; exports
        stz eoo_i & $ffff
        stz eoo_ne & $ffff
eoo_exc:
        lda eoo_i & $ffff
        cmp sym_cnt & $ffff
        bcs eoo_exw
        lda eoo_i & $ffff
        tax
        sep #$20
        jsr sym_lda_flags
        and #$03                ; EXPORT set, EXTERNAL clear (DECL may remain set
        cmp #$02                ; by pass 2 re-reading .global -- D101)
        beq eoo_exy
        rep #$30
        bra eoo_exn
eoo_exy:
        rep #$30
        inc eoo_ne & $ffff
eoo_exn:
        inc eoo_i & $ffff
        jmp eoo_exc
eoo_exw:
        lda eoo_ne & $ffff
        jsr eoo_tw16
        stz eoo_i & $ffff
eoo_exl:
        lda eoo_i & $ffff
        cmp sym_cnt & $ffff
        bcs eoo_flush
        lda eoo_i & $ffff
        tax
        sep #$20
        jsr sym_lda_flags
        and #$03
        cmp #$02
        beq eoo_exw2
        rep #$30
        bra eoo_exn2
eoo_exw2:
        rep #$30
        lda eoo_i & $ffff
        jsr eoo_tname
        lda eoo_i & $ffff
        tax
        sep #$20
        jsr sym_lda_seg
        rep #$30
        and #$00FF
        bne eoo_exd
        lda #2
        bra eoo_exsg
eoo_exd:
        lda #3
eoo_exsg:
        jsr eoo_tw8
        lda eoo_i & $ffff
        asl a
        tax
        jsr sym_lda_vals    ; sym_vals is a word array: index i*2
        pha
        lda eoo_i & $ffff
        tax
        sep #$20
        jsr sym_lda_seg     ; sym_seg is a packed byte array: index i
        rep #$30
        and #$00FF
        bne eoo_exod
        pla
        bra eoo_exov
eoo_exod:
        pla
        sec
        sbc code_base & $ffff
eoo_exov:
        jsr eoo_tw16
eoo_exn2:
        inc eoo_i & $ffff
        jmp eoo_exl
eoo_flush:
        jsr eoo_spill
        jmp eo_ok

; eoo_trel: emit delta-encoded entries eoo_i..eoo_cnt of the current
; reloc table (eoo_off/eoo_typ/eoo_sym base addrs, eoo_prev = prev off)
; into o65_tail at eoo_tp, then a 0 terminator.
eoo_trelx:
        stz eoo_prev & $ffff
        stz eoo_i & $ffff
eoo_trel_l:
        lda eoo_i & $ffff
        cmp eoo_cnt & $ffff
        bcs eoo_trel_end
        lda eoo_i & $ffff
        asl a
        clc
        adc eoo_off & $ffff
        tax
        jsr eoo_load16
        sta eoo_cur & $ffff
        sec
        sbc eoo_prev & $ffff
        bne NZ5
        jmp fail_err           ; delta 0 illegal inside a table (D136)
NZ5:
        sta eoo_delta & $ffff
        lda eoo_cur & $ffff
        sta eoo_prev & $ffff
        ; dialect: single-byte delta, no escape. Deltas > 255 are split into
        ; 0x00-type gap entries (advance-only; ld816 skips the write).
NZ6:    lda eoo_delta & $ffff
        cmp #256
        bcc NZ7
        lda #255
        jsr eoo_tw8            ; gap delta
        lda #0
        jsr eoo_tw8            ; gap type 0x00 = no-op
        jsr eoo_tw16           ; gap symref 0 (A=0)
        lda eoo_delta & $ffff
        sec
        sbc #255
        sta eoo_delta & $ffff
        jmp NZ6
NZ7:    lda eoo_delta & $ffff
        jsr eoo_tw8
        lda eoo_i & $ffff
        clc
        adc eoo_typ & $ffff
        tax
        jsr eoo_load8
        jsr eoo_tw8
        lda eoo_i & $ffff
        asl a
        clc
        adc eoo_sym & $ffff
        tax
        jsr eoo_load16
        jsr eoo_tw16
        inc eoo_i & $ffff
        jmp eoo_trel_l
eoo_trel_end:
        lda #0
        jsr eoo_tw8
        rts

eoo_load16:
        phb
        sep #$20
        lda eoo_bank & $ffff
        pha
        plb
        rep #$30
        .byte $bd
        .word $0000
        plb
        rts
eoo_load8:
        phb
        sep #$20
        lda eoo_bank & $ffff
        pha
        plb
        .byte $bd
        .word $0000
        rep #$30
        and #$00ff
        plb
        rts

; eoo_tw8/eoo_tw16/eoo_tname: append to o65_tail at eoo_tp
eoo_tw8:
        ldx eoo_tp & $ffff
        cpx #O65_TAIL_LEN
        bcc eoo_room
        pha                     ; trailer chunk full: stream it out and reuse
        jsr eoo_spill
        pla
        ldx #0
eoo_room:
        sep #$20
        sta o65_tail & $ffff,x
        rep #$30
        inc eoo_tp & $ffff
        rts
eoo_spill:
        lda eoo_tp & $ffff
        beq eoo_spd
        tay
        ldx #(o65_tail & $ffff)
        jsr output_write
        bcs eoo_spe
        stz eoo_tp & $ffff
eoo_spd:
        rts
eoo_spe:
        jmp fail_io
eoo_tw16:
        pha
        and #$00FF
        jsr eoo_tw8
        pla
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        and #$00FF
        jsr eoo_tw8
        rts
eoo_tname:
        sta eoo_i2 & $ffff       ; symbol index
        jsr sym_off              ; X = sym index * SYM_LEN
        stx eoo_base & $ffff
        stz eoo_len & $ffff
eoo_tnc:
        lda eoo_base & $ffff
        clc
        adc eoo_len & $ffff
        tax
        sep #$20
        jsr sym_lda_names
        rep #$30
        and #$00FF
        bne eoo_tnci
        bra eoo_tnl
eoo_tnci:
        inc eoo_len & $ffff
        bra eoo_tnc
eoo_tnl:
        lda eoo_len & $ffff
        jsr eoo_tw8
        stz eoo_len & $ffff
eoo_tnl2:
        lda eoo_base & $ffff
        clc
        adc eoo_len & $ffff
        tax
        sep #$20
        jsr sym_lda_names
        rep #$30
        and #$00FF
        beq eoo_tnd
        lda eoo_base & $ffff
        clc
        adc eoo_len & $ffff
        tax
        sep #$20
        jsr sym_lda_names
        rep #$30
        and #$00FF
        jsr eoo_tw8
eoo_tni:
        inc eoo_len & $ffff
        bra eoo_tnl2
eoo_tnd:
        rts

; -------------------------------------------------------------------
; Helpers: skip_ws_inline, peek_byte, write_err
; -------------------------------------------------------------------
skip_ws_inline:
sw_loop:
        jsr peek_byte
        bcc LBR261
        jmp sw_done
LBR261:
        cmp #$0020
        bne LBR262
        jmp sw_adv
LBR262:
        cmp #$0009
        bne LBR263
        jmp sw_adv
LBR263:
sw_done:
        rts
sw_adv:
        inc src_pos & $ffff
        jmp sw_loop

peek_byte:
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcc LBR265
        jmp pb_eof
LBR265:
        sep #$20
        ldx src_pos & $ffff
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        clc
        rts
pb_eof:
        sec
        rts

; is_ident_char: A = byte (low 8), C=1 if [A-Za-z0-9_.] (D148)
is_ident_char:
        cmp #$002E              ; '.'
        beq iic_yes
        cmp #$005F              ; '_'
        beq iic_yes
        cmp #$0030              ; '0'
        bcc iic_no
        cmp #$003A              ; '9'+1
        bcc iic_yes
        cmp #$0041              ; 'A'
        bcc iic_no
        cmp #$005B              ; 'Z'+1
        bcc iic_yes
        cmp #$0061              ; 'a'
        bcc iic_no
        cmp #$007B              ; 'z'+1
        bcc iic_yes
iic_no: clc
        rts
iic_yes: sec
        rts

; peek_next_ident: C=1 if the byte AFTER src_pos is an identifier char, i.e. a
; leading 'A'/'a' is really the first char of a symbol (D148). src_pos preserved.
peek_next_ident:
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs pni_no
        sep #$20
        ldx src_pos & $ffff
        inx
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        jsr is_ident_char
        rts
pni_no: clc
        rts

write_err:
        phx
        tax
        ply
        lda #2
        cop #IO_WRITE
        rts

write_alloc_err:
        phx
        tax
        ply
        lda #2
        cop #IO_WRITE
        rts

msg_io:
        .byte "asm816: i/o error", 13, 10
msg_io_len = * - msg_io
msg_long_line:
        .byte "asm816: source line exceeds 20480 bytes", 13, 10
msg_long_line_len = * - msg_long_line
msg_cleanup:
        .byte "asm816: temporary cleanup failed", 13, 10
msg_capacity:
        .byte "asm816: capacity overflow"
msg_capacity_len = * - msg_capacity
msg_trace:
        .byte "asm816: trace level "
msg_trace_len = * - msg_trace
msg_cleanup_len = * - msg_cleanup

msg_trel_nomem:
        .byte "asm816: cannot allocate relocation table", 13, 10
msg_trel_nomem_len = * - msg_trel_nomem
msg_sym_nomem:
        .byte "asm816: cannot allocate symbol table", 13, 10
msg_sym_nomem_len = * - msg_sym_nomem
; Keep capacity text synchronized with MAX_SYM, MAX_TREL and MAX_REL.
msg_sym_full:
        .byte "asm816: symbol table full (4096) at "
msg_sym_full_len = * - msg_sym_full
msg_trel_full:
        .byte "asm816: relocation table full (8192) at $"
msg_trel_full_len = * - msg_trel_full
msg_drel_full:
        .byte "asm816: data relocation table full (256) at $"
msg_drel_full_len = * - msg_drel_full

msg_asm:
        .byte "asm816: syntax or table error"
msg_asm_len = * - msg_asm
msg_duplicate_label:
        .byte "asm816: duplicate label "
msg_duplicate_label_len = * - msg_duplicate_label
msg_duplicate_equate:
        .byte "asm816: duplicate equate "
msg_duplicate_equate_len = * - msg_duplicate_equate
msg_line:
        .byte " line "
msg_line_len = * - msg_line
msg_crlf:
        .byte 13, 10
msg_crlf_len = * - msg_crlf
msg_pass:
        .byte " pass="
msg_pass_len = * - msg_pass
msg_tok:
        .byte " tok="
msg_tok_len = * - msg_tok
msg_sl:
        .byte " srclen="
msg_sl_len = * - msg_sl

nm_dot_setcpu:  .byte ".SETCPU",0
nm_dot_p816:    .byte ".P816",0
nm_dot_smart:   .byte ".SMART",0
nm_dot_segment: .byte ".SEGMENT",0
nm_dot_global:  .byte ".GLOBAL",0
nm_dot_import:  .byte ".IMPORT",0
dseg_code:      .byte "CODE",0
dseg_data:      .byte "DATA",0

; ---- implied one-byte additions (65816) ----
ds_rtl: lda #$006B              ; RTL
        jmp emit_byte_val
ds_txy: lda #$009B              ; TXY
        jmp emit_byte_val
ds_tyx: lda #$00BB              ; TYX
        jmp emit_byte_val
ds_wai: lda #$00CB              ; WAI
        jmp emit_byte_val
ds_stp: lda #$00DB              ; STP
        jmp emit_byte_val
ds_wdm: lda #$0042              ; WDM (implied)
        jmp emit_byte_val

; ---- long / far control flow ----
; emit_long24: opcode in A -> emit opcode + op_val lo + op_val hi + bank 0
ds_jsl: jsr parse_operand_addr     ; JSL $22: 24-bit absolute
        bcc dsfx1
        jmp ds_fail
dsfx1:
        lda #$0022
        jsr emit_byte_val
        bcc dsfx2
        jmp ds_fail
dsfx2:
        lda op_val & $ffff
        jsr emit_byte_val
        bcc dsfx3
        jmp ds_fail
dsfx3:
        lda op_val+1 & $ffff
        jsr emit_byte_val
        bcc dsfx4
        jmp ds_fail
dsfx4:
        lda #0                  ; bank byte (single-bank images)
        jmp emit_byte_val
ds_jmpl: jsr parse_operand_addr    ; JMPL $5C: long jump (ca65 "jml")
        bcc dsfx5
        jmp ds_fail
dsfx5:
        lda #$005C
        jsr emit_byte_val
        bcc dsfx6
        jmp ds_fail
dsfx6:
        lda op_val & $ffff
        jsr emit_byte_val
        bcc dsfx7
        jmp ds_fail
dsfx7:
        lda op_val+1 & $ffff
        jsr emit_byte_val
        bcc dsfx8
        jmp ds_fail
dsfx8:
        lda #0
        jmp emit_byte_val
ds_jml: jsr parse_operand_addr     ; JML $DC: long indirect (jmp [abs])
        bcc dsfx9
        jmp ds_fail
dsfx9:
        lda #$00DC
        jmp emit_op_addr16
ds_jmpi: jsr parse_operand_addr    ; JMP (abs) $6C: jmp (addr)
        bcc dsfx10
        jmp ds_fail
dsfx10:
        lda #$006C
        jmp emit_op_addr16
ds_jmpx: jsr parse_operand_addr    ; JMP (abs,X) $7C: jmp (addr,X)
        bcc dsfx11
        jmp ds_fail
dsfx11:
        lda #$007C
        jmp emit_op_addr16

; ---- rel16: BRL $82 / PER $62 (disp = target - (code_len+3)) ----
ds_brl: jsr parse_operand_addr
        bcc dsfx12
        jmp ds_fail
dsfx12:
        lda op_val & $ffff
        sec
        sbc code_len & $ffff
        sec
        sbc #3
        sta op_val & $ffff
        bit #$8000
        bne r16_neg
        lda op_val & $ffff
        and #$FF00
        bne r16_err             ; positive: high byte must be $00
        bra r16_emit
r16_neg: lda op_val & $ffff
        and #$FF00
        cmp #$FF00
        bne r16_err             ; negative: high byte must be $FF
r16_emit:
        lda #$0082              ; BRL
        jsr emit_byte_val
        bcs r16_err
        lda op_val & $ffff
        jsr emit_byte_val
        bcs r16_err
        lda op_val+1 & $ffff
        jmp emit_byte_val
r16_err: jmp ds_fail
ds_per: jsr parse_operand_addr     ; PER $62: same encoding, pushes PC+disp
        bcc dsfx13
        jmp ds_fail
dsfx13:
        lda op_val & $ffff
        sec
        sbc code_len & $ffff
        sec
        sbc #3
        sta op_val & $ffff
        bit #$8000
        bne per_neg
        lda op_val & $ffff
        and #$FF00
        bne per_err
        bra per_emit
per_neg: lda op_val & $ffff
        and #$FF00
        cmp #$FF00
        bne per_err
per_emit:
        lda #$0062              ; PER
        jsr emit_byte_val
        bcs per_err
        lda op_val & $ffff
        jsr emit_byte_val
        bcs per_err
        lda op_val+1 & $ffff
        jmp emit_byte_val
per_err: jmp ds_fail

; ---- stack/frame helpers ----
ds_pea: jsr parse_operand_addr     ; PEA $F4: push imm16
        bcc dsfx14
        jmp ds_fail
dsfx14:
        lda #$00F4
        jsr emit_byte_val
        bcc dsfx15
        jmp ds_fail
dsfx15:
        lda op_val & $ffff
        jsr emit_byte_val
        bcc dsfx16
        jmp ds_fail
dsfx16:
        lda op_val+1 & $ffff
        jmp emit_byte_val
ds_pei: jsr skip_ws_inline         ; PEI $D4: push (dp) -- parse (expr)
        jsr peek_byte
        bcc pei1
        jmp ds_fail
pei1:   cmp #$0028              ; '('
        beq dsfx17
        jmp ds_fail
dsfx17:
        inc src_pos & $ffff
        jsr eval_expr
        bcc dsfx18
        jmp ds_fail
dsfx18:
        jsr skip_ws_inline
        jsr peek_byte
        bcc pei2
        jmp ds_fail
pei2:   cmp #$0029              ; ')'
        beq dsfx19
        jmp ds_fail
dsfx19:
        inc src_pos & $ffff
        lda #$00D4
        jsr emit_byte_val
        bcc dsfx20
        jmp ds_fail
dsfx20:
        lda op_val & $ffff
        jmp emit_byte_val       ; 8-bit dp
; MVN $54 / MVP $44: two bank bytes, written src,dst -> emitted dst,src (ca65 order)
ds_mvn: lda #$0054
        sta blk_op & $ffff
        bra ds_blk
ds_mvp: lda #$0044
        sta blk_op & $ffff
ds_blk: jsr parse_operand_addr
        bcc dsfx21
        jmp ds_fail
dsfx21:
        lda op_val & $ffff
        sta blk_a & $ffff
        jsr skip_ws_inline
        jsr peek_byte
        bcc blk1
        jmp ds_fail
blk1:   cmp #$002C              ; ','
        beq dsfx22
        jmp ds_fail
dsfx22:
        inc src_pos & $ffff
        jsr parse_operand_addr
        bcc dsfx23
        jmp ds_fail
dsfx23:
        lda blk_op & $ffff
        jsr emit_byte_val
        bcc dsfx24
        jmp ds_fail
dsfx24:
        lda op_val & $ffff      ; second operand (dst bank) first
        jsr emit_byte_val
        bcc dsfx25
        jmp ds_fail
dsfx25:
        lda blk_a & $ffff       ; then first operand (src bank)
        jmp emit_byte_val


dsf_loc: jmp ds_fail

.segment "DATA"
dpbase:      .word 0
local_bank:  .word 0
trel_bank:   .word 0
sym_vals_bank:  .word 0
sym_names_bank: .word 0
sym_names_bank_hi: .word 0
sym_meta_bank:  .word 0
eoo_bank:    .word 0
trel_allocated: .word 0
sym_allocated: .word 0
sym_scratch: .word 0
overflow_site: .word 0
capacity_error: .word 0
trace_level: .word 0
trace_argv: .word 0
trace_argc: .word 0
trace_digit: .byte 0
src_len:     .word 0
src_pos:     .word 0
spool_fd:    .word 0
spool_id:    .word 0
spool_attempt: .word 0
spool_dir_created: .word 0
spool_file_possible: .word 0
spool_open:  .word 0
spool_cleanup_error: .word 0
spool_left:  .word 0
spool_ptr:   .word 0
spool_written: .word 0
spool_count: .word 0
spool_index: .word 0
output_fd: .word 0
output_open: .word 0
output_file_possible: .word 0
output_len: .word 0
output_start: .word 0
output_pos: .word 0
output_ptr: .word 0
output_left: .word 0
output_n: .word 0
output_total: .word 0
spool_path:  .byte "/tmp/a00000/s", 0
spool_digits: .byte "0123456789ABCDEF"
scan_pos:    .word 0
code_len:    .word 0
sym_cnt:     .word 0
pass_num:    .word 0
fwd_ref:     .word 0
tok_len:     .word 0
num_acc:     .word 0
num_digits:  .word 0
tmp_off:     .word 0
sym_idx:     .word 0
m16_flag:    .word 0
x16_flag:    .word 0
width16_cur: .word 0
imm_op:      .word 0
abs_op:      .word 0
acc_op:      .word 0
rel_op:      .word 0
op_val:      .word 0
tmp_byte:    .word 0
res_cnt:     .word 0
op_grp:      .word 0
mode_idx:    .word 0
use_dp:      .word 0
long_mode:   .word 0
dbr_mode:    .word 0
sr_op:       .word 0
tab_ix:      .word 0
blk_op:     .word 0
blk_a:      .word 0
final_op:    .word 0
plain_num:   .word 0
expr_plain:  .word 0
term_plain:  .word 0
mul_a:       .word 0
mul_r:       .word 0
mul_n:       .word 0
div_d:       .word 0
div_r:       .word 0
div_q:       .word 0
div_n:       .word 0
cur_line:    .word 0
expr_acc:    .word 0
hex_ix:      .word 0
hexbuf:      .res 8

nm_adc:      .byte "ADC",0
nm_sbc:      .byte "SBC",0
nm_cmp:      .byte "CMP",0
nm_eor:      .byte "EOR",0
nm_bit:      .byte "BIT",0
nm_cpx:      .byte "CPX",0
nm_cpy:      .byte "CPY",0
nm_stx:      .byte "STX",0
nm_sty:      .byte "STY",0
nm_jmp:      .byte "JMP",0
nm_inx:      .byte "INX",0
nm_iny:      .byte "INY",0
nm_dex:      .byte "DEX",0
nm_dey:      .byte "DEY",0
nm_tax:      .byte "TAX",0
nm_txa:      .byte "TXA",0
nm_tay:      .byte "TAY",0
nm_tya:      .byte "TYA",0
nm_tsx:      .byte "TSX",0
nm_txs:      .byte "TXS",0
nm_clv:      .byte "CLV",0
nm_cld:      .byte "CLD",0
nm_sed:      .byte "SED",0
nm_cli:      .byte "CLI",0
nm_sei:      .byte "SEI",0
nm_tdc:      .byte "TDC",0
nm_tcd:      .byte "TCD",0
nm_tsc:      .byte "TSC",0
nm_tcs:      .byte "TCS",0
nm_xce:      .byte "XCE",0
nm_xba:      .byte "XBA",0
nm_phb:      .byte "PHB",0
nm_plb:      .byte "PLB",0
nm_phd:      .byte "PHD",0
nm_pld:      .byte "PLD",0
nm_php:      .byte "PHP",0
nm_plp:      .byte "PLP",0
nm_rti:      .byte "RTI",0
nm_dec:      .byte "DEC",0
nm_asl:      .byte "ASL",0
nm_lsr:      .byte "LSR",0
nm_rol:      .byte "ROL",0
nm_ror:      .byte "ROR",0
nm_bmi:      .byte "BMI",0
nm_bpl:      .byte "BPL",0
nm_bvc:      .byte "BVC",0
nm_bvs:      .byte "BVS",0
nm_dot_byte:      .byte ".BYTE",0
nm_dot_word:      .byte ".WORD",0
nm_dot_dword:     .byte ".DWORD",0
nm_dot_res:      .byte ".RES",0
nm_dot_ascii:      .byte ".ASCII",0
nm_nop:      .byte "NOP",0
nm_rts:      .byte "RTS",0
nm_clc:      .byte "CLC",0
nm_sec:      .byte "SEC",0
nm_pha:      .byte "PHA",0
nm_phx:      .byte "PHX",0
nm_phy:      .byte "PHY",0
nm_pla:      .byte "PLA",0
nm_plx:      .byte "PLX",0
nm_ply:      .byte "PLY",0
nm_inc:      .byte "INC",0
nm_cop:      .byte "COP",0
nm_sep:      .byte "SEP",0
nm_rep:      .byte "REP",0
nm_lda:      .byte "LDA",0
nm_and:      .byte "AND",0
nm_ora:      .byte "ORA",0
nm_ldx:      .byte "LDX",0
nm_ldy:      .byte "LDY",0
nm_sta:      .byte "STA",0
nm_stz:      .byte "STZ",0
nm_jsr:      .byte "JSR",0
nm_bne:      .byte "BNE",0
nm_beq:      .byte "BEQ",0
nm_bcs:      .byte "BCS",0
nm_bcc:      .byte "BCC",0
nm_bra:      .byte "BRA",0
nm_rtl:      .byte "RTL",0
nm_txy:      .byte "TXY",0
nm_tyx:      .byte "TYX",0
nm_wai:      .byte "WAI",0
nm_stp:      .byte "STP",0
nm_wdm:      .byte "WDM",0
nm_jsl:      .byte "JSL",0
nm_jmpl:      .byte "JMPL",0
nm_jml:      .byte "JML",0
nm_jmpi:      .byte "JMPI",0
nm_jmpx:      .byte "JMPX",0
nm_brl:      .byte "BRL",0
nm_per:      .byte "PER",0
nm_pea:      .byte "PEA",0
nm_pei:      .byte "PEI",0
nm_mvn:      .byte "MVN",0
nm_mvp:      .byte "MVP",0

; mnem_tab: name ptr, handler ptr pairs; 0 name = end of table
mnem_tab:
        .word nm_dot_setcpu & $ffff, ds_noop & $ffff
        .word nm_dot_p816 & $ffff, ds_noop & $ffff
        .word nm_dot_smart & $ffff, ds_noop & $ffff
        .word nm_dot_segment & $ffff, ds_dot_segment & $ffff
        .word nm_dot_global & $ffff, ds_dot_global & $ffff
        .word nm_dot_import & $ffff, ds_dot_import & $ffff
        .word nm_dot_byte & $ffff, ds_dot_byte & $ffff
        .word nm_dot_word & $ffff, ds_dot_word & $ffff
        .word nm_dot_dword & $ffff, ds_dot_dword & $ffff
        .word nm_dot_res & $ffff, ds_dot_res & $ffff
        .word nm_dot_ascii & $ffff, ds_dot_ascii & $ffff
        .word nm_nop & $ffff, ds_nop & $ffff
        .word nm_rts & $ffff, ds_rts & $ffff
        .word nm_clc & $ffff, ds_clc & $ffff
        .word nm_sec & $ffff, ds_sec & $ffff
        .word nm_pha & $ffff, ds_pha & $ffff
        .word nm_phx & $ffff, ds_phx & $ffff
        .word nm_phy & $ffff, ds_phy & $ffff
        .word nm_pla & $ffff, ds_pla & $ffff
        .word nm_plx & $ffff, ds_plx & $ffff
        .word nm_ply & $ffff, ds_ply & $ffff
        .word nm_inc & $ffff, ds_inc & $ffff
        .word nm_cop & $ffff, ds_cop & $ffff
        .word nm_sep & $ffff, ds_sep & $ffff
        .word nm_rep & $ffff, ds_rep & $ffff
        .word nm_lda & $ffff, ds_lda & $ffff
        .word nm_and & $ffff, ds_and & $ffff
        .word nm_ora & $ffff, ds_ora & $ffff
        .word nm_ldx & $ffff, ds_ldx & $ffff
        .word nm_ldy & $ffff, ds_ldy & $ffff
        .word nm_sta & $ffff, ds_sta & $ffff
        .word nm_stz & $ffff, ds_stz & $ffff
        .word nm_jsr & $ffff, ds_jsr & $ffff
        .word nm_bne & $ffff, ds_bne & $ffff
        .word nm_beq & $ffff, ds_beq & $ffff
        .word nm_bcs & $ffff, ds_bcs & $ffff
        .word nm_bcc & $ffff, ds_bcc & $ffff
        .word nm_bra & $ffff, ds_bra & $ffff
        .word nm_adc & $ffff, ds_adc & $ffff
        .word nm_sbc & $ffff, ds_sbc & $ffff
        .word nm_cmp & $ffff, ds_cmp & $ffff
        .word nm_eor & $ffff, ds_eor & $ffff
        .word nm_bit & $ffff, ds_bit & $ffff
        .word nm_cpx & $ffff, ds_cpx & $ffff
        .word nm_cpy & $ffff, ds_cpy & $ffff
        .word nm_stx & $ffff, ds_stx & $ffff
        .word nm_sty & $ffff, ds_sty & $ffff
        .word nm_jmp & $ffff, ds_jmp & $ffff
        .word nm_inx & $ffff, ds_inx & $ffff
        .word nm_iny & $ffff, ds_iny & $ffff
        .word nm_dex & $ffff, ds_dex & $ffff
        .word nm_dey & $ffff, ds_dey & $ffff
        .word nm_tax & $ffff, ds_tax & $ffff
        .word nm_txa & $ffff, ds_txa & $ffff
        .word nm_tay & $ffff, ds_tay & $ffff
        .word nm_tya & $ffff, ds_tya & $ffff
        .word nm_tsx & $ffff, ds_tsx & $ffff
        .word nm_txs & $ffff, ds_txs & $ffff
        .word nm_clv & $ffff, ds_clv & $ffff
        .word nm_cld & $ffff, ds_cld & $ffff
        .word nm_sed & $ffff, ds_sed & $ffff
        .word nm_cli & $ffff, ds_cli & $ffff
        .word nm_sei & $ffff, ds_sei & $ffff
        .word nm_dec & $ffff, ds_dec & $ffff
        .word nm_asl & $ffff, ds_asl & $ffff
        .word nm_lsr & $ffff, ds_lsr & $ffff
        .word nm_rol & $ffff, ds_rol & $ffff
        .word nm_ror & $ffff, ds_ror & $ffff
        .word nm_bmi & $ffff, ds_bmi & $ffff
        .word nm_bpl & $ffff, ds_bpl & $ffff
        .word nm_bvc & $ffff, ds_bvc & $ffff
        .word nm_bvs & $ffff, ds_bvs & $ffff
        .word nm_tdc & $ffff, ds_tdc & $ffff
        .word nm_tcd & $ffff, ds_tcd & $ffff
        .word nm_tsc & $ffff, ds_tsc & $ffff
        .word nm_tcs & $ffff, ds_tcs & $ffff
        .word nm_xce & $ffff, ds_xce & $ffff
        .word nm_xba & $ffff, ds_xba & $ffff
        .word nm_phb & $ffff, ds_phb & $ffff
        .word nm_plb & $ffff, ds_plb & $ffff
        .word nm_phd & $ffff, ds_phd & $ffff
        .word nm_pld & $ffff, ds_pld & $ffff
        .word nm_php & $ffff, ds_php & $ffff
        .word nm_plp & $ffff, ds_plp & $ffff
        .word nm_rti & $ffff, ds_rti & $ffff
        .word nm_rtl & $ffff, ds_rtl & $ffff
        .word nm_txy & $ffff, ds_txy & $ffff
        .word nm_tyx & $ffff, ds_tyx & $ffff
        .word nm_wai & $ffff, ds_wai & $ffff
        .word nm_stp & $ffff, ds_stp & $ffff
        .word nm_wdm & $ffff, ds_wdm & $ffff
        .word nm_jsl & $ffff, ds_jsl & $ffff
        .word nm_jmpl & $ffff, ds_jmpl & $ffff
        .word nm_jml & $ffff, ds_jml & $ffff
        .word nm_jmpi & $ffff, ds_jmpi & $ffff
        .word nm_jmpx & $ffff, ds_jmpx & $ffff
        .word nm_brl & $ffff, ds_brl & $ffff
        .word nm_per & $ffff, ds_per & $ffff
        .word nm_pea & $ffff, ds_pea & $ffff
        .word nm_pei & $ffff, ds_pei & $ffff
        .word nm_mvn & $ffff, ds_mvn & $ffff
        .word nm_mvp & $ffff, ds_mvp & $ffff
        .word 0

tok_buf:     .res SYM_LEN
name_sav:    .res SYM_LEN
name_sav_len: .word 0
obj_mode:    .word 0
last_sym:    .word 0
undef_cnt:   .word 0
trel_cnt:    .word 0
drel_cnt:    .word 0
drel_off:    .res MAX_REL * 2
drel_type:   .res MAX_REL
drel_sym:    .res MAX_REL * 2
rr_idx:      .word 0
rr_cnt:      .word 0
rr_off:      .word 0
rr_typ:      .word 0
rr_ref:      .word 0
ds_flag:     .word 0
dssl_ix:     .word 0
eoo_i:       .word 0
eoo_i2:      .word 0
eoo_cnt:     .word 0
eoo_prev:    .word 0
eoo_cur:     .word 0
eoo_delta:   .word 0
eoo_off:     .word 0
eoo_typ:     .word 0
eoo_sym:     .word 0
eoo_base:    .word 0
eoo_len:     .word 0
eoo_ne:      .word 0
eoo_b:       .word 0
seg_mode:    .word 0
data_len:    .word 0
code_base:   .word 0
src_buf:     .res MAX_SRC+1
spool_chunk: .res INPUT_CHUNK
output_buf:  .res OUT_CHUNK
o65_hdr:     .res 32
o65_tlv:     .res 8
o65_tail:    .res O65_TAIL_LEN
eoo_tp:      .word 0
