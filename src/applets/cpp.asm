; cpp.x65 - Preprocessor for CP/Mensch (c, asm, gen dialects)
; Supports:
;   -x c|asm|gen, -o <file|->, -D name[=val], -U name, -I dir,
;   -i (case-insensitive macros), -m (gen markers)
;   %include / #include (up to 16 levels; .include in asm mode),
;   %define / #define, %undef / #undef
;   %ifdef / %ifndef / %else / %endif (up to 16 levels), %error, %pragma
;   Predefined macros via /dev/rtc: __DATE__, __TIME__, __TIMESTAMP__
; Entry ABI: A=0, X=argv table DP off, Y=argc, fd 0/1/2 = con.

        .setcpu "65816"
        .p816
        .smart  on

        .include "syscalls.inc"

FD_STDOUT  = 1
FD_STDERR  = 2

O_RDONLY   = $0001
O_WRONLY   = $0002
O_CREAT    = $0100
O_TRUNC    = $0200
O_RDWR_FLG = $0003
tmp_ptr    = $02        ; DP scratch cell (DP $40-$5F is the kernel fd table)
PATH_DP    = $14        ; DP scratch buffer for kernel-facing paths (bank-0)

DIAL_C     = 0
DIAL_ASM   = 1
DIAL_GEN   = 2

MAX_INC      = 4
MAX_COND     = 16
MAX_MAC      = 96
MAX_INC_DIRS = 8
MAX_DEPTH    = 16
NAME_CAP     = 32
VAL_CAP      = 256
LINE_CAP     = 512
PATH_CAP     = 128
IN_CAP       = 1024
OUT_CAP      = 1024

INC_STRIDE  = 10
COND_STRIDE = 2

        .segment "CODE"
start:
        rep #$30
        tdc
        sta dpbase

        lda $0012               ; DP+$12 = argv table offset (loader-set; X/Y are 0 at entry)
        sta argv_dp
        lda $0010               ; DP+$10 = argc
        sta argc_save

        ; Defaults
        lda #DIAL_GEN
        sta dialect
        stz dial_explicit
        stz out_is_stdout
        stz out_path_ptr
        stz in_path_ptr
        stz case_insens
        stz gen_markers
        stz mac_count
        stz inc_dir_count
        stz inc_sp
        stz cond_sp
        stz outpos
        stz line_hi
        stz rlen
        stz ridx
        stz rtc_secs
        stz rtc_secs+2

        ; Far heap for macro bodies (D205): one 64 KiB bank via MEM_SBRK.
        ; 24-bit descriptor: base = far_bank << 16 | (macro index*VAL_CAP),
        ; length = P_FLEN banks in the kernel PCB. Bank+offset form, no
        ; bit-15 tag, so it survives the Phase 4 far-pointer migration.
        lda #1
        cop #MEM_SBRK
        bcc fh_alloc_ok
        jmp fatal_far
fh_alloc_ok:
        sta far_bank

        lda #1
        sta arg_idx
        sta line_lo

        jsr parse_args
        bcc pa_good
        jmp fatal_usage
pa_good:
        lda in_path_ptr
        bne have_input
        jmp fatal_usage
have_input:
        lda in_path_ptr
        sta current_file
        lda dial_explicit
        bne have_dialect
        jsr infer_dialect_from_ext
have_dialect:
        jsr init_rtc_macros

        lda out_is_stdout
        bne open_io
        lda out_path_ptr
        beq default_out_name
        jsr paths_equal
        bcc open_io
        jmp fatal_self_clobber

default_out_name:
        jsr build_default_out_name
        bcc def_out_ok
        jmp fatal_io
def_out_ok:
        ldx #(def_out_buf & $ffff)
        jsr stage_path_dp       ; kernel IO_OPEN needs a bank-0 path
        lda #PATH_DP
        sta out_path_ptr

open_io:
        lda in_path_ptr         ; argv strings live in the bank-0 DP page
        clc
        adc dpbase
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcc open_in_ok
        jmp fatal_open_in
open_in_ok:
        sta cur_fd

        lda out_is_stdout
        bne open_done
        lda out_path_ptr
        clc
        adc dpbase
        tax
        lda #O_RDWR_FLG
        ; O_WRONLY | O_CREAT | O_TRUNC = $0302
        lda #$0302
        cop #IO_OPEN
        bcc open_out_ok
        jmp fatal_open_out
open_out_ok:
        sta out_fd

open_done:
        lda #1
        sta marker_flag
        lda in_path_ptr
        sta marker_file
        jsr emit_line_marker
        bcc main_file_loop
        jmp fatal_io

main_file_loop:
        jsr read_next_line
        bcs handle_eof_or_pop

        jsr inc_line_num
        jsr is_emitting
        sta emit_active

        jsr trim_leading_ws
        stx line_lead_idx
        cmp llen
        bcs pass_through_line

        sep #$20
        ldx line_lead_idx
        lda linebuf,x
        sta first_ch
        rep #$30

        jsr is_directive_char
        bcc pass_through_line

        inc line_lead_idx
        jsr skip_ws_from_lead
        jsr handle_directive
        bcc hd_consumed
        jmp fatal_diag
hd_consumed:
        lda dialect
        cmp #DIAL_C
        bne main_file_loop
        lda #$0A
        jsr emit_byte_a
        bcc main_file_loop
        jmp fatal_io

pass_through_line:
        lda emit_active
        beq main_file_loop
        jsr expand_and_emit_line
        bcc main_file_loop
        jmp fatal_io

handle_eof_or_pop:
        jsr flush_outbuf
        bcc eo_flushed
        jmp fatal_io
eo_flushed:
        lda inc_sp
        beq all_done

        lda cur_fd
        cop #IO_CLOSE

        jsr pop_include_frame
        lda #2
        sta marker_flag
        lda in_path_ptr
        sta marker_file
        jsr emit_line_marker
        bcc main_file_loop
        jmp fatal_io

all_done:
        lda out_is_stdout
        bne exit_ok
        lda out_fd
        cop #IO_CLOSE

exit_ok:
        lda #0
        cop #PROC_EXIT

fatal_usage:
        lda #(msg_usage & $ffff)
        ldx #(msg_usage_len & $ffff)
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_self_clobber:
        lda #(msg_clobber & $ffff)
        ldx #(msg_clobber_len & $ffff)
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_open_in:
        lda #(msg_open_in & $ffff)
        ldx #(msg_open_in_len & $ffff)
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_open_out:
        lda #(msg_open_out & $ffff)
        ldx #(msg_open_out_len & $ffff)
        jsr write_err
        lda #2
        cop #PROC_EXIT

fatal_diag:
        jsr flush_outbuf
        lda inc_noent & $ffff   ; D223: include open failure has its own message
        beq fd_direrr
        lda #(msg_inc_noent & $ffff)
        ldx #(msg_inc_noent_len & $ffff)
        jsr write_err
        lda #1
        cop #PROC_EXIT
fd_direrr:
        lda #(msg_dir_err & $ffff)
        ldx #(msg_dir_err_len & $ffff)
        jsr write_err
        lda #1
        cop #PROC_EXIT

fatal_line:
        jsr flush_outbuf
        bcc fl_flushed
        jmp fatal_io
fl_flushed:
        lda #(msg_line_long & $ffff)
        ldx #msg_line_long_len
        jsr write_err
        lda line_lo
        jsr write_error_number
        lda #(msg_line_end & $ffff)
        ldx #msg_line_end_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

fatal_depth:
        jsr flush_outbuf
        bcc fd_flushed
        jmp fatal_io
fd_flushed:
        lda #(msg_depth & $ffff)
        ldx #msg_depth_len
        jsr write_err
        ldx current_file
fd_path_len:
        sep #$20
        lda a:$0000,x
        rep #$30
        and #$00FF
        beq fd_path_done
        inx
        jmp fd_path_len
fd_path_done:
        txa
        sec
        sbc current_file
        tax
        lda current_file
        jsr write_err
        lda #(msg_depth_colon & $ffff)
        ldx #1
        jsr write_err
        lda line_lo
        dec a
        jsr write_error_number
        lda #(msg_depth_end & $ffff)
        ldx #1
        jsr write_err
        lda #1
        cop #PROC_EXIT

fatal_far:
        jsr flush_outbuf
        bcc ff_flushed
        jmp fatal_io
ff_flushed:
        lda #(msg_far & $ffff)
        ldx #msg_far_len
        jsr write_err
        lda #2
        cop #PROC_EXIT

write_error_number:
        stz dec_len
wen_digit:
        ldx #0
wen_div:
        cmp #10
        bcs wen_ge
        jmp wen_rem
wen_ge:
        sec
        sbc #10
        inx
        jmp wen_div
wen_rem:
        clc
        adc #'0'
        ldy dec_len
        sep #$20
        sta dec_buf,y
        rep #$30
        inc dec_len
        txa
        bne wen_digit
wen_print:
        dec dec_len
        lda #(dec_buf & $ffff)
        clc
        adc dec_len
        ldx #1
        jsr write_err
        lda dec_len
        bne wen_print
        rts

fatal_io:
        lda #(msg_io_err & $ffff)
        ldx #(msg_io_err_len & $ffff)
        jsr write_err
        lda #2
        cop #PROC_EXIT

; -------------------------------------------------------------------
; parse_args: parses -x, -o, -D, -U, -I, -i, -m, -k, and <input>.
; -------------------------------------------------------------------
parse_args:
pa_loop:
        lda arg_idx
        cmp argc_save
        bcc pa_more
        jmp pa_ok

pa_more:
        jsr get_argv_ptr
        sta cur_arg

        sep #$20
        ldx cur_arg
        lda $00,x
        cmp #'-'
        beq pa_dash
        jmp pa_pos_8
pa_dash:
        inx
        lda $00,x
        bne pa_opt
        jmp pa_pos_8
pa_opt:
        cmp #'x'
        beq pa_flag_x
        cmp #'o'
        bne brf_278
        jmp pa_flag_o
brf_278:
        cmp #'D'
        bne brf_280
        jmp pa_flag_d
brf_280:
        cmp #'U'
        bne brf_282
        jmp pa_flag_u
brf_282:
        cmp #'I'
        bne brf_284
        jmp pa_flag_incdir
brf_284:
        cmp #'i'
        bne brf_286
        jmp pa_flag_i
brf_286:
        cmp #'m'
        bne brf_288
        jmp pa_flag_m
brf_288:
        cmp #'k'
        bne brf_290
        jmp pa_flag_k
brf_290:
        rep #$30
pa_bad:
        sec
        rts

pa_pos_8:
        rep #$30
        lda cur_arg
        sta in_path_ptr
        inc arg_idx
        jmp pa_loop

pa_flag_x:
        rep #$30
        jsr get_attached_or_next_arg
        bcs pa_bad
        sta tmp_ptr
        sep #$20
        ldx tmp_ptr
        lda $00,x
        cmp #'c'
        beq pa_set_c
        cmp #'a'
        beq pa_set_asm
        cmp #'g'
        beq pa_set_gen
        rep #$30
        sec
        rts

pa_set_c:
        rep #$30
        lda #DIAL_C
        bra pa_store_dial
pa_set_asm:
        rep #$30
        lda #DIAL_ASM
        bra pa_store_dial
pa_set_gen:
        rep #$30
        lda #DIAL_GEN
pa_store_dial:
        sta dialect
        lda #1
        sta dial_explicit
        inc arg_idx
        jmp pa_loop

pa_flag_o:
        rep #$30
        jsr get_attached_or_next_arg
        bcs pa_bad
        sta tmp_ptr
        sep #$20
        ldx tmp_ptr
        lda $00,x
        cmp #'-'
        bne pa_o_file
        inx
        lda $00,x
        bne pa_o_file
        rep #$30
        lda #1
        sta out_is_stdout
        inc arg_idx
        jmp pa_loop

pa_o_file:
        rep #$30
        lda tmp_ptr
        sta out_path_ptr
        stz out_is_stdout
        inc arg_idx
        jmp pa_loop

pa_flag_d:
        rep #$30
        jsr get_attached_or_next_arg
        bcc brf_383
        jmp pa_bad
brf_383:
        jsr apply_define_arg
        bcc brf_385
        jmp pa_bad
brf_385:
        inc arg_idx
        jmp pa_loop

pa_flag_u:
        rep #$30
        jsr get_attached_or_next_arg
        bcc brf_392
        jmp pa_bad
brf_392:
        jsr apply_undef_arg
        inc arg_idx
        jmp pa_loop

pa_flag_incdir:
        rep #$30
        jsr get_attached_or_next_arg
        bcc brf_400
        jmp pa_bad
brf_400:
        jsr add_include_dir
        bcc brf_402
        jmp pa_bad
brf_402:
        inc arg_idx
        jmp pa_loop

pa_flag_i:
        rep #$30
        lda #1
        sta case_insens
        inc arg_idx
        jmp pa_loop

pa_flag_m:
        rep #$30
        lda #1
        sta gen_markers
        inc arg_idx
        jmp pa_loop

pa_flag_k:
        rep #$30
        inc arg_idx
        jmp pa_loop

pa_ok:
        rep #$30
        clc
        rts

; -------------------------------------------------------------------
; get_attached_or_next_arg
; -------------------------------------------------------------------
get_attached_or_next_arg:
        lda cur_arg
        inc a
        inc a
        sta opt_p
        sep #$20
        ldx opt_p
        lda $00,x
        bne gaona_attached
        rep #$30
        inc arg_idx
        lda arg_idx
        cmp argc_save
        bcs gaona_err
        jsr get_argv_ptr
        clc
        rts
gaona_attached:
        rep #$30
        lda opt_p
        clc
        rts
gaona_err:
        sec
        rts

; -------------------------------------------------------------------
; get_argv_ptr: returns argv[arg_idx] pointer in A
; -------------------------------------------------------------------
get_argv_ptr:
        lda arg_idx
        asl a
        clc
        adc argv_dp
        tax
        lda $00,x               ; dp,X: argv table lives in the bank-0 DP page
        rts

; -------------------------------------------------------------------
; stage_path_dp: X = image-bank (DBR-relative) NUL-terminated string ->
; copy into DP PATH_DP (bank 0) so kernel IO_OPEN can use dpbase+PATH_DP
; -------------------------------------------------------------------
stage_path_dp:
        stx t1
        lda #PATH_DP
        sta t2
        ldy #0
stpd_l: sep #$20
        rep #$10
        ldx t1
        lda a:$0000,x
        pha                     ; ldx below clobbers Z: keep the char + flags
        ldx t2
        pla
        sta $00,x
        beq stpd_d
        rep #$30
        inc t1
        inc t2
        iny
        cpy #43                 ; PATH_DP $14..$3F must not reach FDTBL $40
        bcc stpd_l
        sep #$20
        rep #$10
        lda #0
        ldx t2
        sta $00,x
        rep #$30
stpd_d: rep #$30
        rts

; -------------------------------------------------------------------
; apply_define_arg: A = "NAME" or "NAME=VALUE"
; -------------------------------------------------------------------
apply_define_arg:
        rep #$30                ; 16-bit (D147)
        sta def_arg_p
        lda mac_count
        cmp #MAX_MAC
        bcc ada_room
        sec
        rts
ada_room:
        lda def_arg_p
        sta scan_ptr
        ldy #0
        stz has_eq

ada_name_loop:
        sep #$20
        ldx scan_ptr
        lda $00,x
        beq ada_name_done_8
        cmp #'='
        beq ada_eq_8
        cpy #NAME_CAP-1
        bcs ada_name_adv_8
        sta tok_name,y
        iny
ada_name_adv_8:
        rep #$30
        inc scan_ptr
        bra ada_name_loop

ada_eq_8:
        rep #$30
        lda #1
        sta has_eq
        inc scan_ptr
        bra ada_name_stored

ada_name_done_8:
        rep #$30
ada_name_stored:
        cpy #0
        bne ada_has_name
        sec
        rts
ada_has_name:
        sep #$20
        lda #0
        sta tok_name,y
        rep #$30

        lda mac_count
        jsr mac_name_addr
        sta dst_ptr
        ldy #0
ada_cp_n:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda tok_name,y
        pha
        ldx dst_ptr
        pla
        sta a:$0000,x
        beq ada_cp_n_done_8
        rep #$30
        inc dst_ptr
        iny
        bra ada_cp_n

ada_cp_n_done_8:
        rep #$30

        lda #(mac_body_tmp & $ffff)   ; stage body in bounce buffer (D205)
        sta dst_ptr

        lda has_eq
        beq ada_default_one

        ldy #0
ada_val_loop:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        ldx scan_ptr
        lda $00,x
        beq ada_val_end_8
        cpy #VAL_CAP-1
        bcs ada_val_end_8
        ldx dst_ptr
        sta a:$0000,x
        rep #$30
        inc dst_ptr
        inc scan_ptr
        iny
        bra ada_val_loop

ada_val_end_8:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda #0
        ldx dst_ptr
        sta a:$0000,x
        rep #$30
        bra ada_inc

ada_default_one:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda #'1'
        ldx dst_ptr
        sta a:$0000,x
        inx
        lda #0
        sta a:$0000,x
        rep #$30

ada_inc:
        lda mac_count
        jsr mac_body_store          ; flush staged body to far heap (D205)
        inc mac_count
        clc
        rts

; -------------------------------------------------------------------
; apply_undef_arg: A = macro name
; -------------------------------------------------------------------
apply_undef_arg:
        sta scan_ptr
        ldy #0
aua_cp:
        sep #$20
        ldx scan_ptr
        lda $00,x
        beq aua_done_8
        cpy #NAME_CAP-1
        bcs aua_done_8
        sta tok_name,y
        rep #$30
        inc scan_ptr
        iny
        bra aua_cp
aua_done_8:
        sep #$20                ; D224: both loop-exit paths arrive with M=1
                                ; (sep #$20 at aua_cp top); without this the
                                ; static assembly emits a 3-byte lda #0 that
                                ; executes as 2 bytes + BRK (wild jump)
        lda #0
        sta tok_name,y
        rep #$30
        jsr find_macro_index
        bcs aua_ok
        jsr mac_name_addr
        tax
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda #0
        sta a:$0000,x
        rep #$30
aua_ok:
        clc
        rts

; -------------------------------------------------------------------
; add_include_dir: A = directory path
; -------------------------------------------------------------------
add_include_dir:
        sta scan_ptr
        lda inc_dir_count
        cmp #MAX_INC_DIRS
        bcc aid_room
        sec
        rts
aid_room:
        jsr inc_dir_addr
        sta dst_ptr
        ldy #0
aid_loop:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        ldx scan_ptr
        lda $00,x
        beq aid_end_8
        cpy #PATH_CAP-2
        bcs aid_end_8
        ldx dst_ptr
        sta a:$0000,x
        rep #$30
        inc dst_ptr
        inc scan_ptr
        iny
        bra aid_loop

aid_end_8:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda #0
        ldx dst_ptr
        sta a:$0000,x
        rep #$30
        inc inc_dir_count
        clc
        rts

inc_dir_addr:
        cmp #0
        beq ida_zero
        tay
        lda #0
ida_mul:
        clc
        adc #PATH_CAP
        dey
        bne ida_mul
        clc
        adc #(inc_dirs & $ffff)
        rts
ida_zero:
        lda #(inc_dirs & $ffff)
        rts

; -------------------------------------------------------------------
; RTC & Predefined Macros (__DATE__, __TIME__, __TIMESTAMP__)
; -------------------------------------------------------------------
init_rtc_macros:
        jsr read_rtc_seconds
        jsr format_rtc_strings

        lda #(mac_n_date & $ffff)
        ldx #(rtc_date_str & $ffff)
        jsr set_predefined_macro

        lda #(mac_n_time & $ffff)
        ldx #(rtc_time_str & $ffff)
        jsr set_predefined_macro

        lda #(mac_n_ts & $ffff)
        ldx #(rtc_ts_str & $ffff)
        jsr set_predefined_macro
        rts

read_rtc_seconds:
        ldx #(rtc_dev_path & $ffff)
        jsr stage_path_dp
        lda #PATH_DP
        clc
        adc dpbase
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs rrs_none
        sta tmp_fd
        lda tmp_fd
        ldx #(rtc_secs & $ffff)
        ldy #4
        cop #IO_READ
        lda tmp_fd
        cop #IO_CLOSE
        rts
rrs_none:
        stz rtc_secs
        stz rtc_secs+2
        rts

; Converts 32-bit epoch seconds (rtc_secs) into:
;   rtc_date_str: "Mmm DD YYYY\0"
;   rtc_time_str: "HH:MM:SS\0"
;   rtc_ts_str:   "Www Mmm DD HH:MM:SS YYYY\0"
format_rtc_strings:
        ; Divide 32-bit rtc_secs by 86400 -> days in div_q[0..3], rem sec in div_r[0..3]
        lda rtc_secs
        sta div_n
        lda rtc_secs+2
        sta div_n+2
        lda #$5180              ; 86400 = $00015180
        sta div_d
        lda #$0001
        sta div_d+2
        jsr udiv32

        ; Day of week: (days + 4) % 7  (1970-01-01 was Thursday = 4)
        lda div_q
        clc
        adc #4
        sta mod_a
        lda #7
        sta mod_b
        jsr udiv16_rem
        sta rtc_wday

        ; Seconds of day in div_r (0..86399)
        lda div_r
        sta div_n
        lda div_r+2
        sta div_n+2
        lda #3600
        sta div_d
        stz div_d+2
        jsr udiv32
        lda div_q
        sta rtc_hour

        lda div_r
        sta div_n
        lda div_r+2
        sta div_n+2
        lda #60
        sta div_d
        stz div_d+2
        jsr udiv32
        lda div_q
        sta rtc_min
        lda div_r
        sta rtc_sec

        ; Civil year/month/day from days since 1970-01-01 (Howard Hinnant algorithm)
        lda div_q
        clc
        adc #$46E7              ; +719468 days (1970-01-01 in rata die shifted) -> $000AFA94
        sta z_lo
        lda div_q+2
        adc #$000A
        sta z_hi

        ; era = z / 146097 (146097 = $00023AB1)
        lda z_lo
        sta div_n
        lda z_hi
        sta div_n+2
        lda #$3AB1
        sta div_d
        lda #$0002
        sta div_d+2
        jsr udiv32
        lda div_q
        sta era

        ; doe = z - era * 146097 (fits in 16 bits: 0..146096)
        lda z_lo
        sec
        sbc div_p
        sta doe

        ; yoe = (doe - doe/1460 + doe/36524 - doe/146096) / 365
        lda doe
        sta mod_a
        lda #1460
        jsr udiv16_q
        sta t1

        lda doe
        sta mod_a
        lda #36524
        jsr udiv16_q
        sta t2

        lda doe
        sta mod_a
        lda #(146096 & $ffff)     ; was #146096, >16-bit immediate (ledger D77)
        jsr udiv16_q
        sta t3

        lda doe
        sec
        sbc t1
        clc
        adc t2
        sec
        sbc t3
        sta mod_a
        lda #365
        jsr udiv16_q
        sta yoe

        ; y = yoe + era * 400
        lda era
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta t1
        lda era
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        sta t2
        lda t1
        clc
        adc yoe
        sta year

        ; doy = doe - (365*yoe + yoe/4 - yoe/100)
        lda yoe
        lsr a
        lsr a
        sta t1
        lda yoe
        sta mod_a
        lda #100
        jsr udiv16_q
        sta t2
        ; yoe * 365
        lda yoe
        sta mul_a
        lda #365
        sta mul_b
        jsr umul16
        clc
        adc t1
        sec
        sbc t2
        sta t3
        lda doe
        sec
        sbc t3
        sta doy

        ; mp = (5 * doy + 2) / 153
        lda doy
        asl a
        asl a
        clc
        adc doy
        clc
        adc #2
        sta mod_a
        lda #153
        jsr udiv16_q
        sta mp

        ; d = doy - (153 * mp + 2) / 5 + 1
        lda mp
        sta mul_a
        lda #153
        sta mul_b
        jsr umul16
        clc
        adc #2
        sta mod_a
        lda #5
        jsr udiv16_q
        sta t1
        lda doy
        sec
        sbc t1
        clc
        adc #1
        sta mday

        ; m = mp + 3 (if mp < 10) else mp - 9
        lda mp
        cmp #10
        bcs m_ge_10
        clc
        adc #3
        bra m_got
m_ge_10:
        sec
        sbc #9
m_got:
        sta month

        ; if (m <= 2) y += 1
        cmp #3
        bcs y_adj_done
        inc year
y_adj_done:
        jsr build_formatted_strings
        rts

build_formatted_strings:
        sep #$20
        ; Month string pointer: (month - 1) * 3
        rep #$30
        lda month
        dec a
        asl a
        clc
        adc month
        dec a
        tax

        sep #$20
        ; rtc_date_str: "Mmm DD YYYY\0"
        lda mon_names,x
        sta rtc_date_str
        lda mon_names+1,x
        sta rtc_date_str+1
        lda mon_names+2,x
        sta rtc_date_str+2
        lda #' '
        sta rtc_date_str+3

        rep #$30
        lda mday
        jsr write_2digits_space
        sep #$20
        sta rtc_date_str+4
        stx rtc_date_str+5
        lda #' '
        sta rtc_date_str+6

        rep #$30
        lda year
        jsr write_4digits
        sep #$20
        stx rtc_date_str+7
        sty rtc_date_str+8
        stz rtc_date_str+9
        stz rtc_date_str+10
        lda #0
        sta rtc_date_str+11

        ; rtc_time_str: "HH:MM:SS\0"
        rep #$30
        lda rtc_hour
        jsr write_2digits_zero
        sep #$20
        sta rtc_time_str
        stx rtc_time_str+1
        lda #':'
        sta rtc_time_str+2

        rep #$30
        lda rtc_min
        jsr write_2digits_zero
        sep #$20
        sta rtc_time_str+3
        stx rtc_time_str+4
        lda #':'
        sta rtc_time_str+5

        rep #$30
        lda rtc_sec
        jsr write_2digits_zero
        sep #$20
        sta rtc_time_str+6
        stx rtc_time_str+7
        lda #0
        sta rtc_time_str+8

        ; rtc_ts_str: "Www Mmm DD HH:MM:SS YYYY\0"
        rep #$30
        lda rtc_wday
        asl a
        clc
        adc rtc_wday
        tax

        sep #$20
        lda wday_names,x
        sta rtc_ts_str
        lda wday_names+1,x
        sta rtc_ts_str+1
        lda wday_names+2,x
        sta rtc_ts_str+2
        lda #' '
        sta rtc_ts_str+3

        lda rtc_date_str
        sta rtc_ts_str+4
        lda rtc_date_str+1
        sta rtc_ts_str+5
        lda rtc_date_str+2
        sta rtc_ts_str+6
        lda #' '
        sta rtc_ts_str+7
        lda rtc_date_str+4
        sta rtc_ts_str+8
        lda rtc_date_str+5
        sta rtc_ts_str+9
        lda #' '
        sta rtc_ts_str+10

        lda rtc_time_str
        sta rtc_ts_str+11
        lda rtc_time_str+1
        sta rtc_ts_str+12
        lda rtc_time_str+2
        sta rtc_ts_str+13
        lda rtc_time_str+3
        sta rtc_ts_str+14
        lda rtc_time_str+4
        sta rtc_ts_str+15
        lda rtc_time_str+5
        sta rtc_ts_str+16
        lda rtc_time_str+6
        sta rtc_ts_str+17
        lda rtc_time_str+7
        sta rtc_ts_str+18
        lda #' '
        sta rtc_ts_str+19

        lda rtc_date_str+7
        sta rtc_ts_str+20
        lda rtc_date_str+8
        sta rtc_ts_str+21
        lda rtc_date_str+9
        sta rtc_ts_str+22
        lda rtc_date_str+10
        sta rtc_ts_str+23
        lda #0
        sta rtc_ts_str+24
        rep #$30
        rts

; A (0..99) -> A = tens (' ' or '0'..'9'), X = ones ('0'..'9')
write_2digits_space:
        ldx #0
w2s_l:  cmp #10
        bcc w2s_d
        sec
        sbc #10
        inx
        bra w2s_l
w2s_d:  clc
        adc #'0'
        pha
        txa
        beq w2s_sp
        clc
        adc #'0'
        bra w2s_out
w2s_sp: lda #' '
w2s_out:
        plx
        rts

write_2digits_zero:
        ldx #0
w2z_l:  cmp #10
        bcc w2z_d
        sec
        sbc #10
        inx
        bra w2z_l
w2z_d:  clc
        adc #'0'
        pha
        txa
        clc
        adc #'0'
        plx
        rts

; A (0..9999) -> A=thousands, X=hundreds, Y=tens, (tmp_ones)=ones
write_4digits:
        ldx #0
w4_th:  cmp #1000
        bcc w4_th_d
        sec
        sbc #1000
        inx
        bra w4_th
w4_th_d:
        phx
        ldx #0
w4_hu:  cmp #100
        bcc w4_hu_d
        sec
        sbc #100
        inx
        bra w4_hu
w4_hu_d:
        phx
        ldx #0
w4_te:  cmp #10
        bcc w4_te_d
        sec
        sbc #10
        inx
        bra w4_te
w4_te_d:
        clc
        adc #'0'
        tay
        txa
        clc
        adc #'0'
        tax
        pla
        clc
        adc #'0'
        plx
        pha
        txa
        clc
        adc #'0'
        sta t1
        pla
        clc
        adc #'0'
        pha
        tya
        pha
        txa
        pha
        lda t1
        tax
        pla
        tay
        pla
        pla
        rts

; Unsigned 16-bit helpers: mod_a / mod_b -> Q in A, R in A
udiv16_q:
        sta mod_b
        stz uq_q
        lda mod_a
uq_l:   cmp mod_b
        bcc uq_d
        sec
        sbc mod_b
        inc uq_q
        bra uq_l
uq_d:   lda uq_q
        rts

udiv16_rem:
        sta mod_b
        lda mod_a
ur_l:   cmp mod_b
        bcc ur_d
        sec
        sbc mod_b
        bra ur_l
ur_d:   rts

umul16:
        lda #0
        sta um_acc
        ldx mul_b
        beq um_d
um_l:   clc
        adc mul_a
        dex
        bne um_l
um_d:   sta um_acc
        rts

; Unsigned 32-bit division: div_n / div_d -> div_q, div_r, div_p (q*d lo)
udiv32:
        stz div_q
        stz div_q+2
        stz div_r
        stz div_r+2
        ldy #32
ud32_l:
        asl div_n
        rol div_n+2
        rol div_r
        rol div_r+2

        lda div_r+2
        cmp div_d+2
        bcc ud32_no
        bne ud32_sub
        lda div_r
        cmp div_d
        bcc ud32_no

ud32_sub:
        lda div_r
        sec
        sbc div_d
        sta div_r
        lda div_r+2
        sbc div_d+2
        sta div_r+2
        sec
        bra ud32_sh
ud32_no:
        clc
ud32_sh:
        rol div_q
        rol div_q+2
        dey
        bne ud32_l

        ; Compute div_p = (div_q * div_d) & $FFFF for day-of-era subtraction
        lda div_q
        sta mul_a
        lda div_d
        sta mul_b
        jsr umul16
        sta div_p
        rts

; set_predefined_macro: A = name ptr, X = body ptr
set_predefined_macro:
        rep #$30                ; 16-bit (D147)
        sta scan_ptr
        stx val_ptr

        ldy #0
spm_nc:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        ldx scan_ptr
        lda a:$0000,x
        sta tok_name,y
        beq spm_nd
        rep #$30
        inc scan_ptr
        iny
        cpy #NAME_CAP-1
        bcc spm_nc
        sep #$20
        lda #0
        sta tok_name,y
spm_nd:
        rep #$30
        jsr find_macro_index
        bcc spm_have_slot
        lda mac_count
        cmp #MAX_MAC
        bcc spm_alloc
        rts
spm_alloc:
        sta mac_idx
        inc mac_count
        bra spm_store
spm_have_slot:
        sta mac_idx
spm_store:
        lda mac_idx
        jsr mac_name_addr
        sta dst_ptr
        ldy #0
spm_cn:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda tok_name,y
        pha
        ldx dst_ptr
        pla
        sta a:$0000,x
        beq spm_cnd
        rep #$30
        inc dst_ptr
        iny
        bra spm_cn
spm_cnd:
        rep #$30
        lda #(mac_body_tmp & $ffff)   ; stage body in bounce buffer (D205)
        sta dst_ptr
        lda val_ptr
        sta scan_ptr
        ldy #0
spm_cb:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        ldx scan_ptr
        lda a:$0000,x
        pha
        ldx dst_ptr
        pla
        sta a:$0000,x
        beq spm_cbd
        rep #$30
        inc scan_ptr
        inc dst_ptr
        iny
        cpy #VAL_CAP-1
        bcc spm_cb
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda #0
        ldx dst_ptr
        sta a:$0000,x
spm_cbd:
        rep #$30
        lda mac_idx
        jsr mac_body_store          ; flush staged body to far heap (D205)
        rts

; -------------------------------------------------------------------
; Dialect, Path & Output Helpers
; -------------------------------------------------------------------
infer_dialect_from_ext:
        lda in_path_ptr
        sta scan_ptr
        ldy #0
        sty last_dot_idx
ide_s:
        sep #$20
        ldx scan_ptr
        lda $00,x
        beq ide_end
        cmp #'.'
        bne ide_n
        sty last_dot_idx
ide_n:
        rep #$30
        inc scan_ptr
        iny
        bra ide_s
ide_end:
        rep #$30
        lda last_dot_idx
        beq ide_gen
        clc
        adc in_path_ptr
        inc a
        sta scan_ptr
        sep #$20
        ldx scan_ptr
        lda $00,x
        cmp #'c'
        beq ide_c
        cmp #'h'
        beq ide_c
        cmp #'a'
        beq ide_asm
        cmp #'s'
        beq ide_asm
        rep #$30
ide_gen:
        lda #DIAL_GEN
        sta dialect
        rts
ide_c:
        rep #$30
        lda #DIAL_C
        sta dialect
        rts
ide_asm:
        rep #$30
        lda #DIAL_ASM
        sta dialect
        rts

paths_equal:
        lda in_path_ptr
        sta scan_ptr
        lda out_path_ptr
        sta dst_ptr
        ldy #0
pe_l:
        sep #$20
        ldx scan_ptr
        lda $00,x
        sta t1
        ldx dst_ptr
        lda $00,x
        cmp t1
        bne pe_ne
        cmp #0
        beq pe_eq
        rep #$30
        inc scan_ptr
        inc dst_ptr
        bra pe_l
pe_ne:
        rep #$30
        clc
        rts
pe_eq:
        rep #$30
        sec
        rts

build_default_out_name:
        lda in_path_ptr
        sta scan_ptr
        lda #(def_out_buf & $ffff)
        sta dst_ptr
        ldy #0
        sty last_dot_idx
bd_c:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        ldx scan_ptr
        lda $00,x
        beq bd_done
        cmp #'.'
        bne bd_st
        sty last_dot_idx
bd_st:
        ldx dst_ptr
        sta a:$0000,x
        rep #$30
        inc scan_ptr
        inc dst_ptr
        iny
        cpy #PATH_CAP-6
        bcc bd_c
        sec
        rts
bd_done:
        rep #$30
        lda last_dot_idx
        beq bd_app
        lda #(def_out_buf & $ffff)
        clc
        adc last_dot_idx
        sta dst_ptr
bd_app:
        ldx #0
bd_ext:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda def_out_ext,x
        ldy dst_ptr
        sta a:$0000,y
        beq bd_ok
        rep #$30
        inx
        inc dst_ptr
        bra bd_ext
bd_ok:
        rep #$30
        clc
        rts

; -------------------------------------------------------------------
; Line Reading, Include Stack & Conditional Stack
; -------------------------------------------------------------------
read_next_line:
        stz llen
rnl_loop:
        jsr read_next_char
        bcs rnl_eof
        cmp #$0A
        beq rnl_eol
        cmp #$0D
        beq rnl_loop
        rep #$30                ; ldx llen must load both bytes (D147)
        ldx llen
        cpx #LINE_CAP-1
        bcc rnl_store
        jmp fatal_line
rnl_store:
        sep #$20
        sta linebuf,x
        rep #$30
        inc llen
        bra rnl_loop
rnl_eol:
        rep #$30                ; 16-bit X for the index (D147)
        ldx llen
        sep #$20
        lda #0
        sta linebuf,x
        rep #$30
        clc
        rts
rnl_eof:
        lda llen
        bne rnl_eol
        sec
        rts

read_next_char:
        rep #$30                ; 16-bit indices/pointers from here on (D147)
        lda ridx
        cmp rlen
        bcc rnc_buf
        lda cur_fd
        ldx #(inbuf & $ffff)
        ldy #IN_CAP
        cop #IO_READ
        bcc rnc_read_ok
        jmp fatal_io
rnc_read_ok:
        cmp #0
        beq rnc_eof
        sta rlen
        stz ridx
rnc_buf:
        ldx ridx
        sep #$20
        lda inbuf,x
        rep #$30
        and #$00FF
        inc ridx
        clc
        rts
rnc_eof:
        sec
        rts

inc_line_num:
        inc line_lo
        bne iln_d
        inc line_hi
iln_d:
        rts

is_emitting:
        lda cond_sp
        beq ie_yes
        dec a
        asl a
        tax
        lda cond_stack,x
        and #$00FF
        rts
ie_yes:
        lda #1
        rts

trim_leading_ws:
        rep #$30                ; ldx #0 must clear both bytes of X (D147)
        ldx #0
tlw_l:
        cpx llen
        bcs tlw_d
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        cmp #' '
        beq tlw_n
        cmp #$09
        beq tlw_n
        bra tlw_d
tlw_n:
        inx
        bra tlw_l
tlw_d:
        txa
        rts

is_directive_char:
        lda dialect
        cmp #DIAL_GEN
        beq idc_pct
        cmp #DIAL_ASM
        beq idc_asm
        lda first_ch
        and #$00FF
        cmp #'#'
        beq idc_yes
        clc
        rts
idc_asm:
        lda first_ch
        and #$00FF
        cmp #'.'
        beq idc_asm_dot
        cmp #'%'
        beq idc_yes
        cmp #'#'
        beq idc_yes
        clc
        rts
idc_asm_dot:
        lda line_lead_idx
        pha
        inc line_lead_idx
        jsr parse_dir_keyword
        bcs idc_dot_no
        jsr cmp_kw_include
        bcs idc_dot_yes
        jsr cmp_kw_ifndef
        bcs idc_dot_yes
        jsr cmp_kw_define
        bcs idc_dot_yes
        jsr cmp_kw_endif
        bcs idc_dot_yes
idc_dot_no:
        pla
        sta line_lead_idx
        clc
        rts
idc_dot_yes:
        pla
        sta line_lead_idx
        sec
        rts
idc_pct:
        lda first_ch
        and #$00FF
        cmp #'%'
        beq idc_yes
        clc
        rts
idc_yes:
        sec
        rts

skip_ws_from_lead:
        ldx line_lead_idx
swl_l:
        cpx llen
        bcs swl_d
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        cmp #' '
        beq swl_n
        cmp #$09
        beq swl_n
        bra swl_d
swl_n:
        inx
        bra swl_l
swl_d:
        stx line_lead_idx
        rts

push_include_frame:
        lda inc_sp
        cmp #MAX_INC
        bcc pif_ok
        sec
        rts
pif_ok:
        ; Preserve unread bytes: nested files reuse the input buffer.
        lda inc_sp
        xba
        asl a
        asl a
        tax
        ldy #0
pif_copy:
        sep #$20
        lda inbuf,y
        sta inc_buf,x
        rep #$30
        inx
        iny
        cpy #IN_CAP
        bcc pif_copy
        lda inc_sp
        asl a
        asl a
        clc
        adc inc_sp
        asl a
        tax
        lda cur_fd
        sta inc_stack,x
        lda line_lo
        sta inc_stack+2,x
        lda line_hi
        sta inc_stack+4,x
        lda rlen
        sta inc_stack+6,x
        lda ridx
        sta inc_stack+8,x
        inc inc_sp
        clc
        rts

pop_include_frame:
        dec inc_sp
        lda inc_sp
        xba
        asl a
        asl a
        tax
        ldy #0
pof_copy:
        sep #$20
        lda inc_buf,x
        sta inbuf,y
        rep #$30
        inx
        iny
        cpy #IN_CAP
        bcc pof_copy
        lda inc_sp
        asl a
        asl a
        clc
        adc inc_sp
        asl a
        tax
        lda inc_stack,x
        sta cur_fd
        lda inc_stack+2,x
        sta line_lo
        lda inc_stack+4,x
        sta line_hi
        lda inc_stack+6,x
        sta rlen
        lda inc_stack+8,x
        sta ridx
        lda inc_sp
        beq pof_root
        dec a
        xba
        lsr a
        clc
        adc #(inc_files & $ffff)
        sta current_file
        rts
pof_root:
        lda in_path_ptr
        sta current_file
        rts

; -------------------------------------------------------------------
; Directive Dispatcher & Handlers
; -------------------------------------------------------------------
handle_directive:
        jsr parse_dir_keyword
        bcs hd_err

        ; Check conditional directives even when not emitting
        jsr cmp_kw_ifdef
        bcc hd_not_ifdef
        jmp do_ifdef
hd_not_ifdef:
        jsr cmp_kw_ifndef
        bcc hd_not_ifndef
        jmp do_ifndef
hd_not_ifndef:
        jsr cmp_kw_else
        bcc hd_not_else
        jmp do_else
hd_not_else:
        jsr cmp_kw_endif
        bcc hd_not_endif
        jmp do_endif
hd_not_endif:

        lda emit_active
        bne hd_emit_ok
        clc
        rts

hd_emit_ok:
        jsr cmp_kw_define
        bcc hd_not_define
        jmp do_define
hd_not_define:
        jsr cmp_kw_undef
        bcc hd_not_undef
        jmp do_undef
hd_not_undef:
        jsr cmp_kw_include
        bcc hd_not_inc
        jmp do_include
hd_not_inc:
        jsr cmp_kw_error
        bcc hd_not_err
        sec
        rts
hd_not_err:
        jsr cmp_kw_pragma
        bcc hd_err
        clc
        rts
hd_err:
        sec
        rts

parse_dir_keyword:
        ldx line_lead_idx
        ldy #0
pdk_l:
        cpx llen
        bcs pdk_d
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        cmp #'a'
        bcc pdk_chk_end
        cmp #'z'+1
        bcs pdk_chk_end
        cpy #NAME_CAP-1
        bcs pdk_n
        sep #$20
        sta kw_buf,y
        rep #$30
        iny
pdk_n:
        inx
        bra pdk_l
pdk_chk_end:
        cmp #'_'
        beq pdk_n
pdk_d:
        stx kw_end_idx
        sep #$20
        lda #0
        sta kw_buf,y
        rep #$30
        cpy #0
        beq pdk_bad
        clc
        rts
pdk_bad:
        sec
        rts

cmp_kw_define:
        lda #(kw_str_define & $ffff)
        jmp cmp_kw_str
cmp_kw_undef:
        lda #(kw_str_undef & $ffff)
        jmp cmp_kw_str
cmp_kw_include:
        lda #(kw_str_include & $ffff)
        jmp cmp_kw_str
cmp_kw_ifdef:
        lda #(kw_str_ifdef & $ffff)
        jmp cmp_kw_str
cmp_kw_ifndef:
        lda #(kw_str_ifndef & $ffff)
        jmp cmp_kw_str
cmp_kw_else:
        lda #(kw_str_else & $ffff)
        jmp cmp_kw_str
cmp_kw_endif:
        lda #(kw_str_endif & $ffff)
        jmp cmp_kw_str
cmp_kw_error:
        lda #(kw_str_error & $ffff)
        jmp cmp_kw_str
cmp_kw_pragma:
        lda #(kw_str_pragma & $ffff)
        jmp cmp_kw_str

cmp_kw_str:
        sta scan_ptr
        ldy #0
cks_l:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda kw_buf,y
        sta t1
        ldx scan_ptr
        lda a:$0000,x
        cmp t1
        bne cks_no
        cmp #0
        beq cks_yes
        rep #$30
        inc scan_ptr
        iny
        bra cks_l
cks_no:
        rep #$30
        clc
        rts
cks_yes:
        rep #$30
        sec
        rts

do_define:
        jsr read_ident_at_kw_end
        bcs dod_err
        jsr copy_rest_to_body
        jsr store_macro_tok_name
        bcc dod_err
        clc
        rts
dod_err:
        sec
        rts

do_undef:
        jsr read_ident_at_kw_end
        bcs dou_err
        jsr find_macro_index
        bcs dou_ok
        jsr mac_name_addr
        tax
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda #0
        sta a:$0000,x
        rep #$30
dou_ok:
        clc
        rts
dou_err:
        sec
        rts

do_ifdef:
        lda cond_sp
        cmp #MAX_COND
        bcc dif_room
        sec
        rts
dif_room:
        jsr read_ident_at_kw_end
        bcs dif_err
        jsr find_macro_index
        bcc dif_true
        lda #0
        bra dif_push
dif_true:
        lda #1
dif_push:
        sta t1
        jsr is_emitting
        and t1
        jsr push_cond_entry
        clc
        rts
dif_err:
        sec
        rts

do_ifndef:
        lda cond_sp
        cmp #MAX_COND
        bcc dnif_room
        sec
        rts
dnif_room:
        jsr read_ident_at_kw_end
        bcs dnif_err
        jsr find_macro_index
        bcc dnif_false
        lda #1
        bra dnif_push
dnif_false:
        lda #0
dnif_push:
        sta t1
        jsr is_emitting
        and t1
        jsr push_cond_entry
        clc
        rts
dnif_err:
        sec
        rts

do_else:
        lda cond_sp
        beq del_err
        dec a
        asl a
        tax
        lda cond_stack+1,x
        and #$00FF
        bne del_skip
        ; Parent must be emitting
        cpx #0
        beq del_par_ok
        lda cond_stack-2,x
        and #$00FF
        beq del_skip
del_par_ok:
        lda #1
        sta cond_stack,x
        lda #1
        sta cond_stack+1,x
        clc
        rts
del_skip:
        stz cond_stack,x
        clc
        rts
del_err:
        sec
        rts

do_endif:
        lda cond_sp
        beq den_err
        dec cond_sp
        clc
        rts
den_err:
        sec
        rts

push_cond_entry:
        ; A = active (0 or 1)
        sta t2
        lda cond_sp
        asl a
        tax
        lda t2
        sta cond_stack,x
        sta cond_stack+1,x
        inc cond_sp
        rts

read_ident_at_kw_end:
        ldx kw_end_idx
ria_ws:
        cpx llen
        bcs ria_bad
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        cmp #' '
        beq ria_sk
        cmp #$09
        beq ria_sk
        bra ria_id
ria_sk:
        inx
        bra ria_ws
ria_id:
        ldy #0
ria_l:
        cpx llen
        bcs ria_done
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        jsr is_ident_char
        bcc ria_done
        cpy #NAME_CAP-1
        bcs ria_n
        sep #$20
        sta tok_name,y
        rep #$30
        iny
ria_n:
        inx
        bra ria_l
ria_done:
        stx val_start_idx
        sep #$20
        lda #0
        sta tok_name,y
        rep #$30
        cpy #0
        beq ria_bad
        clc
        rts
ria_bad:
        sec
        rts

is_ident_char:
        cmp #'_'
        beq iic_yes
        cmp #'0'
        bcc iic_no
        cmp #'9'+1
        bcc iic_yes
        cmp #'A'
        bcc iic_no
        cmp #'Z'+1
        bcc iic_yes
        cmp #'a'
        bcc iic_no
        cmp #'z'+1
        bcc iic_yes
iic_no:
        clc
        rts
iic_yes:
        sec
        rts

copy_rest_to_body:
        ldx val_start_idx
crt_ws:
        cpx llen
        bcs crt_empty
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        cmp #' '
        beq crt_sk
        cmp #$09
        beq crt_sk
        bra crt_cp
crt_sk:
        inx
        bra crt_ws
crt_cp:
        ldy #0
crt_l:
        cpx llen
        bcs crt_end
        cpy #VAL_CAP-1
        bcs crt_end
        sep #$20
        lda linebuf,x
        sta mac_body_tmp,y
        rep #$30
        inx
        iny
        bra crt_l
crt_end:
        sep #$20
        lda #0
        sta mac_body_tmp,y
        rep #$30
        rts
crt_empty:
        sep #$20
        lda #'1'
        sta mac_body_tmp
        lda #0
        sta mac_body_tmp+1
        rep #$30
        rts

store_macro_tok_name:
        rep #$30                ; 16-bit (D147)
        jsr find_macro_index
        bcc smtn_have
        lda mac_count
        cmp #MAX_MAC
        bcc smtn_new
        clc
        rts
smtn_new:
        sta mac_idx
        inc mac_count
        bra smtn_write
smtn_have:
        sta mac_idx
smtn_write:
        lda mac_idx
        jsr mac_name_addr
        sta dst_ptr
        ldy #0
smtn_n:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda tok_name,y
        pha
        ldx dst_ptr
        pla
        sta a:$0000,x
        beq smtn_nd
        rep #$30
        inc dst_ptr
        iny
        bra smtn_n
smtn_nd:
        rep #$30
        lda mac_idx
        jsr mac_body_store          ; mac_body_tmp -> far heap (D205)
smtn_bd:
        rep #$30
        sec
        rts

do_include:
        lda inc_sp
        cmp #MAX_INC
        bcc di_room
        jmp fatal_depth
di_room:
        jsr extract_include_name
        bcs di_err
        jsr try_open_include_file
        bcc di_opened
        lda #1                  ; D223: distinct include-not-found diagnostic
        sta inc_noent & $ffff
        bra di_err
di_opened:
        sta new_inc_fd
        jsr push_include_frame
        bcs di_err_close
        lda inc_sp
        dec a
        xba
        lsr a
        clc
        adc #(inc_files & $ffff)
        sta current_file
        tax
        ldy #0
di_copy_path:
        sep #$20
        lda inc_path_buf,y
        sta a:$0000,x
        beq di_path_done
        rep #$30
        inx
        iny
        bra di_copy_path
di_path_done:
        rep #$30
        lda new_inc_fd
        sta cur_fd
        lda #1
        sta line_lo
        stz line_hi
        stz rlen
        stz ridx
        lda #1
        sta marker_flag
        lda #(inc_path_buf & $ffff)
        sta marker_file
        jsr emit_line_marker
        clc
        rts
di_err_close:
        lda new_inc_fd
        cop #IO_CLOSE
di_err:
        sec
        rts

extract_include_name:
        ldx kw_end_idx
ein_ws:
        cpx llen
        bcc brf_2145
        jmp ein_bad
brf_2145:
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        cmp #' '
        beq ein_sk
        cmp #$09
        beq ein_sk
        cmp #'"'
        beq ein_q
        cmp #'<'
        beq ein_a
        bra ein_bad
ein_sk:
        inx
        bra ein_ws
ein_q:
        inx
        ldy #0
ein_ql:
        cpx llen
        bcs ein_bad
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        cmp #'"'
        beq ein_qd
        cpy #PATH_CAP-1
        bcs ein_n
        sep #$20
        sta inc_name_buf,y
        rep #$30
        iny
ein_n:
        inx
        bra ein_ql
ein_qd:
        sep #$20
        lda #0
        sta inc_name_buf,y
        rep #$30
        cpy #0
        beq ein_bad
        clc
        rts
ein_a:
        inx
        ldy #0
ein_al:
        cpx llen
        bcs ein_bad
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        cmp #'>'
        beq ein_ad
        cpy #PATH_CAP-1
        bcs ein_an
        sep #$20
        sta inc_name_buf,y
        rep #$30
        iny
ein_an:
        inx
        bra ein_al
ein_ad:
        sep #$20
        lda #0
        sta inc_name_buf,y
        rep #$30
        cpy #0
        beq ein_bad
        clc
        rts
ein_bad:
        sec
        rts

try_open_include_file:
        ; First try inc_name_buf directly
        ldy #0
toi_d0:
        sep #$20
        lda inc_name_buf,y
        sta inc_path_buf,y
        beq toi_op0
        rep #$30
        iny
        cpy #PATH_CAP-1
        bcc toi_d0
        sep #$20
        lda #0
        sta inc_path_buf,y
toi_op0:
        rep #$30
        ldx #(inc_path_buf & $ffff)
        jsr stage_path_dp
        lda #PATH_DP
        clc
        adc dpbase
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs toi_op0x
        jmp toi_found
toi_op0x:
        ; Try include search directories
        stz dir_idx
toi_dl:
        lda dir_idx
        cmp inc_dir_count
        bcc toi_dlx
        jmp toi_fail
toi_dlx:
        jsr inc_dir_addr
        sta scan_ptr
        lda #(inc_path_buf & $ffff)
        sta dst_ptr
        ldy #0
toi_cp_d:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        ldx scan_ptr
        lda a:$0000,x
        beq toi_slash
        ldx dst_ptr
        sta a:$0000,x
        rep #$30
        inc scan_ptr
        inc dst_ptr
        iny
        bra toi_cp_d
toi_slash:
        rep #$30
        cpy #0
        beq toi_cp_f
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        ldx dst_ptr
        dex
        lda a:$0000,x
        cmp #'/'
        beq toi_cp_f
        lda #'/'
        ldx dst_ptr
        sta a:$0000,x
        rep #$30
        inc dst_ptr
toi_cp_f:
        ldy #0
toi_f_l:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda inc_name_buf,y
        pha
        ldx dst_ptr
        pla
        sta a:$0000,x
        beq toi_try
        rep #$30
        inc dst_ptr
        iny
        bra toi_f_l
toi_try:
        rep #$30
        ldx #(inc_path_buf & $ffff)
        jsr stage_path_dp
        lda #PATH_DP
        clc
        adc dpbase
        tax
        lda #O_RDONLY
        cop #IO_OPEN
        bcs toi_tryx
        jmp toi_found
toi_tryx:
        inc dir_idx
        jmp toi_dl

toi_found:
        clc
        rts
toi_fail:
        sec
        rts

; -------------------------------------------------------------------
; Macro Lookup & Expansion
; -------------------------------------------------------------------
find_macro_index:
        rep #$30                ; 16-bit mac_idx/indices (D147)
        stz mac_idx
fmi_l:
        lda mac_idx
        cmp mac_count
        bcs fmi_nf
        jsr mac_name_addr
        sta scan_ptr
        ldy #0
fmi_c:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        lda tok_name,y
        sta t1
        ldx scan_ptr
        lda a:$0000,x
        cmp t1
        bne fmi_next
        cmp #0
        beq fmi_hit
        rep #$30
        inc scan_ptr
        iny
        bra fmi_c
fmi_next:
        rep #$30
        inc mac_idx
        bra fmi_l
fmi_hit:
        rep #$30
        lda mac_idx
        clc
        rts
fmi_nf:
        rep #$30
        sec
        rts

mac_name_addr:
        rep #$30                ; 16-bit index math (D147)
        jsr mul_name_cap
        clc
        adc #(mac_names & $ffff)
        rts

; mac_body_load: A = macro index -> body copied from the far heap into the
; per-depth bounce slot mac_exp_buf+(exp_depth-1)*VAL_CAP, so nested
; expansion (exp_depth) cannot clobber an outer body (D205).
; Returns A = bounce address; X/Y preserved (COP preserves user X/Y).
mac_body_load:
        rep #$30
        phx
        phy
        pha                     ; save macro index
        lda exp_depth
        dec a
        jsr mul_val_cap
        clc
        adc #(mac_exp_buf & $ffff)
        tax                     ; X = bounce destination
        pla                     ; A = macro index
        jsr mul_val_cap         ; A = far offset (index * VAL_CAP)
        ldy #VAL_CAP
        cop #MEM_FREAD
        bcc mb_l_ok
        jmp fatal_far
mb_l_ok:
        txa                     ; A = bounce address (X preserved by COP)
        ply
        plx
        rep #$30
        rts

; mac_body_store: A = macro index -> mac_body_tmp copied to the far heap
; at index * VAL_CAP (D205). X/Y preserved.
mac_body_store:
        rep #$30
        phx
        phy
        jsr mul_val_cap         ; A = far offset
        ldx #(mac_body_tmp & $ffff)
        ldy #VAL_CAP
        cop #MEM_FWRITE
        bcc mb_s_ok
        jmp fatal_far
mb_s_ok:
        ply
        plx
        rep #$30
        rts

mul_name_cap:
        rep #$30                ; 16-bit (D147)
        cmp #0
        beq mnc_z
        tay
        lda #0
mnc_l:
        clc
        adc #NAME_CAP
        dey
        bne mnc_l
        rts
mnc_z:
        lda #0
        rts

mul_val_cap:
        rep #$30                ; 16-bit (D147)
        cmp #0
        beq mvc_z
        tay
        lda #0
mvc_l:
        clc
        adc #VAL_CAP
        dey
        bne mvc_l
        rts
mvc_z:
        lda #0
        rts

expand_and_emit_line:
        stz exp_depth
        ldx #0
        ldy #0
eal_l:
        cpx llen
        bcs eal_eol
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        jsr is_ident_start
        bcc eal_lit

        jsr try_expand_ident_at_x
        bcs eal_lit
        bra eal_l

eal_lit:
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        phx                     ; emit_byte_a clobbers X (ldx outpos)
        jsr emit_byte_a
        plx
        bcs eal_err
        inx
        bra eal_l

eal_eol:
        lda #$0A
        jsr emit_byte_a
        bcs eal_err
        clc
        rts
eal_err:
        sec
        rts

is_ident_start:
        cmp #'_'
        beq iis_y
        cmp #'A'
        bcc iis_n
        cmp #'Z'+1
        bcc iis_y
        cmp #'a'
        bcc iis_n
        cmp #'z'+1
        bcc iis_y
iis_n:
        clc
        rts
iis_y:
        sec
        rts

try_expand_ident_at_x:
        phx                     ; caller's X: restored on the no-expand path
        lda exp_depth
        cmp #MAX_DEPTH
        bcs tei_no

        ldy #0
tei_c:
        cpx llen
        bcs tei_cd
        sep #$20
        lda linebuf,x
        rep #$30
        and #$00FF
        jsr is_ident_char
        bcc tei_cd
        cpy #NAME_CAP-1
        bcs tei_sk
        sep #$20
        sta tok_name,y
        rep #$30
        iny
tei_sk:
        inx
        bra tei_c
tei_cd:
        sep #$20
        lda #0
        sta tok_name,y
        rep #$30
        stx t3                  ; end index after identifier

        jsr find_macro_index
        bcs tei_no

        inc exp_depth              ; slot = exp_depth (1-based), nested-safe
        jsr mac_body_load          ; far heap -> per-depth bounce (D205)
        sta scan_ptr
tei_bl:
        sep #$20
        rep #$10        ; keep X 16-bit for image-bank (DBR-relative) pointers
        ldx scan_ptr
        lda a:$0000,x
        beq tei_bd
        rep #$30
        and #$00FF
        jsr emit_byte_a
        bcs tei_err
        inc scan_ptr
        bra tei_bl
tei_bd:
        rep #$30
        plx                     ; discard saved start X
        dec exp_depth
        ldx t3
        clc
        rts
tei_no:
        plx                     ; restore caller's X (find_macro_index clobbers it)
        sec
        rts
tei_err:
        rep #$30
        plx
        dec exp_depth
        sec
        rts

; -------------------------------------------------------------------
; Markers & Output Buffering
; -------------------------------------------------------------------
emit_line_marker:
        lda gen_markers
        beq elm_ok
        lda dialect
        cmp #DIAL_GEN
        bne elm_ok

        lda #'#'
        jsr emit_byte_a
        bcs elm_err
        lda #' '
        jsr emit_byte_a
        bcs elm_err

        lda line_lo
        jsr emit_u16_dec
        bcs elm_err

        lda #' '
        jsr emit_byte_a
        bcs elm_err
        lda #'"'
        jsr emit_byte_a
        bcs elm_err

        lda marker_file
        sta scan_ptr
        ldy #0
elm_fl:
        sep #$20
        ldx scan_ptr
        lda $00,x
        beq elm_fd
        rep #$30
        and #$00FF
        jsr emit_byte_a
        bcs elm_err
        inc scan_ptr
        bra elm_fl
elm_fd:
        rep #$30
        lda #'"'
        jsr emit_byte_a
        bcs elm_err

        lda marker_flag
        beq elm_nl
        lda #' '
        jsr emit_byte_a
        bcs elm_err
        lda marker_flag
        clc
        adc #'0'
        jsr emit_byte_a
        bcs elm_err

elm_nl:
        lda #$0A
        jsr emit_byte_a
        bcs elm_err
elm_ok:
        clc
        rts
elm_err:
        sec
        rts

emit_u16_dec:
        sta mod_a
        stz dec_len
        lda mod_a
        bne eud_l
        lda #'0'
        jmp emit_byte_a
eud_l:
        lda mod_a
        beq eud_p
        ldx #0
eud_d10:
        cmp #10
        bcc eud_rem
        sec
        sbc #10
        inx
        bra eud_d10
eud_rem:
        clc
        adc #'0'
        ldy dec_len
        sta dec_buf,y
        inc dec_len
        txa
        sta mod_a
        bra eud_l
eud_p:
        ldy dec_len
eud_pl:
        dey
        bmi eud_done
        lda dec_buf,y
        and #$00FF
        jsr emit_byte_a
        bcs eud_err
        bra eud_pl
eud_done:
        clc
        rts
eud_err:
        sec
        rts

emit_byte_a:
        rep #$30                ; ldx outpos must load both bytes (D147)
        and #$00FF
        ldx outpos
        sep #$20
        sta outbuf,x
        rep #$30
        inc outpos
        lda outpos
        cmp #OUT_CAP
        bcc eba_ok
        jsr flush_outbuf
        rts
eba_ok:
        clc
        rts

flush_outbuf:
        rep #$30                ; 16-bit outpos/tay/ldx (D147)
        lda outpos
        beq fob_ok
        sta fob_left
        stz fob_done
fob_l:  lda fob_left
        beq fob_fin
        tay                     ; Y = bytes remaining this round
        lda #(outbuf & $ffff)
        clc
        adc fob_done
        tax                     ; X = outbuf + already written
        lda out_is_stdout
        bne fob_std
        lda out_fd
        bra fob_wr
fob_std:
        lda #FD_STDOUT
fob_wr:
        cop #IO_WRITE           ; A = bytes written, C = err (may partial-write)
        bcs fob_err
        cmp #0
        beq fob_err             ; no progress: avoid an infinite loop
        sta t1                  ; t1 = written this round
        clc
        adc fob_done
        sta fob_done
        lda fob_left
        sec
        sbc t1
        sta fob_left
        bra fob_l
fob_fin:
        stz outpos             ; reset only after ALL bytes are out (D147)
fob_ok:
        clc
        rts
fob_err:
        sec
        rts

write_err:
        ; A = buf ptr, X = len
        stx t1
        pha
        ldy t1
        plx
        lda #FD_STDERR
        cop #IO_WRITE
        rts

; -------------------------------------------------------------------
; Strings & Variables
; -------------------------------------------------------------------
rtc_dev_path: .byte "/dev/rtc", 0
def_out_ext:  .byte ".i", 0

kw_str_define:  .byte "define", 0
kw_str_undef:   .byte "undef", 0
kw_str_include: .byte "include", 0
kw_str_ifdef:   .byte "ifdef", 0
kw_str_ifndef:  .byte "ifndef", 0
kw_str_else:    .byte "else", 0
kw_str_endif:   .byte "endif", 0
kw_str_error:   .byte "error", 0
kw_str_pragma:  .byte "pragma", 0

mac_n_date: .byte "__DATE__", 0
mac_n_time: .byte "__TIME__", 0
mac_n_ts:   .byte "__TIMESTAMP__", 0

mon_names:  .byte "JanFebMarAprMayJunJulAugSepOctNovDec"
wday_names: .byte "SunMonTueWedThuFriSat"

msg_usage:
        .byte "usage: cpp [-x c|asm|gen] [-o file|-] [-D name[=val]] [-U name] [-I dir] [-i] [-m] <file>", $0A
msg_usage_len = * - msg_usage

msg_far:
        .byte "cpp: far heap error", $0A
msg_far_len = * - msg_far

msg_clobber:
        .byte "cpp: input and output paths match", $0A
msg_clobber_len = * - msg_clobber

msg_open_in:
        .byte "cpp: cannot open input file", $0A
msg_open_in_len = * - msg_open_in

msg_open_out:
        .byte "cpp: cannot open output file", $0A
msg_open_out_len = * - msg_open_out

msg_dir_err:
        .byte "cpp: preprocessor directive error", $0A
msg_dir_err_len = * - msg_dir_err

msg_inc_noent:
        .byte "cpp: cannot open include file", $0A
msg_inc_noent_len = * - msg_inc_noent

msg_line_long:
        .byte "cpp: line too long (512 at "
msg_line_long_len = * - msg_line_long
msg_line_end:
        .byte ")", $0A
msg_line_end_len = * - msg_line_end

msg_depth:
        .byte "cpp: include nesting too deep (4) at "
msg_depth_len = * - msg_depth
msg_depth_colon: .byte ":"
msg_depth_end:   .byte $0A

msg_io_err:
        .byte "cpp: I/O error", $0A
msg_io_err_len = * - msg_io_err

        .segment "DATA"
dpbase:         .res 2
argv_dp:        .res 2
argc_save:      .res 2
arg_idx:        .res 2
cur_arg:        .res 2
opt_p:          .res 2
scan_ptr:       .res 2
dst_ptr:        .res 2
val_ptr:        .res 2
def_arg_p:      .res 2
has_eq:         .res 2

dialect:        .res 2
dial_explicit:  .res 2
out_is_stdout:  .res 2
out_path_ptr:   .res 2
in_path_ptr:    .res 2
case_insens:    .res 2
gen_markers:    .res 2
emit_active:    .res 2
first_ch:       .res 2
last_dot_idx:   .res 2
line_lead_idx:  .res 2
kw_end_idx:     .res 2
val_start_idx:  .res 2
exp_depth:      .res 2
dir_idx:        .res 2
new_inc_fd:     .res 2
tmp_fd:         .res 2
marker_flag:    .res 2
marker_file:    .res 2
current_file:   .res 2

cur_fd:         .res 2
out_fd:         .res 2
line_lo:        .res 2
line_hi:        .res 2
llen:           .res 2
rlen:           .res 2
ridx:           .res 2
outpos:         .res 2
fob_left:       .res 2
fob_done:       .res 2
inc_sp:         .res 2
cond_sp:        .res 2
mac_count:      .res 2
mac_idx:        .res 2
inc_dir_count:  .res 2
inc_noent:      .res 2               ; D223: set when an include file cannot be opened
dec_len:        .res 2

t1:             .res 2
t2:             .res 2
t3:             .res 2
mod_a:          .res 2
mod_b:          .res 2
uq_q:           .res 2
mul_a:          .res 2
mul_b:          .res 2
um_acc:         .res 2

div_n:          .res 4
div_d:          .res 4
div_q:          .res 4
div_r:          .res 4
div_p:          .res 2

rtc_secs:       .res 4
z_lo:           .res 2
z_hi:           .res 2
era:            .res 2
doe:            .res 2
yoe:            .res 2
doy:            .res 2
mp:             .res 2
year:           .res 2
month:          .res 2
mday:           .res 2
rtc_wday:       .res 2
rtc_hour:       .res 2
rtc_min:        .res 2
rtc_sec:        .res 2

rtc_date_str:   .res 16
rtc_time_str:   .res 16
rtc_ts_str:     .res 32
def_out_buf:    .res PATH_CAP
inc_name_buf:   .res PATH_CAP
inc_path_buf:   .res PATH_CAP
tok_name:       .res NAME_CAP
kw_buf:         .res NAME_CAP
mac_body_tmp:   .res VAL_CAP
mac_exp_buf:    .res VAL_CAP * MAX_DEPTH   ; per-depth read bounce (D205)
far_bank:       .res 2                     ; far-heap base bank (24-bit descriptor)
dec_buf:        .res 8
linebuf:        .res LINE_CAP
inbuf:          .res IN_CAP
inc_buf:        .res MAX_INC * IN_CAP
inc_files:      .res MAX_INC * PATH_CAP
outbuf:         .res OUT_CAP

inc_stack:      .res MAX_INC * INC_STRIDE
cond_stack:     .res MAX_COND * COND_STRIDE
inc_dirs:       .res MAX_INC_DIRS * PATH_CAP
mac_names:      .res MAX_MAC * NAME_CAP
                                ; mac_bodies (MAX_MAC*VAL_CAP) offloaded to
                                ; the far heap via MEM_FREAD/MEM_FWRITE (D205)