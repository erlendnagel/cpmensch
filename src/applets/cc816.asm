; cc816.asm - Phase 3 step 6b: native C compiler, stage 1b (canvas 20,
; C-compiler design brief 2/4/5). C89 subset: one function
;   int <name>(void) { <int decls> <statements> }
; with locals, assignment, prefix ++/--, the full C89 expression operator set,
; if/else, while, for, blocks, return. Emits naive stack-machine 65816
; assembly (value in A; binary ops via pha/plx; frame per brief 5 / pas816's
; proven _fp scheme). Reads C source from fd 0, writes .s to fd 1;
; diagnostics to fd 2, exit 1 on error (brief 8/15).

        .setcpu "65816"
        .p816
        .smart  on
        .macpack longbranch       ; D210: 4.3 insertions push some branches out of range

        .include "syscalls.inc"

MAX_SRC    = 4096
MAX_VARS   = 64
MAX_FUNCS  = 64
MAX_STRUCTS= 8
MAX_MEMBERS= 16
MAX_TYPEDEFS= 8
VAR_LEN    = 16
EAGAIN     = 11

; DP scratch cells (below $40: kernel owns task DP $40+)
tmp_a      = $02
tmp_b      = $04
tmp_r      = $06
tmp_q      = $08
tmp_d      = $0A
tmp_n      = $0C
tmp_ov     = $0E
tmp_neg    = $20
tmp_lneg   = $22
tmp_m      = $24


; Token ids
TOK_EOF     = 0
TOK_IDENT   = 1
TOK_INT     = 2
TOK_KW_INT  = 3
TOK_KW_VOID = 4
TOK_KW_RET  = 5
TOK_KW_IF   = 6
TOK_KW_ELSE = 7
TOK_KW_WHILE= 8
TOK_KW_FOR  = 9
TOK_LBRACE  = 10
TOK_RBRACE  = 11
TOK_LPAREN  = 12
TOK_RPAREN  = 13
TOK_SEMI    = 14
TOK_COMMA   = 15
TOK_ASSIGN  = 16
TOK_EQ      = 17
TOK_NE      = 18
TOK_LE      = 19
TOK_GE      = 20
TOK_LT      = 21
TOK_GT      = 22
TOK_LAND    = 23
TOK_LOR     = 24
TOK_AND     = 25
TOK_OR      = 26
TOK_XOR     = 27
TOK_SHL     = 28
TOK_SHR     = 29
TOK_PLUS    = 30
TOK_MINUS   = 31
TOK_STAR    = 32
TOK_SLASH   = 33
TOK_PCT     = 34
TOK_TILDE   = 35
TOK_BANG    = 36
TOK_INC     = 37
TOK_DEC     = 38
TOK_STRING  = 39
TOK_CHARLIT = 40
TOK_PLEQ    = 41
TOK_MIEQ    = 42
TOK_MULEQ   = 43
TOK_DIVEQ   = 44
TOK_PCTEQ   = 45
TOK_ANDEQ   = 46
TOK_OREQ    = 47
TOK_XOREQ   = 48
TOK_SHLEQ   = 49
TOK_SHREQ   = 50
TOK_KW_CHAR = 51
TOK_KW_BREAK= 52
TOK_KW_CONT = 53
TOK_LBRACKET= 54
TOK_RBRACKET= 55
TOK_COLON   = 56
TOK_KW_DO   = 57
TOK_KW_SWITCH=58
TOK_KW_CASE = 59
TOK_KW_DEFAULT=60
TOK_KW_GOTO = 61
TOK_KW_LONG = 62
TOK_KW_UNSIGNED=63
TOK_KW_SIGNED=64
TOK_KW_SHORT=65
TOK_KW_STRUCT=66
TOK_DOT     = 67
TOK_ARROW   = 68
TOK_KW_TYPEDEF= 69
TOK_KW_FAR = 70

; var types
TY_INT   = 1                     ; 2 bytes
TY_CHAR  = 2                     ; scalar, true 8-bit (D227): 1 B slot, zero-extended load
TY_PCHAR = 3                     ; pointer to char (elem 1)
TY_PINT  = 4                     ; pointer to int  (elem 2)
TY_ACHAR = 5                     ; char array, var_aux = count
TY_AINT  = 6                     ; int array,  var_aux = count
TY_LONG  = 7                     ; 32-bit signed (A=lo, X=hi)
TY_ULONG = 8                     ; 32-bit unsigned
TY_UINT  = 9                     ; 16-bit unsigned
TY_VOID  = 10
TY_PVOID = 11                    ; pointer to void
TY_PPCHAR= 12                    ; pointer to pointer to char
TY_PPVOID= 13                    ; pointer to pointer to void
TY_STRUCT= 14                    ; struct, var_aux = struct definition index
TY_PSTRUCT= 15                   ; pointer to struct, var_aux = struct index
; D210 (Phase 4.3): 24-bit far pointer. 4-byte cell [off u16][bank u16]
; (= P_FBASE<<16 | offset descriptor layout). var_aux = packed byte
; elem-type | (struct-index << 4) for struct elements.
TY_FARPTR= 16

        .segment "CODE"
start:
        clc
        xce
        rep #$30
        tdc
        sta dpbase & $ffff
        lda #1                          ; D218: default call ABI is far
        sta far_mode & $ffff            ; (JSL/RTL, _fp+6, far branches);
        sta call_far & $ffff            ; -n escapes to near/near
        stz far_seq & $ffff
        jsr detect_far

        sep #$20
        lda $01
        ora #3
        sta $01
        rep #$30
        stz src_len & $ffff
        stz src_pos & $ffff
        stz cur_tok & $ffff
        stz num_val & $ffff
        stz var_cnt & $ffff
        stz nlocals & $ffff
        stz lbl_seq & $ffff
        stz pb_valid & $ffff
        stz call_depth & $ffff
        stz func_count & $ffff
        stz src_eof & $ffff
        stz line_base & $ffff
        stz struct_cnt & $ffff
        stz memb_cnt & $ffff
        stz typedef_cnt & $ffff
        ; Far heap for function signature rows (D206): one 64 KiB bank via
        ; MEM_SBRK. 24-bit descriptor: base = cc_far_bank << 16 | func_idx*64,
        ; length = P_FLEN banks in the kernel PCB. No bit-15 tag.
        lda #1
        cop #MEM_SBRK
        bcc cf_alloc_ok
        jmp fail_far
cf_alloc_ok:
        sta cc_far_bank
        jsr lexer_next_token
        jsr parse_program
        bcc pp_ok
        jmp fail_syntax
pp_ok:
        jsr emit_helpers
        bcc eh_ok
        jmp fail_io
eh_ok:
        lda #0
        cop #PROC_EXIT

detect_far:
        rep #$30
        lda $10
        cmp #2
        bne df_no
        lda $12
        clc
        adc #2
        tax
        lda $00,x
        tax
        sep #$20
        lda $00,x
        cmp #'-'
        bne df_no_8
        inx
        lda $00,x
        cmp #'f'
        beq df_lowf
        cmp #'n'
        beq df_lown
        cmp #'F'
        bne df_no_8
        inx
        lda $00,x
        bne df_no_8
        rep #$30
        lda #1
        sta call_far & $ffff           ; -F: uniform JSL/RTL C calls (_fp+6)
        sta far_mode & $ffff           ; (far branches too: multi-bank code);
        bra df_no_8                    ; now the default, kept as an alias
df_lowf:
        inx
        lda $00,x
        bne df_no_8
        rep #$30
        lda #1
        sta far_mode & $ffff           ; -f: far branches, but NEAR calls
        stz call_far & $ffff           ; (explicit pre-D218 call convention)
        bra df_no_8
df_lown:
        inx
        lda $00,x
        bne df_no_8
        rep #$30
        stz call_far & $ffff           ; -n: explicit near calls + near
        stz far_mode & $ffff           ; branches; byte-identical to the
        bra df_no_8                    ; pre-D218 default (D216/D218 goldens)
df_no_8:
        rep #$30
df_no:
        rts

; -------------------------------------------------------------------
; program := (funcdef)*   (stage 1c: multiple functions, params, calls)
; funcdef := ('int'|'void') IDENT '(' params ')' block
; -------------------------------------------------------------------
parse_program:
        jsr emit_file_header
        bcc ppf_h
        jmp fail_io
ppf_h:
ppf_l:  lda cur_tok & $ffff
        cmp #TOK_EOF
        bne ppf_ne
        jmp ppf_done
ppf_ne: jsr source_compact
        lda cur_tok & $ffff
        cmp #TOK_KW_TYPEDEF
        beq ppf_typedef
        jsr is_type_token
        bcs ppf_ne_err
        bra ppf_ty
ppf_typedef:
        jsr parse_typedef
        bcc ppf_l
ppf_ne_err:
        sec
        rts
ppf_ty: ; function def or global decl? look ahead through type and stars
        jsr lexer_save
        jsr parse_type_spec
        bcs ppf_look_err
        ; standalone struct definition: 'struct Name { ... };' — no declarator.
        ; The lookahead parse already defined the struct; just consume ';'.
        cmp #TY_STRUCT
        bne ppf_stars
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        bne ppf_stars
        jsr lexer_next_token    ; past ';' (struct already defined by lookahead)
        jmp ppf_l
ppf_stars:
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne ppf_look_name
        jsr lexer_next_token
        bra ppf_stars
ppf_look_name:
        cmp #TOK_IDENT
        bne ppf_look_err
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq ppf_fn
ppf_look_err:
        jsr lexer_restore
        jsr parse_global_decl
        bcs ppf_look_fail
        jmp ppf_l
ppf_look_fail:
        sec
        rts
ppf_fn: jsr lexer_restore
        jsr parse_type_spec
        bcs ppf_fnerr
        sta ptr_base & $ffff
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne ppf_fnname
        lda ptr_base & $ffff
        jsr parse_ptr_stars
        bcs ppf_fnerr
ppf_fnname:
        lda ptr_base & $ffff
        sta fn_ret_ty & $ffff
        cmp #TY_STRUCT
        beq ppf_fnerr            ; struct returns need a hidden pointer (later)
        jsr is32ty
        beq ppf_retdone
        lda #1
        sta used_long & $ffff
ppf_retdone:
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq ppf_2
ppf_fnerr:
        sec
        rts
ppf_2:  ; save function name
        jsr check_reserved         ; D220: reject runtime-symbol collisions
        bcs ppf_fnerr
        ldy #0
ppf_cp: lda cur_tok_str & $ffff,y
        and #$00FF
        sta fn_name & $ffff,y
        beq ppf_cpd
        iny
        cpy #31
        bcc ppf_cp
        sep #$20
        stz fn_name+31 & $ffff
        rep #$30
ppf_cpd:
        jsr find_typedef
        bcc ppf_fnerr
        lda var_cnt & $ffff
        jsr register_function
        bcc ppf_regok
        jmp ppf_err
ppf_regok:
        lda var_cnt & $ffff
        sta fn_var_base & $ffff ; globals keep slots 0..fn_var_base-1
        stz lab_cnt & $ffff
        stz nlocals & $ffff
        stz frame_used & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq ppf_3
        sec
        rts
ppf_3:  jsr lexer_save
        stz proto_flag & $ffff
        stz proto_depth & $ffff
ppf_proto_scan:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_EOF
        beq ppf_proto_err
        cmp #TOK_LPAREN
        bne ppf_proto_rp
        inc proto_depth & $ffff
        bra ppf_proto_scan
ppf_proto_rp:
        cmp #TOK_RPAREN
        bne ppf_proto_scan
        lda proto_depth & $ffff
        beq ppf_proto_end
        dec proto_depth & $ffff
        bra ppf_proto_scan
ppf_proto_end:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        bne ppf_proto_restore
        inc proto_flag & $ffff
ppf_proto_restore:
        jsr lexer_restore
        jsr parse_params
        bcc ppf_3ok
        jmp ppf_err
ppf_proto_err:
        jmp fail_syntax
ppf_3ok:
        jsr register_signature
        bcc ppf_sigok
        jmp ppf_err
ppf_sigok:
        lda src_pos & $ffff
        sta block_start & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        bne ppf_body
        lda fn_var_base & $ffff
        sta var_cnt & $ffff
        jsr lexer_next_token
        jmp ppf_l
ppf_body:
        cmp #TOK_LBRACE
        beq ppf_6
        sec
        rts
ppf_6:  ; phase 1: count top-block declarations to size the frame
        jsr lexer_next_token
        stz nlocals & $ffff
ppf_cnt: lda cur_tok & $ffff
        jsr is_type_token
        bcs ppf_cnt_done
ppf_cd: jsr skip_decl
        bcc ppf_cnt
        sec
        rts
ppf_cnt_done:
        lda block_start & $ffff
        sta src_pos & $ffff
        stz pb_valid & $ffff
        jsr lexer_next_token
        ; phase 2: emit function header + prologue, then parse the block
        jsr emit_fn_header
        bcc ppf_ph
        jmp fail_io
ppf_ph: jsr emit_prologue
        bcc ppf_blk
        jmp fail_io
ppf_blk: jsr parse_block
        bcc ppf_end
        sec
        rts
ppf_end:
        lda fn_var_base & $ffff
        sta var_cnt & $ffff
        jsr emit_leave
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        jsr emit_ret                  ; D210: rts near / rtl far-call
        jmp ppf_l
ppf_done:
        clc
        rts

; A = current token; carry clear for a type keyword or typedef name.
is_type_token:
        cmp #TOK_KW_INT
        beq itt_yes
        cmp #TOK_KW_VOID
        beq itt_yes
        cmp #TOK_KW_CHAR
        beq itt_yes
        cmp #TOK_KW_LONG
        beq itt_yes
        cmp #TOK_KW_UNSIGNED
        beq itt_yes
        cmp #TOK_KW_SIGNED
        beq itt_yes
        cmp #TOK_KW_SHORT
        beq itt_yes
        cmp #TOK_KW_STRUCT
        beq itt_yes
        cmp #TOK_KW_FAR               ; D210: __far qualifier
        beq itt_yes
        cmp #TOK_IDENT
        beq itt_typedef
        sec
        rts
itt_typedef:
        jmp find_typedef
itt_yes:
        clc
        rts
ppf_err:
        sec
        rts

; parse_params: cur = '(' ; adds params to the var table as slots 0..n-1,
; then fixes their fp offsets (args pushed left-to-right); leaves cur at ')'
parse_params:
        jsr lexer_next_token
        stz param_cnt & $ffff
        stz param_unspec & $ffff
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne ppv_checkvoid
        inc param_unspec & $ffff
        jmp ppv_done
ppv_checkvoid:
        cmp #TOK_KW_VOID
        bne ppv_notvoid
        jsr lexer_save
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne ppv_restore
        jmp ppv_void
ppv_restore:
        jsr lexer_restore
        bra ppv_notvoid
ppv_notvoid:
ppv_l:  jsr parse_type_spec
        bcc ppv_tyok
        jmp ppv_err
ppv_tyok:
        sta decl_ty & $ffff
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne ppv_name
        lda decl_ty & $ffff
        jsr parse_ptr_stars
        bcc ppv_ptd
        jmp ppv_err
ppv_ptd:
        sta decl_ty & $ffff
ppv_name:
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq ppv_idok
        lda proto_flag & $ffff
        bne ppv_unnamed
        jmp ppv_err
ppv_unnamed:
        lda cur_tok & $ffff
        cmp #TOK_LBRACKET
        beq ppv_arr
        bra ppv_reg
ppv_idok:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_STAR
        beq ppv_post
        jmp ppv_arr
ppv_post:
        lda decl_ty & $ffff
        jsr parse_ptr_stars
        bcc ppv_pstd
        jmp ppv_err
ppv_pstd:
        sta decl_ty & $ffff
        bra ppv_reg
ppv_arr:
        lda cur_tok & $ffff
        cmp #TOK_LBRACKET
        beq ppv_arrgo
        jmp ppv_reg
ppv_arrgo:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RBRACKET
        beq ppv_arr_done
        cmp #TOK_INT
        beq ppv_arrsize
        jmp ppv_err
ppv_arrsize:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RBRACKET
        beq ppv_arrdone2
        jmp ppv_err
ppv_arrdone2:
ppv_arr_done:
        jsr lexer_next_token
        lda decl_ty & $ffff
        cmp #TY_CHAR
        beq ppv_arr_c
        cmp #TY_PCHAR
        beq ppv_arr_pc
        cmp #TY_PVOID
        beq ppv_arr_pv
        bra ppv_arr_i
ppv_arr_c:
        lda #TY_PCHAR
        bra ppv_arr_t
ppv_arr_pc:
        lda #TY_PPCHAR
        bra ppv_arr_t
ppv_arr_pv:
        lda #TY_PPVOID
        bra ppv_arr_t
ppv_arr_i:
        lda #TY_PINT
ppv_arr_t:
        sta decl_ty & $ffff
ppv_reg:
        lda decl_ty & $ffff
        cmp #TY_VOID
        bne ppv_reg_void_ok
        jmp ppv_err
ppv_reg_void_ok:
        cmp #TY_STRUCT
        bne ppv_reg_typeok
        ldx decl_aux & $ffff
        jsr get_type_size
        jeq ppv_err
        and #1
        jne ppv_err
        lda #TY_STRUCT
ppv_reg_typeok:
        ldx param_cnt & $ffff
        cpx #MAX_VARS
        bcs ppv_err
        sep #$20
        sta param_types & $ffff,x
        lda #0
        sta param_aux & $ffff,x
        lda decl_ty & $ffff
        cmp #TY_STRUCT
        beq ppv_paux
        cmp #TY_PSTRUCT
        beq ppv_paux
        cmp #TY_FARPTR           ; D210: far pointer param: packed elem/struct aux
        bne ppv_paux_done
ppv_paux:
        lda decl_aux & $ffff
        sta param_aux & $ffff,x
ppv_paux_done:
        rep #$30
        lda proto_flag & $ffff
        beq ppv_register
        jmp ppv_added
ppv_register:
        stz var_off_in & $ffff
        stz var_glob_in & $ffff ; params are frame slots, not globals (D148):
        lda decl_ty & $ffff
        sta var_ty_in & $ffff
        cmp #TY_STRUCT
        beq ppv_rstruct
        cmp #TY_PSTRUCT
        beq ppv_rstruct
        cmp #TY_FARPTR           ; D210: far pointer param slot: packed aux
        bne ppv_rz
ppv_rstruct:
        lda decl_aux & $ffff    ; struct or pointer: keep struct index
        sta var_aux_in & $ffff
        bra ppv_r1
ppv_rz: stz var_aux_in & $ffff
ppv_r1: lda var_ty_in & $ffff
        cmp #TY_LONG
        beq ppv_used
        cmp #TY_ULONG
        bne ppv_add
ppv_used:
        lda #1
        sta used_long & $ffff
ppv_add:
        jsr add_var
        bcs ppv_err
ppv_added:
        inc param_cnt & $ffff
        lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq ppv_c
        cmp #TOK_RPAREN
        beq ppv_done
ppv_err:
        sec
        rts
ppv_c:  jsr lexer_next_token
        jmp ppv_l
ppv_void:
        stz pb_valid & $ffff
ppv_done:                       ; leave cur = ')'
        lda proto_flag & $ffff
        beq ppv_offsets
        clc
        rts
ppv_offsets:
        stz var_idx & $ffff
ppv_fx: lda var_idx & $ffff
        cmp param_cnt & $ffff
        bcs ppv_fxd
        lda call_far & $ffff           ; D210: JSL pushes a 3-byte return, so
        beq ppv_fb5                    ; far-call params start at _fp+6, not +5
        lda #6
        bra ppv_fbset
ppv_fb5: lda #5
ppv_fbset:
        sta tmp_a & $ffff
        lda var_idx & $ffff
        inc a
        sta tmp_b & $ffff
ppv_sz:
        lda tmp_b & $ffff
        cmp param_cnt & $ffff
        bcs ppv_so
        lda fn_var_base & $ffff
        clc
        adc tmp_b & $ffff
        jsr get_var_size
        clc
        adc tmp_a & $ffff
ppv_sn:
        sta tmp_a & $ffff
        inc tmp_b & $ffff
        bra ppv_sz
ppv_so:
        lda tmp_a & $ffff
        lda fn_var_base & $ffff
        clc
        adc var_idx & $ffff
        sta tmp_r & $ffff
        lda tmp_a & $ffff
        jsr set_var_off
        inc var_idx & $ffff
        bra ppv_fx
ppv_fxd:
        clc
        rts

; set_var_off: A = fp offset, tmp_r = slot -> var_offs[slot] = A
set_var_off:
        sta tmp_a & $ffff
        lda tmp_r & $ffff
        asl a
        clc
        adc #(var_offs & $ffff)
        sta tmp_b & $ffff
        ldy #0
        lda tmp_a & $ffff
        sta (tmp_b & $ffff),y
        rts

; parse_ptr_stars: A = base type, cur = '*'; consumes one or two stars.
; Supports char**, void**, and single-level pointers to other scalar types.
parse_ptr_stars:
        sta ptr_base & $ffff
        lda far_qual & $ffff           ; D210: consume qualifier on any star
        stz far_qual & $ffff
        beq pps_near
        jmp pps_far
pps_near:
        jsr lexer_next_token
        lda ptr_base & $ffff
        cmp #TY_CHAR
        beq pps_char
        cmp #TY_VOID
        beq pps_void
        cmp #TY_PCHAR
        beq pps_ppchar_direct
        cmp #TY_PVOID
        beq pps_ppvoid_direct
        cmp #TY_PINT
        jeq pps_err
        cmp #TY_PSTRUCT
        jeq pps_err
        cmp #TY_PPCHAR
        jeq pps_err
        cmp #TY_PPVOID
        jeq pps_err
        cmp #TY_LONG
        jeq pps_err
        cmp #TY_ULONG
        jeq pps_err
        cmp #TY_STRUCT
        beq pps_struct           ; struct Name * -> TY_PSTRUCT (D156 Step D)
        lda #TY_PINT
        bra pps_first
pps_struct:
        lda #TY_PSTRUCT
        bra pps_first
pps_char:
        lda #TY_PCHAR
        bra pps_first
pps_void:
        lda #TY_PVOID
        bra pps_first
pps_ppchar_direct:
        lda #TY_PPCHAR
        bra pps_last
pps_ppvoid_direct:
        lda #TY_PPVOID
pps_last:
        sta ptr_base & $ffff
        lda cur_tok & $ffff
        cmp #TOK_STAR
        jeq pps_err
        jmp pps_done
pps_first:
        sta ptr_base & $ffff
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne pps_done
        lda ptr_base & $ffff
        cmp #TY_PCHAR
        beq pps_ppchar
        cmp #TY_PVOID
        beq pps_ppvoid
        bra pps_err
pps_ppchar:
        lda #TY_PPCHAR
        bra pps_second
pps_ppvoid:
        lda #TY_PPVOID
pps_second:
        sta ptr_base & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_STAR
        beq pps_err
        bra pps_done             ; D210: don't fall through into the far path
pps_far:                          ; D210: __far single star -> TY_FARPTR
        jsr lexer_next_token     ; past '*'
        lda cur_tok & $ffff
        cmp #TOK_STAR
        beq pps_err              ; no far-to-far / double stars
        lda ptr_base & $ffff
        cmp #TY_CHAR
        beq pps_fscalar
        cmp #TY_INT
        beq pps_fscalar
        cmp #TY_UINT
        beq pps_fscalar
        cmp #TY_VOID
        beq pps_fscalar
        cmp #TY_STRUCT
        beq pps_fstruct
        jmp pps_err              ; no far pointers to long/pointer/array types
pps_fscalar:
        sta decl_aux & $ffff     ; packed aux = elem type (low nibble)
        bra pps_fset
pps_fstruct:
        lda decl_aux & $ffff     ; struct index -> packed aux = elem | idx<<4
        and #$000F
        asl a
        asl a
        asl a
        asl a
        ora #TY_STRUCT
        sta decl_aux & $ffff
pps_fset:
        lda #1
        sta used_far & $ffff
        sta used_long & $ffff    ; far arithmetic rides the 32-bit helpers
        lda #TY_FARPTR
        sta ptr_base & $ffff
        bra pps_done
pps_done:
        lda ptr_base & $ffff
        clc
        rts
pps_err:
        sec
        rts

pts_typedef:
        jsr find_typedef
        bcs pts_no
        sta decl_ty & $ffff
        asl a
        tax
        lda typedef_aux & $ffff,x
        sta decl_aux & $ffff
        lda decl_ty & $ffff
        tax
        sep #$20
        lda typedef_tys & $ffff,x
        rep #$30
        and #$00FF
        sta decl_ty & $ffff
        jsr lexer_next_token
        lda decl_ty & $ffff
        clc
        rts
pts_no: sec
        rts

; parse_type_spec: cur = first type keyword -> A = TY_*, consumes type tokens
parse_type_spec:
        stz decl_aux & $ffff    ; cleared; parse_struct_spec sets it for TY_STRUCT
        stz far_qual & $ffff    ; D210: __far qualifier (consumed by stars)
pts_re: lda cur_tok & $ffff
        cmp #TOK_KW_FAR
        beq pts_far
        cmp #TOK_KW_VOID
        beq pts_void
        cmp #TOK_KW_CHAR
        beq pts_char
        cmp #TOK_KW_INT
        beq pts_int
        cmp #TOK_KW_LONG
        beq pts_long
        cmp #TOK_KW_UNSIGNED
        jeq pts_uns
        cmp #TOK_KW_SHORT
        beq pts_short
        cmp #TOK_KW_SIGNED
        beq pts_signed
        cmp #TOK_KW_STRUCT
        beq pts_struct
        cmp #TOK_IDENT
        bne pts_not_ident
        jmp pts_typedef
pts_far:                          ; D210: __far seen; re-dispatch on next token
        lda #1
        sta far_qual & $ffff
        jsr lexer_next_token
        bra pts_re
pts_not_ident:
        sec
        rts
pts_struct:
        jmp parse_struct_spec
pts_char:
        lda #TY_CHAR
        jmp pts_done
pts_void:
        lda #TY_VOID
        jmp pts_done
pts_int:
        lda #TY_INT
        jmp pts_done
pts_short:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_KW_INT
        beq pts_int2
        lda #TY_INT
        clc
        rts
pts_int2:
        jsr lexer_next_token
        lda #TY_INT
        clc
        rts
pts_signed:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_KW_INT
        beq pts_int2
        lda cur_tok & $ffff
        cmp #TOK_KW_LONG
        beq pts_long
        lda #TY_INT
        clc
        rts
pts_long:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_KW_INT
        beq pts_long2
        lda #TY_LONG
        clc
        rts
pts_long2:
        jsr lexer_next_token
        lda #TY_LONG
        clc
        rts
pts_uns:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_KW_LONG
        beq pts_ulong
        cmp #TOK_KW_INT
        beq pts_uint
        lda #TY_UINT
        clc
        rts
pts_ulong:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_KW_INT
        beq pts_ulong2
        lda #TY_ULONG
        clc
        rts
pts_ulong2:
        jsr lexer_next_token
        lda #TY_ULONG
        clc
        rts
pts_uint:
        jsr lexer_next_token
        lda #TY_UINT
        clc
        rts
pts_done:
        pha                     ; keep the type in A across the lexer call (D138)
        jsr lexer_next_token
        pla
        clc
        rts

find_typedef:
        lda typedef_cnt & $ffff
        pha
        lda #(typedef_names & $ffff)
        bra find_named

; find_struct: cur_tok_str = name -> A = struct index, C=1 if not found
find_struct:
        lda struct_cnt & $ffff
        pha
        lda #(struct_names & $ffff)
find_named:
        pha
        stz tmp_r & $ffff
fnm_l:  lda tmp_r & $ffff
        cmp 3,s
        bcs fnm_no
        lda tmp_r & $ffff
        asl a
        asl a
        asl a
        asl a
        sta tmp_a & $ffff
        lda 1,s
        clc
        adc tmp_a & $ffff
        sta tmp_a & $ffff
        ldy #0
        sep #$20
fnm_cmp: lda (tmp_a & $ffff),y
        cmp cur_tok_str & $ffff,y
        bne fnm_next
        cmp #0
        beq fnm_found
        iny
        cpy #VAR_LEN
        bcc fnm_cmp
fnm_found:
        rep #$30
        pla
        pla
        lda tmp_r & $ffff
        clc
        rts
fnm_next: rep #$30
        inc tmp_r & $ffff
        bra fnm_l
fnm_no: rep #$30
        pla
        pla
        lda tmp_r & $ffff
        sec
        rts

parse_typedef:
        jsr lexer_next_token
        jsr parse_type_spec
        bcs td_err
        sta decl_ty & $ffff
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne td_name
        lda decl_ty & $ffff
        jsr parse_ptr_stars
        bcs td_err
        sta decl_ty & $ffff
td_name:
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        bne td_err
        jsr add_typedef
        bcs td_err
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        bne td_err
        jsr lexer_next_token
        clc
        rts
td_err: sec
        rts

; -------------------------------------------------------------------
; Struct support (D153 Step A): parse struct definitions and references
; -------------------------------------------------------------------

; find_member: A = struct index, cur_tok_str = member name
; Returns: C=0 and fm_off=byte offset, fm_ty=member type if found; C=1 if not.
find_member:
        sta fm_struct & $ffff
        ; compute member range [base, base+count)
        asl a
        sta tmp_a & $ffff       ; idx*2
        clc
        adc #(struct_mbase & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y   ; A = member base index
        sta fm_cur & $ffff
        ; recompute for mcnt: idx*2 + struct_mcnt
        lda fm_struct & $ffff
        asl a
        clc
        adc #(struct_mcnt & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y   ; A = member count
        clc
        adc fm_cur & $ffff      ; A = end index (base + count)
        sta fm_end & $ffff
fm_loop:
        lda fm_cur & $ffff
        cmp fm_end & $ffff
        bcs fm_notfound
        ; compare name: memb_names[fm_cur * VAR_LEN] vs cur_tok_str
        lda fm_cur & $ffff
        asl a
        asl a
        asl a
        asl a                   ; idx * VAR_LEN(16)
        clc
        adc #(memb_names & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
fm_cmp: lda (tmp_a & $ffff),y
        cmp cur_tok_str & $ffff,y
        bne fm_next
        cmp #0
        beq fm_found
        iny
        cpy #VAR_LEN
        bcc fm_cmp
fm_found:
        rep #$30
        ; load offset: memb_offs[fm_cur * 2]
        lda fm_cur & $ffff
        asl a
        clc
        adc #(memb_offs & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y
        sta fm_off & $ffff
        ; load type: memb_tys[fm_cur]
        lda fm_cur & $ffff
        clc
        adc #(memb_tys & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
        lda (tmp_a & $ffff),y
        and #$00FF
        rep #$30
        sta fm_ty & $ffff
        clc
        rts
fm_next: rep #$30
        inc fm_cur & $ffff
        bra fm_loop
fm_notfound:
        rep #$30
        sec
        rts

; get_type_size: A = type, X = aux -> A = size in bytes
get_type_size:
        cmp #TY_LONG
        beq gts_4
        cmp #TY_ULONG
        beq gts_4
        cmp #TY_STRUCT
        beq gts_struct
        cmp #TY_ACHAR
        beq gts_aux
        cmp #TY_AINT
        beq gts_aux
        cmp #TY_FARPTR
        beq gts_4               ; D210: far pointer cell = off u16 + bank u16
        cmp #TY_CHAR
        beq gts_1               ; D227: true 8-bit scalar char
        lda #2                  ; int, pointers: 2 bytes
        rts
gts_1:  lda #1
        rts
gts_4:  lda #4
        rts
gts_aux: txa                    ; array: aux = byte count
        rts
gts_struct:
        ; aux = struct index -> size = struct_sizes[aux]
        txa
        asl a
        clc
        adc #(struct_sizes & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y
        rts

; parse_struct_spec: cur = TOK_KW_STRUCT
;   struct IDENT '{' member_decls '}'  -> define struct, A = TY_STRUCT, X = idx
;   struct IDENT                        -> reference,   A = TY_STRUCT, X = idx
; Returns C=1 on error. On success A = TY_STRUCT, X = struct index (aux).
parse_struct_spec:
        jsr lexer_next_token    ; past 'struct'
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq pss_name
        sec                     ; anonymous struct not supported in Step A
        rts
pss_name:
        ; save the struct name
        ldy #0
pss_cp: lda cur_tok_str & $ffff,y
        and #$00FF
        sta var_name_sv & $ffff,y
        beq pss_cpd
        iny
        cpy #VAR_LEN-1
        bcc pss_cp
        lda #0
        sta var_name_sv & $ffff,y
pss_cpd:
        jsr lexer_next_token    ; past IDENT
        lda cur_tok & $ffff
        cmp #TOK_LBRACE
        beq pss_def
        ; reference: struct Name — look up in table. Preserve the token
        ; after the tag: for 'struct Name var' it is the declarator name.
        ldy #0
pss_svp: lda cur_tok_str & $ffff,y
        and #$00FF
        sta struct_decl_str & $ffff,y
        beq pss_svpd
        iny
        cpy #VAR_LEN-1
        bcc pss_svp
        lda #0
        sta struct_decl_str & $ffff,y
pss_svpd:
        ; restore name into cur_tok_str for find_struct
        ldy #0
pss_rcp: lda var_name_sv & $ffff,y
        and #$00FF
        sta cur_tok_str & $ffff,y
        beq pss_rcpd
        iny
        cpy #VAR_LEN-1
        bcc pss_rcp
        lda #0
        sta cur_tok_str & $ffff,y
pss_rcpd:
        jsr find_struct
        bcc pss_ref_ok
        sec                     ; undefined struct
        rts
pss_ref_ok:
        sta decl_aux & $ffff    ; preserve index across the string restore
        ; restore the declarator token string clobbered by the tag lookup
        ldy #0
pss_rsp: lda struct_decl_str & $ffff,y
        and #$00FF
        sta cur_tok_str & $ffff,y
        beq pss_rspd
        iny
        cpy #VAR_LEN-1
        bcc pss_rsp
        lda #0
        sta cur_tok_str & $ffff,y
pss_rspd:
        ldx decl_aux & $ffff    ; X = struct index (aux)
        lda #TY_STRUCT
        clc
        rts
pss_def:
        ; struct Name { ... } — definition
        ; check for duplicate
        ldy #0
pss_dcp: lda var_name_sv & $ffff,y
        and #$00FF
        sta cur_tok_str & $ffff,y
        beq pss_dcpd
        iny
        cpy #VAR_LEN-1
        bcc pss_dcp
        lda #0
        sta cur_tok_str & $ffff,y
pss_dcpd:
        jsr find_struct
        bcs pss_not_dup         ; not found -> proceed with definition
        sec                     ; found -> duplicate error
        rts
pss_not_dup:
        ; register new struct
        lda struct_cnt & $ffff
        cmp #MAX_STRUCTS
        bcc pss_reg_ok
        sec                     ; struct table full
        rts
pss_reg_ok:
        sta cur_struct & $ffff
        ; copy name into struct_names[idx*VAR_LEN]
        lda cur_struct & $ffff
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(struct_names & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
pss_ncp: lda var_name_sv & $ffff,y
        sta (tmp_a & $ffff),y
        beq pss_ncpd
        iny
        cpy #VAR_LEN-1
        bcc pss_ncp
        lda #0
        sta (tmp_a & $ffff),y
pss_ncpd:
        rep #$30
        ; record member base = memb_cnt
        lda cur_struct & $ffff
        asl a
        clc
        adc #(struct_mbase & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda memb_cnt & $ffff
        sta (tmp_a & $ffff),y
        ; zero member count and running offset
        lda cur_struct & $ffff
        asl a
        clc
        adc #(struct_mcnt & $ffff)
        sta tmp_a & $ffff
        lda #0
        sta (tmp_a & $ffff),y
        stz cur_memb_off & $ffff
        jsr lexer_next_token    ; past '{'
        ; parse member declarations until '}'
pss_ml: lda cur_tok & $ffff
        cmp #TOK_RBRACE
        beq pss_mdone
        jsr parse_struct_member
        bcc pss_ml
        sec
        rts
pss_mdone:
        jsr lexer_next_token    ; past '}'
        ; store total size = cur_memb_off, rounded up to even (D227: char
        ; members are 1 B; struct sizes must stay even for frame/param slots)
        lda cur_struct & $ffff
        asl a
        clc
        adc #(struct_sizes & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda cur_memb_off & $ffff
        inc a
        and #$FFFE
        sta (tmp_a & $ffff),y
        ; increment struct_cnt
        inc struct_cnt & $ffff
        ; return TY_STRUCT with aux = struct index
        ldx cur_struct & $ffff
        stx decl_aux & $ffff
        lda #TY_STRUCT
        clc
        rts

; parse_struct_member: parse one member declaration inside a struct.
;   type_spec IDENT ';'  — adds member to current struct, advances offset.
; Returns C=1 on error, C=0 on success (cur_tok past ';').
parse_struct_member:
        jsr parse_type_spec
        bcc psm_tyok
        sec
        rts
psm_tyok:
        ; A = member type. Struct by value rejected; pointer OK (D156 Step D).
        cmp #TY_STRUCT
        bne psm_nostruct
        ldx cur_tok & $ffff
        cpx #TOK_STAR
        beq psm_nostruct         ; A still = TY_STRUCT; parse_ptr_stars maps it
        sec
        rts
psm_nostruct:
        sta tmp_r & $ffff       ; save member type
        ; handle pointer stars
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne psm_name
        lda tmp_r & $ffff
        jsr parse_ptr_stars
        bcc psm_ptr
        sec
        rts
psm_ptr:
        sta tmp_r & $ffff
psm_name:
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq psm_ident
        sec
        rts
psm_ident:
        ; compute member size from type
        lda tmp_r & $ffff
        ldx #0                  ; aux = 0 for scalars
        jsr get_type_size
        sta tmp_b & $ffff       ; save member size
        ; align offset up to 2 bytes (D227: char members are 1 B, so
        ; cur_memb_off can be odd — align-down would overlap members)
        lda cur_memb_off & $ffff
        inc a
        and #$FFFE
        sta cur_memb_off & $ffff
        ; record member: index = memb_cnt
        lda memb_cnt & $ffff
        ; check member table capacity
        ; max = MAX_STRUCTS * MAX_MEMBERS
        cmp #(MAX_STRUCTS * MAX_MEMBERS)
        bcc psm_cap_ok
        sec                     ; member table full
        rts
psm_cap_ok:
        ; store name: memb_names[memb_cnt * VAR_LEN]
        pha                     ; save memb_cnt
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(memb_names & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
psm_ncp: lda cur_tok_str & $ffff,y
        sta (tmp_a & $ffff),y
        beq psm_ncpd
        iny
        cpy #VAR_LEN-1
        bcc psm_ncp
        lda #0
        sta (tmp_a & $ffff),y
psm_ncpd:
        rep #$30
        pla                     ; restore memb_cnt
        ; store offset: memb_offs[memb_cnt * 2]
        pha
        asl a
        clc
        adc #(memb_offs & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda cur_memb_off & $ffff
        sta (tmp_a & $ffff),y
        pla
        ; store type: memb_tys[memb_cnt]
        clc
        adc #(memb_tys & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
        lda tmp_r & $ffff
        sta (tmp_a & $ffff),y
        rep #$30
        ; advance: memb_cnt++, cur_struct's mcnt++, cur_memb_off += size
        inc memb_cnt & $ffff
        lda cur_struct & $ffff
        asl a
        clc
        adc #(struct_mcnt & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y
        inc a
        sta (tmp_a & $ffff),y
        lda cur_memb_off & $ffff
        clc
        adc tmp_b & $ffff
        sta cur_memb_off & $ffff
        ; consume member name and expect ';'
        jsr lexer_next_token    ; past IDENT
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq psm_semi
        sec
        rts
psm_semi:
        jsr lexer_next_token    ; past ';'
        clc
        rts

; parse_global_decl: type declarator (',' declarator)* ';'
; registers globals (var_glob=1) and emits their DATA records inline
parse_global_decl:
        jsr parse_type_spec
        bcc pgt0
        jmp pg_err
pgt0:
        sta decl_ty & $ffff            ; base type
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne pg_l
        lda decl_ty & $ffff
        jsr parse_ptr_stars
        bcc pg_st
        jmp pg_err
pg_st:  sta decl_ty & $ffff            ; pointer type becomes the base type
        jmp pg_l
pg_l:   lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq pg_1x
        jmp pg_err
pg_1x:  lda #1
        sta var_glob_in & $ffff
        stz var_off_in & $ffff
        jsr lexer_next_token          ; past IDENT
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne pg_ns
        lda decl_ty & $ffff
        jsr parse_ptr_stars
        bcc pg_pt
        jmp pg_err
pg_pt:  sta var_ty_in & $ffff
        cmp #TY_PSTRUCT
        beq pg_ptaux
        cmp #TY_FARPTR           ; D210: far pointer: keep packed elem/struct aux
        bne pg_ptz
pg_ptaux:
        lda decl_aux & $ffff    ; pointer to struct: keep struct index (D156)
        sta var_aux_in & $ffff
        bra pg_pt1
pg_ptz: stz var_aux_in & $ffff
pg_pt1: jsr add_var
        bcc pg_ok1
        jmp pg_err
pg_ok1: lda var_cnt & $ffff
        dec a
        sta cur_slot & $ffff
        jsr emit_global_decl
        jmp pg_nx
pg_ns:  lda cur_tok & $ffff
        cmp #TOK_LBRACKET
        beq pg_arr
        jmp pg_sc
pg_arr:
        lda decl_ty & $ffff
        cmp #TY_LONG
        bne pgt3
        jmp pg_err
pgt3:   cmp #TY_ULONG
        bne pgt4
        jmp pg_err
pgt4:   jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_INT
        beq pg_ok2
        jmp pg_err
pg_ok2: lda num_val & $ffff
        sta init_count & $ffff
        sta var_aux_in & $ffff
        sta tmp_b & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RBRACKET
        beq pgt5
        jmp pg_err
pgt5:   jsr lexer_next_token
        lda decl_ty & $ffff
        cmp #TY_CHAR
        bne pg_ai
        lda #TY_ACHAR
        lda tmp_b & $ffff
        inc a
        bra pg_arrsz
pg_ai:  lda #TY_AINT
        lda tmp_b & $ffff
        asl a
pg_arrsz:
        and #$FFFE
        sta tmp_r & $ffff
        sta var_aux_in & $ffff       ; store byte count in aux
        lda decl_ty & $ffff
        cmp #TY_CHAR
        bne pg_ai2
        lda #TY_ACHAR
        bra pg_ty2
pg_ai2: lda #TY_AINT
pg_ty2: sta var_ty_in & $ffff
        jsr add_var
        bcs pg_err
        lda var_cnt & $ffff
        dec a
        sta cur_slot & $ffff
        jsr emit_global_decl
        bra pg_nx
pg_sc:  lda decl_ty & $ffff
        cmp #TY_VOID
        bne pg_scok
        jmp pg_err
pg_scok:
        sta var_ty_in & $ffff
        cmp #TY_STRUCT
        beq pg_struct
        cmp #TY_PSTRUCT
        beq pg_struct           ; struct Name *p: aux = struct index (D156)
        cmp #TY_FARPTR
        beq pg_struct           ; D221: __far T *p: keep packed elem/struct aux
        cmp #TY_LONG
        beq pg_ul
        cmp #TY_ULONG
        beq pg_ul
        bra pg_scn
pg_struct:
        lda decl_aux & $ffff
        sta var_aux_in & $ffff
        jsr add_var
        bcs pg_err
        lda var_cnt & $ffff
        dec a
        sta cur_slot & $ffff
        jsr emit_global_decl
        bra pg_nx
pg_ul:  lda #1
        sta used_long & $ffff
pg_scn: stz var_aux_in & $ffff
        jsr add_var
        bcs pg_err
        lda var_cnt & $ffff
        dec a
        sta cur_slot & $ffff
        jsr emit_global_decl
pg_nx:
pg_noinit:
        lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq pg_c
        cmp #TOK_SEMI
        beq pg_ok
pg_err: sec
        rts
pg_c:   jsr lexer_next_token
        jmp pg_l
pg_ok:  jsr lexer_next_token
        clc
        rts

; Initialized globals are emitted in DATA; unsupported nonconstant values fail.
emit_global_decl:
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        beq egd_init
        lda cur_slot & $ffff
        jsr get_var_ty
        cmp #TY_ACHAR
        beq egd_array_zero
        cmp #TY_AINT
        beq egd_array_zero
        cmp #TY_STRUCT
        beq egd_struct_zero
        jmp emit_gvar_scalar
egd_struct_zero:
        jmp emit_gvar_struct
egd_array_zero:
        jmp emit_gvar_array
egd_init:
        lda cur_slot & $ffff
        sta init_slot & $ffff
        jsr get_var_ty
        sta init_ty & $ffff
        cmp #TY_STRUCT
        bne egd_init_scalar
        jmp fail_syntax          ; aggregate initializers are not supported
egd_init_scalar:
        lda #1
        sta init_global & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_STRING
        bne egd_label
        lda init_ty & $ffff
        cmp #TY_PCHAR
        beq egd_ptr_string
        cmp #TY_PVOID
        beq egd_ptr_string
        cmp #TY_FARPTR           ; D221: __far char *s = "..."
        bne egd_label
        lda init_slot & $ffff
        jsr get_var_aux
        and #$000F               ; packed element type
        cmp #TY_CHAR
        beq egd_ptr_string
        cmp #TY_VOID
        bne egd_label
egd_ptr_string:
        jmp egd_string_ptr
egd_label:
        ldx #(as_seg_data & $ffff)
        ldy #as_seg_data_len
        jsr write_out
        lda init_slot & $ffff
        jsr emit_sym_label
        lda init_ty & $ffff
        cmp #TY_ACHAR
        beq egd_array
        cmp #TY_AINT
        beq egd_array
        lda cur_tok & $ffff
        cmp #TOK_AND
        beq egd_address
        jsr parse_init_const
        ldx init_ty & $ffff
        cpx #TY_CHAR
        bne egd_scalar_value
        and #$00FF               ; D227: scalar char init is a single .byte
        sta init_value & $ffff
        ldx #(as_byte_pre & $ffff)
        ldy #as_byte_pre_len
        jsr write_out
        lda init_value & $ffff
        jsr emit_dec16
        jsr emit_init_newline
        bra egd_done
egd_scalar_value:
        sta init_value & $ffff
        ldx #(as_word_pre & $ffff)
        ldy #as_word_pre_len
        jsr write_out
        lda init_value & $ffff
        jsr emit_dec16
        jsr emit_init_newline
        lda init_ty & $ffff
        jsr is32ty
        beq egd_done
        ldx #(as_word_pre & $ffff)
        ldy #as_word_pre_len
        jsr write_out
        lda init_negative & $ffff
        beq egd_hi_zero
        lda init_value & $ffff
        beq egd_hi_zero
        lda #$FFFF
        bra egd_hi
egd_hi_zero:
        lda #0
egd_hi: jsr emit_dec16
        jsr emit_init_newline
        bra egd_done
egd_array:
        jsr parse_array_init
egd_done:
        ldx #(as_seg_code & $ffff)
        ldy #as_seg_code_len
        jmp write_out
egd_address:
        lda init_ty & $ffff
        cmp #TY_PCHAR
        beq egd_address_ok
        cmp #TY_PINT
        beq egd_address_ok
        cmp #TY_PVOID
        beq egd_address_ok
        cmp #TY_PPCHAR
        beq egd_address_ok
        cmp #TY_PPVOID
        beq egd_address_ok
        cmp #TY_FARPTR           ; D220: __far T *p = &g; -> .dword _g
        beq egd_address_ok
        jmp fail_syntax
egd_address_ok:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq egd_address_name
        jmp fail_syntax
egd_address_name:
        lda init_ty & $ffff
        cmp #TY_FARPTR           ; D220: far cell [off u16][bank u16]
        bne ean_word
        ldx #(as_dword_pre & $ffff)
        ldy #as_dword_pre_len
        bra ean_pre
ean_word:
        ldx #(as_word_pre & $ffff)
        ldy #as_word_pre_len
ean_pre:
        jsr write_out
        ldx #(as_uscore & $ffff)
        ldy #as_uscore_len
        jsr write_out
        ldx #(cur_tok_str & $ffff)
        jsr emit_strz
        jsr emit_init_newline
        jsr lexer_next_token
        bra egd_done
egd_string_ptr:
        lda init_ty & $ffff         ; D221: remember far cell for egd_str_end
        cmp #TY_FARPTR
        beq esp_far
        stz init_far & $ffff
        bra esp_go
esp_far:
        lda #1
        sta init_far & $ffff
esp_go:
        ldx #(as_seg_data & $ffff)
        ldy #as_seg_data_len
        jsr write_out
        jsr emit_init_string_label
        ldx #(as_colon & $ffff)
        ldy #as_colon_len
        jsr write_out
        jsr emit_init_newline
        lda #TY_ACHAR
        sta init_ty & $ffff
        stz init_index & $ffff
        lda num_val & $ffff
        sta init_strlen & $ffff
egd_str_loop:
        lda init_index & $ffff
        cmp init_strlen & $ffff
        bcs egd_str_end
        tax
        sep #$20
        lda cur_tok_str & $ffff,x
        rep #$30
        and #$00FF
        jsr emit_init_value
        inc init_index & $ffff
        bra egd_str_loop
egd_str_end:
        lda #0
        jsr emit_init_value
        lda init_slot & $ffff
        jsr emit_sym_label
        lda init_far & $ffff         ; D221: far cell -> .dword _str<N>
        beq esw_word
        ldx #(as_dword_pre & $ffff)
        ldy #as_dword_pre_len
        bra esw_pre
esw_word:
        ldx #(as_word_pre & $ffff)
        ldy #as_word_pre_len
esw_pre:
        jsr write_out
        jsr emit_init_string_label
        jsr emit_init_newline
        inc str_cnt & $ffff
        jsr lexer_next_token
        jmp egd_done
emit_init_string_label:
        ldx #(as_uscore & $ffff)
        ldy #as_uscore_len
        jsr write_out
        ldx #(str_prefix & $ffff)
        jsr emit_strz
        lda str_cnt & $ffff
        jmp emit_dec16

; 16-bit integer constant expressions for static initializers.
parse_init_const:
        stz init_negative & $ffff
        jmp pic_add
pic_add:
        jsr pic_mul
pic_add_loop:
        ldx cur_tok & $ffff
        cpx #TOK_PLUS
        beq pic_add_op
        cpx #TOK_MINUS
        bne pic_add_done
pic_add_op:
        pha
        phx
        lda init_ty & $ffff
        jsr is32ty
        beq pic_add_width_ok
        jmp fail_syntax
pic_add_width_ok:
        jsr lexer_next_token
        jsr pic_mul
        sta init_rhs & $ffff
        plx
        pla
        cpx #TOK_PLUS
        bne pic_sub
        clc
        adc init_rhs & $ffff
        bra pic_add_sign
pic_sub:
        sec
        sbc init_rhs & $ffff
pic_add_sign:
        jsr pic_set_sign
        bra pic_add_loop
pic_add_done:
        rts
pic_mul:
        jsr pic_unary
pic_mul_loop:
        ldx cur_tok & $ffff
        cpx #TOK_STAR
        bne pic_mul_done
        pha
        lda init_ty & $ffff
        jsr is32ty
        beq pic_mul_width_ok
        jmp fail_syntax
pic_mul_width_ok:
        jsr lexer_next_token
        jsr pic_unary
        sta init_rhs & $ffff
        pla
        sta init_lhs & $ffff
        stz init_product & $ffff
pic_mul_bits:
        lda init_rhs & $ffff
        beq pic_mul_result
        lsr init_rhs & $ffff
        bcc pic_mul_shift
        lda init_product & $ffff
        clc
        adc init_lhs & $ffff
        sta init_product & $ffff
pic_mul_shift:
        asl init_lhs & $ffff
        bra pic_mul_bits
pic_mul_result:
        lda init_product & $ffff
        jsr pic_set_sign
        bra pic_mul_loop
pic_mul_done:
        rts
pic_set_sign:
        stz init_negative & $ffff
        cmp #$8000
        bcc pic_sign_done
        inc init_negative & $ffff
pic_sign_done:
        rts
pic_unary:
        lda cur_tok & $ffff
        cmp #TOK_MINUS
        bne pic_plus
        jsr lexer_next_token
        jsr pic_unary
        eor #$FFFF
        inc a
        beq pic_neg_done
        pha
        lda init_negative & $ffff
        eor #1
        sta init_negative & $ffff
        pla
pic_neg_done:
        rts
pic_plus:
        cmp #TOK_PLUS
        bne pic_value
        jsr lexer_next_token
        jmp pic_unary
pic_value:
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq pic_paren
        cmp #TOK_INT
        beq pic_num
        cmp #TOK_CHARLIT
        beq pic_num
        jmp fail_syntax
pic_num:
        lda num_val & $ffff
        pha
        jsr lexer_next_token
        pla
        rts
pic_paren:
        jsr lexer_next_token
        jsr pic_add
        pha
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        beq pic_close
        jmp fail_syntax
pic_close:
        jsr lexer_next_token
        pla
        rts

; Array initializers accept a brace list or a string for char arrays.
; init_count is the declared element count, not the padded storage size.
parse_array_init:
        stz init_index & $ffff
        lda cur_tok & $ffff
        cmp #TOK_STRING
        bne pai_brace
        lda init_ty & $ffff
        cmp #TY_ACHAR
        beq pai_string
        jmp fail_syntax
pai_string:
        lda num_val & $ffff
        cmp init_count & $ffff
        beq pai_str_size_ok
        bcc pai_str_size_ok
        jmp fail_syntax
pai_str_size_ok:
        sta init_strlen & $ffff
pai_str_loop:
        lda init_index & $ffff
        cmp init_strlen & $ffff
        bcs pai_str_done
        tax
        sep #$20
        lda cur_tok_str & $ffff,x
        rep #$30
        and #$00FF
        jsr emit_init_value
        inc init_index & $ffff
        bra pai_str_loop
pai_str_done:
        jsr lexer_next_token
        jmp pai_fill
pai_brace:
        cmp #TOK_LBRACE
        beq pai_start
        jmp fail_syntax
pai_start:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RBRACE
        bne pai_item
        jmp fail_syntax
pai_item:
        lda init_index & $ffff
        cmp init_count & $ffff
        bcc pai_item_ok
        jmp fail_syntax
pai_item_ok:
        lda init_global & $ffff
        bne pai_const
        jsr parse_expr
        jsr emit_init_store
        bra pai_next
pai_const:
        jsr parse_init_const
        jsr emit_init_value
pai_next:
        inc init_index & $ffff
        lda cur_tok & $ffff
        cmp #TOK_RBRACE
        beq pai_close
        cmp #TOK_COMMA
        beq pai_comma
        jmp fail_syntax
pai_comma:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RBRACE
        bne pai_item
pai_close:
        jsr lexer_next_token
pai_fill:
        lda init_index & $ffff
        cmp init_count & $ffff
        bcs pai_pad
        lda #0
        jsr emit_init_value
        inc init_index & $ffff
        bra pai_fill
pai_pad:
        lda init_global & $ffff
        beq pai_done
        lda init_ty & $ffff
        cmp #TY_ACHAR
        bne pai_done
        lda init_count & $ffff
        and #1
        beq pai_done
        lda #0
        jsr emit_init_value
pai_done:
        rts

; Emit a constant element globally, or load it and store to the local array.
emit_init_value:
        sta init_value & $ffff
        lda init_global & $ffff
        beq eiv_local
        lda init_ty & $ffff
        cmp #TY_ACHAR
        bne eiv_word
        ldx #(as_byte_pre & $ffff)
        ldy #as_byte_pre_len
        jsr write_out
        lda init_value & $ffff
        and #$00FF
        bra eiv_number
eiv_word:
        ldx #(as_word_pre & $ffff)
        ldy #as_word_pre_len
        jsr write_out
        lda init_value & $ffff
eiv_number:
        jsr emit_dec16
        jmp emit_init_newline
eiv_local:
        ldx #(as_lda_pre & $ffff)
        ldy #as_lda_pre_len
        jsr write_out
        lda init_value & $ffff
        jsr emit_hex16
        jsr emit_init_newline
        jmp emit_init_store

; Runtime A holds the element value. Calculate its bank-zero frame address.
emit_init_store:
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        lda init_slot & $ffff
        jsr slot_off16
        clc
        adc init_index & $ffff
        ldx init_ty & $ffff
        cpx #TY_AINT
        bne eis_offset
        clc
        adc init_index & $ffff
eis_offset:
        jsr emit_fp_plus
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        lda init_ty & $ffff
        cmp #TY_ACHAR
        beq eis_byte
        jmp emit_sta_at_word_b0
eis_byte:
        jmp emit_sta_at_char_b0

emit_init_newline:
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out

; emit_gvar_scalar: cur_slot = global scalar -> "DATA: _name: .word 0 : CODE"
emit_gvar_scalar:
        ldx #(as_seg_data & $ffff)
        ldy #as_seg_data_len
        jsr write_out
        lda cur_slot & $ffff
        jsr emit_sym_label
        lda cur_slot & $ffff
        jsr get_var_ty
        cmp #TY_CHAR             ; D227: true 8-bit scalar char -> .byte slot
        beq egs_char
        jsr is32ty
        bne egs_32
        ldx #(as_word0 & $ffff)
        ldy #as_word0_len
        jsr write_out
        bra egs_d
egs_char:
        ldx #(as_byte0 & $ffff)
        ldy #as_byte0_len
        jsr write_out
        bra egs_d
egs_32: ldx #(as_dword0 & $ffff)
        ldy #as_dword0_len
        jsr write_out
egs_d:  ldx #(as_seg_code & $ffff)
        ldy #as_seg_code_len
        jsr write_out
        rts

; emit_gvar_array: cur_slot = global array -> "DATA: _name: .res N : CODE"
emit_gvar_array:
        ldx #(as_seg_data & $ffff)
        ldy #as_seg_data_len
        jsr write_out
        lda cur_slot & $ffff
        jsr emit_sym_label
        ldx #(as_res_pre & $ffff)
        ldy #as_res_pre_len
        jsr write_out
        lda cur_slot & $ffff
        asl a
        clc
        adc #(var_aux & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        ldx #(as_seg_code & $ffff)
        ldy #as_seg_code_len
        jsr write_out
        rts

; emit_gvar_struct: cur_slot = global struct -> "DATA: _name: .res N : CODE"
; N = struct_sizes[var_aux[slot]]
emit_gvar_struct:
        ldx #(as_seg_data & $ffff)
        ldy #as_seg_data_len
        jsr write_out
        lda cur_slot & $ffff
        jsr emit_sym_label
        ldx #(as_res_pre & $ffff)
        ldy #as_res_pre_len
        jsr write_out
        ; A = struct index from var_aux[slot]
        lda cur_slot & $ffff
        asl a
        clc
        adc #(var_aux & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y
        ; A = struct index -> size = struct_sizes[idx*2]
        asl a
        clc
        adc #(struct_sizes & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        ldx #(as_seg_code & $ffff)
        ldy #as_seg_code_len
        jsr write_out
        rts

; emit_sym_label: A = slot -> writes "_<name>:" + CRLF
emit_sym_label:
        pha
        ldx #(as_uscore & $ffff)
        ldy #as_uscore_len
        jsr write_out
        pla
        jsr emit_name_slot
        ldx #(as_colon & $ffff)
        ldy #as_colon_len
        jsr write_out
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out

; emit_name_slot: A = slot -> writes var_names[slot] bytes
emit_name_slot:
        sta tmp_a & $ffff
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(var_names & $ffff)
        sta tmp_b & $ffff
        ldy #0
        sep #$20
ens_l:  lda (tmp_b & $ffff),y
        beq ens_d
        sta chbuf & $ffff
        rep #$30
        phy                     ; write_out clobbers Y (ldy #1); keep index
        ldx #(chbuf & $ffff)
        ldy #1
        jsr write_out
        ply
        sep #$20
        iny
        bra ens_l
ens_d:  rep #$30
        rts

; skip_decl: 'int'|'char' declarator (',' declarator)* ';' -- phase 1: add byte size to nlocals
skip_decl:
        jsr parse_type_spec
        bcc sdt0
        jmp sd_err
sdt0:
        sta decl_ty & $ffff
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne sd_l
        lda decl_ty & $ffff
        jsr parse_ptr_stars
        bcc sd_prefix
        jmp sd_err
sd_prefix:
        sta decl_ty & $ffff
sd_l:   lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq rng0_523
        jmp sd_err
rng0_523:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne sd_ns
        lda decl_ty & $ffff
        jsr parse_ptr_stars
        bcc sd_ptr
        jmp sd_err
sd_ptr:
        lda decl_ty & $ffff
        cmp #TY_FARPTR           ; D221: far cell = 4 bytes
        bne sd_ptr2
        lda #4
        bra sd_add
sd_ptr2:
        lda #2
        bra sd_add
sd_ns:  lda cur_tok & $ffff
        cmp #TOK_LBRACKET
        beq sd_ns_arr
        jmp sd_sc               ; D221: was bne sd_sc (out of rel8 range)
sd_ns_arr:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_INT
        bne sd_arrerr
        lda num_val & $ffff
        sta tmp_b & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RBRACKET
        bne sd_arrerr
        jsr lexer_next_token
        lda decl_ty & $ffff
        cmp #TY_CHAR
        bne sd_ai
        lda tmp_b & $ffff
        inc a
        bra sd_pad
sd_ai:  lda tmp_b & $ffff
        asl a
sd_pad: and #$FFFE
        bra sd_add
sd_arrerr: jmp sd_err           ; D221: local trampoline (rel8 range)
sd_sc:  lda decl_ty & $ffff
        cmp #TY_STRUCT
        bne sd_sc2
        ldx decl_aux & $ffff    ; local struct: size from its definition (D157)
        jsr get_type_size
        bra sd_add
sd_sc2: cmp #TY_LONG
        beq sd_sz4
        cmp #TY_ULONG
        beq sd_sz4
        cmp #TY_FARPTR           ; D221: far cell = 4 bytes
        beq sd_sz4
        cmp #TY_CHAR             ; D227: must match parse_decl pd_scok5
        beq sd_sz1
        lda #2
        bra sd_add
sd_sz1: lda #1
        bra sd_add
sd_sz4:  lda #4
sd_add: clc
        adc nlocals & $ffff
        sta nlocals & $ffff
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        bne sd_nx
        jsr lexer_next_token
        jsr skip_expr
        bcs sd_err
sd_nx:  lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq sd_c
        cmp #TOK_SEMI
        beq sd_ok
        bne sd_err
sd_c:   jsr lexer_next_token
        jmp sd_l
sd_ok:  jsr lexer_next_token
        clc
        rts
sd_err: sec
        rts

; skip_expr: skip tokens until ',' or ';' at paren depth 0
skip_expr:
        stz skip_paren & $ffff
        stz skip_brace & $ffff
se_l:   lda cur_tok & $ffff
        cmp #TOK_EOF
        beq se_err
        cmp #TOK_LBRACE
        beq se_lb
        cmp #TOK_RBRACE
        beq se_rb
        cmp #TOK_LPAREN
        beq se_p
        cmp #TOK_RPAREN
        beq se_rp
        lda skip_paren & $ffff
        ora skip_brace & $ffff
        bne se_n
        lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq se_done
        cmp #TOK_SEMI
        beq se_done
se_n:   jsr lexer_next_token
        bra se_l
se_p:   inc skip_paren & $ffff
        jsr lexer_next_token
        bra se_l
se_rp:  lda skip_paren & $ffff
        beq se_err
        dec skip_paren & $ffff
        jsr lexer_next_token
        bra se_l
se_lb:  inc skip_brace & $ffff
        jsr lexer_next_token
        bra se_l
se_rb:  lda skip_brace & $ffff
        beq se_err
        dec skip_brace & $ffff
        jsr lexer_next_token
        bra se_l
se_done: clc
        rts
se_err: sec
        rts

; -------------------------------------------------------------------
; block := '{' (decl | stmt)* '}'   (decls only in the top block)
; -------------------------------------------------------------------
parse_block:
        lda cur_tok & $ffff
        cmp #TOK_LBRACE
        beq pb_1
        sec
        rts
pb_1:   jsr lexer_next_token
pb_l:   lda cur_tok & $ffff
        cmp #TOK_RBRACE
        beq pb_end
        jsr is_type_token
        bcs pb_stmt
        bra pb_decl
pb_stmt:
        jsr parse_stmt
        bcc pb_l
        sec
        rts
pb_decl:
        jsr parse_decl
        bcc pb_l
        sec
        rts
pb_end: jsr lexer_next_token
        clc
        rts

; decl := 'int' IDENT ('=' expr)? (',' IDENT ('=' expr)?)* ';'
parse_decl:
        jsr parse_type_spec
        bcc pdt0
        jmp pd_err
pdt0:
        sta decl_ty & $ffff            ; base type
        stz var_glob_in & $ffff       ; local
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne pd_l
        lda decl_ty & $ffff
        jsr parse_ptr_stars
        bcc pd_st
        jmp pd_err
pd_st:  sta decl_ty & $ffff            ; pointer type becomes the base type
        jmp pd_l
pd_l:   lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq pd_1
        sec
        rts
pd_1:   jsr lexer_next_token          ; past IDENT
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne pd_ns
lda decl_ty & $ffff
jsr parse_ptr_stars
bcc pd_pt
jmp pd_err
pd_pt:  sta var_ty_in & $ffff
        cmp #TY_PSTRUCT
        beq pd_ptaux
        cmp #TY_FARPTR           ; D210: far pointer: keep packed elem/struct aux
        bne pd_ptz
pd_ptaux:
        lda decl_aux & $ffff    ; pointer to struct: keep struct index (D156)
        sta var_aux_in & $ffff
        bra pd_pt1
pd_ptz: stz var_aux_in & $ffff
pd_pt1: lda #2
        sta tmp_r & $ffff
        jmp pd_reg
pd_ns:  lda cur_tok & $ffff
        cmp #TOK_LBRACKET
        beq pdt5
        jmp pd_sc
pdt5:
        lda decl_ty & $ffff
        cmp #TY_LONG
        bne pdt3
        jmp pd_err
pdt3:   cmp #TY_ULONG
        bne pdt4
        jmp pd_err
pdt4:   jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_INT
        beq rng0_681
        jmp pd_err
rng0_681:
        lda num_val & $ffff
        sta init_count & $ffff
        sta tmp_b & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_RBRACKET
        beq rng0_687
        jmp pd_err
rng0_687:
        jsr lexer_next_token
        lda decl_ty & $ffff
        cmp #TY_CHAR
        bne pd_ai
        lda #TY_ACHAR
        sta var_ty_in & $ffff
        lda tmp_b & $ffff
        inc a
        bra pd_arrsz
pd_ai:  lda #TY_AINT
        sta var_ty_in & $ffff
        lda tmp_b & $ffff
        asl a
pd_arrsz:
        and #$FFFE
        sta tmp_r & $ffff
        sta var_aux_in & $ffff
        bra pd_reg
pd_sc:  lda decl_ty & $ffff
        cmp #TY_VOID
        bne pd_scok
        jmp pd_err
pd_scok:
pd_scok2:
        sta var_ty_in & $ffff
        cmp #TY_STRUCT
        beq pd_struct_aux
        cmp #TY_PSTRUCT
        beq pd_struct_aux
        cmp #TY_FARPTR           ; D221: __far T *p: keep packed elem/struct aux
        bne pd_scok3
pd_struct_aux:
        lda decl_aux & $ffff    ; struct or pointer to struct: keep index (D157)
        sta var_aux_in & $ffff
        bra pd_scok4
pd_scok3:
        stz var_aux_in & $ffff
pd_scok4:
        lda var_ty_in & $ffff
        cmp #TY_STRUCT
        bne pd_scok5
        ldx decl_aux & $ffff
        jsr get_type_size
        bra pd_sz
pd_scok5:
        cmp #TY_LONG
        beq pd_sz4
        cmp #TY_ULONG
        beq pd_sz4
        cmp #TY_FARPTR           ; D221: far cell = [off u16][bank u16] = 4 B
        beq pd_sz4
        cmp #TY_CHAR             ; D227: true 8-bit scalar char = 1 B slot
        beq pd_sz1
        lda #2
        bra pd_sz
pd_sz1: lda #1
        bra pd_sz
pd_sz4:  lda #1
        sta used_long & $ffff
        lda #4
pd_sz:  sta tmp_r & $ffff
pd_reg: ; frame offset: frame_used += size; off = -frame_used (u16)
        lda frame_used & $ffff
        clc
        adc tmp_r & $ffff
        sta frame_used & $ffff
        eor #$FFFF
        inc a
        sta var_off_in & $ffff
        jsr add_var                 ; cur_tok_str -> slot var_cnt-1
        bcc pd_2
        jmp fail_syntax
pd_2:   lda var_cnt & $ffff
        dec a
        sta cur_slot & $ffff
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        beq pd_has_init
        jmp pd_nx
pd_has_init:
        lda cur_slot & $ffff
        jsr get_var_ty
        cmp #TY_STRUCT
        bne pd_init_scalar
        jmp pd_err              ; aggregate initializers are not supported (D157)
pd_init_scalar:
        cmp #TY_ACHAR
        beq pd_array_init
        cmp #TY_AINT
        beq pd_array_init
        jsr lexer_next_token
        ; variable references and casts in the initializer reuse these cells
        lda cur_slot & $ffff
        pha
        lda decl_ty & $ffff
        pha
        lda decl_aux & $ffff
        pha
        jsr parse_expr              ; A = init value (X = hi if 32-bit)
        pla
        sta decl_aux & $ffff
        pla
        sta decl_ty & $ffff
        pla
        sta cur_slot & $ffff
        sta tmp_r & $ffff
        jsr get_var_ty
        jsr is32ty
        bne pd2_32
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        bra pd2_st
pd2_32: lda expr_ty & $ffff
        jsr is32ty
        bne pd2_p32
        lda tmp_r & $ffff           ; D220: near->far pointer conversion
        jsr get_var_ty
        cmp #TY_FARPTR
        bne pd2_sext
        lda expr_ty & $ffff
        jsr is_ptr_type
        beq pd2_sext
        jsr emit_near_to_far
        bra pd2_p32
pd2_sext:
        jsr emit_sext
pd2_p32:
        ldx #(as_phx & $ffff)
        ldy #as_phx_len
        jsr write_out
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
pd2_st: lda tmp_r & $ffff
        jsr emit_store_var
        bcc pd_nx
        jmp fail_io
pd_array_init:
        sta init_ty & $ffff
        lda cur_slot & $ffff
        sta init_slot & $ffff
        stz init_global & $ffff
        jsr lexer_next_token
        jsr parse_array_init
        jmp pd_nx
pd_nx:  lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq pd_c
        cmp #TOK_SEMI
        beq pd_ok
        sec
        rts
pd_c:   jsr lexer_next_token
        jmp pd_l
pd_ok:  jsr lexer_next_token
        clc
        rts
pd_err: jmp fail_syntax

; -------------------------------------------------------------------
; statements
; -------------------------------------------------------------------
parse_stmt:
        lda cur_tok & $ffff
        cmp #TOK_LBRACE
        bne psd_t0
        jmp ps_blk
psd_t0: cmp #TOK_KW_IF
        bne psd_t1
        jmp ps_if
psd_t1: cmp #TOK_KW_WHILE
        bne psd_t2
        jmp ps_while
psd_t2: cmp #TOK_KW_FOR
        bne psd_t3
        jmp ps_for
psd_t3: cmp #TOK_KW_RET
        bne psd_t4
        jmp ps_ret
psd_t4: cmp #TOK_KW_BREAK
        bne psd_t5
        jmp ps_break
psd_t5: cmp #TOK_KW_CONT
        bne psd_t6
        jmp ps_cont
psd_t6: cmp #TOK_KW_DO
        bne psd_t7
        jmp ps_do
psd_t7: cmp #TOK_KW_SWITCH
        bne psd_t8
        jmp ps_switch
psd_t8: cmp #TOK_KW_CASE
        bne psd_t9
        jmp ps_case
psd_t9: cmp #TOK_KW_DEFAULT
        bne psd_ta
        jmp ps_default
psd_ta: cmp #TOK_KW_GOTO
        bne psd_tb
        jmp ps_goto
psd_tb: cmp #TOK_IDENT
        bne psd_tc
        jmp ps_maybe_label
psd_tc: cmp #TOK_SEMI
        bne psd_td
        jmp ps_empty
psd_td: jmp ps_expr
; ps_maybe_label: IDENT ':' stmt  => define user label; else plain expr stmt
ps_maybe_label:
        jsr lexer_save
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_COLON
        bne psml_no
        ; label definition: name is in pb_str
        ldy #0
        sep #$20
psml_cp: lda pb_str & $ffff,y
        sta cur_tok_str & $ffff,y
        beq psml_cd
        iny
        bra psml_cp
psml_cd: rep #$30
        jsr lab_lookup            ; A = label id (created if new)
        jsr emit_label_here
        jsr lexer_next_token      ; past ':'
        jsr parse_stmt            ; the labeled statement
        rts
psml_no:
        jsr lexer_restore
        jmp ps_expr
ps_goto:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        bne psg_err
        jsr lab_lookup            ; A = label id (forward refs OK: id allocated now)
        jsr emit_jmp
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        bne psg_err
        jsr lexer_next_token
        clc
        rts
psg_err:
        sec
        rts
; lab_lookup: name in cur_tok_str -> A = label id (creates entry if new)
lab_lookup:
        lda #0
        sta lab_i & $ffff
ll_l:   lda lab_i & $ffff
        cmp lab_cnt & $ffff
        bcs ll_new
        asl a
        asl a
        asl a
        asl a
        asl a                   ; *32
        clc
        adc #(lab_names & $ffff)
        tax
        jsr str_eq              ; compares cur_tok_str with (X)
        bcs ll_found
        inc lab_i & $ffff
        bra ll_l
ll_found:
        lda lab_i & $ffff
        asl a
        tax
        lda lab_ids & $ffff,x
        clc
        rts
ll_new: lda lab_cnt & $ffff
        cmp #16
        bcs ll_err
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(lab_names & $ffff)
        tax                     ; X = &lab_names[lab_cnt]
        ldy #0
        sep #$20
ll_cp:  lda cur_tok_str & $ffff,y
        sta a:$0000,x
        beq ll_cd
        inx
        iny
        bra ll_cp
ll_cd:  rep #$30
        jsr emit_new_label      ; A = new id
        pha
        lda lab_cnt & $ffff
        asl a
        tax
        pla
        sta lab_ids & $ffff,x
        inc lab_cnt & $ffff
        clc
        rts                      ; A = id
ll_err: sec
        rts
ps_break:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        bne ps_br_err
        jsr lexer_next_token
        jsr loop_jmp_brk
        bcs ps_br_err
        clc
        rts
ps_br_err:
        sec
        rts
ps_cont:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        bne ps_ct_err
        jsr lexer_next_token
        jsr loop_jmp_cont
        bcs ps_ct_err
        clc
        rts
ps_ct_err:
        sec
        rts
ps_blk: jsr parse_block
        rts
ps_empty:
        jsr lexer_next_token
        clc
        rts
ps_expr:
        jsr parse_expr
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq ps_exok
        sec
        rts
ps_exok:
        jsr lexer_next_token
        clc
        rts
ps_ret: jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        bne ps_ret_expr
        jmp ps_rtv
ps_ret_expr:
        jsr parse_expr              ; A = value
        lda fn_ret_ty & $ffff
        jsr is32ty
        beq ps_ret16
        lda expr_ty & $ffff
        jsr is32ty
        bne ps_ret32
        lda expr_ty & $ffff
        cmp #TY_UINT
        beq ps_retzero
        cmp #TY_CHAR
        beq ps_retzero
        lda fn_ret_ty & $ffff       ; D220: near->far pointer conversion
        cmp #TY_FARPTR
        bne ps_ret_sext
        lda expr_ty & $ffff
        jsr is_ptr_type
        bne ps_ret_far
ps_ret_sext:
        jsr emit_sext
        bra ps_ret32
ps_ret_far:
        jsr emit_near_to_far
        bra ps_ret32
ps_retzero:
        ldx #(as_ldx0 & $ffff)
        ldy #as_ldx0_len
        jsr write_out
ps_ret32:
        ldx #(as_save32 & $ffff)
        ldy #as_save32_len
        jsr write_out
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        bne ps_ret_err
        jsr lexer_next_token
        jsr emit_leave
        ldx #(as_restore32 & $ffff)
        ldy #as_restore32_len
        jsr write_out
        jsr emit_ret                  ; D210: rts near / rtl far-call
        clc
        rts
ps_ret_err:
        sec
        rts
ps_ret16:
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq ps_rtok
        sec
        rts
ps_rtok:
        jsr lexer_next_token
        jsr emit_leave          ; leave frame (emitted code clobbers A)
        ldx #(as_txa & $ffff)
        ldy #as_txa_len
        jsr write_out
        jsr emit_ret                  ; D210: rts near / rtl far-call
        clc
        rts
ps_rtv:                         ; return;  (void)
        jsr lexer_next_token
        jsr emit_leave
        jsr emit_ret                  ; D210: rts near / rtl far-call
        clc
        rts

ps_if:  jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq psif_1
        sec
        rts
psif_1: jsr lexer_next_token
        jsr parse_expr              ; A = cond
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        beq psif_2
        sec
        rts
psif_2: jsr lexer_next_token
        ; if (!cond) goto Lelse; labels live on the stack so nested ifs keep them
        jsr emit_new_label          ; A = label id (else)
        sta cond_lbl & $ffff        ; emit_cond_false_jmp reads cond_lbl
        pha
        jsr emit_cond_false_jmp    ; cmp #0 / beq Lc<else>
        jsr parse_stmt
        bcs psif_err1
        lda cur_tok & $ffff
        cmp #TOK_KW_ELSE
        bne psif_noelse
        jsr emit_new_label
        pha                         ; end label
        jsr emit_jmp                ; A = end label
        lda 3,s                     ; else label
        jsr emit_label_here
        jsr lexer_next_token       ; past 'else'
        jsr parse_stmt
        bcs psif_err2
        pla
        jsr emit_label_here
        pla
        clc
        rts
psif_noelse:
        pla
        jsr emit_label_here
        clc
        rts
psif_err2:
        pla
psif_err1:
        pla
psif_err:
        sec
        rts

ps_while:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq psw_1
        sec
        rts
psw_1:  jsr emit_new_label
        sta lbl_top & $ffff
        sta w_top & $ffff       ; save: body may clobber lbl_top (D142)
        jsr emit_label_here
        jsr emit_new_label
        sta lbl_end & $ffff
        lda #1
        sta loop_k & $ffff
        jsr loop_push             ; (cont=lbl_top, brk=lbl_end)
        jsr lexer_next_token
        jsr parse_expr              ; A = cond
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        beq psw_2
        sec
        rts
psw_2:  lda lbl_end & $ffff
        sta cond_lbl & $ffff        ; emit_cond_false_jmp reads cond_lbl
        jsr emit_cond_false_jmp
        jsr lexer_next_token
        jsr parse_stmt
        bcs psw_err
        jsr loop_peek_top
        jsr emit_jmp
        jsr loop_peek_brk
        jsr emit_label_here
        jsr loop_pop
        clc
        rts
psw_err:
        sec
        rts

; loop_push: push (cont=lbl_top, brk=lbl_end, kind=loop_k) onto loop stacks
loop_push:
        lda loop_depth & $ffff
        cmp #8
        bcs lp_err
        asl a
        tax
        lda lbl_top & $ffff
        sta loop_cont & $ffff,x
        lda w_top & $ffff
        sta w_stack & $ffff,x   ; loop top per frame (D143)
        lda lbl_end & $ffff
        sta loop_brk & $ffff,x
        lda loop_depth & $ffff
        tax
        lda loop_k & $ffff
        sep #$20
        sta loop_kind & $ffff,x
        rep #$30
        inc loop_depth & $ffff
        clc
        rts
lp_err: sec
        rts
loop_pop:
        dec loop_depth & $ffff
        clc
        rts
; loop_peek_brk: A = innermost frame's brk label (survives body clobbering
; of the shared lbl_end cell — D142)
loop_peek_brk:
        lda loop_depth & $ffff
        beq lpb_err
        sec
        sbc #1
        asl a
        tax
        lda loop_brk & $ffff,x
        rts
lpb_err: lda #0
        rts
; loop_peek_top: A = innermost frame's loop-top label (w_stack, D143)
loop_peek_top:
        lda loop_depth & $ffff
        beq lpt_err
        sec
        sbc #1
        asl a
        tax
        lda w_stack & $ffff,x
        rts
lpt_err: lda #0
        rts
; loop_jmp_brk: jmp to innermost frame's brk label (loop or switch)
loop_jmp_brk:
        lda loop_depth & $ffff
        beq ljb_err
        sec
        sbc #1
        asl a
        tax
        lda loop_brk & $ffff,x
        jmp emit_jmp
ljb_err:
        sec
        rts
; loop_jmp_cont: jmp to innermost LOOP's cont label (skips switch frames)
loop_jmp_cont:
        lda loop_depth & $ffff
        beq ljc_err
ljc_l:  sec
        sbc #1
        tax
        lda loop_kind & $ffff,x
        and #$00FF
        cmp #1
        beq ljc_f
        cpx #0
        beq ljc_err
        txa
        bra ljc_l
ljc_f:  txa
        asl a
        tax
        lda loop_cont & $ffff,x
        jmp emit_jmp
ljc_err:
        sec
        rts

ps_for: jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        beq psf_1
        sec
        rts
psf_1: jsr lexer_next_token
        ; init
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq psf_init_done
        jsr parse_expr
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq psf_init_done
        sec
        rts
psf_init_done:
        jsr lexer_next_token       ; past first ';'
        jsr emit_new_label
        sta lbl_top & $ffff
        sta w_top & $ffff       ; save: body may clobber lbl_top (D142)
        jsr emit_label_here
        ; cond (empty cond = always true)
        jsr emit_new_label
        sta lbl_end & $ffff
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        beq psf_cond_done
        jsr parse_expr
        lda lbl_end & $ffff
        sta cond_lbl & $ffff
        jsr emit_cond_false_jmp
psf_cond_done:
        ; incr: save token position (cur = second ';', src_pos = incr start)
        jsr emit_new_label
        sta lbl_incr & $ffff
        lda lbl_top & $ffff
        sta tmp_a & $ffff          ; loop_push expects cont in lbl_top
        lda lbl_incr & $ffff
        sta lbl_top & $ffff
        lda #1
        sta loop_k & $ffff
        jsr loop_push               ; cont=lbl_incr, brk=lbl_end
        lda tmp_a & $ffff
        sta lbl_top & $ffff
        lda src_pos & $ffff
        sta incr_pos & $ffff
        jsr lexer_next_token       ; past second ';'
        jsr skip_expr_to_rparen
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne psf_err
        jsr lexer_next_token
        jsr parse_stmt
        bcs psf_err
        ; save post-body lexer state so the incr re-parse doesn't
        ; leave cur_tok sitting on the body again (double emission)
        lda src_pos & $ffff
        sta save_pos & $ffff
        lda cur_tok & $ffff
        sta save_tok & $ffff
        ldy #0
        sep #$20
psf_scp: lda cur_tok_str & $ffff,y
        sta save_str & $ffff,y
        beq psf_sdn
        iny
        bra psf_scp
psf_sdn:
        rep #$30
        lda incr_pos & $ffff
        sta src_pos & $ffff
        stz pb_valid & $ffff
        jsr lexer_next_token
        lda lbl_incr & $ffff
        jsr emit_label_here       ; continue target: incr code
        jsr parse_expr
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne psf_err
        lda save_pos & $ffff
        sta src_pos & $ffff
        lda save_tok & $ffff
        sta cur_tok & $ffff
        ldy #0
        sep #$20
psf_rcp: lda save_str & $ffff,y
        sta cur_tok_str & $ffff,y
        beq psf_rdn
        iny
        bra psf_rcp
psf_rdn:
        rep #$30
        jsr loop_peek_top
        jsr emit_jmp
        jsr loop_peek_brk
        jsr emit_label_here
        jsr loop_pop
        clc
        rts
psf_err:
        sec
        rts

; ps_do: do stmt while (expr);
ps_do:  jsr lexer_next_token
        jsr emit_new_label
        sta lbl_do & $ffff          ; body top
        jsr emit_new_label
        sta sw_t & $ffff            ; cond label (continue target)
        jsr emit_new_label
        sta lbl_end & $ffff         ; break target
        lda #1
        sta loop_k & $ffff
        lda sw_t & $ffff
        sta lbl_top & $ffff         ; loop_push cont = cond label
        jsr loop_push
        bcs psd_err
        lda lbl_do & $ffff
        jsr emit_label_here
        jsr parse_stmt              ; body
        bcs psd_err
        lda cur_tok & $ffff
        cmp #TOK_KW_WHILE
        bne psd_err
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        bne psd_err
        jsr lexer_next_token
        jsr parse_expr              ; A = cond
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne psd_err
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_SEMI
        bne psd_err
        jsr lexer_next_token
        lda sw_t & $ffff
        jsr emit_label_here         ; continue lands here
        jsr emit_new_label
        sta x_skip & $ffff
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_skip & $ffff
        jsr emit_beq_id
        lda lbl_do & $ffff
        jsr emit_jmp
        lda x_skip & $ffff
        jsr emit_label_here
        jsr loop_peek_brk
        jsr emit_label_here
        jsr loop_pop
        clc
        rts
psd_err:
        sec
        rts

; ps_switch: switch (expr) stmt  -- test chain, fall-through, break via loop_brk
ps_switch:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        bne psx_err
        jsr lexer_next_token
        jsr parse_expr              ; A = value
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne psx_err
        jsr lexer_next_token
        ldx #(as_sta_sw & $ffff)
        ldy #as_sta_sw_len
        jsr write_out               ; sta _sw_val
        jsr emit_new_label
        sta sw_end & $ffff
        jsr emit_new_label
        sta sw_def & $ffff
        stz sw_haved & $ffff
        jsr emit_new_label
        sta sw_t & $ffff            ; first test-chain label
        lda #2
        sta loop_k & $ffff
        lda #0
        sta lbl_top & $ffff         ; cont unused for switch
        lda sw_end & $ffff
        sta lbl_end & $ffff
        jsr loop_push               ; brk = sw_end, kind = 2
        bcs psx_err
        lda sw_t & $ffff
        jsr emit_jmp                ; enter test chain
        jsr parse_stmt              ; body (usually a block)
        bcs psx_err
        lda sw_end & $ffff
        jsr emit_jmp                ; last body falls out here (avoid re-entering chain end)
        lda sw_t & $ffff
        jsr emit_label_here         ; final pending test label
        lda sw_haved & $ffff
        beq psx_nodef
        lda sw_def & $ffff
        jsr emit_jmp               ; no match -> default body
        bra psx_end
psx_nodef:
        lda sw_end & $ffff
        jsr emit_jmp               ; no default: no match -> end
psx_end:
        lda sw_end & $ffff
        jsr emit_label_here
        jsr loop_pop
        clc
        rts
psx_err:
        sec
        rts

; sw_check: innermost loop frame must be a switch (kind 2)
sw_check:
        lda loop_depth & $ffff
        beq swc_err
        sec
        sbc #1
        tax
        lda loop_kind & $ffff,x
        cmp #2
        beq swc_ok
swc_err:
        sec
        rts
swc_ok: clc
        rts

; ps_case: case <intlit> ':'  -- emits one test-chain block + case body label
ps_case:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_INT
        beq psc_v
        cmp #TOK_CHARLIT
        bne psc_err
psc_v:  jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_COLON
        bne psc_err
        jsr lexer_next_token         ; past ':'
        jsr sw_check
        bcs psc_err
        lda sw_t & $ffff
        jsr emit_label_here         ; pending test label
        ldx #(as_lda_sw & $ffff)
        ldy #as_lda_sw_len
        jsr write_out               ; lda _sw_val
        ldx #(as_cmpi_pre & $ffff)
        ldy #as_cmpi_pre_len
        jsr write_out               ; cmp #$
        lda num_val & $ffff
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        jsr emit_new_label
        sta sw_case & $ffff         ; case body label
        lda sw_case & $ffff
        jsr emit_beq_id             ; beq Lc<case> (short: body label is close)
        jsr emit_new_label
        sta sw_t & $ffff            ; next test label
        lda sw_t & $ffff
        jsr emit_jmp
        lda sw_case & $ffff
        jsr emit_label_here         ; case body starts here (fall-through)
        clc
        rts
psc_err:
        sec
        rts

; ps_default: default ':'  -- chain block is a plain jump; body at sw_def
ps_default:
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_COLON
        bne psd2_err
        jsr lexer_next_token         ; past ':'
        jsr sw_check
        bcs psd2_err
        lda sw_t & $ffff
        jsr emit_label_here
        jsr emit_new_label
        sta sw_t & $ffff
        lda sw_t & $ffff
        jsr emit_jmp                ; continue chain
        lda #1
        sta sw_haved & $ffff
        lda sw_def & $ffff
        jsr emit_label_here         ; default body starts here
        clc
        rts
psd2_err:
        sec
        rts

; skip_expr_to_rparen: advance tokens until ')' at depth 0 (leaves cur=')')
skip_expr_to_rparen:
        stz tmp_a & $ffff
ser_l:  lda cur_tok & $ffff
        cmp #TOK_EOF
        beq ser_err
        cmp #TOK_LPAREN
        beq ser_p
        cmp #TOK_RPAREN
        beq ser_done
        jsr lexer_next_token
        bra ser_l
ser_p:  lda tmp_a & $ffff
        inc a
        sta tmp_a & $ffff
        jsr lexer_next_token
        bra ser_l
ser_done:
        clc
        rts
ser_err:
        sec
        rts

; relex_at_incr: reset lexer position to incr_pos and fetch the token there
relex_at_incr:
        lda incr_pos & $ffff
        sta src_pos & $ffff
        jmp lexer_next_token

; -------------------------------------------------------------------
; expressions: runtime value left in A. parse_expr := parse_assign
; -------------------------------------------------------------------
parse_expr:
parse_assign:
        lda cur_tok & $ffff
        cmp #TOK_STAR
        bne pa_not_star
        jmp pa_star_look         ; D221: *p = v far-store lookahead (jmp: far)
pa_not_star:
        cmp #TOK_IDENT
        beq rng0_1117
        jmp pa_or
rng0_1117:
        ; save LHS name to var_name_sv (pushback pb_str may be clobbered
        ; by nested lexer_save calls while parsing the rhs)
        ldy #0
        sep #$20
pa_sv:  lda cur_tok_str & $ffff,y
        sta var_name_sv & $ffff,y
        beq pa_svd
        iny
        bra pa_sv
pa_svd:
        rep #$30
        jsr lexer_save
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_DOT
        bne rng0_not_dot
        jmp pa_mem_check
rng0_not_dot:
        cmp #TOK_ARROW
        bne rng0_not_arrow
        jmp pa_arrow_check
rng0_not_arrow:
        cmp #TOK_ASSIGN
        beq pa_eq
        cmp #TOK_LBRACKET
        bne rng0_1136
        jmp pa_arr
rng0_1136:
        ; compound assignment?  TOK_PLEQ..TOK_SHREQ
        cmp #TOK_PLEQ
        bcs rng0_1139
        jmp pa_or2
rng0_1139:
        cmp #TOK_SHREQ+1
        bcc rng0_1141
        jmp pa_or2
rng0_1141:
        jmp pa_cop
pa_eq:  ; protect var_name_sv across the rhs parse (expr stack is balanced
        ; when parse_assign returns, so the 32 bytes sit on top)
        ldy #31
pa_psh: lda var_name_sv & $ffff,y
        and #$00FF
        pha
        dey
        bpl pa_psh
        jsr lexer_next_token          ; past '='
        jsr parse_assign              ; A = value
        ldy #0
pa_pop: pla
        sep #$20
        sta var_name_sv & $ffff,y
        rep #$30
        iny
        cpy #32
        bne pa_pop
        jsr emit_store_var_pb
        bcs rng0_1160
        jmp pa_ok
rng0_1160:
        jmp fail_io
; pa_mem_check: cur = '.', might be s.member = expr (D155 Step C)
; Lookahead: consume '.', member IDENT, check for '='. If not an assignment,
; fall through to pa_or2 which restores the lexer and parses as expression.
pa_mem_check:
        jsr lexer_next_token       ; past '.', expect member IDENT
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq pamc_isident
        jmp pa_or2                 ; not member access, parse as expression
pamc_isident:
        ; save member name to mem_name
        ldy #0
        sep #$20
pamc_sv: lda cur_tok_str & $ffff,y
        sta mem_name & $ffff,y
        beq pamc_svd
        iny
        bra pamc_sv
pamc_svd:
        rep #$30
        jsr lexer_next_token       ; past member IDENT
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        beq pamc_isassign
        jmp pa_or2                 ; not '=', rvalue member access (Step B)
pamc_isassign:
; pa_mem_eq: s.member = expr  (cur = '=', var_name_sv=struct, mem_name=member)
pa_mem_eq:
        ; look up struct variable
        ldy #0
        sep #$20
pame_cp: lda var_name_sv & $ffff,y
        sta cur_tok_str & $ffff,y
        beq pame_cd
        iny
        bra pame_cp
pame_cd:
        rep #$30
        jsr add_var_lookup
        bcc pame_vok
        jmp fail_syntax
pame_vok:
        sta mem_slot & $ffff
        ; verify it's a struct
        jsr get_var_ty
        cmp #TY_STRUCT
        beq pame_isstruct
        jmp fail_syntax
pame_isstruct:
        ; get struct index from var_aux[slot]
        lda mem_slot & $ffff
        asl a
        clc
        adc #(var_aux & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y      ; A = struct index
        ; look up member by name (mem_name -> cur_tok_str)
        pha                         ; save struct index
        ldy #0
        sep #$20
pame_mcp: lda mem_name & $ffff,y
        sta cur_tok_str & $ffff,y
        beq pame_mcd
        iny
        bra pame_mcp
pame_mcd:
        rep #$30
        pla                         ; restore struct index
        jsr find_member
        bcc pame_mfound
        jmp fail_syntax
pame_mfound:
        lda fm_off & $ffff
        sta mem_off & $ffff
        ; reject 32-bit members in Step C
        lda fm_ty & $ffff
        jsr is32ty
        beq pame_16
        jmp fail_syntax
pame_16:
        lda fm_ty & $ffff          ; D227: keep member type across the rhs parse
        pha                         ; (compiler stack; rhs member access reuses fm_ty)
        lda mem_slot & $ffff
        jsr get_var_glob
        bne pame_global_store
        ; local/param member: emit and push its address before the rhs parse
        lda mem_slot & $ffff
        jsr emit_local_member_addr
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token        ; past '='
        jsr parse_assign            ; A = value
        jsr emit_plx                ; X = member address
        pla                         ; A = saved fm_ty
        cmp #TY_CHAR                ; D227: char member writes are single bytes
        beq pame_local_char
        jsr emit_sta_at_word_b0     ; sta a:$0000,x
        jmp pa_ok
pame_local_char:
        jsr emit_sta_at_char_b0     ; sep/sta a:$0000,x/rep
        jmp pa_ok
pame_global_store:
        ; protect mem_slot + mem_off across the rhs parse
        lda mem_off & $ffff
        pha
        lda mem_slot & $ffff
        pha
        jsr lexer_next_token        ; past '='
        jsr parse_assign            ; A = value
        pla
        sta mem_slot & $ffff
        pla
        sta mem_off & $ffff
        pla                         ; A = saved fm_ty
        cmp #TY_CHAR                ; D227
        beq pame_global_char
        lda mem_slot & $ffff
        jsr emit_sta_global_member
        jmp pa_ok
pame_global_char:
        ldx #(as_pha & $ffff)       ; runtime: save value
        ldy #as_pha_len
        jsr write_out
        lda mem_slot & $ffff
        jsr emit_addr_global_member ; A = &_name+off
        ldx #(as_tax & $ffff)       ; X = address
        ldy #as_tax_len
        jsr write_out
        ldx #(as_pla & $ffff)       ; A = value
        ldy #as_pla_len
        jsr write_out
        jsr emit_sta_at_char        ; jsr _store_char — byte store
        jmp pa_ok
; pa_arrow_check: cur = '->', might be p->member = expr (D156 Step D)
; Lookahead: consume '->', member IDENT, check for '='. If not an assignment,
; fall through to pa_or2 which restores the lexer and parses as expression
; (pp_arrow handles the rvalue case).
pa_arrow_check:
        jsr lexer_next_token       ; past '->', expect member IDENT
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq paac_isident
        jmp pa_or2                 ; not member access, parse as expression
paac_isident:
        ; save member name to mem_name
        ldy #0
        sep #$20
paac_sv: lda cur_tok_str & $ffff,y
        sta mem_name & $ffff,y
        beq paac_svd
        iny
        bra paac_sv
paac_svd:
        rep #$30
        jsr lexer_next_token       ; past member IDENT
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        beq paac_isassign
        jmp pa_or2                 ; not '=', rvalue member access
paac_isassign:
; pa_arrow_eq: p->member = expr  (cur = '=', var_name_sv=ptr, mem_name=member)
pa_arrow_eq:
        ; look up pointer variable
        ldy #0
        sep #$20
paae_cp: lda var_name_sv & $ffff,y
        sta cur_tok_str & $ffff,y
        beq paae_cd
        iny
        bra paae_cp
paae_cd:
        rep #$30
        jsr add_var_lookup
        bcc paae_vok
        jmp fail_syntax
paae_vok:
        sta mem_slot & $ffff
        ; verify it's a pointer to struct
        jsr get_var_ty
        cmp #TY_PSTRUCT
        beq paae_isptr
        cmp #TY_FARPTR           ; D210: far pointer to struct
        beq paae_isfar
        jmp fail_syntax
paae_isfar:
        lda #1
        sta mem_far & $ffff
        lda mem_slot & $ffff
        asl a
        clc
        adc #(var_aux & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y      ; packed aux = elem | struct_idx<<4
        sta tmp_b & $ffff
        and #$000F
        cmp #TY_STRUCT
        beq paae_farok
        jmp fail_syntax
paae_farok:
        lda tmp_b & $ffff
        and #$00F0
        lsr a
        lsr a
        lsr a
        lsr a                   ; A = struct index
        bra paae_haveidx
paae_isptr:
        stz mem_far & $ffff
        ; get struct index from var_aux[slot]
        lda mem_slot & $ffff
        asl a
        clc
        adc #(var_aux & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y      ; A = struct index
paae_haveidx:
        ; look up member by name (mem_name -> cur_tok_str)
        pha                         ; save struct index
        ldy #0
        sep #$20
paae_mcp: lda mem_name & $ffff,y
        sta cur_tok_str & $ffff,y
        beq paae_mcd
        iny
        bra paae_mcp
paae_mcd:
        rep #$30
        pla                         ; restore struct index
        jsr find_member
        bcc paae_mfound
        jmp fail_syntax
paae_mfound:
        lda fm_off & $ffff
        sta mem_off & $ffff
        ; reject 32-bit members in Step D
        lda fm_ty & $ffff
        jsr is32ty
        beq paae_16
        jmp fail_syntax
paae_16:
        lda fm_ty & $ffff          ; D227: keep member type across the rhs parse
        pha                         ; (compiler stack; rhs member access reuses fm_ty)
        ; emit address computation before the rhs parse: load ptr, add offset
        lda mem_slot & $ffff
        jsr emit_load_var           ; A = ptr value (target runtime)
        lda mem_far & $ffff         ; D210: far member write
        beq paae_near
        jsr emit_fptr_plus_imm      ; A=off+mem_off, X=bank(+carry)
        ldx #(as_phx & $ffff)       ; push bank
        ldy #as_phx_len
        jsr write_out
        ldx #(as_pha & $ffff)       ; push off
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token        ; past '='
        jsr parse_assign            ; A = value (target stack balanced)
        jsr emit_plx                ; X = off
        jsr emit_ply                ; Y = bank
        pla                         ; A = saved fm_ty (compiler stack)
        cmp #TY_CHAR                ; D227: char member writes are single bytes
        beq paae_far_char
        jsr emit_fstore_word        ; A=val, X=off, Y=bank
        jmp pa_ok
paae_far_char:
        jsr emit_fstore_char        ; A=val, X=off, Y=bank — byte store
        jmp pa_ok
paae_near:
        jsr emit_ptr_plus_imm       ; A = ptr + mem_off = &member
        ldx #(as_pha & $ffff)       ; push addr on target stack
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token        ; past '='
        jsr parse_assign            ; A = value (target stack balanced)
        jsr emit_plx                ; X = addr
        pla                         ; A = saved fm_ty (compiler stack)
        cmp #TY_CHAR                ; D227
        beq paae_near_char
        jsr emit_sta_at_word        ; sta d:$0000,x (DBR)
        jmp pa_ok
paae_near_char:
        jsr emit_sta_at_char        ; jsr _store_char — byte store (DBR)
        jmp pa_ok
; pa_cop: compound assignment  var op= rhs   (plain IDENT lhs only)
pa_cop: lda cur_tok & $ffff
        sec
        sbc #TOK_PLEQ
        sta tmp_n & $ffff          ; 0..9
        ldy #31
pac_psh: lda var_name_sv & $ffff,y
        and #$00FF
        pha
        dey
        bpl pac_psh
        ; load var value first
        ldy #0
        sep #$20
pac_cp: lda var_name_sv & $ffff,y
        sta cur_tok_str & $ffff,y
        beq pac_cpd
        iny
        bra pac_cp
pac_cpd:
        rep #$30
        jsr add_var_lookup
        bcs pac_err
        sta cur_slot & $ffff
        jsr get_var_ty
        sta lhs_ty & $ffff
        lda tmp_n & $ffff
        clc
        adc #TOK_PLUS
        pha                         ; op (stack: [name32][op])
        lda cur_slot & $ffff
        jsr emit_load_var           ; A = var value (X = hi if 32-bit)
        jsr push_lhs               ; stack: [name32][op][lhs]
        jsr lexer_next_token        ; past compound op
        jsr parse_assign            ; A = rhs
        jsr emit_binop_lvl          ; A = var OP rhs
        ldy #0
pac_pop: pla
        sep #$20
        sta var_name_sv & $ffff,y
        rep #$30
        iny
        cpy #32
        bne pac_pop
        jsr emit_store_var_pb
        bcs rng1_1265
        jmp pa_ok
rng1_1265:
        jmp fail_io
pac_err:
        jmp fail_syntax
; pa_star_look: D221 token-wise lookahead for *ident = expr (far stores).
; Only '*' IDENT '=' commits; anything else restores the lexer and parses
; as an expression (pa_or2), so rvalue *p and unsupported forms are
; byte-identical to before.
pa_star_look:
        jsr lexer_save             ; save the '*' token
        jsr lexer_next_token       ; past '*', expect the operand IDENT
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        bne psl_not
        ldy #0
        sep #$20
psl_sv: lda cur_tok_str & $ffff,y
        sta var_name_sv & $ffff,y
        beq psl_svd
        iny
        bra psl_sv
psl_svd:
        rep #$30
        jsr lexer_next_token       ; past IDENT
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        bne psl_not
        jmp pa_star_eq
psl_not:
        jmp pa_or2

; pa_star_eq: *ident = expr with ident a __far pointer (cur = '=').
; Near *p = v stays unsupported (D210: writes go through p->m/subscript).
; Runtime stack discipline mirrors the p->m far write (paae): push bank,
; push off, evaluate rhs, plx/ply, then jsr _fstore_word/_fstore_char.
pa_star_eq:
        ldy #0
        sep #$20
pse_cp: lda var_name_sv & $ffff,y
        sta cur_tok_str & $ffff,y
        beq pse_cd
        iny
        bra pse_cp
pse_cd:
        rep #$30
        jsr add_var_lookup
        bcc pse_vok
        jmp fail_syntax
pse_vok:
        sta mem_slot & $ffff
        jsr get_var_ty
        cmp #TY_FARPTR
        beq pse_isfar
        jmp fail_syntax            ; near *p = v remains a syntax error
pse_isfar:
        ; packed aux low nibble = element type; char -> byte store
        lda mem_slot & $ffff
        jsr get_var_aux
        and #$000F
        cmp #TY_CHAR
        beq pse_char
        lda #0
        bra pse_kind
pse_char:
        lda #1
pse_kind:
        pha                        ; host stack: kind across the rhs parse
        lda mem_slot & $ffff
        jsr emit_load_var          ; runtime A=off, X=bank
        ldx #(as_phx & $ffff)      ; push bank
        ldy #as_phx_len
        jsr write_out
        ldx #(as_pha & $ffff)      ; push off
        ldy #as_pha_len
        jsr write_out
        jsr lexer_next_token       ; past '='
        jsr parse_assign           ; runtime A = value
        jsr emit_plx               ; X = off
        jsr emit_ply               ; Y = bank
        pla                        ; host: store kind
        cmp #0
        bne pse_doc
        jsr emit_fstore_word
        jmp pa_ok
pse_doc:
        jsr emit_fstore_char
        jmp pa_ok

; pa_arr: arr[i] ... -- lookahead: '[' expr ']' '=' => assign, else rvalue
; (at entry cur = '[', lexer pushback holds the IDENT)
pa_arr: stz paa_depth & $ffff      ; bracket depth (NOT tmp_a: lexer clobbers it)
        jsr lexer_next_token       ; past '['
paa_l:  lda cur_tok & $ffff
        cmp #TOK_LBRACKET
        beq paa_p
        cmp #TOK_RBRACKET
        beq paa_rb
        cmp #TOK_EOF
        bne rng0_1265
        jmp paar_err
rng0_1265:
        jsr lexer_next_token
        bra paa_l
paa_p:  inc paa_depth & $ffff
        jsr lexer_next_token
        bra paa_l
paa_rb: lda paa_depth & $ffff
        bne paa_d
        jsr lexer_next_token       ; past ']'
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        bne rng0_1278
        jmp pa_arr_as
rng0_1278:
        jsr lexer_restore          ; arr[i] is an rvalue: back to IDENT
        jmp pa_or
paa_d:  dec paa_depth & $ffff
        jsr lexer_next_token
        bra paa_l
pa_arr_as:
        jsr lexer_restore          ; cur = IDENT
        jsr lexer_next_token       ; cur = '['
pa_arr_go:
        ldy #0
        sep #$20
paar_cp: lda var_name_sv & $ffff,y
        sta cur_tok_str & $ffff,y
        beq paar_cpd
        iny
        bra paar_cp
paar_cpd:
        rep #$30
        jsr add_var_lookup
        bcs paar_err
        sta cur_slot & $ffff
        jsr emit_sub_addr           ; A = &arr[i], cur past ']'
        lda cur_tok & $ffff
        cmp #TOK_ASSIGN
        bne paar_err
        jsr lexer_next_token
        ldx #(as_pha & $ffff)       ; push addr
        ldy #as_pha_len
        jsr write_out
        lda sub_ty & $ffff          ; D227: preserve the LHS element type across
        pha                         ; the rhs parse — rhs subscripts clobber
        lda sub_glob & $ffff        ; sub_ty/sub_glob via emit_sub_addr
        pha
        jsr parse_assign            ; A = value
        pla
        sta sub_glob & $ffff
        pla
        sta sub_ty & $ffff
        jsr emit_plx                ; X = addr
        lda sub_ty & $ffff
        cmp #TY_ACHAR
        beq paar_ch
        cmp #TY_PCHAR
        beq paar_ch
        lda sub_glob & $ffff
        bne paar_wg
        jsr emit_sta_at_word_b0
        bra paar_done
paar_wg: jsr emit_sta_at_word
        bra paar_done
paar_ch: lda sub_glob & $ffff
        bne paar_cg
        jsr emit_sta_at_char_b0
        bra paar_done
paar_cg: jsr emit_sta_at_char
paar_done:
        clc
        rts
paar_err:
        jmp fail_syntax
pa_or2: jsr lexer_restore
pa_or:  jmp parse_lor
pa_ok:  clc
        rts

parse_lor:
        jsr parse_land
pl_l:   lda cur_tok & $ffff
        cmp #TOK_LOR
        bne pl_done
        jsr lexer_next_token
        jsr emit_new_label
        sta x_end & $ffff
        jsr emit_new_label
        sta x_else & $ffff
        jsr emit_cond_pre
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_else & $ffff
        jsr emit_bne_id
        lda x_end & $ffff
        pha                         ; nested && / || / ?: clobber these
        lda x_else & $ffff
        pha
        jsr parse_land
        pla
        sta x_else & $ffff
        pla
        sta x_end & $ffff
        jsr emit_cond_pre
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_else & $ffff
        jsr emit_bne_id
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_jmp
        lda x_else & $ffff
        jsr emit_label_here
        ldx #(as_lda1 & $ffff)
        ldy #as_lda1_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_label_here
        lda #TY_INT               ; || yields int (D140)
        sta expr_ty & $ffff
        jmp pl_l
pl_done:
        rts

parse_land:
        jsr parse_bitor
pla_l:  lda cur_tok & $ffff
        cmp #TOK_LAND
        bne pla_done
        jsr lexer_next_token
        jsr emit_new_label
        sta x_end & $ffff
        jsr emit_new_label
        sta x_else & $ffff
        jsr emit_cond_pre
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_else & $ffff
        jsr emit_beq_id
        lda x_end & $ffff
        pha                         ; nested && / || / ?: clobber these
        lda x_else & $ffff
        pha
        jsr parse_bitor
        pla
        sta x_else & $ffff
        pla
        sta x_end & $ffff
        jsr emit_cond_pre
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_else & $ffff
        jsr emit_beq_id
        ldx #(as_lda1 & $ffff)
        ldy #as_lda1_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_jmp
        lda x_else & $ffff
        jsr emit_label_here
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_label_here
        lda #TY_INT               ; && yields int (D140)
        sta expr_ty & $ffff
        jmp pla_l
pla_done:
        rts

parse_bitor:
        jsr parse_bitxor
pbo_l:  lda cur_tok & $ffff
        cmp #TOK_OR
        bne pbo_done
        lda #TOK_OR
        pha
        lda expr_ty & $ffff
        sta lhs_ty & $ffff
        lda expr_aux & $ffff           ; D210: keep packed aux across levels
        sta lhs_aux & $ffff
        jsr push_lhs
        jsr lexer_next_token
        jsr parse_bitxor
        jsr emit_binop_lvl
        jmp pbo_l
pbo_done:
        rts

parse_bitxor:
        jsr parse_bitand
pbx_l:  lda cur_tok & $ffff
        cmp #TOK_XOR
        bne pbx_done
        lda #TOK_XOR
        pha
        lda expr_ty & $ffff
        sta lhs_ty & $ffff
        lda expr_aux & $ffff           ; D210: keep packed aux across levels
        sta lhs_aux & $ffff
        jsr push_lhs
        jsr lexer_next_token
        jsr parse_bitand
        jsr emit_binop_lvl
        jmp pbx_l
pbx_done:
        rts

parse_bitand:
        jsr parse_eq
pba_l:  lda cur_tok & $ffff
        cmp #TOK_AND
        bne pba_done
        lda #TOK_AND
        pha
        lda expr_ty & $ffff
        sta lhs_ty & $ffff
        lda expr_aux & $ffff           ; D210: keep packed aux across levels
        sta lhs_aux & $ffff
        jsr push_lhs
        jsr lexer_next_token
        jsr parse_eq
        jsr emit_binop_lvl
        jmp pba_l
pba_done:
        rts

parse_eq:
        jsr parse_rel
peq_l:  lda cur_tok & $ffff
        cmp #TOK_EQ
        beq peq_op
        cmp #TOK_NE
        bne peq_done
peq_op: pha
        lda expr_ty & $ffff
        sta lhs_ty & $ffff
        lda expr_aux & $ffff           ; D210: keep packed aux across levels
        sta lhs_aux & $ffff
        jsr push_lhs
        jsr lexer_next_token
        jsr parse_rel
        jsr emit_rel_op_lvl
        jmp peq_l
peq_done:
        rts

parse_rel:
        jsr parse_shift
prl_l:  lda cur_tok & $ffff
        cmp #TOK_LT
        beq prl_op
        cmp #TOK_LE
        beq prl_op
        cmp #TOK_GT
        beq prl_op
        cmp #TOK_GE
        bne prl_done
prl_op: pha
        lda expr_ty & $ffff
        sta lhs_ty & $ffff
        lda expr_aux & $ffff           ; D210: keep packed aux across levels
        sta lhs_aux & $ffff
        jsr push_lhs
        jsr lexer_next_token
        jsr parse_shift
        jsr emit_rel_op_lvl
        jmp prl_l
prl_done:
        rts

parse_shift:
        jsr parse_add
psh_l:  lda cur_tok & $ffff
        cmp #TOK_SHL
        beq psh_op
        cmp #TOK_SHR
        beq psh_op
        bne psh_done
psh_op: pha
        lda expr_ty & $ffff
        sta lhs_ty & $ffff
        lda expr_aux & $ffff           ; D210: keep packed aux across levels
        sta lhs_aux & $ffff
        jsr push_lhs
        jsr lexer_next_token
        jsr parse_add
        jsr emit_binop_lvl
        jmp psh_l
psh_done:
        rts

parse_add:
        jsr parse_mul
pad_l:  lda cur_tok & $ffff
        cmp #TOK_PLUS
        beq pad_op
        cmp #TOK_MINUS
        beq pad_op
        bne pad_done
pad_op: pha
        lda expr_ty & $ffff
        sta lhs_ty & $ffff
        lda expr_aux & $ffff           ; D210: keep packed aux across levels
        sta lhs_aux & $ffff
        jsr push_lhs
        jsr lexer_next_token
        jsr parse_mul
        jsr emit_binop_lvl
        jmp pad_l
pad_done:
        rts

parse_mul:
        jsr parse_unary
pmu_l:  lda cur_tok & $ffff
        cmp #TOK_STAR
        beq pmu_op
        cmp #TOK_SLASH
        beq pmu_op
        cmp #TOK_PCT
        bne pmu_done
pmu_op: pha
        lda expr_ty & $ffff
        sta lhs_ty & $ffff
        lda expr_aux & $ffff           ; D210: keep packed aux across levels
        sta lhs_aux & $ffff
        jsr push_lhs
        jsr lexer_next_token
        jsr parse_unary
        jsr emit_binop_lvl
        jmp pmu_l
pmu_done:
        rts

parse_unary:
        lda cur_tok & $ffff
        cmp #TOK_MINUS
        bne rng0_1568
        jmp pu_neg
rng0_1568:
        cmp #TOK_TILDE
        bne rng0_1570
        jmp pu_not
rng0_1570:
        cmp #TOK_BANG
        bne rng0_1572
        jmp pu_bang
rng0_1572:
        cmp #TOK_INC
        bne rng0_1574
        jmp pu_incdec
rng0_1574:
        cmp #TOK_DEC
        bne rng0_1576
        jmp pu_incdec
rng0_1576:
        cmp #TOK_STAR
        beq pu_star
        cmp #TOK_AND
        beq pu_addr
        jmp parse_primary
pu_star: jsr lexer_next_token
        jsr parse_unary           ; A = address
        lda expr_ty & $ffff
        cmp #TY_FARPTR
        beq pu_starf             ; D210: far deref
        cmp #TY_PCHAR
        beq pu_starc
        cmp #TY_PVOID
        beq pu_starerr
        cmp #TY_PPCHAR
        beq pu_starp
        cmp #TY_PPVOID
        beq pu_starpv
        bra pu_starint
pu_starc:
        jsr emit_deref_char
        lda #TY_CHAR
        sta expr_ty & $ffff
        rts
pu_starp:
        jsr emit_deref_word
        lda #TY_PCHAR
        sta expr_ty & $ffff
        rts
pu_starpv:
        jsr emit_deref_word
        lda #TY_PVOID
        sta expr_ty & $ffff
        rts
pu_starerr:
        jmp fail_syntax
pu_starint:
        jsr emit_deref_word
        lda #TY_INT
        sta expr_ty & $ffff
        rts
pu_starf:                         ; D210: *farptr — runtime A=off, X=bank
        lda expr_aux & $ffff
        and #$000F                ; packed elem type
        cmp #TY_CHAR
        beq pu_starfc
        jsr emit_fderef_word
        lda #TY_INT
        sta expr_ty & $ffff
        rts
pu_starfc:
        jsr emit_fderef_char
        lda #TY_CHAR
        sta expr_ty & $ffff
        rts
pu_addr: jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq pua_ident
        jmp pua_err
pua_ident:
        ldy #0
        sep #$20
pua_sv: lda cur_tok_str & $ffff,y
        sta var_name_sv & $ffff,y
        beq pua_svd
        iny
        bra pua_sv
pua_svd:
        rep #$30
        jsr lexer_next_token
        ldy #0
        sep #$20
pua_cp: lda var_name_sv & $ffff,y
        sta cur_tok_str & $ffff,y
        beq pua_cpd
        iny
        bra pua_cp
pua_cpd:
        rep #$30
        jsr add_var_lookup
        bcs pua_err
        sta cur_slot & $ffff
        jsr get_var_ty
        sta addr_ty & $ffff
        lda cur_slot & $ffff
        jsr get_var_glob
        bne pua_g
        lda cur_slot & $ffff
        jsr emit_addr_local_ptr
        bra pua_ty
pua_g:  lda cur_slot & $ffff
        jsr emit_addr_global
pua_ty: lda addr_ty & $ffff
        cmp #TY_CHAR
        beq pua_pc
        cmp #TY_ACHAR
        beq pua_pc
        cmp #TY_PCHAR
        beq pua_ppc
        cmp #TY_PVOID
        beq pua_ppv
        cmp #TY_STRUCT
        beq pua_pstruct         ; &struct_var -> TY_PSTRUCT (D156 Step D)
        lda #TY_PINT
        bra pua_st
pua_pstruct:
        lda #TY_PSTRUCT
        bra pua_st
pua_pc: lda #TY_PCHAR
        bra pua_st
pua_ppc:
        lda #TY_PPCHAR
        bra pua_st
pua_ppv:
        lda #TY_PPVOID
pua_st: sta expr_ty & $ffff
        clc
        rts
pua_err:
        jmp fail_syntax
pu_neg: jsr lexer_next_token
        jsr parse_unary
        lda expr_ty & $ffff
        jsr is32ty
        bne pun_32
        ldx #(as_eor_ffff & $ffff)
        ldy #as_eor_ffff_len
        jsr write_out
        ldx #(as_inc & $ffff)
        ldy #as_inc_len
        jsr write_out
        rts
pun_32: ldx #(as_jsr_neg32 & $ffff)
        ldy #as_jsr_neg32_len
        jmp write_out
pu_not: jsr lexer_next_token
        jsr parse_unary
        lda expr_ty & $ffff
        jsr is32ty
        bne punt_32
        ldx #(as_eor_ffff & $ffff)
        ldy #as_eor_ffff_len
        jsr write_out
        rts
punt_32:
        ldx #(as_jsr_not32 & $ffff)
        ldy #as_jsr_not32_len
        jmp write_out
pu_bang:
        jsr lexer_next_token
        jsr parse_unary
        jsr emit_logical_not
        rts
pu_incdec:
        lda cur_tok & $ffff
        sta post_op & $ffff
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        bne puid_err
        jsr add_var_lookup
        bcc puid_1
puid_err:
        jmp fail_syntax
puid_1: sta cur_slot & $ffff
        jsr lexer_next_token
        lda cur_slot & $ffff
        jsr get_var_ty
        sta post_ty & $ffff
        jsr is32ty
        sta lhs32 & $ffff
        lda cur_slot & $ffff
        jsr emit_load_var
        lda lhs32 & $ffff
        bne puid_32
        lda post_op & $ffff
        cmp #TOK_INC
        beq puid_inc
        ldx #(as_dec & $ffff)
        ldy #as_dec_len
        jsr write_out
        jmp puid_st
puid_inc:
        ldx #(as_inc & $ffff)
        ldy #as_inc_len
        jsr write_out
puid_st:
        lda post_ty & $ffff
        cmp #TY_PINT
        beq puid_step2
        cmp #TY_PPCHAR
        beq puid_step2
        cmp #TY_PPVOID
        bne puid_store
puid_step2:
        lda post_op & $ffff
        cmp #TOK_INC
        beq puid_step2inc
        ldx #(as_dec & $ffff)
        ldy #as_dec_len
        jsr write_out
        bra puid_store
puid_step2inc:
        ldx #(as_inc & $ffff)
        ldy #as_inc_len
        jsr write_out
puid_store:
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        lda cur_slot & $ffff
        jsr emit_store_var
        clc
        rts
puid_32:
        lda post_op & $ffff
        cmp #TOK_INC
        beq puid32_inc
        ldx #(as_jsr_dec32 & $ffff)
        ldy #as_jsr_dec32_len
        jsr write_out
        bra puid32_st
puid32_inc:
        ldx #(as_jsr_inc32 & $ffff)
        ldy #as_jsr_inc32_len
        jsr write_out
puid32_st:
        ldx #(as_phx & $ffff)
        ldy #as_phx_len
        jsr write_out
puid32_p32:
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
puid32_go:
        lda cur_slot & $ffff
        jsr emit_store_var
        clc
        rts

parse_primary:
        lda cur_tok & $ffff
        cmp #TOK_INT
        beq pp_int
        cmp #TOK_STRING
        beq pp_str
        cmp #TOK_CHARLIT
        beq pp_chr
        cmp #TOK_IDENT
        bne ppv_n
        jmp pp_var
ppv_n:  cmp #TOK_LPAREN
        bne ppp_n
        jmp pp_par
ppp_n:  jmp fail_syntax
pp_int: lda num_val & $ffff
        pha
        jsr lexer_next_token
        ldx #(as_lda_pre & $ffff)
        ldy #as_lda_pre_len
        jsr write_out
        pla
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        lda #TY_INT
        sta expr_ty & $ffff
        rts
pp_chr: lda num_val & $ffff
        pha
        jsr lexer_next_token
        ldx #(as_lda_pre & $ffff)
        ldy #as_lda_pre_len
        jsr write_out
        pla
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        lda #TY_INT
        sta expr_ty & $ffff
        rts
pp_str: jsr emit_strlit
        jsr lexer_next_token
        rts
pp_var: ; save ident name in var_name_sv (NOT the pushback: an enclosing
        ; assignment reads pb_str in emit_store_var_pb)
        ldy #0
        sep #$20
ppv_sv: lda cur_tok_str & $ffff,y
        sta var_name_sv & $ffff,y
        beq ppv_svd
        iny
        bra ppv_sv
ppv_svd:
        rep #$30
        jsr lexer_next_token
        lda cur_tok & $ffff
        cmp #TOK_LPAREN
        bne ppv_nc
        jmp pp_call
ppv_nc: ; plain variable: restore name into cur_tok_str and look up
        ldy #0
        sep #$20
ppv_rs: lda var_name_sv & $ffff,y
        sta cur_tok_str & $ffff,y
        beq ppv_rsd
        iny
        bra ppv_rs
ppv_rsd:
        rep #$30
        jsr add_var_lookup
        bcc ppv_1
        jmp fail_syntax
ppv_1: sta cur_slot & $ffff
        ; struct member access?
        lda cur_tok & $ffff
        cmp #TOK_DOT
        bne ppv_nodot
        jmp pp_member
ppv_nodot:
        ; pointer-to-struct member access? (D156 Step D)
        lda cur_tok & $ffff
        cmp #TOK_ARROW
        bne ppv_noarrow
        jmp pp_arrow
ppv_noarrow:
        ; array subscript?
        lda cur_tok & $ffff
        cmp #TOK_LBRACKET
        bne ppv_plain
        jmp pp_sub
ppv_plain:
        ; plain var: set expr_ty, load value (arrays decay to address)
        lda cur_slot & $ffff
        jsr get_var_ty
        sta expr_ty & $ffff
        ; D210: capture packed aux (far pointer elem/struct) for deref/arrow
        lda cur_slot & $ffff
        asl a
        clc
        adc #(var_aux & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y
        sta expr_aux & $ffff
        lda expr_ty & $ffff     ; restore A = type (aux capture clobbered it)
        cmp #TY_STRUCT
        bne ppv_scalar
        jmp fail_syntax          ; aggregate rvalues need a specialised path
ppv_scalar:
        cmp #TY_ACHAR
        beq ppv_decay
        cmp #TY_AINT
        beq ppv_decay
        lda cur_slot & $ffff
        jsr emit_load_var       ; cur already = token after the ident
        jmp ppv_postfix
ppv_decay:
        lda expr_ty & $ffff
        cmp #TY_ACHAR
        bne ppv_di
        lda #TY_PCHAR
        bra ppv_dt
ppv_di: lda #TY_PINT
ppv_dt: sta expr_ty & $ffff
        lda cur_slot & $ffff
        jsr get_var_glob
        bne ppv_ga
        lda cur_slot & $ffff
        jsr emit_addr_local_ptr
        rts
ppv_ga: lda cur_slot & $ffff
        jsr emit_addr_global
        rts

; pp_member: struct member access '.' for rvalues (D153 Step B)
; Entry: cur_slot = struct variable slot, cur_tok = TOK_DOT
; Looks up member in the struct's member table, emits load with offset.
; Only global struct variables and 16-bit members supported in Step B.
pp_member:
        ; verify the variable is a struct
        lda cur_slot & $ffff
        jsr get_var_ty
        cmp #TY_STRUCT
        beq ppm_isstruct
        jmp fail_syntax
ppm_isstruct:
        ; get struct index from var_aux[slot]
        lda cur_slot & $ffff
        sta mem_slot & $ffff
        asl a
        clc
        adc #(var_aux & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y   ; A = struct index
        ; consume '.' and expect member name
        pha                     ; save struct index
        jsr lexer_next_token    ; past '.'
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq ppm_ident
        pla
        jmp fail_syntax
ppm_ident:
        pla                     ; restore struct index
        jsr find_member         ; cur_tok_str = member name
        bcc ppm_found
        jmp fail_syntax
ppm_found:
        ; save member offset and type
        lda fm_off & $ffff
        sta mem_off & $ffff
        lda fm_ty & $ffff
        sta expr_ty & $ffff
        ; reject 32-bit members in Step B
        jsr is32ty
        beq ppm_16
        jmp fail_syntax
ppm_16:
        lda expr_ty & $ffff
        cmp #TY_CHAR             ; D227: char member reads are zero-extended bytes
        beq ppm_char
        lda mem_slot & $ffff
        jsr get_var_glob
        bne ppm_global
        lda mem_slot & $ffff
        jsr emit_load_local_member  ; locals and params use frame addressing
        bra ppm_consume
ppm_global:
        ; emit "lda _name+offset & $ffff"
        lda mem_slot & $ffff
        jsr emit_lda_global_member
        bra ppm_consume
ppm_char:
        lda mem_slot & $ffff
        jsr get_var_glob
        bne ppm_char_g
        lda mem_slot & $ffff
        jsr emit_local_member_addr
        jmp emit_deref_char_b0   ; A = fp+off+member -> zero-extended byte
ppm_char_g:
        lda mem_slot & $ffff
        jsr emit_addr_global_member
        jmp emit_deref_char      ; A = &_name+off -> zero-extended byte
ppm_consume:
        ; consume member name
        jsr lexer_next_token    ; past member IDENT
        jmp ppv_postfix

; pp_arrow: pointer-to-struct member access '->' for rvalues (D156 Step D)
; Entry: cur_slot = pointer variable slot, cur_tok = TOK_ARROW.
; Emits: load ptr, clc + adc #offset, deref word (DBR). Works for global
; and local pointer variables. 16-bit members only; no postfix ++/--.
pp_arrow:
        ; verify the variable is a pointer to struct
        lda cur_slot & $ffff
        jsr get_var_ty
        cmp #TY_PSTRUCT
        beq ppa_isptr
        cmp #TY_FARPTR           ; D210: far pointer to struct
        beq ppa_isfar
        jmp fail_syntax
ppa_isfar:
        lda #1
        sta mem_far & $ffff
        lda cur_slot & $ffff
        sta mem_slot & $ffff
        asl a
        clc
        adc #(var_aux & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y   ; packed aux = elem | struct_idx<<4
        sta tmp_b & $ffff
        and #$000F
        cmp #TY_STRUCT
        beq ppa_farok
        jmp fail_syntax
ppa_farok:
        lda tmp_b & $ffff
        and #$00F0
        lsr a
        lsr a
        lsr a
        lsr a                   ; A = struct index
        bra ppa_haveidx
ppa_isptr:
        stz mem_far & $ffff
        lda cur_slot & $ffff
        sta mem_slot & $ffff
        asl a
        clc
        adc #(var_aux & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y   ; A = struct index
ppa_haveidx:
        ; consume '->' and expect member name
        pha                     ; save struct index
        jsr lexer_next_token    ; past '->'
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        beq ppa_ident
        pla
        jmp fail_syntax
ppa_ident:
        pla                     ; restore struct index
        jsr find_member         ; cur_tok_str = member name
        bcc ppa_found
        jmp fail_syntax
ppa_found:
        lda fm_off & $ffff
        sta mem_off & $ffff
        lda fm_ty & $ffff
        sta expr_ty & $ffff
        ; reject 32-bit members in Step D
        jsr is32ty
        beq ppa_16
        jmp fail_syntax
ppa_16:
        ; emit: load ptr value, add member offset, deref word
        lda mem_slot & $ffff
        jsr emit_load_var       ; A = ptr value (target runtime)
        lda expr_ty & $ffff
        cmp #TY_CHAR            ; D227: char member reads are zero-extended bytes
        beq ppa_char
        lda mem_far & $ffff     ; D210: far member read
        beq ppa_near_emit
        jsr emit_fptr_plus_imm  ; A=off+mem_off, X=bank(+carry)
        jsr emit_fderef_word    ; A = member value (far)
        bra ppa_consume
ppa_char:
        lda mem_far & $ffff
        beq ppa_char_near
        jsr emit_fptr_plus_imm
        jmp emit_fderef_char    ; A = zero-extended byte (far)
ppa_char_near:
        jsr emit_ptr_plus_imm
        jmp emit_deref_char     ; A = zero-extended byte (DBR)
ppa_near_emit:
        jsr emit_ptr_plus_imm   ; A = ptr + mem_off
        jsr emit_deref_word     ; A = member value (DBR)
ppa_consume:
        ; consume member name
        jsr lexer_next_token    ; past member IDENT
        rts                     ; no postfix on '->' members (limitation)

ppv_postfix:
        lda cur_tok & $ffff
        cmp #TOK_INC
        beq ppv_postinc
        cmp #TOK_DEC
        beq ppv_postdec
        rts
ppv_postinc:
        lda #TOK_INC
        bra ppv_postop
ppv_postdec:
        lda #TOK_DEC
ppv_postop:
        sta post_op & $ffff
        jsr lexer_next_token       ; consume the postfix operator
        lda cur_slot & $ffff
        jsr get_var_ty
        sta post_ty & $ffff
        jsr is32ty
        bne ppv_post32
        ldx #(as_pha & $ffff)     ; keep the old value as the expression result
        ldy #as_pha_len
        jsr write_out
        jsr ppv_post_step
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        lda cur_slot & $ffff
        jsr emit_store_var
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        bra ppv_postdone
ppv_post32:
        ldx #(as_phx & $ffff)
        ldy #as_phx_len
        jsr write_out
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        lda post_op & $ffff
        cmp #TOK_INC
        beq ppv_post32inc
        ldx #(as_jsr_dec32 & $ffff)
        ldy #as_jsr_dec32_len
        jsr write_out
        bra ppv_post32store
ppv_post32inc:
        ldx #(as_jsr_inc32 & $ffff)
        ldy #as_jsr_inc32_len
        jsr write_out
ppv_post32store:
        ldx #(as_phx & $ffff)
        ldy #as_phx_len
        jsr write_out
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        lda cur_slot & $ffff
        jsr emit_store_var
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        ldx #(as_plx & $ffff)
        ldy #as_plx_len
        jsr write_out
ppv_postdone:
        rts
ppv_post_step:
        lda post_op & $ffff
        cmp #TOK_INC
        beq ppv_poststep_inc
        ldx #(as_dec & $ffff)
        ldy #as_dec_len
        jsr write_out
        bra ppv_poststep_check
ppv_poststep_inc:
        ldx #(as_inc & $ffff)
        ldy #as_inc_len
        jsr write_out
ppv_poststep_check:
        lda post_ty & $ffff
        cmp #TY_PINT
        beq ppv_poststep2
        cmp #TY_PPCHAR
        beq ppv_poststep2
        cmp #TY_PPVOID
        bne ppv_poststep_done
ppv_poststep2:
        lda post_op & $ffff
        cmp #TOK_INC
        beq ppv_poststep2inc
        ldx #(as_dec & $ffff)
        ldy #as_dec_len
        jmp write_out
ppv_poststep2inc:
        ldx #(as_inc & $ffff)
        ldy #as_inc_len
        jmp write_out
ppv_poststep_done:
        rts
pp_sub: ; cur = '[' ; cur_slot = array var -> rvalue arr[i]
        lda cur_slot & $ffff
        jsr emit_sub_addr        ; A = &arr[i], expr_ty = elem ty, cur past ']'
        lda sub_glob & $ffff     ; 1 = global (DBR deref), 0 = local (bank 0)
        bne pp_sub_g
        lda expr_ty & $ffff
        cmp #TY_CHAR
        bne pp_sub_w0
        jsr emit_deref_char_b0
        jmp pp_sub_postfix
pp_sub_w0:
        jsr emit_deref_word_b0
        jmp pp_sub_postfix
pp_sub_g:
        lda expr_ty & $ffff
        cmp #TY_CHAR
        bne pp_sub_wg
        jsr emit_deref_char
        jmp pp_sub_postfix
pp_sub_wg:
        jsr emit_deref_word
pp_sub_postfix:
        lda cur_tok & $ffff
        cmp #TOK_INC
        beq pp_sub_post
        cmp #TOK_DEC
        beq pp_sub_post
        rts
pp_sub_post:
        sta post_op & $ffff
        jsr lexer_next_token       ; consume the postfix operator
        lda expr_ty & $ffff
        sta post_ty & $ffff
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        jsr ppv_post_step
        lda sub_glob & $ffff
        bne pp_sub_storeg
        lda post_ty & $ffff
        cmp #TY_CHAR
        beq pp_sub_storec0
        jsr emit_sta_at_word_b0
        bra pp_sub_stored
pp_sub_storec0:
        jsr emit_sta_at_char_b0
        bra pp_sub_stored
pp_sub_storeg:
        lda post_ty & $ffff
        cmp #TY_CHAR
        beq pp_sub_storecg
        jsr emit_sta_at_word
        bra pp_sub_stored
pp_sub_storecg:
        jsr emit_sta_at_char
pp_sub_stored:
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        rts
pp_call:
        ; function call: save name at call_names[call_depth*32]
        lda call_depth & $ffff
        cmp #8
        bcc ppc_dok
        jmp fail_syntax
ppc_dok:
        asl a
        asl a
        asl a
        asl a
        asl a                   ; *32
        clc
        adc #(call_names & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
ppc_cp: lda var_name_sv & $ffff,y
        sta (tmp_a & $ffff),y
        beq ppc_cpd
        iny
        bra ppc_cp
ppc_cpd:
        rep #$30
        lda call_depth & $ffff
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(call_names & $ffff)
        tax
        jsr lookup_function
        bcs ppc_unknown
        lda func_idx & $ffff
        inc a
        bra ppc_havefn
ppc_unknown:
        lda #0
ppc_havefn:
        ldx call_depth & $ffff
        sep #$20
        sta call_funcs & $ffff,x
        rep #$30
        lda arg_bytes & $ffff
        pha
        lda nargs & $ffff
        pha
        inc call_depth & $ffff
        jsr parse_call_args
        bcc ppc_argsok
        jmp ppc_err
ppc_argsok:
        dec call_depth & $ffff
        lda call_far & $ffff           ; D210: -F emits uniform JSL C calls
        beq ppc_nearpre
        ldx #(as_jsl_pre & $ffff)
        ldy #as_jsl_pre_len
        jsr write_out
        bra ppc_predone
ppc_nearpre:
        ldx #(as_jsr_pre & $ffff)
        ldy #as_jsr_pre_len
        jsr write_out
ppc_predone:
        lda call_depth & $ffff
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(call_names & $ffff)
        tax
        jsr emit_strz
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        lda call_depth & $ffff
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(call_names & $ffff)
        tax
        jsr lookup_function
        bcc ppc_typed
        lda #TY_INT
ppc_typed:
        sta expr_ty & $ffff
        jsr is32ty
        beq ppc_save16
        ldx #(as_save32 & $ffff)
        ldy #as_save32_len
        jsr write_out
        bra ppc_clean
ppc_save16:
        ; caller cleans args: tax / tsc / clc / adc #(arg_bytes) / tcs / txa
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
ppc_clean:
        ldx #(as_tsc & $ffff)
        ldy #as_tsc_len
        jsr write_out
        ldx #(as_clc & $ffff)
        ldy #as_clc_len
        jsr write_out
        ldx #(as_adc & $ffff)
        ldy #as_adc_len
        jsr write_out
        lda arg_bytes & $ffff
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        ldx #(as_tcs & $ffff)
        ldy #as_tcs_len
        jsr write_out
        lda expr_ty & $ffff
        jsr is32ty
        beq ppc_restore16
        ldx #(as_restore32 & $ffff)
        ldy #as_restore32_len
        jsr write_out
        bra ppc_restored
ppc_restore16:
        ldx #(as_txa & $ffff)
        ldy #as_txa_len
        jsr write_out
ppc_restored:
        pla
        sta nargs & $ffff
        pla
        sta arg_bytes & $ffff
        clc
        rts
ppc_err:
        jmp fail_syntax

; parse_call_args: cur = '(' ; evaluates args left-to-right and pushes 16/32-bit
; values, sets nargs/arg_bytes, leaves cur past ')'
parse_call_args:
        jsr lexer_next_token
        stz nargs & $ffff
        stz arg_bytes & $ffff
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne pca_l
        jmp pca_done
pca_l:  jsr expected_arg_type
        bcs pca_pre_err
        cmp #TY_STRUCT
        bne pca_scalar
        jmp pca_struct
pca_pre_err:
        jmp pca_bad
pca_scalar:
        jsr parse_expr
        jsr expected_arg_type
        bcs pca_pre_err
pca_expected:
        cmp #0
        beq pca_actual
        sta tmp_q & $ffff          ; D220: save expected arg type
        jsr is32ty
        beq pca_16
        lda expr_ty & $ffff
        jsr is32ty
        bne pca_32
        lda tmp_q & $ffff          ; D220: near->far pointer conversion
        cmp #TY_FARPTR
        bne pca_sextchk
        lda expr_ty & $ffff
        jsr is_ptr_type
        bne pca_far
pca_sextchk:
        lda expr_ty & $ffff
        cmp #TY_UINT
        beq pca_zero_extend
        cmp #TY_CHAR
        beq pca_zero_extend
        jsr emit_sext
        bra pca_32
pca_far:
        jsr emit_near_to_far
        bra pca_32
pca_zero_extend:
        ldx #(as_ldx0 & $ffff)
        ldy #as_ldx0_len
        jsr write_out
        bra pca_32
pca_actual:
        lda expr_ty & $ffff
        jsr is32ty
        bne pca_32
pca_16:
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        lda arg_bytes & $ffff
        clc
        adc #2
        sta arg_bytes & $ffff
        jmp pca_next
pca_32:
        ldx #(as_phx & $ffff)
        ldy #as_phx_len
        jsr write_out
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        lda arg_bytes & $ffff
        clc
        adc #4
        sta arg_bytes & $ffff
        bra pca_next
pca_struct:
        lda cur_tok & $ffff
        cmp #TOK_IDENT
        bne pca_struct_err
        jsr add_var_lookup
        bcs pca_struct_err
        sta arg_slot & $ffff
        jsr get_var_ty
        cmp #TY_STRUCT
        bne pca_struct_err
        lda arg_slot & $ffff
        jsr get_var_aux
        cmp arg_aux & $ffff
        bne pca_struct_err
        lda arg_slot & $ffff
        jsr get_var_size
        beq pca_struct_err
        sta arg_size & $ffff
        and #1
        bne pca_struct_err
        lda arg_size & $ffff
        sta arg_off & $ffff
pca_struct_loop:
        lda arg_off & $ffff
        sec
        sbc #2
        sta arg_off & $ffff
        sta mem_off & $ffff
        lda arg_slot & $ffff
        jsr get_var_glob
        bne pca_struct_global
        lda arg_slot & $ffff
        jsr emit_load_local_member
        bra pca_struct_push
pca_struct_global:
        lda arg_slot & $ffff
        jsr emit_lda_global_member
pca_struct_push:
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        lda arg_off & $ffff
        bne pca_struct_loop
        jsr lexer_next_token
        lda arg_bytes & $ffff
        clc
        adc arg_size & $ffff
        sta arg_bytes & $ffff
        jmp pca_next
pca_struct_err:
        jmp pca_bad
pca_next:
        inc nargs & $ffff
        lda cur_tok & $ffff
        cmp #TOK_COMMA
        beq pca_c
        cmp #TOK_RPAREN
        beq pca_done
        sec
        rts
pca_c:  jsr lexer_next_token
        jmp pca_l
pca_done:
        jsr expected_arg_type
        bcs pca_bad
        cmp #0
        bne pca_bad
        jsr lexer_next_token
        clc
        rts
pca_bad:
        sec
        rts

; far_sig_read: A = function index, X = image destination -> 64 B signature
; row loaded from the far heap (D206). Far offset = func_idx * 64 (32 type
; bytes + 32 aux bytes). User X/Y preserved (COP preserves them).
far_sig_read:
        rep #$30
        phx
        phy
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                  ; A = func_idx * 64
        ldy #64
        cop #MEM_FREAD
        bcc fsr_ok
        jmp fail_far
fsr_ok: ply
        plx
        rep #$30
        rts

; far_sig_write: A = function index, X = image source -> 64 B row stored.
far_sig_write:
        rep #$30
        phx
        phy
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        ldy #64
        cop #MEM_FWRITE
        bcc fsw_ok
        jmp fail_far
fsw_ok: ply
        plx
        rep #$30
        rts

; A=0 for an unchecked call or no remaining argument; carry means too many.
expected_arg_type:
        stz arg_aux & $ffff
        lda call_depth & $ffff
        dec a
        tax
        sep #$20
        lda call_funcs & $ffff,x
        rep #$30
        and #$00FF
        beq eat_none
        dec a
        tax
        sep #$20
        lda func_arity & $ffff,x
        rep #$30
        and #$00FF
        cmp #$00FF
        beq eat_none
        cmp nargs & $ffff
        bcc eat_error
        beq eat_none
        stx sig_func_idx & $ffff    ; X = func_idx (0-based)
        lda call_depth & $ffff
        dec a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                        ; A = (call_depth-1) * 64
        sta sig_slot & $ffff         ; slot byte offset within sig_bounce
        clc
        adc #(sig_bounce & $ffff)
        tax                          ; X = bounce slot address
        lda sig_func_idx & $ffff
        jsr far_sig_read             ; row -> per-depth bounce slot (D206)
        lda sig_slot & $ffff
        clc
        adc nargs & $ffff
        clc
        adc #32
        tax
        sep #$20
        lda sig_bounce & $ffff,x     ; aux byte at slot[32+nargs]
        rep #$30
        and #$00FF
        sta arg_aux & $ffff
        lda sig_slot & $ffff
        clc
        adc nargs & $ffff
        tax
        sep #$20
        lda sig_bounce & $ffff,x     ; type byte at slot[nargs]
        rep #$30
        and #$00FF
        clc
        rts
eat_none:
        lda #0
        clc
        rts
eat_error:
        sec
        rts

; X points to a NUL-terminated function name. Returns its type or carry set.
lookup_function:
        stx tmp_a & $ffff
        stz func_idx & $ffff
lf_next:
        lda func_idx & $ffff
        cmp func_count & $ffff
        bcs lf_missing
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(func_names & $ffff)
        sta tmp_b & $ffff
        ldy #0
        sep #$20
lf_compare:
        lda (tmp_a & $ffff),y
        cmp (tmp_b & $ffff),y
        bne lf_different
        cmp #0
        beq lf_found
        iny
        bra lf_compare
lf_different:
        rep #$30
        inc func_idx & $ffff
        bra lf_next
lf_found:
        rep #$30
        ldx func_idx & $ffff
        sep #$20
        lda func_types & $ffff,x
        rep #$30
        and #$00FF
        clc
        rts
lf_missing:
        sec
        rts

register_function:
        ldx #(fn_name & $ffff)
        jsr lookup_function
        bcs rf_add
        cmp fn_ret_ty & $ffff
        bne rf_error
        clc
        rts
rf_add:
        lda func_count & $ffff
        cmp #MAX_FUNCS
        bcs rf_error
        tax
        sep #$20
        lda fn_ret_ty & $ffff
        sta func_types & $ffff,x
        lda #$FF
        sta func_arity & $ffff,x
        rep #$30
        txa
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(func_names & $ffff)
        sta tmp_b & $ffff
        ldy #0
        sep #$20
rf_copy:
        lda fn_name & $ffff,y
        sta (tmp_b & $ffff),y
        beq rf_done
        iny
        bra rf_copy
rf_done:
        rep #$30
        inc func_count & $ffff
        clc
        rts
rf_error:
        sec
        rts

register_signature:
        lda param_unspec & $ffff
        bne rs_ok
        stz sig_new & $ffff
        ldx func_idx & $ffff
        sep #$20
        lda func_arity & $ffff,x
        rep #$30
        and #$00FF
        cmp #$00FF
        beq rs_new
        cmp param_cnt & $ffff
        bne rs_error
        bra rs_compare
rs_new:
        inc sig_new & $ffff
        lda param_cnt & $ffff
        sep #$20
        sta func_arity & $ffff,x
        rep #$30
rs_compare:
        ldy #0
        lda param_cnt & $ffff
        beq rs_ok
        lda sig_new & $ffff
        bne rs_loop               ; new row: no read, loop fills sig_stage
        lda func_idx & $ffff
        ldx #(sig_stage & $ffff)
        jsr far_sig_read          ; existing row -> sig_stage for compare
        bra rs_loop
rs_loop:
        sep #$20
        lda param_types & $ffff,y
        ldx sig_new & $ffff
        bne rs_store
        cmp sig_stage & $ffff,y
        bne rs_mismatch
        lda param_aux & $ffff,y
        cmp sig_stage_aux & $ffff,y
        bne rs_mismatch
        bra rs_next
rs_store:
        sta sig_stage & $ffff,y
        lda param_aux & $ffff,y
        sta sig_stage_aux & $ffff,y
rs_next:
        rep #$30
        iny
        cpy param_cnt & $ffff
        bcc rs_loop
        lda sig_new & $ffff
        beq rs_ok
        lda func_idx & $ffff
        ldx #(sig_stage & $ffff)
        jsr far_sig_write         ; new row -> far heap (D206)
rs_ok:
        clc
        rts
rs_mismatch:
        rep #$30
rs_error:
        sec
        rts

; ---- 6d: typed variable / pointer helpers ----
; get_var_ty: A=slot -> A=var_ty[slot]
get_var_ty:
        tax
        sep #$20
        lda var_ty & $ffff,x
        rep #$30
        and #$00FF
        rts
get_var_aux:
        asl a
        tax
        lda var_aux & $ffff,x
        rts
get_var_size:
        jsr get_var_ty
        cmp #TY_STRUCT
        bne gvs_scalar
        txa
        asl a
        tax
        lda var_aux & $ffff,x
        asl a
        tax
        lda struct_sizes & $ffff,x
        rts
gvs_scalar:
        jsr is32ty
        beq gvs_2
        lda #4
        rts
gvs_2:  lda #2
        rts
; get_var_glob: A=slot -> A=var_glob[slot]
get_var_glob:
        tax
        sep #$20
        lda var_glob & $ffff,x
        rep #$30
        and #$00FF
        rts
; emit_lda_global: A=slot -> "lda _name & $ffff"
emit_lda_global:
        pha
        ldx #(as_lda_sym & $ffff)
        ldy #as_lda_sym_len
        jsr write_out
        pla
        jsr emit_name_slot
        ldx #(as_sym_post_abs & $ffff)
        ldy #as_sym_post_abs_len
        jmp write_out
; emit_lda_global_member: A=slot, mem_off=byte offset
;   -> "lda _name+off & $ffff" (16-bit member load)
emit_lda_global_member:
        pha
        ldx #(as_lda_sym & $ffff)
        ldy #as_lda_sym_len
        jsr write_out
        pla
        pha
        jsr emit_name_slot
        ldx #(as_plus & $ffff)
        ldy #as_plus_len
        jsr write_out
        lda mem_off & $ffff
        jsr emit_dec16
        ldx #(as_sym_post_abs & $ffff)
        ldy #as_sym_post_abs_len
        jsr write_out
        pla
        rts
; emit_addr_global_member: A=slot, mem_off=byte offset
;   -> "lda #(_name+off & $ffff)" (D227: member address for byte access)
emit_addr_global_member:
        pha
        ldx #(as_lda_imm_sym & $ffff)
        ldy #as_lda_imm_sym_len
        jsr write_out
        pla
        pha
        jsr emit_name_slot
        ldx #(as_plus & $ffff)
        ldy #as_plus_len
        jsr write_out
        lda mem_off & $ffff
        jsr emit_dec16
        ldx #(as_sym_post & $ffff)
        ldy #as_sym_post_len
        jsr write_out
        pla
        rts
; emit_sta_global_member: A=slot, mem_off=byte offset -> "sta _name+off & $ffff"
emit_sta_global_member:
        pha
        ldx #(as_sta_sym & $ffff)
        ldy #as_sta_sym_len
        jsr write_out
        pla
        pha
        jsr emit_name_slot
        ldx #(as_plus & $ffff)
        ldy #as_plus_len
        jsr write_out
        lda mem_off & $ffff
        jsr emit_dec16
        ldx #(as_sym_post_abs & $ffff)
        ldy #as_sym_post_abs_len
        jsr write_out
        pla
        rts
; emit_ptr_plus_imm: mem_off = byte offset -> "clc" + "adc #$<hex>"
; Target runtime: A = A + mem_off (member address from struct pointer).
emit_ptr_plus_imm:
        ldx #(as_clc & $ffff)
        ldy #as_clc_len
        jsr write_out
        ldx #(as_adc & $ffff)
        ldy #as_adc_len
        jsr write_out
        lda mem_off & $ffff
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out
; emit_sta_global: A=slot -> "sta _name & $ffff"
emit_sta_global:
        pha
        ldx #(as_sta_sym & $ffff)
        ldy #as_sta_sym_len
        jsr write_out
        pla
        jsr emit_name_slot
        ldx #(as_sym_post_abs & $ffff)
        ldy #as_sym_post_abs_len
        jmp write_out
; emit_addr_global: A=slot -> "lda #(_name & $ffff)"
emit_addr_global:
        pha
        ldx #(as_lda_imm_sym & $ffff)
        ldy #as_lda_imm_sym_len
        jsr write_out
        pla
        jsr emit_name_slot
        ldx #(as_sym_post & $ffff)
        ldy #as_sym_post_len
        jmp write_out
; emit_addr_local: A=slot -> A = fp + var_offs[slot]
emit_addr_local:
        pha
        jsr slot_off16
        jsr emit_fp_plus
        pla
        rts
emit_addr_local_ptr:
        jsr emit_addr_local
        ldx #(as_ora_stack_tag & $ffff)
        ldy #as_ora_stack_tag_len
        jmp write_out
; emit_local_member_addr: A=slot, mem_off=offset -> target A = fp+off+member
emit_local_member_addr:
        jsr emit_addr_local
        jmp emit_ptr_plus_imm
; emit_load_local_member: A=slot, mem_off=offset -> target A = member word
emit_load_local_member:
        jsr emit_local_member_addr
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_lda_absx & $ffff)
        ldy #as_lda_absx_len
        jmp write_out
; emit_load_var: A=slot -> scalar value in A (X=hi for 32-bit) (no array decay)
emit_load_var:
        sta tmp_r & $ffff
        jsr get_var_ty
        jsr is32ty
        bne elv_32
        lda tmp_r & $ffff
        jsr get_var_ty
        cmp #TY_CHAR             ; D227: scalar char loads are zero-extended bytes
        beq elv_char
        lda tmp_r & $ffff
        jsr get_var_glob
        bne elv_g
        lda tmp_r & $ffff
        jmp emit_load_local
elv_g:  lda tmp_r & $ffff
        jmp emit_lda_global
elv_char:
        lda tmp_r & $ffff
        jsr get_var_glob
        bne elv_char_g
        lda tmp_r & $ffff
        jsr slot_off16
        jsr emit_fp_plus
        jmp emit_deref_char_b0   ; A = fp+off -> zero-extended byte
elv_char_g:
        lda tmp_r & $ffff
        jsr emit_addr_global     ; A = &_sym
        jmp emit_deref_char      ; jsr _deref_char (DBR window, zero-ext)
elv_32: lda tmp_r & $ffff
        jsr get_var_glob
        bne elv32_g
        lda tmp_r & $ffff
        jmp emit_load_local32
elv32_g:
        lda tmp_r & $ffff
        jmp emit_lda_global32

; emit_load_local32: A=slot -> A=lo, X=hi
emit_load_local32:
        jsr slot_off16             ; (slot also in tmp_r; stack must stay balanced)
        jsr emit_fp_plus
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_lda_absx & $ffff)
        ldy #as_lda_absx_len
        jsr write_out
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        ldx #(as_lda_absx2 & $ffff)
        ldy #as_lda_absx2_len
        jsr write_out
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jmp write_out

; emit_lda_global32: A=slot -> A=lo, X=hi
emit_lda_global32:
        pha
        ldx #(as_lda_sym & $ffff)
        ldy #as_lda_sym_len
        jsr write_out
        pla
        pha
        jsr emit_name_slot
        ldx #(as_sym_post_abs & $ffff)
        ldy #as_sym_post_abs_len
        jsr write_out
        pla
        pha
        ldx #(as_ldx_sym & $ffff)
        ldy #as_ldx_sym_len
        jsr write_out
        pla
        jsr emit_name_slot
        ldx #(as_plus2_post & $ffff)
        ldy #as_plus2_post_len
        jmp write_out
; emit_store_var: A=slot; value on top of stack ([hi][lo] for 32-bit)
emit_store_var:
        sta tmp_r & $ffff
        jsr get_var_ty
        jsr is32ty
        bne esv_32
        lda tmp_r & $ffff
        jsr get_var_ty
        cmp #TY_CHAR             ; D227: scalar char stores are single bytes
        beq esv_char
        lda tmp_r & $ffff
        jsr get_var_glob
        bne esv_g
        lda tmp_r & $ffff
        jmp emit_store_local
esv_g:  ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        lda tmp_r & $ffff
        jmp emit_sta_global
esv_char:
        lda tmp_r & $ffff
        jsr get_var_glob
        bne esv_char_g
        lda tmp_r & $ffff
        jsr slot_off16
        jsr emit_fp_plus
        ldx #(as_tax & $ffff)     ; X = fp+off
        ldy #as_tax_len
        jsr write_out
        ldx #(as_pla & $ffff)     ; A = value
        ldy #as_pla_len
        jsr write_out
        jmp emit_sta_at_char_b0   ; sep/sta a:$0000,x/rep — byte store
esv_char_g:
        lda tmp_r & $ffff
        jsr emit_addr_global     ; A = &_sym
        ldx #(as_tax & $ffff)     ; X = &_sym
        ldy #as_tax_len
        jsr write_out
        ldx #(as_pla & $ffff)     ; A = value
        ldy #as_pla_len
        jsr write_out
        jmp emit_sta_at_char      ; jsr _store_char (DBR window) — byte store
esv_32: lda tmp_r & $ffff
        jsr get_var_glob
        bne esv32_g
        lda tmp_r & $ffff
        jmp emit_store_local32
esv32_g:
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        lda tmp_r & $ffff
        jsr emit_sta_global
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        lda tmp_r & $ffff
        pha
        ldx #(as_sta_sym2 & $ffff)
        ldy #as_sta_sym2_len
        jsr write_out
        pla
        jsr emit_name_slot
        ldx #(as_plus2_post & $ffff)
        ldy #as_plus2_post_len
        jmp write_out

; emit_store_local32: A=slot; value on stack [hi][lo] (top=lo)
emit_store_local32:
        jsr slot_off16             ; (slot also in tmp_r; stack must stay balanced)
        jsr emit_fp_plus
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ; stack top is [hi][lo] (lo first): pla/sta, pla, inx2/sta — the old
        ; phx/plx here stored the address instead of the value (D140)
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        ldx #(as_sta_absx & $ffff)
        ldy #as_sta_absx_len
        jsr write_out
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        ldx #(as_inx & $ffff)
        ldy #as_inx_len
        jsr write_out
        ldx #(as_inx & $ffff)
        ldy #as_inx_len
        jsr write_out
        ldx #(as_sta_absx & $ffff)
        ldy #as_sta_absx_len
        jmp write_out
; deref/store-at: A or X = address
emit_deref_word:                ; A=addr -> A=word; clobbers X
        jsr mark_used_ptr
        ldx #(as_jsr_deref_word & $ffff)
        ldy #as_jsr_deref_word_len
        jmp write_out
emit_deref_char:                ; A=addr -> A=zero-extended byte; clobbers X
        jsr mark_used_ptr
        ldx #(as_jsr_deref_char & $ffff)
        ldy #as_jsr_deref_char_len
        jmp write_out
emit_deref_word_b0:             ; bank-0 variant
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_lda_absx & $ffff)
        ldy #as_lda_absx_len
        jmp write_out
emit_deref_char_b0:
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_sep20 & $ffff)
        ldy #as_sep20_len
        jsr write_out
        ldx #(as_lda_absx & $ffff)
        ldy #as_lda_absx_len
        jsr write_out
        ldx #(as_rep30 & $ffff)
        ldy #as_rep30_len
        jsr write_out
        ldx #(as_and00ff & $ffff)
        ldy #as_and00ff_len
        jmp write_out
emit_sta_at_word:               ; X=addr, A=val -> word
        jsr mark_used_ptr
        ldx #(as_jsr_store_word & $ffff)
        ldy #as_jsr_store_word_len
        jmp write_out
emit_sta_at_char:               ; X=addr, A=val -> byte
        jsr mark_used_ptr
        ldx #(as_jsr_store_char & $ffff)
        ldy #as_jsr_store_char_len
        jmp write_out
mark_used_ptr:
        pha
        lda #1
        sta used_ptr & $ffff
        pla
        rts
emit_sta_at_word_b0:
        ldx #(as_sta_absx & $ffff)
        ldy #as_sta_absx_len
        jmp write_out
emit_sta_at_char_b0:
        ldx #(as_sep20 & $ffff)
        ldy #as_sep20_len
        jsr write_out
        ldx #(as_sta_absx & $ffff)
        ldy #as_sta_absx_len
        jsr write_out
        ldx #(as_rep30 & $ffff)
        ldy #as_rep30_len
        jmp write_out

; D210 (Phase 4.3): far pointer emitters. Runtime far pointer = A(offset u16),
; X(bank u16); cell layout [off lo][off hi][bank lo][bank hi] (matches the
; P_FBASE<<16 | offset descriptor). Helpers use [dp] long-indirect addressing
; and never mutate DBR.
emit_fderef_word:              ; A=off, X=bank -> A=word at far address
        ldx #(as_jsr_fderef_word & $ffff)
        ldy #as_jsr_fderef_word_len
        jmp write_out
emit_fderef_char:              ; A=off, X=bank -> A=zero-extended byte
        ldx #(as_jsr_fderef_char & $ffff)
        ldy #as_jsr_fderef_char_len
        jmp write_out
emit_fstore_word:              ; A=val, X=off, Y=bank -> word at far address
        ldx #(as_jsr_fstore_word & $ffff)
        ldy #as_jsr_fstore_word_len
        jmp write_out
emit_fstore_char:              ; A=val, X=off, Y=bank -> byte at far address
        ldx #(as_jsr_fstore_char & $ffff)
        ldy #as_jsr_fstore_char_len
        jmp write_out
emit_ply:
        ldx #(as_ply & $ffff)
        ldy #as_ply_len
        jmp write_out
; emit_ret: function return instruction (rts near / rtl under -F)
emit_ret:
        lda call_far & $ffff
        beq er_near
        ldx #(as_rtl & $ffff)
        ldy #as_rtl_len
        jmp write_out
er_near:
        ldx #(as_rts & $ffff)
        ldy #as_rts_len
        jmp write_out
; emit_fptr_plus_imm: runtime A=off, X=bank; adds mem_off to the offset word,
; carrying into the bank word on wrap (normalized far-pointer arithmetic).
emit_fptr_plus_imm:
        ldx #(as_clc & $ffff)
        ldy #as_clc_len
        jsr write_out
        ldx #(as_adc & $ffff)
        ldy #as_adc_len
        jsr write_out
        lda mem_off & $ffff
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        jsr emit_new_label
        pha                      ; save label id on stack (emit_dec16 inside
        jsr emit_bcc_id         ; the branch machinery clobbers tmp_r)
        ldx #(as_inx & $ffff)   ; inx: bank++ on offset wrap
        ldy #as_inx_len
        jsr write_out
        pla
        jmp emit_label_here     ; L<skip>:

; emit_binop: A = base op (TOK_PLUS..TOK_SHR), X = lhs, A = rhs -> A = result
emit_binop:
        cmp #TOK_PLUS
        beq eb_add
        cmp #TOK_MINUS
        beq eb_sub
        cmp #TOK_STAR
        bne rng2_2133
        jmp eb_mul
rng2_2133:
        cmp #TOK_SLASH
        bne rng1_2135
        jmp eb_div
rng1_2135:
        cmp #TOK_PCT
        bne rng0_2111
        jmp eb_mod
rng0_2111:
        cmp #TOK_AND
        bne rng0_2113
        jmp eb_and
rng0_2113:
        cmp #TOK_OR
        bne rng0_2115
        jmp eb_or
rng0_2115:
        cmp #TOK_XOR
        bne rng0_2117
        jmp eb_xor
rng0_2117:
        cmp #TOK_SHL
        bne rng0_2119
        jmp eb_shl
rng0_2119:
        cmp #TOK_SHR
        bne rng0_2121
        jmp eb_shr
rng0_2121:
        rts
eb_add: ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_clc & $ffff)
        ldy #as_clc_len
        jsr write_out
        ldx #(as_adc_mem & $ffff)
        ldy #as_adc_mem_len
        jmp write_out
; Runtime A = rhs and X = lhs; negate rhs - lhs to obtain lhs - rhs.
eb_sub: ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_sec & $ffff)
        ldy #as_sec_len
        jsr write_out
        ldx #(as_sbc_mem & $ffff)
        ldy #as_sbc_mem_len
        jsr write_out
        ldx #(as_eor_ffff & $ffff)
        ldy #as_eor_ffff_len
        jsr write_out
        ldx #(as_inc & $ffff)
        ldy #as_inc_len
        jmp write_out
eb_mul: ldx #(as_jsr_mul & $ffff)
        ldy #as_jsr_mul_len
        jmp write_out
eb_div: lda uns16 & $ffff
        bne eb_divu
        ldx #(as_jsr_div & $ffff)
        ldy #as_jsr_div_len
        jmp write_out
eb_divu:
        ldx #(as_jsr_udiv16 & $ffff)
        ldy #as_jsr_udiv16_len
        jmp write_out
eb_mod: lda uns16 & $ffff
        bne eb_modu
        ldx #(as_jsr_div & $ffff)
        ldy #as_jsr_div_len
        jsr write_out
        ldx #(as_lda_rem & $ffff)
        ldy #as_lda_rem_len
        jmp write_out
eb_modu:
        ldx #(as_jsr_udiv16 & $ffff)
        ldy #as_jsr_udiv16_len
        jsr write_out
        ldx #(as_lda_rem & $ffff)
        ldy #as_lda_rem_len
        jmp write_out
eb_and: ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_and_mem & $ffff)
        ldy #as_and_mem_len
        jmp write_out
eb_or:  ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_ora_mem & $ffff)
        ldy #as_ora_mem_len
        jmp write_out
eb_xor: ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_eor_mem & $ffff)
        ldy #as_eor_mem_len
        jmp write_out
eb_shl:
        ldx #(as_jsr_shl & $ffff)
        ldy #as_jsr_shl_len
        jmp write_out
eb_shr:
        ldx #(as_jsr_shr & $ffff)
        ldy #as_jsr_shr_len
        jmp write_out

; emit_strlit: emit DATA record for cur_tok_str (num_val = len) as _str<N>,
; then "lda #(_str<N> & $ffff)"; sets expr_ty = TY_PCHAR
emit_strlit:
        ldx #(as_seg_data & $ffff)
        ldy #as_seg_data_len
        jsr write_out
        ldx #(as_uscore & $ffff)
        ldy #as_uscore_len
        jsr write_out
        ldx #(str_prefix & $ffff)
        jsr emit_strz
        lda str_cnt & $ffff
        jsr emit_dec16
        ldx #(as_colon & $ffff)
        ldy #as_colon_len
        jsr write_out
        ldx #(as_byte_pre & $ffff)
        ldy #as_byte_pre_len
        jsr write_out
        ; emit bytes as decimal list (emit_dec16/write_out clobber Y -> phy/ply)
        ldy #0
esl_l:  cpy num_val & $ffff
        bcs esl_d
        sep #$20
        lda cur_tok_str & $ffff,y
        rep #$30
        and #$00FF
        phy
        jsr emit_dec16
        ply
        iny
        cpy num_val & $ffff
        bcs esl_nc
        phy
        ldx #(as_comma & $ffff)
        ldy #as_comma_len
        jsr write_out
        ply
esl_nc: bra esl_l
esl_d:  lda num_val & $ffff
        beq esl_zero
        ldx #(as_comma & $ffff)
        ldy #as_comma_len
        jsr write_out
esl_zero:
        lda #0
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        ldx #(as_seg_code & $ffff)
        ldy #as_seg_code_len
        jsr write_out
        ; lda #(_str<N> & $ffff)
        ldx #(as_lda_imm_sym & $ffff)
        ldy #as_lda_imm_sym_len
        jsr write_out
        ldx #(str_prefix & $ffff)
        jsr emit_strz
        lda str_cnt & $ffff
        jsr emit_dec16
        ldx #(as_sym_post & $ffff)
        ldy #as_sym_post_len
        jsr write_out
        inc str_cnt & $ffff
        lda #TY_PCHAR
        sta expr_ty & $ffff
        rts

; emit_sub_addr: array element address. cur_slot = array var; cur = '['.
; -> A = &arr[i]; sets expr_ty to elem type; leaves cur past ']'
emit_sub_addr:
        jsr get_var_ty
        sta sub_ty & $ffff         ; array ty (survives parse_expr)
        cmp #TY_ACHAR
        beq esa_tyok
        cmp #TY_AINT
        beq esa_tyok
        cmp #TY_PCHAR
        beq esa_ptr
        cmp #TY_PINT
        beq esa_ptr
        cmp #TY_PPCHAR
        beq esa_ptr
        cmp #TY_PPVOID
        beq esa_ptr
        jmp esa_err
esa_tyok:
        lda cur_slot & $ffff
        jsr get_var_glob
        sta sub_glob & $ffff      ; 1 = global
        lda cur_slot & $ffff
        jsr get_var_glob
        bne esa_g
        lda cur_slot & $ffff
        jsr emit_addr_local
        bra esa_b
esa_g:  lda cur_slot & $ffff
        jsr emit_addr_global
esa_b:  ldx #(as_pha & $ffff)     ; push base addr
        ldy #as_pha_len
        jsr write_out
        bra esa_index
esa_ptr:
        lda #1
        sta sub_glob & $ffff      ; pointer targets are addressed through DBR
        lda cur_slot & $ffff
        jsr emit_load_var
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
esa_index:
        jsr lexer_next_token      ; past '['
        jsr parse_expr            ; A = index
        lda sub_ty & $ffff
        cmp #TY_AINT
        beq esa_scale
        cmp #TY_PINT
        beq esa_scale
        cmp #TY_PPCHAR
        beq esa_scale
        cmp #TY_PPVOID
        bne esa_s1
esa_scale:
        ldx #(as_asl & $ffff)
        ldy #as_asl_len
        jsr write_out
esa_s1: ldx #(as_sta_rhs & $ffff) ; tmp_rhs = scaled index
        ldy #as_sta_rhs_len
        jsr write_out
        jsr emit_plx              ; X = base
        ldx #(as_txa & $ffff)     ; A = base (plx alone leaves A = scaled index)
        ldy #as_txa_len
        jsr write_out
        ldx #(as_clc & $ffff)
        ldy #as_clc_len
        jsr write_out
        ldx #(as_adc_mem & $ffff) ; A = base + index
        ldy #as_adc_mem_len
        jsr write_out
        lda cur_tok & $ffff
        cmp #TOK_RBRACKET
        bne esa_err
        jsr lexer_next_token
        lda sub_ty & $ffff
        cmp #TY_AINT
        bne esa_ct
        lda #TY_INT
        bra esa_et
esa_ct: cmp #TY_ACHAR
        beq esa_char
        cmp #TY_PCHAR
        beq esa_char
        cmp #TY_PINT
        beq esa_int
        cmp #TY_PPCHAR
        beq esa_pchar
        cmp #TY_PPVOID
        beq esa_pvoid
        jmp esa_err
esa_char:
        lda #TY_CHAR
        bra esa_et
esa_int:
        lda #TY_INT
        bra esa_et
esa_pchar:
        lda #TY_PCHAR
        bra esa_et
esa_pvoid:
        lda #TY_PVOID
esa_et: sta expr_ty & $ffff
        clc
        rts
esa_err:
        jmp fail_syntax

pp_par: jsr lexer_next_token
        jsr parse_expr
        lda cur_tok & $ffff
        cmp #TOK_RPAREN
        bne ppp_err
        jsr lexer_next_token
        rts
ppp_err:
        jmp fail_syntax

; --- small emit helpers for the expression parser ---
emit_plx:
        ldx #(as_plx & $ffff)
        ldy #as_plx_len
        jmp write_out

emit_near_branch:
        stx x_invptr & $ffff
        sty x_invlen & $ffff
        sta x_target & $ffff
        ldx x_invptr & $ffff
        ldy x_invlen & $ffff
        jsr write_out
        lda x_target & $ffff
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out

emit_far_branch:
        stx x_invptr & $ffff
        sty x_invlen & $ffff
        sta x_target & $ffff
        lda far_seq & $ffff
        inc far_seq & $ffff
        sta x_fskip & $ffff       ; D216: private cell -- x_skip is live in
        ldx x_invptr & $ffff      ; callers (emit_sext, do-while) across
        ldy x_invlen & $ffff      ; emit_branch_id; clobbering it emitted
        jsr write_out             ; duplicate Lc labels in far mode
        lda x_fskip & $ffff
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        lda x_target & $ffff
        jsr emit_jmp
        ldx #(as_far_lbl_pre & $ffff)
        ldy #as_far_lbl_pre_len
        jsr write_out
        lda x_fskip & $ffff
        jsr emit_dec16
        ldx #(as_colon & $ffff)
        ldy #as_colon_len
        jmp write_out

emit_beq_id:
        ldx #(as_beq_pre & $ffff)
        ldy #(as_far_bne_pre & $ffff)
        jmp emit_branch_id

emit_bne_id:
        ldx #(as_bne_pre & $ffff)
        ldy #(as_far_beq_pre & $ffff)
        jmp emit_branch_id

emit_bmi_id:
        ldx #(as_bmi_pre & $ffff)
        ldy #(as_far_bpl_pre & $ffff)
        jmp emit_branch_id

emit_bpl_id:
        ldx #(as_bpl_pre & $ffff)
        ldy #(as_far_bmi_pre & $ffff)
        jmp emit_branch_id

; X/Y select equal-length near/far prefixes; preserve the target in A.
emit_branch_id:
        pha
        lda far_mode & $ffff
        bne ebi_far
        pla
        ldy #as_beq_pre_len
        jmp emit_near_branch
ebi_far:
        tyx
        pla
        ldy #as_far_beq_pre_len
        jmp emit_far_branch

; is32ty: A = type -> A = 1 if 32-bit (TY_LONG/TY_ULONG) else 0
is32ty:
        cmp #TY_LONG
        beq i32_y
        cmp #TY_ULONG
        beq i32_y
        cmp #TY_FARPTR           ; D210: far pointer cell is 32-bit (off+bank)
        beq i32_y
        lda #0
        rts
i32_y:  lda #1
        rts

; emit_sext: runtime A (16-bit) -> X = sign extension (for int->long promotion)
emit_sext:
        jsr emit_new_label
        sta x_skip & $ffff
        ldx #(as_cmpi_pre & $ffff)
        ldy #as_cmpi_pre_len
        jsr write_out
        lda #$8000
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        lda x_skip & $ffff
        jsr emit_bcc_id
        ldx #(as_ldx_ffff & $ffff)
        ldy #as_ldx_ffff_len
        jsr write_out
        jsr emit_new_label
        sta x_no & $ffff
        lda x_no & $ffff
        jsr emit_jmp
        lda x_skip & $ffff
        jsr emit_label_here
        ldx #(as_ldx0 & $ffff)
        ldy #as_ldx0_len
        jsr write_out
        lda x_no & $ffff
        jsr emit_label_here
        rts

; is_ptr_type: A = type -> A = 1 if the value is a (near) pointer, else 0.
; Array types count: an array name decays to its element address (D220).
is_ptr_type:
        cmp #TY_PCHAR
        beq ipt_y
        cmp #TY_PINT
        beq ipt_y
        cmp #TY_PVOID
        beq ipt_y
        cmp #TY_PPCHAR
        beq ipt_y
        cmp #TY_PPVOID
        beq ipt_y
        cmp #TY_PSTRUCT
        beq ipt_y
        cmp #TY_ACHAR
        beq ipt_y
        cmp #TY_AINT
        beq ipt_y
        lda #0
        rts
ipt_y:  lda #1
        rts

; emit_near_to_far: runtime A = 16-bit near pointer -> A = offset word,
; X = bank word (D220). Tagged stack pointers (>= $C000) become bank 0 with
; the tag masked off; image pointers keep their DBR-relative offset and take
; the runtime data bank (DBR) so the far cell addresses the same byte.
; Replaces emit_sext for pointer sources widened to TY_FARPTR (sign
; extension produced bank $FFFF/$0000, which addresses the wrong memory).
emit_near_to_far:
        jsr emit_new_label
        sta x_skip & $ffff          ; stack-path label id
        ldx #(as_cmpi_pre & $ffff)  ; " cmp #$"
        ldy #as_cmpi_pre_len
        jsr write_out
        lda #$C000
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        lda x_skip & $ffff
        jsr emit_bcs_id             ; >= $C000 -> stack path
        ; --- image pointer: offset unchanged, bank = DBR (runtime) ---
        ldx #(as_ldx0 & $ffff)      ; " ldx #$0000"
        ldy #as_ldx0_len
        jsr write_out
        ldx #(as_sep10 & $ffff)     ; " sep #$10" (X 8-bit; high stays 0)
        ldy #as_sep10_len
        jsr write_out
        ldx #(as_phb & $ffff)       ; " phb"
        ldy #as_phb_len
        jsr write_out
        ldx #(as_plx & $ffff)       ; " plx" (8-bit pull: X lo = DBR)
        ldy #as_plx_len
        jsr write_out
        ldx #(as_rep30 & $ffff)     ; " rep #$30"
        ldy #as_rep30_len
        jsr write_out
        jsr emit_new_label
        sta x_no & $ffff            ; done label id
        lda x_no & $ffff
        jsr emit_jmp                ; jmp Ldone
        lda x_skip & $ffff
        jsr emit_label_here         ; Lstack:
        ldx #(as_and7fff & $ffff)   ; " and #$7FFF" (untag)
        ldy #as_and7fff_len
        jsr write_out
        ldx #(as_ldx0 & $ffff)      ; " ldx #$0000" (bank 0 = stack)
        ldy #as_ldx0_len
        jsr write_out
        lda x_no & $ffff
        jsr emit_label_here         ; Ldone:
        rts

; push_lhs: emit push of lhs value (A=lo, X=hi if lhs_ty 32-bit; else A only)
push_lhs:
        lda lhs_ty & $ffff
        jsr is32ty
        bne plh_32
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jmp write_out
plh_32: ldx #(as_phx & $ffff)
        ldy #as_phx_len
        jsr write_out
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jmp write_out

; emit_cond_pre: if expr_ty is 32-bit, fold hi into A (stx $42 / ora $42)
emit_cond_pre:
        lda expr_ty & $ffff
        jsr is32ty
        beq ecp_d
        ldx #(as_stx_r32h & $ffff)
        ldy #as_stx_r32h_len
        jsr write_out
        ldx #(as_ora_r32h & $ffff)
        ldy #as_ora_r32h_len
        jsr write_out
ecp_d:  rts

emit_bcc_id:
        ldx #(as_bcc_pre & $ffff)
        ldy #(as_far_bcs_pre & $ffff)
        jmp emit_branch_id

emit_bcs_id:
        ldx #(as_bcs_pre & $ffff)
        ldy #(as_far_bcc_pre & $ffff)
        jmp emit_branch_id

; emit_cmp_imm16: A = u16 -> "        cmp #$XXXX"
emit_cmp_imm16:
        pha
        ldx #(as_cmpi_pre & $ffff)
        ldy #as_cmpi_pre_len
        jsr write_out
        pla
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out

; emit_binop_lvl: after rhs parsed. stack: [op][lhs(2 or 4B)], A=rhs(lo),
; X=rhs hi if 32-bit; expr_ty = rhs ty, lhs_ty cell. -> A=result (X=hi if 32)
emit_binop_lvl:
        lda lhs_ty & $ffff
        jsr is32ty
        sta lhs32 & $ffff
        lda expr_ty & $ffff
        jsr is32ty
        ora lhs32 & $ffff
        beq ebl_narrow
        jmp ebl_wide
ebl_narrow:
        ; ---- 16-bit path ----
        lda lhs_ty & $ffff
        cmp #TY_UINT
        beq ebl_u16
        lda expr_ty & $ffff
        cmp #TY_UINT
        beq ebl_u16
        stz uns16 & $ffff
        bra ebl_16
ebl_u16:
        lda #1
        sta uns16 & $ffff
ebl_16: jsr emit_plx
        plx                     ; drop our own return addr (D137)
        pla                     ; op (pushed by caller before the jsr)
        phx                     ; restore return addr
        sta bin_op & $ffff
        cmp #TOK_PLUS
        beq ebl_ptrcheck
        cmp #TOK_MINUS
        bne ebl_noscale
ebl_ptrcheck:
        lda lhs_ty & $ffff
        cmp #TY_PINT
        beq ebl_scalecheck
        cmp #TY_PPCHAR
        beq ebl_scalecheck
        cmp #TY_PPVOID
        bne ebl_noscale
ebl_scalecheck:
        lda expr_ty & $ffff
        cmp #TY_INT
        beq ebl_scale
        cmp #TY_UINT
        beq ebl_scale
        cmp #TY_CHAR
        bne ebl_noscale
ebl_scale:
        ldx #(as_asl & $ffff)
        ldy #as_asl_len
        jsr write_out
ebl_noscale:
        lda bin_op & $ffff
        jsr emit_binop
        lda bin_op & $ffff
        cmp #TOK_PLUS
        beq ebl_ptrresult
        cmp #TOK_MINUS
        bne ebl_intresult
ebl_ptrresult:
        lda expr_ty & $ffff
        cmp #TY_INT
        beq ebl_ptrresult_ty
        cmp #TY_UINT
        beq ebl_ptrresult_ty
        cmp #TY_CHAR
        bne ebl_intresult
ebl_ptrresult_ty:
        lda lhs_ty & $ffff
        cmp #TY_PCHAR
        beq ebl_tyd
        cmp #TY_PINT
        beq ebl_tyd
        cmp #TY_PPCHAR
        beq ebl_tyd
        cmp #TY_PPVOID
        beq ebl_tyd
ebl_intresult:
        lda uns16 & $ffff
        bne ebl_tyu
        lda #TY_INT
        bra ebl_tyd
ebl_tyu:
        lda #TY_UINT
ebl_tyd:
        sta expr_ty & $ffff
        rts
        ; ---- 32-bit path ----
ebl_wide:
        lda expr_ty & $ffff
        jsr is32ty
        bne ebl_r32
        jsr emit_sext
ebl_r32: ldx #(as_stx_r32h & $ffff)
        ldy #as_stx_r32h_len
        jsr write_out
        ldx #(as_sta_r32 & $ffff)
        ldy #as_sta_r32_len
        jsr write_out
        lda lhs32 & $ffff
        bne ebl_l32
        plx                     ; drop our own return addr (D137)
        pla                     ; op
        phx                     ; restore return addr
        jsr emit_sext
        ldx #(as_phx & $ffff)
        ldy #as_phx_len
        jsr write_out
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
ebl_l32: plx                     ; drop our own return addr (D137)
        pla                     ; op
        phx                     ; restore return addr
        sta tmp_a & $ffff       ; write_out clobbers A; keep the op (D140)
        sta bin_op & $ffff      ; D210: keep op for far-pointer type rules
        ; move runtime lhs from the stack into $44/$46 (helpers are jsr'd,
        ; so they cannot pop args themselves — D140)
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        ldx #(as_sta_dp44 & $ffff)
        ldy #as_sta_dp44_len
        jsr write_out
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        ldx #(as_sta_dp46 & $ffff)
        ldy #as_sta_dp46_len
        jsr write_out
        lda tmp_a & $ffff
        jsr emit_binop32
        ; D210: far pointer +/- scalar int keeps TY_FARPTR (byte-granular
        ; 32-bit add: offset wrap carries into the bank word)
        lda lhs_ty & $ffff
        cmp #TY_FARPTR
        bne ebl_wty
        lda bin_op & $ffff
        cmp #TOK_PLUS
        beq ebl_fchk
        cmp #TOK_MINUS
        bne ebl_wty
ebl_fchk:
        lda expr_ty & $ffff     ; rhs type
        cmp #TY_INT
        beq ebl_fkeep
        cmp #TY_UINT
        beq ebl_fkeep
        cmp #TY_CHAR
        bne ebl_wty
ebl_fkeep:
        lda lhs_aux & $ffff
        sta expr_aux & $ffff
        lda #TY_FARPTR
        bra ebl_tyd2
ebl_wty:
        lda lhs_ty & $ffff
        cmp #TY_ULONG
        beq ebl_tul
        lda expr_ty & $ffff
        cmp #TY_ULONG
        beq ebl_tul
        lda #TY_LONG
        bra ebl_tyd2
ebl_tul: lda #TY_ULONG
ebl_tyd2:
        sta expr_ty & $ffff
        rts

; emit_binop32: A = op; stack [lhs32 lo,hi] (top=lo); rhs in $40/$42.
; emits jsr _xxx32; result A=lo, X=hi
emit_binop32:
        cmp #TOK_PLUS
        beq eb32_add
        cmp #TOK_MINUS
        beq eb32_sub
        cmp #TOK_STAR
        beq eb32_mul
        cmp #TOK_SLASH
        beq eb32_div
        cmp #TOK_PCT
        beq eb32_mod
        cmp #TOK_AND
        beq eb32_and
        cmp #TOK_OR
        beq eb32_or
        cmp #TOK_XOR
        beq eb32_xor
        cmp #TOK_SHL
        beq eb32_shl
        cmp #TOK_SHR
        beq eb32_shr
        rts
eb32_add: ldx #(as_jsr_add32 & $ffff)
        ldy #as_jsr_add32_len
        jmp write_out
eb32_sub: ldx #(as_jsr_sub32 & $ffff)
        ldy #as_jsr_sub32_len
        jmp write_out
eb32_mul: ldx #(as_jsr_mul32 & $ffff)
        ldy #as_jsr_mul32_len
        jmp write_out
eb32_div:
        jsr eb32_divsel
        rts
eb32_mod:
        jsr eb32_divsel
        ldx #(as_lda_dp50 & $ffff)
        ldy #as_lda_dp50_len
        jsr write_out
        ldx #(as_ldx_dp52 & $ffff)
        ldy #as_ldx_dp52_len
        jmp write_out
eb32_divsel:                    ; emit jsr _divmod32s or _udivmod32 by operand types
        lda lhs_ty & $ffff
        cmp #TY_ULONG
        beq eb32_ud
        lda expr_ty & $ffff
        cmp #TY_ULONG
        beq eb32_ud
        ldx #(as_jsr_div32s & $ffff)
        ldy #as_jsr_div32s_len
        jmp write_out
eb32_ud: ldx #(as_jsr_udiv32 & $ffff)
        ldy #as_jsr_udiv32_len
        jmp write_out
eb32_and: ldx #(as_jsr_and32 & $ffff)
        ldy #as_jsr_and32_len
        jmp write_out
eb32_or: ldx #(as_jsr_or32 & $ffff)
        ldy #as_jsr_or32_len
        jmp write_out
eb32_xor: ldx #(as_jsr_xor32 & $ffff)
        ldy #as_jsr_xor32_len
        jmp write_out
eb32_shl: ldx #(as_jsr_shl32 & $ffff)
        ldy #as_jsr_shl32_len
        jmp write_out
eb32_shr: ldx #(as_jsr_shr32 & $ffff)
        ldy #as_jsr_shr32_len
        jmp write_out

; emit_rel_op_lvl: like emit_binop_lvl but for EQ/NE/LT/LE/GT/GE -> result A = 0/1 (TY_INT)
emit_rel_op_lvl:
        lda lhs_ty & $ffff
        jsr is32ty
        sta lhs32 & $ffff
        lda expr_ty & $ffff
        jsr is32ty
        ora lhs32 & $ffff
        bne erl_wide
        lda lhs_ty & $ffff
        cmp #TY_UINT
        beq erl_u
        lda expr_ty & $ffff
        cmp #TY_UINT
        beq erl_u
        jsr emit_plx
        plx                     ; drop our own return addr (D137)
        pla                     ; op
        phx                     ; restore return addr
        jsr emit_rel_op
        bra erl_ty
erl_u:  jsr emit_plx
        plx
        pla
        phx
        jsr emit_rel_op_u
erl_ty: lda #TY_INT
        sta expr_ty & $ffff
        rts
erl_wide:
        lda expr_ty & $ffff
        jsr is32ty
        bne erl_r32
        jsr emit_sext
erl_r32: ldx #(as_stx_r32h & $ffff)
        ldy #as_stx_r32h_len
        jsr write_out
        ldx #(as_sta_r32 & $ffff)
        ldy #as_sta_r32_len
        jsr write_out
        lda lhs32 & $ffff
        bne erl_l32
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        jsr emit_sext
        ldx #(as_sta_dp44 & $ffff)
        ldy #as_sta_dp44_len
        jsr write_out
        ldx #(as_stx_dp46 & $ffff)
        ldy #as_stx_dp46_len
        jsr write_out
        bra erl_op
erl_l32: ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        ldx #(as_sta_dp44 & $ffff)
        ldy #as_sta_dp44_len
        jsr write_out
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        ldx #(as_sta_dp46 & $ffff)
        ldy #as_sta_dp46_len
        jsr write_out
erl_op: plx                     ; drop our own return addr (D137)
        pla                     ; op
        phx                     ; restore return addr
        sta tmp_n & $ffff
        lda lhs_ty & $ffff
        cmp #TY_ULONG
        beq erl_cu
        lda expr_ty & $ffff
        cmp #TY_ULONG
        beq erl_cu
        ldx #(as_jsr_cmp32s & $ffff)
        ldy #as_jsr_cmp32s_len
        jsr write_out
        bra erl_br
erl_cu: ldx #(as_jsr_cmp32u & $ffff)
        ldy #as_jsr_cmp32u_len
        jsr write_out
erl_br: ; A = 0/1/2 (eq/lt/gt); branch per op to x_else (true)
        jsr emit_new_label
        sta x_end & $ffff
        jsr emit_new_label
        sta x_else & $ffff
        jsr emit_new_label
        sta x_no & $ffff
        lda tmp_n & $ffff
        cmp #TOK_EQ
        beq erl_eq
        cmp #TOK_NE
        beq erl_ne
        cmp #TOK_LT
        beq erl_lt
        cmp #TOK_LE
        beq erl_le
        cmp #TOK_GT
        beq erl_gt
        ; GE: code != 1
        lda #1
        jsr emit_cmp_imm16
        lda x_else & $ffff
        jsr emit_bne_id
        jmp erl_tail
erl_eq: lda #0
        jsr emit_cmp_imm16
        lda x_else & $ffff
        jsr emit_beq_id
        jmp erl_tail
erl_ne: lda #0
        jsr emit_cmp_imm16
        lda x_else & $ffff
        jsr emit_bne_id
        jmp erl_tail
erl_lt: lda #1
        jsr emit_cmp_imm16
        lda x_else & $ffff
        jsr emit_beq_id
        jmp erl_tail
erl_le: lda #2
        jsr emit_cmp_imm16
        lda x_else & $ffff
        jsr emit_bne_id
        jmp erl_tail
erl_gt: lda #2
        jsr emit_cmp_imm16
        lda x_else & $ffff
        jsr emit_beq_id
erl_tail:
        lda x_no & $ffff
        jsr emit_label_here
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_jmp
        lda x_else & $ffff
        jsr emit_label_here
        ldx #(as_lda1 & $ffff)
        ldy #as_lda1_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_label_here
        lda #TY_INT
        sta expr_ty & $ffff
        rts

; emit_rel_op_u: 16-bit unsigned rel op; runtime X=lhs, A=rhs (as emit_rel_op)
emit_rel_op_u:
        pha
        ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_sec & $ffff)
        ldy #as_sec_len
        jsr write_out
        ldx #(as_sbc_mem & $ffff)
        ldy #as_sbc_mem_len
        jsr write_out
        jsr emit_new_label
        sta x_end & $ffff
        jsr emit_new_label
        sta x_else & $ffff
        jsr emit_new_label
        sta x_no & $ffff
        pla
        ; A = rhs - lhs; unsigned: LT(lhs<rhs) <=> C=1 (no borrow)
        cmp #TOK_EQ
        beq erou_eq
        cmp #TOK_NE
        beq erou_ne
        cmp #TOK_LT
        beq erou_lt
        cmp #TOK_LE
        beq erou_le
        cmp #TOK_GT
        beq erou_gt
        ; GE: C=1
        lda x_else & $ffff
        jsr emit_bcs_id
        jmp erou_tail
erou_eq: lda x_else & $ffff
        jsr emit_beq_id
        jmp erou_tail
erou_ne: lda x_else & $ffff
        jsr emit_bne_id
        jmp erou_tail
erou_lt: lda x_else & $ffff
        jsr emit_bcs_id
        jmp erou_tail
erou_le: lda x_else & $ffff
        jsr emit_bcs_id
        lda x_else & $ffff
        jsr emit_beq_id
        jmp erou_tail
erou_gt: lda x_else & $ffff
        jsr emit_bcc_id
        jmp erou_tail
erou_tail:
        jmp ero_tail

; emit_rel_op: A = op token (EQ/NE/LT/LE/GT/GE); runtime X=lhs, A=rhs
emit_rel_op:
        pha
        ldx #(as_stx_tmp & $ffff)
        ldy #as_stx_tmp_len
        jsr write_out
        ldx #(as_sec & $ffff)
        ldy #as_sec_len
        jsr write_out
        ldx #(as_sbc_mem & $ffff)
        ldy #as_sbc_mem_len
        jsr write_out
        jsr emit_new_label
        sta x_end & $ffff
        jsr emit_new_label
        sta x_else & $ffff
        jsr emit_new_label
        sta x_no & $ffff
        pla
        ; A = rhs - lhs on entry. Branch to x_else (true) on the exact truth
        ; condition, to x_no (false) otherwise; fall-through lands on x_no.
        cmp #TOK_EQ
        beq ero_eq
        cmp #TOK_NE
        beq ero_ne
        cmp #TOK_LT
        beq ero_lt
        cmp #TOK_LE
        beq ero_le
        cmp #TOK_GT
        beq ero_gt
        ; GE: A <= 0  <=>  N=1 or Z=1
        lda x_else & $ffff
        jsr emit_bmi_id
        lda x_else & $ffff
        jsr emit_beq_id
        jmp ero_tail
ero_eq: lda x_else & $ffff
        jsr emit_beq_id
        jmp ero_tail
ero_ne: lda x_else & $ffff
        jsr emit_bne_id
        jmp ero_tail
ero_lt: ; A > 0  <=>  N=0 and Z=0
        lda x_no & $ffff
        jsr emit_bmi_id
        lda x_no & $ffff
        jsr emit_beq_id
        lda x_else & $ffff
        jsr emit_bpl_id
        jmp ero_tail
ero_le: ; A >= 0  <=>  N=0
        lda x_no & $ffff
        jsr emit_bmi_id
        lda x_else & $ffff
        jsr emit_bpl_id
        jmp ero_tail
ero_gt: ; A < 0  <=>  N=1
        lda x_else & $ffff
        jsr emit_bmi_id
        jmp ero_tail
ero_tail:
        lda x_no & $ffff
        jsr emit_label_here       ; fall-through false lands here
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_jmp
        lda x_else & $ffff
        jsr emit_label_here
        ldx #(as_lda1 & $ffff)
        ldy #as_lda1_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_label_here
        rts

; -------------------------------------------------------------------
; symbol table (locals): name -> slot index
; -------------------------------------------------------------------
add_typedef:
        lda typedef_cnt & $ffff
        cmp #MAX_TYPEDEFS
        bcs at_full
        jsr find_typedef
        bcc at_dup
        jsr add_var_lookup
        bcc at_dup
        ldx #(cur_tok_str & $ffff)
        jsr lookup_function
        bcc at_dup
        lda typedef_cnt & $ffff
        asl a
        asl a
        asl a
        asl a
        clc
        adc #(typedef_names & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
at_cp:  lda cur_tok_str & $ffff,y
        beq at_cpd
        sta (tmp_a & $ffff),y
        iny
        cpy #VAR_LEN-1
        bcc at_cp
        lda #0
        sta (tmp_a & $ffff),y
        bra at_ok
at_cpd: lda #0
        sta (tmp_a & $ffff),y
at_ok:  rep #$30
        lda typedef_cnt & $ffff
        tax
        sep #$20
        lda decl_ty & $ffff
        sta typedef_tys & $ffff,x
        rep #$30
        lda typedef_cnt & $ffff
        asl a
        tax
        lda decl_aux & $ffff
        sta typedef_aux & $ffff,x
        inc typedef_cnt & $ffff
        clc
        rts
at_dup: sec
        rts
at_full: sec
        rts

; check_reserved: cur_tok_str = NUL-terminated C name -> C=1 if the name
; collides with an emitted runtime symbol (D220). C globals and functions
; are emitted as "_<name>", sharing the namespace with the runtime helpers
; (_fp, _mul16, ...); a collision makes asm816 fail with "duplicate label"
; after a full compile. Reject such names at declaration time, plus the
; "str<digits>" pattern (string literal labels are _str<N>).
check_reserved:
        stz cr_off & $ffff         ; table byte offset
cr_entry:
        ldx cr_off & $ffff
        sep #$20
        lda rsv_tbl & $ffff,x      ; first byte of entry (8-bit)
        rep #$30                   ; flags preserved across rep
        beq cr_str                 ; all-zero entry = end of table
        ldy #0
cr_cmp:
        tya
        clc
        adc cr_off & $ffff
        tax                        ; X = cr_off + y (16-bit index)
        sep #$20
        lda rsv_tbl & $ffff,x      ; A8 = table byte
        cmp cur_tok_str & $ffff,y  ; byte-wise compare
        bne cr_next
        cmp #$00                   ; equal bytes; NUL -> both NUL -> match
        beq cr_match
        rep #$30
        iny
        cpy #VAR_LEN
        bcc cr_cmp
        bra cr_next                ; name longer than the table stride
cr_next:
        rep #$30
        lda cr_off & $ffff
        clc
        adc #VAR_LEN
        sta cr_off & $ffff
        bra cr_entry
cr_str:                            ; "str" + digits pattern (_str<N> labels)
        ldy #0
        sep #$20
        lda cur_tok_str & $ffff,y
        cmp #'s'
        bne cr_no
        iny
        lda cur_tok_str & $ffff,y
        cmp #'t'
        bne cr_no
        iny
        lda cur_tok_str & $ffff,y
        cmp #'r'
        bne cr_no
        iny                        ; y = 3
        lda cur_tok_str & $ffff,y
        beq cr_no                  ; "str" alone is not a label pattern
        cmp #'0'
        bcc cr_no
        cmp #$3A                   ; '9'+1
        bcs cr_no
cr_dl:  iny
        lda cur_tok_str & $ffff,y
        beq cr_match               ; NUL after >=1 digit -> str<N>
        cmp #'0'
        bcc cr_no
        cmp #$3A
        bcs cr_no
        cpy #VAR_LEN-1
        bcc cr_dl
        bra cr_no                  ; over-long name
cr_match:
        rep #$30
        sec
        rts
cr_no:
        rep #$30
        clc
        rts

add_var:                        ; cur_tok_str = name; returns C=1 if duplicate/full
        lda var_glob_in & $ffff   ; D220: globals share the runtime namespace
        beq av_ng
        jsr check_reserved
        bcs av_dup
av_ng:  lda var_cnt & $ffff
        cmp #MAX_VARS
        bcs av_full
        jsr find_typedef
        bcc av_dup
        jsr add_var_lookup
        bcc av_dup
        lda var_cnt & $ffff
        asl a
        asl a
        asl a
        asl a               ; var_cnt * VAR_LEN
        clc
        adc #(var_names & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
av_cp:  lda cur_tok_str & $ffff,y
        beq av_cpd
        sta (tmp_a & $ffff),y
        iny
        cpy #VAR_LEN-1
        bcc av_cp
        lda #0
        sta (tmp_a & $ffff),y
        bra av_ok
av_cpd: lda #0
        sta (tmp_a & $ffff),y
av_ok:  rep #$30
        pha
        lda var_cnt & $ffff
        asl a
        clc
        adc #(var_offs & $ffff)
        sta tmp_b & $ffff
        ldy #0
        lda var_off_in & $ffff
        sta (tmp_b & $ffff),y
        lda var_cnt & $ffff
        asl a
        clc
        adc #(var_aux & $ffff)
        sta tmp_b & $ffff
        lda var_aux_in & $ffff
        sta (tmp_b & $ffff),y
        lda var_cnt & $ffff
        tax
        sep #$20
        lda var_ty_in & $ffff
        sta var_ty & $ffff,x
        lda var_glob_in & $ffff
        sta var_glob & $ffff,x
        rep #$30
        pla
        inc var_cnt & $ffff
        clc
        rts
av_dup: sec
        rts
av_full:
        sec
        rts

add_var_lookup:                 ; cur_tok_str = name -> A = slot, C=1 if unknown
        lda #0
        sta var_idx & $ffff
avl_l:  lda var_idx & $ffff
        cmp var_cnt & $ffff
        bcs avl_no
        ; compare name
        ldy var_idx & $ffff
        tya
        asl a
        asl a
        asl a
        asl a               ; idx*16
        clc
        adc #(var_names & $ffff)
        sta tmp_a & $ffff
        ldy #0
        sep #$20
avl_cm: lda (tmp_a & $ffff),y
        beq avl_cend
        cmp cur_tok_str & $ffff,y
        bne avl_next
        iny
        cpy #VAR_LEN-1
        beq avl_match
        bra avl_cm
avl_cend:
        lda cur_tok_str & $ffff,y
        bne avl_next
avl_match:
        rep #$30
        lda var_idx & $ffff
        clc
        rts
avl_next:
        rep #$30
        lda var_idx & $ffff
        inc a
        sta var_idx & $ffff
        bra avl_l
avl_no: rep #$30
        sec
        rts

; -------------------------------------------------------------------
; lexer (with one-token pushback for assignment lookahead)
; -------------------------------------------------------------------
lexer_save:                     ; push current token
        lda cur_tok & $ffff
        sta pb_tok & $ffff
        lda src_pos & $ffff
        sta pb_pos & $ffff
        ldy #0
        sep #$20
ls_cp:  lda cur_tok_str & $ffff,y
        sta pb_str & $ffff,y
        beq ls_cpd
        iny
        bra ls_cp
ls_cpd: rep #$30
        lda #1
        sta pb_valid & $ffff
        rts

lexer_restore:
        lda pb_tok & $ffff
        sta cur_tok & $ffff
        lda pb_pos & $ffff
        sta src_pos & $ffff
        ldy #0
        sep #$20
lr_cp:  lda pb_str & $ffff,y
        sta cur_tok_str & $ffff,y
        beq lr_done
        iny
        bra lr_cp
lr_done: rep #$30
        stz pb_valid & $ffff
        rts

lexer_next_token:
lnt_ws: jsr l_peek_ch
        bcs lnt_eof
        cmp #$0021
        bcs lnt_d
        inc src_pos & $ffff
        bra lnt_ws
lnt_eof: lda #TOK_EOF
        sta cur_tok & $ffff
        clc
        rts
lnt_d:  cmp #$002F              ; '/'
        bne lnt_c22
        jmp lnt_slash
lnt_c22: cmp #$0022             ; '"'
        bne lnt_c27
        jmp lnt_str
lnt_c27: cmp #$0027             ; '\''
        bne lnt_c5b
        jmp lnt_chr
lnt_c5b: cmp #$005B             ; '['
        bne lnt_c5d
        lda #TOK_LBRACKET
        jmp lnt_set
lnt_c5d: cmp #$005D             ; ']'
        bne lnt_c3a
        lda #TOK_RBRACKET
        jmp lnt_set
lnt_c3a: cmp #$003A             ; ':'
        bne lnt_c2e
        lda #TOK_COLON
        jmp lnt_set
lnt_c2e: cmp #$002E             ; '.'
        bne lnt_c25
        lda #TOK_DOT
        jmp lnt_set
lnt_c25: cmp #$0025             ; '%'
        bne lnt_c7b
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_pct1
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        bne lnt_pct1
        inc src_pos & $ffff
        lda #TOK_PCTEQ
        jmp lnt_set2
lnt_pct1:
        lda #TOK_PCT
        jmp lnt_set
lnt_c7b: cmp #$007B             ; '{'
        bne lnt_c7d
        lda #TOK_LBRACE
        jmp lnt_set
lnt_c7d: cmp #$007D             ; '}'
        bne lnt_c28
        lda #TOK_RBRACE
        jmp lnt_set
lnt_c28: cmp #$0028             ; '('
        bne lnt_c29
        lda #TOK_LPAREN
        jmp lnt_set
lnt_c29: cmp #$0029             ; ')'
        bne lnt_c3b
        lda #TOK_RPAREN
        jmp lnt_set
lnt_c3b: cmp #$003B             ; ';'
        bne lnt_c2c
        lda #TOK_SEMI
        jmp lnt_set
lnt_c2c: cmp #$002C             ; ','
        bne lnt_c3d
        lda #TOK_COMMA
        jmp lnt_set
lnt_c3d: cmp #$003D             ; '='
        bne lnt_c21
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_as
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D              ; '=='
        bne s1005
        jmp lnt_eq
s1005:
lnt_as: lda #TOK_ASSIGN
        jmp lnt_set
lnt_c21: cmp #$0021             ; '!'
        bne lnt_c3c
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_bang
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        bne s1021
        jmp lnt_ne
s1021:
lnt_bang:
        lda #TOK_BANG
        jmp lnt_set
lnt_c3c: cmp #$003C             ; '<'
        bne lnt_c3e
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_lt
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        bne s1038
        jmp lnt_le
s1038:
        cmp #$003C
        bne s1040
        lda src_pos & $ffff
        clc
        adc #2
        cmp src_len & $ffff
        bcc rng0_2731
        jmp lnt_shl
rng0_2731:
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        beq rng0_2738
        jmp lnt_shl
rng0_2738:
        inc src_pos & $ffff
        inc src_pos & $ffff
        lda #TOK_SHLEQ
        jmp lnt_set2
s1040:
lnt_lt:  lda #TOK_LT
        jmp lnt_set
lnt_c3e: cmp #$003E             ; '>'
        bne lnt_c26
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_gt
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        bne s1056
        jmp lnt_ge
s1056:
        cmp #$003E
        bne s1058
        lda src_pos & $ffff
        clc
        adc #2
        cmp src_len & $ffff
        bcc rng0_2768
        jmp lnt_shr
rng0_2768:
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        beq rng0_2775
        jmp lnt_shr
rng0_2775:
        inc src_pos & $ffff
        inc src_pos & $ffff
        lda #TOK_SHREQ
        jmp lnt_set2
s1058:
lnt_gt:  lda #TOK_GT
        jmp lnt_set
lnt_c26: cmp #$0026             ; '&'
        bne lnt_c7c
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_and
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$0026
        bne s1074
        jmp lnt_land
s1074:
        cmp #$003D
        bne lnt_and
        inc src_pos & $ffff
        lda #TOK_ANDEQ
        jmp lnt_set2
lnt_and: lda #TOK_AND
        jmp lnt_set
lnt_c7c: cmp #$007C             ; '|'
        bne lnt_c2b
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_or
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$007C
        bne s1090
        jmp lnt_lor
s1090:
        cmp #$003D
        bne lnt_or
        inc src_pos & $ffff
        lda #TOK_OREQ
        jmp lnt_set2
lnt_or:  lda #TOK_OR
        jmp lnt_set
lnt_c2b: cmp #$002B             ; '+'
        bne lnt_c2d
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_plus
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$002B
        bne s1106
        jmp lnt_inc
s1106:
        cmp #$003D
        bne lnt_plus
        inc src_pos & $ffff
        lda #TOK_PLEQ
        jmp lnt_set2
lnt_plus:
        lda #TOK_PLUS
        jmp lnt_set
lnt_c2d: cmp #$002D             ; '-'
        bne lnt_c2a
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_minus
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$002D
        bne s1123
        jmp lnt_dec
s1123:
        cmp #$003E             ; '->' (D156 Step D)
        bne s1124
        inc src_pos & $ffff
        lda #TOK_ARROW
        jmp lnt_set2
s1124:
        cmp #$003D
        bne lnt_minus
        inc src_pos & $ffff
        lda #TOK_MIEQ
        jmp lnt_set2
lnt_minus:
        lda #TOK_MINUS
        jmp lnt_set
lnt_c2a: cmp #$002A             ; '*'
        bne lnt_c2f
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_star1
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        bne lnt_star1
        inc src_pos & $ffff
        lda #TOK_MULEQ
        jmp lnt_set2
lnt_star1:
        lda #TOK_STAR
        jmp lnt_set
lnt_c2f: cmp #$005E             ; '^'
        bne lnt_c7e
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_xor1
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        bne lnt_xor1
        inc src_pos & $ffff
        lda #TOK_XOREQ
        bra lnt_set2
lnt_xor1:
        lda #TOK_XOR
        jmp lnt_set
lnt_c7e: cmp #$007E             ; '~'
        bne lnt_cnum
        lda #TOK_TILDE
        jmp lnt_set
lnt_cnum:
        cmp #$0030
        bcc lnt_id
        cmp #$003A
        bcs lnt_id
        jmp lnt_num
lnt_id: jsr l_is_ident_start
        bcc lnt_bad
        jmp lnt_ident
lnt_bad: jmp fail_syntax
lnt_eq: inc src_pos & $ffff
        lda #TOK_EQ
        bra lnt_set2
lnt_ne: inc src_pos & $ffff
        lda #TOK_NE
        bra lnt_set2
lnt_le: inc src_pos & $ffff
        lda #TOK_LE
        bra lnt_set2
lnt_ge: inc src_pos & $ffff
        lda #TOK_GE
        bra lnt_set2
lnt_shl: inc src_pos & $ffff
        lda #TOK_SHL
        bra lnt_set2
lnt_shr: inc src_pos & $ffff
        lda #TOK_SHR
        bra lnt_set2
lnt_land: inc src_pos & $ffff
        lda #TOK_LAND
        bra lnt_set2
lnt_lor: inc src_pos & $ffff
        lda #TOK_LOR
        bra lnt_set2
lnt_inc: inc src_pos & $ffff
        lda #TOK_INC
        bra lnt_set2
lnt_dec: inc src_pos & $ffff
        lda #TOK_DEC
lnt_set2:
        sta cur_tok & $ffff
        inc src_pos & $ffff
        clc
        rts
lnt_set: sta cur_tok & $ffff
        inc src_pos & $ffff
        clc
        rts
lnt_slash:
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcc rng0_2974
        jmp lnt_sl_tok
rng0_2974:
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$002F
        beq rng0_2981
        cmp #$002A
        beq lnt_block_start
        jmp lnt_sl_tok
rng0_2981:
        inc src_pos & $ffff
        inc src_pos & $ffff
lnt_cmt: jsr l_peek_ch
        bcc lnt_cmt_c
        jmp lnt_eof
lnt_cmt_c:
        cmp #$000A
        beq lnt_cmt_e
        inc src_pos & $ffff
        bra lnt_cmt
lnt_cmt_e:
        jmp lnt_ws
lnt_block_start:
        inc src_pos & $ffff
        inc src_pos & $ffff
lnt_block:
        jsr l_peek_ch
        bcc lnt_block_char
        jmp fail_syntax
lnt_block_char:
        inc src_pos & $ffff
        cmp #$002A
        bne lnt_block
        jsr l_peek_ch
        bcs lnt_block_err
        cmp #$002F
        bne lnt_block
        inc src_pos & $ffff
        jmp lnt_ws
lnt_block_err:
        jmp fail_syntax
; lnt_str: '"' ... '"' -> cur_tok_str (max 30), num_val = length, TOK_STRING
lnt_str: inc src_pos & $ffff
        stz cur_tok_len & $ffff
lnt_strl:
        jsr l_peek_ch
        bcc rng0_3131
        jmp lnt_strerr
rng0_3131:
        cmp #$0022              ; '"'
        beq lnt_strd
        cmp #$005C              ; backslash
        bne lnt_strc
        inc src_pos & $ffff
        jsr l_peek_ch
        bcc rng0_3138
        jmp lnt_strerr
rng0_3138:
        cmp #$006E              ; \n
        bne lnt_st1
        lda #$000A
        bra lnt_stesc
lnt_st1: cmp #$0074              ; \t
        bne lnt_st2
        lda #$0009
        bra lnt_stesc
lnt_st2: cmp #$0030              ; \0
        bne lnt_st3
        lda #$0000
        bra lnt_stesc
lnt_st3: cmp #$0022              ; \"
        bne lnt_st4
        lda #$0022
        bra lnt_stesc
lnt_st4: cmp #$005C              ; \\
        bne lnt_strc
        lda #$005C
lnt_stesc:
        bra lnt_strput
lnt_strc:
        jsr l_peek_ch
lnt_strput:
        pha                     ; save char (A = char at entry), 16-bit
        lda cur_tok_len & $ffff
        cmp #127
        bcs lnt_strerr
        tax                     ; X = len
        pla                     ; A = char, still 16-bit
        sep #$20
        sta cur_tok_str & $ffff,x
        rep #$30
        inc cur_tok_len & $ffff
        inc src_pos & $ffff
        bra lnt_strl
lnt_strd: inc src_pos & $ffff
        lda cur_tok_len & $ffff
        tax
        sep #$20
        stz cur_tok_str & $ffff,x
        rep #$30
        lda cur_tok_len & $ffff
        sta num_val & $ffff
        lda #TOK_STRING
        sta cur_tok & $ffff
        clc
        rts
lnt_strerr:
        jmp fail_syntax
; lnt_chr: '\'' c '\'' -> num_val = char, TOK_CHARLIT
lnt_chr: inc src_pos & $ffff
        jsr l_peek_ch
        bcs lnt_strerr
        cmp #$005C
        bne lnt_chr1
        inc src_pos & $ffff
        jsr l_peek_ch
        bcs lnt_strerr
        cmp #$006E
        bne lnt_ch1
        lda #$000A
        bra lnt_chr2
lnt_ch1: cmp #$0030
        bne lnt_ch2
        lda #$0000
        bra lnt_chr2
lnt_ch2: cmp #$0074
        bne lnt_ch3
        lda #$0009
        bra lnt_chr2
lnt_ch3: cmp #$005C
        bne lnt_chr1
        lda #$005C
        bra lnt_chr2
lnt_chr1:
        jsr l_peek_ch
lnt_chr2:
        sta num_val & $ffff
        inc src_pos & $ffff
        jsr l_peek_ch
        cmp #$0027
        bne lnt_strerr
        inc src_pos & $ffff
        lda #TOK_CHARLIT
        sta cur_tok & $ffff
        clc
        rts
lnt_sl_tok:
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_sl1
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$003D
        bne lnt_sl1
        inc src_pos & $ffff
        lda #TOK_DIVEQ
        jmp lnt_set2
lnt_sl1: lda #TOK_SLASH
        jmp lnt_set

lnt_num: jsr l_peek_ch
        cmp #$0030
        bne lnt_decn
        lda src_pos & $ffff
        clc
        adc #1
        cmp src_len & $ffff
        bcs lnt_decn
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #$0078
        beq lnt_hex
        cmp #$0058
        beq lnt_hex
lnt_decn: stz num_val & $ffff
lnt_dl: jsr l_peek_ch
        bcs lnt_tok_int
        cmp #$0030
        bcc lnt_tok_int
        cmp #$003A
        bcs lnt_tok_int
        and #$000F
        sta tmp_a & $ffff
        lda num_val & $ffff
        asl a
        asl a
        asl a
        sta tmp_b & $ffff
        lda num_val & $ffff
        asl a
        clc
        adc tmp_b & $ffff
        clc
        adc tmp_a & $ffff
        sta num_val & $ffff
        inc src_pos & $ffff
        bra lnt_dl
lnt_hex: inc src_pos & $ffff
        inc src_pos & $ffff
        stz num_val & $ffff
lnt_hl: jsr l_peek_ch
        bcs lnt_tok_int
        jsr hex_digit
        bcc lnt_tok_int
        sta tmp_a & $ffff
        lda num_val & $ffff
        asl a
        asl a
        asl a
        asl a
        clc
        adc tmp_a & $ffff
        sta num_val & $ffff
        inc src_pos & $ffff
        bra lnt_hl
lnt_tok_int:
        lda #TOK_INT
        sta cur_tok & $ffff
        clc
        rts

hex_digit:
        cmp #$0030
        bcc hx_no
        cmp #$003A
        bcc hx_9
        cmp #$0041
        bcc hx_no
        cmp #$0047
        bcc hx_upper
        cmp #$0061
        bcc hx_no
        cmp #$0067
        bcc hx_a
hx_no:  clc
        rts
hx_9:   sec
        sbc #$0030
        rts
hx_upper:
        sec
        sbc #$0037
        rts
hx_a:   sec
        sbc #$0057
        rts

lnt_ident:
        stz cur_tok_len & $ffff
li_l:   jsr l_peek_ch
        bcs li_done
        sta tmp_a & $ffff
        jsr l_is_ident_char
        bcc li_done
        lda cur_tok_len & $ffff
        cmp #31
        bcs li_skip
        lda tmp_a & $ffff
        ldx cur_tok_len & $ffff
        sep #$20
        sta cur_tok_str & $ffff,x
        rep #$30
        inc cur_tok_len & $ffff
li_skip:
        inc src_pos & $ffff
        bra li_l
li_done: ldx cur_tok_len & $ffff
        sep #$20
        stz cur_tok_str & $ffff,x
        rep #$30
        jsr kw_match
        sta cur_tok & $ffff
        clc
        rts

kw_match:
        ldx #(kw_int & $ffff)
        jsr str_eq
        bcc kwm1
        jmp kw_i
kwm1:   ldx #(kw_void & $ffff)
        jsr str_eq
        bcc kwm2
        jmp kw_v
kwm2:   ldx #(kw_return & $ffff)
        jsr str_eq
        bcc kwm3
        jmp kw_r
kwm3:   ldx #(kw_if & $ffff)
        jsr str_eq
        bcc kwm4
        jmp kwt_if
kwm4:   ldx #(kw_else & $ffff)
        jsr str_eq
        bcc kwm5
        jmp kw_e
kwm5:   ldx #(kw_while & $ffff)
        jsr str_eq
        bcc kwm6
        jmp kw_w
kwm6:   ldx #(kw_for & $ffff)
        jsr str_eq
        bcc kwm7
        jmp kw_f
kwm7:   ldx #(kw_char & $ffff)
        jsr str_eq
        bcc kwm8
        jmp kw_c
kwm8:   ldx #(kw_break & $ffff)
        jsr str_eq
        bcc kwm9
        jmp kw_b
kwm9:   ldx #(kw_cont & $ffff)
        jsr str_eq
        bcc kwmA
        jmp kw_cc
kwmA:   ldx #(kw_do & $ffff)
        jsr str_eq
        bcc kwmB
        jmp kwt_do
kwmB:   ldx #(kw_switch & $ffff)
        jsr str_eq
        bcc kwmC
        jmp kwt_sw
kwmC:   ldx #(kw_case & $ffff)
        jsr str_eq
        bcc kwmD
        jmp kwt_ca
kwmD:   ldx #(kw_default & $ffff)
        jsr str_eq
        bcc kwmE
        jmp kwt_df
kwmE:   ldx #(kw_goto & $ffff)
        jsr str_eq
        bcc kwmF
        jmp kwt_gt
kwmF:   ldx #(kw_long & $ffff)
        jsr str_eq
        bcc kwmG
        jmp kwt_lng
kwmG:   ldx #(kw_unsigned & $ffff)
        jsr str_eq
        bcc kwmH
        jmp kwt_uns
kwmH:   ldx #(kw_signed & $ffff)
        jsr str_eq
        bcc kwmI
        jmp kwt_sgn
kwmI:   ldx #(kw_short & $ffff)
        jsr str_eq
        bcc kwmJ
        jmp kwt_sht
kwmJ:   ldx #(kw_struct & $ffff)
        jsr str_eq
        bcc kwmK
        jmp kwt_struct
kwmK:   ldx #(kw_typedef & $ffff)
        jsr str_eq
        bcc kwmL
        jmp kwt_typedef
kwmL:   ldx #(kw_far & $ffff)           ; D210: __far
        jsr str_eq
        bcc kwmZ
        jmp kwt_far
kwmZ:   lda #TOK_IDENT
        rts

kw_i:   lda #TOK_KW_INT
        rts
kw_v:   lda #TOK_KW_VOID
        rts
kw_r:   lda #TOK_KW_RET
        rts
kwt_if: lda #TOK_KW_IF
        rts
kw_e:   lda #TOK_KW_ELSE
        rts
kw_w:   lda #TOK_KW_WHILE
        rts
kw_f:   lda #TOK_KW_FOR
        rts
kw_c:   lda #TOK_KW_CHAR
        rts
kw_b:   lda #TOK_KW_BREAK
        rts
kw_cc:  lda #TOK_KW_CONT
        rts
kwt_do: lda #TOK_KW_DO
        rts
kwt_sw: lda #TOK_KW_SWITCH
        rts
kwt_ca: lda #TOK_KW_CASE
        rts
kwt_df: lda #TOK_KW_DEFAULT
        rts
kwt_gt: lda #TOK_KW_GOTO
        rts
kwt_lng: lda #TOK_KW_LONG
        rts
kwt_uns: lda #TOK_KW_UNSIGNED
        rts
kwt_sgn: lda #TOK_KW_SIGNED
        rts
kwt_sht: lda #TOK_KW_SHORT
        rts
kwt_struct: lda #TOK_KW_STRUCT
        rts
kwt_typedef: lda #TOK_KW_TYPEDEF
        rts
kwt_far: lda #TOK_KW_FAR
        rts

str_eq:
        stx tmp_a & $ffff
        ldy #0
        sep #$20
se_l2:  lda (tmp_a & $ffff),y
        beq se_end
        cmp cur_tok_str & $ffff,y
        bne se_no
        iny
        bra se_l2
se_end: lda cur_tok_str & $ffff,y
        beq se_yes
se_no:  rep #$30
        clc
        rts
se_yes: rep #$30
        sec
        rts

l_peek_ch:
        phy
        jsr source_fill
        ply
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcs lpc_eof
        tax
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        clc
        rts
lpc_eof:
        sec
        rts

l_is_ident_start:
        cmp #$005F
        beq liis_y
        bcc liis_chk_d
        cmp #$0041
        bcc liis_no
        cmp #$005B
        bcc liis_y
        cmp #$0061
        bcc liis_no
        cmp #$007B
        bcc liis_y
liis_no: clc
        rts
liis_chk_d:
        cmp #$0030
        bcc liis_no
        cmp #$003A
        bcc liis_y
        jmp liis_no
liis_y: sec
        rts

l_is_ident_char:
        jsr l_is_ident_start
        rts

; -------------------------------------------------------------------
; I/O + emit helpers
; -------------------------------------------------------------------
; Retain the current external declaration while it may be re-lexed.
source_compact:
        lda src_pos & $ffff
        beq sc_done
        ldx #0                  ; keep error line numbers absolute
sc_cnt: cpx src_pos & $ffff
        bcs sc_cnt_done
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #10
        bne sc_cnt_next
        inc line_base & $ffff
sc_cnt_next:
        inx
        bra sc_cnt
sc_cnt_done:
        lda src_pos & $ffff
        tax
        ldy #0
        sep #$20
sc_loop:
        cpx src_len & $ffff
        bcs sc_copy_done
        lda src_buf & $ffff,x
        sta src_buf & $ffff,y
        inx
        iny
        bra sc_loop
sc_copy_done:
        rep #$30
        sty src_len & $ffff
        stz src_pos & $ffff
sc_done:
        rts

; Keep two bytes available for lexer lookahead, unless stdin reached EOF.
source_fill:
sf_loop:
        lda src_len & $ffff
        sec
        sbc src_pos & $ffff
        cmp #2
        bcs sf_done
        lda src_eof & $ffff
        bne sf_done
        lda src_len & $ffff
        cmp #MAX_SRC
        bcc sf_space
        jmp fail_source
sf_space:
        lda #MAX_SRC
        sec
        sbc src_len & $ffff
        cmp #512
        bcc sf_size
        lda #512
sf_size:
        tay
        lda src_len & $ffff
        clc
        adc #(src_buf & $ffff)
        tax
        lda #0
        cop #IO_READ
        bcc sf_read
        sep #$20
        lda $00
        cmp #EAGAIN
        rep #$30
        beq sf_loop
        jmp fail_io
sf_read:
        cmp #0
        bne sf_data
        inc src_eof & $ffff
        bra sf_done
sf_data:
        clc
        adc src_len & $ffff
        sta src_len & $ffff
        bra sf_loop
sf_done:
        rts

write_out:                      ; X = buf, Y = len -> fd 1
        stx out_ptr & $ffff
        sty out_left & $ffff
wo_loop:
        ldy out_left & $ffff
        beq wo_done
        ldx out_ptr & $ffff
        lda #1
        cop #IO_WRITE
        bcc wo_written
        sep #$20
        lda $00
        cmp #EAGAIN
        rep #$30
        beq wo_loop
        jmp fail_io
wo_written:
        cmp #0
        bne wo_progress
        jmp fail_io
wo_progress:
        sta out_written & $ffff
        lda out_left & $ffff
        sec
        sbc out_written & $ffff
        sta out_left & $ffff
        lda out_written & $ffff
        clc
        adc out_ptr & $ffff
        sta out_ptr & $ffff
        bra wo_loop
wo_done:
        clc
        rts

write_err:                      ; X = buf, Y = len -> fd 1: child fd-2 writes do not
        stx we_buf & $ffff      ; reach the console yet (D80, same as asm816); retries EAGAIN
        sty we_len & $ffff
we_l:   ldy we_len & $ffff
        beq we_done
        ldx we_buf & $ffff
        lda #1
        cop #IO_WRITE
        bcc we_wrote
        sep #$20
        lda $00
        cmp #EAGAIN
        rep #$30
        beq we_l
        rts
we_wrote:
        cmp #0
        beq we_done
        pha
        clc
        adc we_buf & $ffff
        sta we_buf & $ffff
        lda we_len & $ffff
        sec
        sbc 1,s
        sta we_len & $ffff
        pla
        bra we_l
we_done:
        rts

emit_str:                       ; X = ptr, Y = len
        jmp write_out

emit_strz:                      ; X = NUL-terminated string
        stx tmp_a & $ffff
        ldy #0
esz_l:  lda (tmp_a & $ffff),y
        and #$00FF
        beq esz_d
        iny
        bra esz_l
esz_d:  ldx tmp_a & $ffff
        jmp write_out

emit_ch:                        ; A = char
        pha
        sep #$20
        sta chbuf & $ffff
        rep #$30
        ldx #(chbuf & $ffff)
        ldy #1
        jsr write_out
        pla
        rts

emit_hex16:                     ; A = u16 -> 4 hex digits
        sta tmp_a & $ffff
        ldx #0
        lda tmp_a & $ffff
        xba
        lsr a
        lsr a
        lsr a
        lsr a
        jsr eh_nib
        lda tmp_a & $ffff
        xba
        and #$000F
        jsr eh_nib
        lda tmp_a & $ffff
        lsr a
        lsr a
        lsr a
        lsr a
        jsr eh_nib
        lda tmp_a & $ffff
        and #$000F
        jsr eh_nib
        ldx #(hex_buf & $ffff)
        ldy #4
        jmp write_out
eh_nib:
        and #$000F
        cmp #10
        bcc eh_d
        clc
        adc #55
        bra eh_s
eh_d:  clc
        adc #48
eh_s:  sep #$20
        sta hex_buf & $ffff,x
        rep #$30
        inx
        rts

emit_dec16:                     ; A = u16 -> decimal digits
        sta tmp_a & $ffff
        stz tmp_ov & $ffff
        ldy #0
ed_dl:  lda ed_divs & $ffff,y
        sta tmp_b & $ffff
        stz tmp_r & $ffff
ed_l:   lda tmp_a & $ffff
        sec
        sbc tmp_b & $ffff
        bcc ed_dn
        sta tmp_a & $ffff
        inc tmp_r & $ffff
        bra ed_l
ed_dn:  lda tmp_b & $ffff
        cmp #1
        beq ed_em
        lda tmp_r & $ffff
        ora tmp_ov & $ffff
        beq ed_z
ed_em:  lda tmp_r & $ffff
        clc
        adc #$0030
        phy                     ; emit_ch clobbers Y (the divisor index)
        jsr emit_ch
        ply
        lda #1
        sta tmp_ov & $ffff
ed_z:   iny
        iny
        cpy #10
        bne ed_dl
        rts

; -------------------------------------------------------------------
; emitted-code fragments
; -------------------------------------------------------------------
emit_file_header:               ; once per file: hdr1..hdr4
        ldx #(hdr1 & $ffff)
        ldy #hdr1_len
        jsr write_out
        ldx #(hdr2 & $ffff)
        ldy #hdr2_len
        jsr write_out
        ldx #(hdr3 & $ffff)
        ldy #hdr3_len
        jsr write_out
        ldx #(hdr4 & $ffff)
        ldy #hdr4_len
        jsr write_out
        lda call_far & $ffff             ; D210: tag far-call objects so ld816
        beq efh_done                     ; can reject mixed JSR/JSL images
        ldx #(as_farcalls & $ffff)
        ldy #as_farcalls_len
        jsr write_out
efh_done:
        clc
        rts

emit_fn_header:                 ; per function: .global _name / _name:
        ldx #(hdr5 & $ffff)
        ldy #hdr5_len
        jsr write_out
        ldx #(fn_name & $ffff)
        jsr emit_strz
        ldx #(hdr6 & $ffff)
        ldy #hdr6_len
        jsr write_out
        ldx #(fn_name & $ffff)
        jsr emit_strz
        ldx #(hdr7 & $ffff)
        ldy #hdr7_len
        jsr write_out
        clc
        rts

emit_prologue:
        ; lda _fp / pha / tsc / sta _fp ; if frame>0: sec / sbc #frame / tcs
        ldx #(as_enter & $ffff)
        ldy #as_enter_len
        jsr write_out
        lda nlocals & $ffff       ; nlocals is now the frame size in bytes
        sta frame_bytes & $ffff
        beq ep_done
        ldx #(as_alloc_pre & $ffff)
        ldy #as_alloc_pre_len
        jsr write_out
        lda frame_bytes & $ffff
        inc a                   ; +1: PHA stores at S before decrementing, so the
        jsr emit_hex16          ; byte at S would clobber the lowest local
        ldx #(as_alloc_post & $ffff)
        ldy #as_alloc_post_len
        jsr write_out
ep_done:
        clc
        rts

emit_leave:                     ; emit frame teardown (no rts); clobbers A
        ldx #(as_leave & $ffff)
        ldy #as_leave_len
        jmp write_out

emit_new_label:                 ; A out = new label id
        lda lbl_seq & $ffff
        inc lbl_seq & $ffff
        rts

emit_label_here:                ; A = label id
        pha
        ldx #(as_lbl_pre & $ffff)
        ldy #as_lbl_pre_len
        jsr write_out
        pla
        jsr emit_dec16
        ldx #(as_colon & $ffff)
        ldy #as_colon_len
        jmp write_out

emit_jmp:                       ; A = label id
        pha
        ldx #(as_jmp_pre & $ffff)
        ldy #as_jmp_pre_len
        jsr write_out
        pla
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jmp write_out

emit_jmp_label:
        jmp emit_jmp

emit_cond_false_jmp:            ; runtime A = condition; cond_lbl = false target
        jsr emit_cond_pre
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        ; range-safe: the loop/if exit label may be >127 B away, so a short
        ; beq would overflow; emit bne Lskip / jmp Lend / Lskip: instead
        jsr emit_new_label
        sta x_skip & $ffff              ; skip label id (tmp_b dies in emit_dec16)
        pha
        ldx #(as_bne_pre & $ffff)
        ldy #as_bne_pre_len
        jsr write_out
        lda x_skip & $ffff
        jsr emit_dec16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        lda cond_lbl & $ffff
        jsr emit_jmp
        lda x_skip & $ffff
        jsr emit_label_here
        pla
        rts

emit_logical_not:               ; runtime A = x -> A = (x==0)
        jsr emit_cond_pre
        jsr emit_new_label
        sta x_end & $ffff
        jsr emit_new_label
        sta x_else & $ffff
        ldx #(as_cmp0 & $ffff)
        ldy #as_cmp0_len
        jsr write_out
        lda x_else & $ffff
        jsr emit_beq_id
        ldx #(as_lda0 & $ffff)
        ldy #as_lda0_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_jmp
        lda x_else & $ffff
        jsr emit_label_here
        ldx #(as_lda1 & $ffff)
        ldy #as_lda1_len
        jsr write_out
        lda x_end & $ffff
        jsr emit_label_here
        rts

slot_off16:                      ; A = slot -> A = var_offs[slot] (signed fp offset)
        asl a
        clc
        adc #(var_offs & $ffff)
        sta tmp_a & $ffff
        ldy #0
        lda (tmp_a & $ffff),y
        rts

; emit_fp_plus: A = frame offset -> emits "lda #$off / jsr _fpa" (A = _fp + off)
emit_fp_plus:
        pha
        ldx #(as_lda_pre & $ffff)
        ldy #as_lda_pre_len
        jsr write_out
        pla
        jsr emit_hex16
        ldx #(as_crlf & $ffff)
        ldy #as_crlf_len
        jsr write_out
        ldx #(as_jsr_fpa & $ffff)
        ldy #as_jsr_fpa_len
        jmp write_out

emit_load_local:                ; A = slot -> emits load; runtime value in A
        pha
        jsr slot_off16
        jsr emit_fp_plus
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_lda_absx & $ffff)
        ldy #as_lda_absx_len
        jsr write_out
        pla
        rts

emit_store_local:               ; A = slot; runtime value on top of stack
        pha
        jsr slot_off16
        jsr emit_fp_plus
        ldx #(as_tax & $ffff)
        ldy #as_tax_len
        jsr write_out
        ldx #(as_pla & $ffff)
        ldy #as_pla_len
        jsr write_out
        ldx #(as_sta_absx & $ffff)
        ldy #as_sta_absx_len
        jsr write_out
        pla
        rts

emit_store_var_pb:              ; runtime value in A (X=hi if 32-bit); store to var in var_name_sv
        ldy #0
        sep #$20
esvp_cp:
        lda var_name_sv & $ffff,y
        sta cur_tok_str & $ffff,y
        beq esvp_cd
        iny
        bra esvp_cp
esvp_cd:
        rep #$30
        jsr add_var_lookup
        bcc esvp_1
        jmp fail_syntax
esvp_1: sta cur_slot & $ffff
        jsr get_var_ty
        cmp #TY_STRUCT
        bne esvp_scalar
        jmp fail_syntax          ; whole-struct assignment is not supported
esvp_scalar:
        sta lhs_ty & $ffff
        jsr is32ty
        bne esvp_32
        ; 16-bit lhs: truncate if rhs was 32 (A=lo), push word
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
        bra esvp_st
esvp_32: ; 32-bit lhs: extend rhs if 16-bit
        lda expr_ty & $ffff
        jsr is32ty
        bne esvp_p32
        lda lhs_ty & $ffff           ; D220: near->far pointer conversion
        cmp #TY_FARPTR               ; (emit_sext sign-extends, which puts the
        bne esvp_sext                ; wrong bank in the far cell)
        lda expr_ty & $ffff
        jsr is_ptr_type
        beq esvp_sext
        jsr emit_near_to_far
        bra esvp_p32
esvp_sext:
        jsr emit_sext
esvp_p32:
        ldx #(as_phx & $ffff)
        ldy #as_phx_len
        jsr write_out
        ldx #(as_pha & $ffff)
        ldy #as_pha_len
        jsr write_out
esvp_st:
        lda cur_slot & $ffff
        jsr emit_store_var
        clc
        rts

emit_helpers:                   ; runtime support routines + DATA cells
        ldx #(hlp_text & $ffff)
        ldy #hlp_text_len
        jsr write_out
        bcs eh_fail
        lda used_ptr & $ffff
        beq ehptr_ok
        ldx #(hlp_text_ptr & $ffff)
        ldy #hlp_text_ptr_len
        jsr write_out
        bcs eh_fail
ehptr_ok:
        lda used_long & $ffff
        beq eh32_ok
        ldx #(hlp_text32 & $ffff)
        ldy #hlp_text32_len
        jsr write_out
        bcs eh_fail
eh32_ok:
        lda used_far & $ffff             ; D210: far pointer helpers
        beq ehfar_ok
        ldx #(hlp_text_far & $ffff)
        ldy #hlp_text_far_len
        jsr write_out
        bcs eh_fail
ehfar_ok: clc
        rts
eh_fail:
        sec
        rts

fail_syntax:
        jsr err_where
        ldx #(msg_syntax & $ffff)
        ldy #msg_syntax_len
        jsr write_err
        jsr err_src_line
        lda #1
        cop #PROC_EXIT

fail_div0:
        jsr err_where
        ldx #(msg_div0 & $ffff)
        ldy #msg_div0_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

fail_io:
        ldx #(msg_io & $ffff)
        ldy #msg_io_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

fail_far:
        ldx #(msg_far & $ffff)
        ldy #msg_far_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

fail_source:
        jsr err_where
        ldx #(msg_source & $ffff)
        ldy #msg_source_len
        jsr write_err
        lda #1
        cop #PROC_EXIT

; err_where: "cc816: line N: " on fd 2 (N is the line of the current token)
err_where:
        ldx #(msg_pre & $ffff)
        ldy #msg_pre_len
        jsr write_err
        lda line_base & $ffff
        inc a
        sta err_n & $ffff
        jsr err_limit
        ldx #0
ew_cnt: cpx err_lim & $ffff
        bcs ew_dec
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #10
        bne ew_next
        inc err_n & $ffff
ew_next:
        inx
        bra ew_cnt
ew_dec: ldy #0
ew_dl:  lda ed_divs & $ffff,y
        sta err_d & $ffff
        stz err_q & $ffff
ew_l:   lda err_n & $ffff
        sec
        sbc err_d & $ffff
        bcc ew_dn
        sta err_n & $ffff
        inc err_q & $ffff
        bra ew_l
ew_dn:  lda err_d & $ffff
        cmp #1
        beq ew_em
        lda err_q & $ffff
        ora err_started & $ffff
        beq ew_z
ew_em:  lda err_q & $ffff
        clc
        adc #$0030
        sta err_ch & $ffff
        phy
        ldx #(err_ch & $ffff)
        ldy #1
        jsr write_err
        ply
        lda #1
        sta err_started & $ffff
ew_z:   iny
        iny
        cpy #10
        bne ew_dl
        stz err_started & $ffff
        ldx #(msg_sep & $ffff)
        ldy #msg_sep_len
        jmp write_err

err_limit:                      ; err_lim = min(src_pos, src_len)
        lda src_pos & $ffff
        cmp src_len & $ffff
        bcc el_set
        lda src_len & $ffff
el_set: sta err_lim & $ffff
        rts

; err_src_line: echo the source line holding the error (at most 78 bytes)
err_src_line:
        jsr err_limit
        ldx err_lim & $ffff
esl_back:
        cpx #0
        beq esl_start
        dex
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #10
        bne esl_back
        inx
esl_start:
        stx err_s & $ffff
esl_fwd:
        cpx src_len & $ffff
        bcs esl_end
        sep #$20
        lda src_buf & $ffff,x
        rep #$30
        and #$00FF
        cmp #10
        beq esl_end
        cmp #13
        beq esl_end
        inx
        bra esl_fwd
esl_end:
        txa
        sec
        sbc err_s & $ffff
        beq esl_done
        cmp #78
        bcc esl_len
        lda #78
esl_len:
        sta err_q & $ffff
        ldx #(msg_indent & $ffff)
        ldy #msg_indent_len
        jsr write_err
        lda err_s & $ffff
        clc
        adc #(src_buf & $ffff)
        tax
        ldy err_q & $ffff
        jsr write_err
        ldx #(msg_crlf & $ffff)
        ldy #msg_crlf_len
        jsr write_err
esl_done:
        rts

; -------------------------------------------------------------------
; data
; -------------------------------------------------------------------
        .segment "DATA"
dpbase:       .word 0
we_buf:       .word 0
we_len:       .word 0
line_base:    .word 0
err_n:        .word 0
err_lim:      .word 0
err_d:        .word 0
err_q:        .word 0
err_s:        .word 0
err_ch:       .word 0
err_started:  .word 0
src_len:      .word 0
src_pos:      .word 0
src_eof:      .word 0
out_ptr:      .word 0
out_left:     .word 0
out_written:  .word 0
proto_flag:   .word 0
proto_depth:  .word 0
block_start:  .word 0
incr_pos:     .word 0
cur_tok:      .word 0
num_val:      .word 0
cur_tok_len:  .word 0
var_cnt:      .word 0
fn_var_base:  .word 0
fn_ret_ty:    .word 0
func_count:   .word 0
func_idx:     .word 0
func_types:   .res MAX_FUNCS
func_arity:   .res MAX_FUNCS
; Signature rows offloaded to far heap (D206): row f at far offset f*64
; (32 type bytes + 32 aux bytes; image row stride was 32). One MEM_SBRK
; bank at startup; descriptor = cc_far_bank << 16 | f*64, length P_FLEN.
sig_bounce:     .res 64 * 8              ; per-call-depth read rows
sig_stage:      .res 64                  ; definition-time staging row
sig_stage_aux   = sig_stage + 32
sig_slot:       .res 2                   ; active bounce slot byte offset
sig_func_idx:   .res 2                   ; saved function index
cc_far_bank:    .res 2                   ; far-heap base bank (24-bit descriptor)
func_names:   .res MAX_FUNCS * 32
param_types:  .res MAX_VARS
param_aux:    .res MAX_VARS
param_unspec: .word 0
sig_new:      .word 0
nlocals:      .word 0
var_idx:      .word 0
cur_slot:     .word 0
lbl_seq:      .word 0
lbl_end:      .word 0
lbl_top:      .word 0
w_top:        .word 0               ; saved loop-top label across the body (D142)
cond_lbl:     .word 0
x_end:       .word 0
x_else:      .word 0
x_no:        .word 0
x_skip:      .word 0
x_fskip:     .word 0               ; D216: emit_far_branch private skip id
                                     ; (x_skip is live in callers across
                                     ; emit_branch_id -- do not clobber)
far_mode:    .word 0               ; D218: default 1 (far branches)
far_seq:     .word 0
call_far:    .word 0               ; D218: default 1 (uniform JSL/RTL C calls)
far_qual:    .word 0               ; D210: __far qualifier pending
used_far:    .word 0               ; D210: program uses __far pointers
expr_aux:    .word 0               ; D210: packed aux of current expression
lhs_aux:     .word 0               ; D210: packed aux of binop lhs
mem_far:     .word 0               ; D210: current -> member access is far
x_target:    .word 0
x_invptr:    .word 0
x_invlen:    .word 0
frame_bytes:  .word 0
pb_valid:     .word 0
pb_tok:       .word 0
pb_pos:       .word 0
save_pos:     .word 0
save_tok:     .word 0
save_str:     .res 32
expr_val:     .word 0
fn_name:      .res 32
cur_tok_str:  .res 128
pb_str:       .res 32
hex_buf:      .res 4
chbuf:        .res 1
var_names:    .res MAX_VARS * VAR_LEN
var_offs:     .res MAX_VARS * 2
var_aux:      .res MAX_VARS * 2
var_ty:       .res MAX_VARS
var_glob:     .res MAX_VARS
var_ty_in:    .word 0
var_aux_in:   .word 0
var_glob_in:  .word 0
cr_off:      .word 0               ; D220 check_reserved table offset
; D220: reserved runtime symbol names (C name without the emitted "_"
; prefix), 16-byte stride, NUL-padded, all-zero entry terminates. C
; globals/functions with these names would collide with the emitted runtime
; helpers (asm816 "duplicate label"). Covers the always-emitted helpers
; (hlp_text) plus the conditional pointer/32-bit/far helper sets.
rsv_tbl:
        .byte "fp"; _fp frame-pointer cell
        .res 14
        .byte "fpa"; _fpa helper
        .res 13
        .byte "tmp_rhs"; _tmp_rhs scratch
        .res 9
        .byte "tmp_rem"; _tmp_rem scratch
        .res 9
        .byte "sw_val"; _sw_val switch
        .res 10
        .byte "mul16"; _mul16
        .res 11
        .byte "udivmod"; _udivmod
        .res 9
        .byte "divmod16s"; _divmod16s
        .res 7
        .byte "shl16"; _shl16
        .res 11
        .byte "shr16"; _shr16
        .res 11
        .byte "deref_word"; _deref_word
        .res 6
        .byte "deref_char"; _deref_char
        .res 6
        .byte "store_word"; _store_word
        .res 6
        .byte "store_char"; _store_char
        .res 6
        .byte "fderef_word"; _fderef_word
        .res 5
        .byte "fderef_char"; _fderef_char
        .res 5
        .byte "fstore_word"; _fstore_word
        .res 5
        .byte "fstore_char"; _fstore_char
        .res 5
        .byte "add32"; 32-bit helpers
        .res 11
        .byte "sub32"; 32-bit helpers
        .res 11
        .byte "mul32"; 32-bit helpers
        .res 11
        .byte "udivmod32"; 32-bit helpers
        .res 7
        .byte "divmod32s"; 32-bit helpers
        .res 7
        .byte "and32"; 32-bit helpers
        .res 11
        .byte "or32"; 32-bit helpers
        .res 12
        .byte "xor32"; 32-bit helpers
        .res 11
        .byte "neg32"; 32-bit helpers
        .res 11
        .byte "not32"; 32-bit helpers
        .res 11
        .byte "inc32"; 32-bit helpers
        .res 11
        .byte "dec32"; 32-bit helpers
        .res 11
        .byte "shl32"; 32-bit helpers
        .res 11
        .byte "shr32"; 32-bit helpers
        .res 11
        .byte "cmp32s"; 32-bit helpers
        .res 10
        .byte "cmp32u"; 32-bit helpers
        .res 10
        .res 16
typedef_cnt:   .word 0
typedef_names: .res MAX_TYPEDEFS * VAR_LEN
typedef_tys:   .res MAX_TYPEDEFS
typedef_aux:   .res MAX_TYPEDEFS * 2
; struct definition tables (D153 Step A)
struct_cnt:   .word 0               ; number of defined structs
struct_names: .res MAX_STRUCTS * VAR_LEN ; struct tag names
struct_sizes: .res MAX_STRUCTS * 2  ; total size in bytes
struct_mbase: .res MAX_STRUCTS * 2  ; first member index in member tables
struct_mcnt:  .res MAX_STRUCTS * 2  ; member count
memb_cnt:     .word 0               ; total members across all structs
memb_names:   .res MAX_STRUCTS * MAX_MEMBERS * VAR_LEN
memb_offs:    .res MAX_STRUCTS * MAX_MEMBERS * 2 ; byte offset within struct
memb_tys:     .res MAX_STRUCTS * MAX_MEMBERS     ; member type
cur_struct:   .word 0               ; struct index being defined
cur_memb_off: .word 0               ; running member offset during definition
struct_decl_str: .res 32            ; declarator token preserved across tag lookup
fm_struct:    .word 0               ; find_member: struct index
fm_cur:       .word 0               ; find_member: current member index
fm_end:       .word 0               ; find_member: end member index
fm_off:       .word 0               ; find_member: result offset
fm_ty:        .word 0               ; find_member: result type
mem_slot:     .word 0               ; pp_member: struct variable slot
mem_off:      .word 0               ; pp_member: member byte offset
mem_name:     .res 32               ; pa_mem_eq: member name saved across rhs parse
decl_ty:      .word 0               ; base type across lexer calls (tmp_a is clobbered)
decl_aux:     .word 0               ; struct index when decl_ty == TY_STRUCT
loop_depth:   .word 0
loop_cont:    .res 16
loop_brk:     .res 16
w_stack:      .res 16                ; per-frame loop-top label (D143)
loop_kind:    .res 8                 ; per frame: 1=loop, 2=switch
loop_k:       .word 0               ; kind arg for loop_push
sw_t:         .word 0               ; switch: pending test-chain label
sw_end:       .word 0               ; switch: end/break label
sw_def:       .word 0               ; switch: default body label
sw_case:      .word 0               ; switch: current case body label
sw_haved:     .word 0               ; switch: a default was seen
lhs_ty:       .word 0               ; type of lhs operand at a binop level
val_sv:       .word 0               ; compile-time save of runtime value lo
val_svh:      .word 0               ; compile-time save of runtime value hi
used_long:    .word 0               ; program uses 32-bit types -> emit 32-bit helpers
used_ptr:     .word 0
lhs32:        .word 0               ; 1 if lhs is 32-bit
uns16:        .word 0               ; 1 if a 16-bit binop is unsigned
lbl_do:       .word 0               ; do-while: body-top label
lab_cnt:      .word 0               ; user labels: count
lab_i:        .word 0               ; user labels: scan index
lab_names:    .res 16 * 32
lab_ids:      .res 16 * 2
sub_ty:       .word 0
sub_glob:     .word 0
skip_paren:   .word 0
skip_brace:   .word 0
init_count:   .word 0
init_index:   .word 0
init_slot:    .word 0
init_ty:      .word 0
init_far:     .word 0               ; D221: string initializer targets a far cell
init_global:  .word 0
init_value:   .word 0
init_negative:.word 0
init_strlen:  .word 0
init_rhs:     .word 0
init_lhs:     .word 0
init_product: .word 0
ptr_base:     .word 0
addr_ty:      .word 0
post_ty:      .word 0
post_op:      .word 0
bin_op:       .word 0
lbl_incr:     .word 0
str_cnt:      .word 0
expr_ty:      .word 0
frame_used:   .word 0
param_cnt:    .word 0
nargs:        .word 0
arg_bytes:    .word 0
arg_aux:      .word 0
arg_slot:     .word 0
arg_size:     .word 0
arg_off:      .word 0
var_off_in:   .word 0
var_name_sv:  .res 32
call_depth:   .word 0
call_funcs:   .res 8
paa_depth:    .word 0
call_names:   .res 32 * 8
src_buf:      .res MAX_SRC

kw_int:       .byte "int", 0
kw_void:      .byte "void", 0
kw_return:    .byte "return", 0
kw_if:        .byte "if", 0
kw_else:      .byte "else", 0
kw_while:     .byte "while", 0
kw_for:       .byte "for", 0
kw_char:      .byte "char", 0
kw_break:     .byte "break", 0
kw_cont:      .byte "continue", 0
kw_do:        .byte "do", 0
kw_switch:    .byte "switch", 0
kw_case:      .byte "case", 0
kw_default:   .byte "default", 0
kw_goto:      .byte "goto", 0
kw_long:      .byte "long", 0
kw_unsigned:  .byte "unsigned", 0
kw_signed:    .byte "signed", 0
kw_short:     .byte "short", 0
kw_struct:    .byte "struct", 0
kw_typedef:   .byte "typedef", 0
kw_far:       .byte "__far", 0

hdr1:   .byte " .setcpu ", 34, "65816", 34, 10
hdr1_len = *-hdr1
hdr2:   .byte " .p816", 10
hdr2_len = *-hdr2
hdr3:   .byte " .smart  on", 10, 10
hdr3_len = *-hdr3
hdr4:   .byte " .segment ", 34, "CODE", 34, 10
hdr4_len = *-hdr4
hdr5:   .byte " .global _"
hdr5_len = *-hdr5
hdr6:   .byte 10, "_"
hdr6_len = *-hdr6
hdr7:   .byte ":", 10
hdr7_len = *-hdr7

as_enter: .byte " lda _fp & $ffff", 10, " pha", 10, " tsc", 10, " sta _fp & $ffff", 10
as_enter_len = *-as_enter
as_alloc_pre: .byte " sec", 10, " sbc #$"
as_alloc_pre_len = *-as_alloc_pre
as_alloc_post: .byte 10, " tcs", 10
as_alloc_post_len = *-as_alloc_post
as_leave: .byte " lda _fp & $ffff", 10, " tcs", 10, " pla", 10, " sta _fp & $ffff", 10
as_leave_len = *-as_leave
as_lbl_pre: .byte "Lc"
as_lbl_pre_len = *-as_lbl_pre
as_colon: .byte ":", 10
as_colon_len = *-as_colon
as_jmp_pre: .byte " jmp Lc"
as_jmp_pre_len = *-as_jmp_pre
as_crlf: .byte 10
as_crlf_len = *-as_crlf
as_cmp0: .byte " cmp #$0000", 10
as_cmp0_len = *-as_cmp0
as_beq_pre: .byte " beq Lc"
as_beq_pre_len = *-as_beq_pre
as_lda0: .byte " lda #$0000", 10
as_lda0_len = *-as_lda0
as_lda1: .byte " lda #$0001", 10
as_lda1_len = *-as_lda1
as_jsr_fpa: .byte " jsr _fpa", 10
as_jsr_fpa_len = *-as_jsr_fpa
as_clc: .byte " clc", 10
as_clc_len = *-as_clc
as_adc: .byte " adc #$"
as_adc_len = *-as_adc
as_sta_tmp: .byte 10, " sta _tmp_addr & $ffff", 10
as_sta_tmp_len = *-as_sta_tmp
as_ind_load: .byte " phd", 10, " lda #(_tmp_addr & $ffff)", 10, " tcd", 10, " lda ($00)", 10, " pld", 10
as_ind_load_len = *-as_ind_load


as_lda_pre: .byte " lda #$"
as_lda_pre_len = *-as_lda_pre

as_plx: .byte " plx", 10
as_plx_len = *-as_plx

as_pha: .byte " pha", 10
as_pha_len = *-as_pha

as_pla: .byte " pla", 10
as_pla_len = *-as_pla

as_tax: .byte " tax", 10
as_tax_len = *-as_tax
as_tsc: .byte " tsc", 10
as_tsc_len = *-as_tsc
as_tcs: .byte " tcs", 10
as_tcs_len = *-as_tcs
as_jsr_pre: .byte " jsr _"
as_jsr_pre_len = *-as_jsr_pre

as_phb: .byte " phb", 10
as_phb_len = *-as_phb

as_sep10: .byte " sep #$10", 10      ; D220: X 8-bit for the DBR pull
as_sep10_len = *-as_sep10

as_plb: .byte " plb", 10
as_plb_len = *-as_plb

as_sep20: .byte " sep #$20", 10
as_sep20_len = *-as_sep20

as_rep30: .byte " rep #$30", 10
as_rep30_len = *-as_rep30

as_lda00: .byte " lda #$00", 10
as_lda00_len = *-as_lda00

as_sec: .byte " sec", 10
as_sec_len = *-as_sec

as_lda_absx: .byte " lda a:$0000,x", 10   ; long: bank-0 abs,X, no DBR window
as_lda_absx_len = *-as_lda_absx

as_sta_absx: .byte " sta a:$0000,x", 10
as_sta_absx_len = *-as_sta_absx

as_stx_tmp: .byte " stx _tmp_rhs & $ffff", 10
as_stx_tmp_len = *-as_stx_tmp

as_adc_mem: .byte " adc _tmp_rhs & $ffff", 10
as_adc_mem_len = *-as_adc_mem

as_sbc_mem: .byte " sbc _tmp_rhs & $ffff", 10
as_sbc_mem_len = *-as_sbc_mem

as_and_mem: .byte " and _tmp_rhs & $ffff", 10
as_and_mem_len = *-as_and_mem

as_ora_mem: .byte " ora _tmp_rhs & $ffff", 10
as_ora_mem_len = *-as_ora_mem

as_eor_mem: .byte " eor _tmp_rhs & $ffff", 10
as_eor_mem_len = *-as_eor_mem

as_eor_ffff: .byte " eor #$FFFF", 10
as_eor_ffff_len = *-as_eor_ffff

as_inc: .byte " inc a", 10
as_inc_len = *-as_inc
as_asl: .byte " asl a", 10
as_asl_len = *-as_asl
str_prefix: .byte "str", 0
as_txa: .byte " txa", 10
as_txa_len = *-as_txa
as_rts: .byte " rts", 10
as_rts_len = *-as_rts
as_rtl: .byte " rtl", 10
as_rtl_len = *-as_rtl
as_jsl_pre: .byte " jsl _"
as_jsl_pre_len = *-as_jsl_pre
as_ply: .byte " ply", 10
as_ply_len = *-as_ply
as_jsr_fderef_word: .byte " jsr _fderef_word", 10
as_jsr_fderef_word_len = *-as_jsr_fderef_word
as_jsr_fderef_char: .byte " jsr _fderef_char", 10
as_jsr_fderef_char_len = *-as_jsr_fderef_char
as_jsr_fstore_word: .byte " jsr _fstore_word", 10
as_jsr_fstore_word_len = *-as_jsr_fstore_word
as_jsr_fstore_char: .byte " jsr _fstore_char", 10
as_jsr_fstore_char_len = *-as_jsr_fstore_char
as_farcalls: .byte " .farcalls", 10
as_farcalls_len = *-as_farcalls

as_dec: .byte " dec a", 10
as_dec_len = *-as_dec

as_bne_pre: .byte " bne Lc"
as_bne_pre_len = *-as_bne_pre

as_bmi_pre: .byte " bmi Lc"
as_bmi_pre_len = *-as_bmi_pre

as_bpl_pre: .byte " bpl Lc"
as_bpl_pre_len = *-as_bpl_pre

as_jsr_mul: .byte " jsr _mul16", 10
as_jsr_mul_len = *-as_jsr_mul

as_jsr_div: .byte " jsr _divmod16s", 10
as_jsr_div_len = *-as_jsr_div

as_jsr_shl: .byte " jsr _shl16", 10
as_jsr_shl_len = *-as_jsr_shl

as_jsr_shr: .byte " jsr _shr16", 10
as_jsr_shr_len = *-as_jsr_shr

as_ora_stack_tag: .byte " ora #$8000", 10
as_ora_stack_tag_len = *-as_ora_stack_tag
as_jsr_deref_word: .byte " jsr _deref_word", 10
as_jsr_deref_word_len = *-as_jsr_deref_word
as_jsr_deref_char: .byte " jsr _deref_char", 10
as_jsr_deref_char_len = *-as_jsr_deref_char
as_jsr_store_word: .byte " jsr _store_word", 10
as_jsr_store_word_len = *-as_jsr_store_word
as_jsr_store_char: .byte " jsr _store_char", 10
as_jsr_store_char_len = *-as_jsr_store_char

as_phx: .byte " phx", 10
as_phx_len = *-as_phx
as_save32: .byte " sta $5C", 10, " stx $5E", 10
as_save32_len = *-as_save32
as_restore32: .byte " lda $5C", 10, " ldx $5E", 10
as_restore32_len = *-as_restore32
as_inx: .byte " inx", 10
as_inx_len = *-as_inx
as_sta_r32: .byte " sta $40", 10
as_sta_r32_len = *-as_sta_r32
as_stx_r32h: .byte " stx $42", 10
as_stx_r32h_len = *-as_stx_r32h
as_ora_r32h: .byte " ora $42", 10
as_ora_r32h_len = *-as_ora_r32h
as_lda_absx2: .byte " lda a:$0002,x", 10
as_lda_absx2_len = *-as_lda_absx2
as_ldx0: .byte " ldx #$0000", 10
as_ldx0_len = *-as_ldx0
as_and7fff: .byte " and #$7FFF", 10   ; D220: untag a stack pointer
as_and7fff_len = *-as_and7fff
as_ldx_ffff: .byte " ldx #$FFFF", 10
as_ldx_ffff_len = *-as_ldx_ffff
as_bcc_pre: .byte " bcc Lc"
as_bcc_pre_len = *-as_bcc_pre
as_bcs_pre: .byte " bcs Lc"
as_bcs_pre_len = *-as_bcs_pre
as_far_lbl_pre: .byte "Lx"
as_far_lbl_pre_len = *-as_far_lbl_pre
as_far_beq_pre: .byte " beq Lx"
as_far_beq_pre_len = *-as_far_beq_pre
as_far_bne_pre: .byte " bne Lx"
as_far_bne_pre_len = *-as_far_bne_pre
as_far_bmi_pre: .byte " bmi Lx"
as_far_bmi_pre_len = *-as_far_bmi_pre
as_far_bpl_pre: .byte " bpl Lx"
as_far_bpl_pre_len = *-as_far_bpl_pre
as_far_bcc_pre: .byte " bcc Lx"
as_far_bcc_pre_len = *-as_far_bcc_pre
as_far_bcs_pre: .byte " bcs Lx"
as_far_bcs_pre_len = *-as_far_bcs_pre
as_dword0: .byte " .dword 0", 10
as_dword0_len = *-as_dword0
as_ldx_sym: .byte " ldx _"
as_ldx_sym_len = *-as_ldx_sym
as_sta_sym2: .byte " sta _"
as_sta_sym2_len = *-as_sta_sym2
as_plus2_post: .byte "+2 & $ffff", 10
as_plus2_post_len = *-as_plus2_post
as_plus: .byte "+"
as_plus_len = *-as_plus
as_jsr_add32: .byte " jsr _add32", 10
as_jsr_add32_len = *-as_jsr_add32
as_jsr_sub32: .byte " jsr _sub32", 10
as_jsr_sub32_len = *-as_jsr_sub32
as_jsr_mul32: .byte " jsr _mul32", 10
as_jsr_mul32_len = *-as_jsr_mul32
as_jsr_div32s: .byte " jsr _divmod32s", 10
as_jsr_div32s_len = *-as_jsr_div32s
as_jsr_udiv32: .byte " jsr _udivmod32", 10
as_jsr_udiv32_len = *-as_jsr_udiv32
as_jsr_and32: .byte " jsr _and32", 10
as_jsr_and32_len = *-as_jsr_and32
as_jsr_or32: .byte " jsr _or32", 10
as_jsr_or32_len = *-as_jsr_or32
as_jsr_xor32: .byte " jsr _xor32", 10
as_jsr_xor32_len = *-as_jsr_xor32
as_jsr_shl32: .byte " jsr _shl32", 10
as_jsr_shl32_len = *-as_jsr_shl32
as_jsr_shr32: .byte " jsr _shr32", 10
as_jsr_shr32_len = *-as_jsr_shr32
as_jsr_neg32: .byte " jsr _neg32", 10
as_jsr_neg32_len = *-as_jsr_neg32
as_jsr_not32: .byte " jsr _not32", 10
as_jsr_not32_len = *-as_jsr_not32
as_jsr_cmp32s: .byte " jsr _cmp32s", 10
as_jsr_cmp32s_len = *-as_jsr_cmp32s
as_jsr_cmp32u: .byte " jsr _cmp32u", 10
as_jsr_cmp32u_len = *-as_jsr_cmp32u
as_jsr_udiv16: .byte " jsr _udivmod", 10
as_jsr_udiv16_len = *-as_jsr_udiv16
as_jsr_inc32: .byte " jsr _inc32", 10
as_jsr_inc32_len = *-as_jsr_inc32
as_jsr_dec32: .byte " jsr _dec32", 10
as_jsr_dec32_len = *-as_jsr_dec32
as_lda_dp50: .byte " lda $50", 10
as_lda_dp50_len = *-as_lda_dp50
as_ldx_dp52: .byte " ldx $52", 10
as_ldx_dp52_len = *-as_ldx_dp52
as_sta_dp44: .byte " sta $44", 10
as_sta_dp44_len = *-as_sta_dp44
as_sta_dp46: .byte " sta $46", 10
as_sta_dp46_len = *-as_sta_dp46
as_stx_dp46: .byte " stx $46", 10
as_stx_dp46_len = *-as_stx_dp46
as_lda_sw: .byte " lda _sw_val & $ffff", 10
as_lda_sw_len = *-as_lda_sw
as_sta_sw: .byte " sta _sw_val & $ffff", 10
as_sta_sw_len = *-as_sta_sw
as_cmpi_pre: .byte " cmp #$"
as_cmpi_pre_len = *-as_cmpi_pre
as_lda_rem: .byte " lda _tmp_rem & $ffff", 10
as_lda_rem_len = *-as_lda_rem
as_lda_dbrx: .byte " lda d:$0000,x", 10   ; abs,X = DBR-relative
as_lda_dbrx_len = *-as_lda_dbrx
as_sta_dbrx: .byte " sta d:$0000,x", 10   ; abs,X = DBR-relative
as_sta_dbrx_len = *-as_sta_dbrx
as_sta_rhs: .byte " sta _tmp_rhs & $ffff", 10
as_sta_rhs_len = *-as_sta_rhs
as_lda_tmp: .byte " lda _tmp_rhs & $ffff", 10
as_lda_tmp_len = *-as_lda_tmp
as_and00ff: .byte " and #$00FF", 10
as_and00ff_len = *-as_and00ff
as_seg_data: .byte " .segment ", 34, "DATA", 34, 10
as_seg_data_len = *-as_seg_data
as_seg_code: .byte " .segment ", 34, "CODE", 34, 10
as_seg_code_len = *-as_seg_code
as_word0: .byte " .word 0", 10
as_word0_len = *-as_word0
as_byte0: .byte " .byte 0", 10             ; D227: true 8-bit scalar char slot
as_byte0_len = *-as_byte0
as_word_pre: .byte " .word "
as_word_pre_len = *-as_word_pre
as_dword_pre: .byte " .dword "
as_dword_pre_len = *-as_dword_pre
as_res_pre: .byte " .res "
as_res_pre_len = *-as_res_pre
as_uscore: .byte "_"
as_uscore_len = *-as_uscore
as_byte_pre: .byte " .byte "
as_byte_pre_len = *-as_byte_pre
as_comma: .byte ","
as_comma_len = *-as_comma
as_lda_sym: .byte " lda _"
as_lda_sym_len = *-as_lda_sym
as_sta_sym: .byte " sta _"
as_sta_sym_len = *-as_sta_sym
as_lda_imm_sym: .byte " lda #(_"
as_lda_imm_sym_len = *-as_lda_imm_sym
as_sym_post: .byte " & $ffff)", 10
as_sym_post_len = *-as_sym_post
as_sym_post_abs: .byte " & $ffff", 10
as_sym_post_abs_len = *-as_sym_post_abs

hlp_text: .byte " .segment ",34,"DATA",34,"", 10, "_fp:    .word 0", 10, "_tmp_rhs: .word 0", 10, "_tmp_rem: .word 0", 10, "_sw_val: .word 0", 10, " .segment ",34,"CODE",34,"", 10, "_fpa:", 10, " clc", 10, " adc _fp & $ffff", 10, " rts", 10, "_mul16:", 10, " stx $20", 10, " sta $22", 10, " stz $24", 10, " ldy #16"
        .byte  10, "m16_l:  lsr $22", 10, " bcc m16_s", 10, " lda $24", 10, " clc", 10, " adc $20", 10, " sta $24", 10, "m16_s:  asl $20", 10, " dey", 10, " bne m16_l", 10, " lda $24", 10, " rts", 10, "_udivmod:", 10, " sta $32", 10, " stx $30", 10, " stz $34", 10, " stz $36", 10, " stz $38", 10, " ldy #16", 10
        .byte  "ud_l:   asl $30", 10, " rol $34", 10, " rol $36", 10, " bcc ud_chk", 10, " bra ud_sub", 10, "ud_chk: lda $36", 10, " bne ud_sub", 10, " lda $34", 10, " cmp $32", 10, " bcc ud_no", 10, "ud_sub: lda $34", 10, " sec", 10, " sbc $32", 10, " sta $34", 10, " lda $36", 10, " sbc #$00", 10, " sta $36", 10
        .byte  " sec", 10, " bra ud_q", 10, "ud_no:  clc", 10, "ud_q:   rol $38", 10, " dey", 10, " bne ud_l", 10, " lda $34", 10, " sta _tmp_rem & $ffff", 10, " lda $38", 10, " rts", 10, "_divmod16s:", 10, " stx $20", 10, " sta $22", 10, " stz $24", 10, " lda $20", 10, " bpl ds1", 10, " inc $24", 10
        .byte  " eor #$FFFF", 10, " inc a", 10, " sta $20", 10, "ds1:    lda $22", 10, " bpl ds2", 10, " lda $24", 10, " ora #2", 10, " sta $24", 10, " lda $22", 10, " eor #$FFFF", 10, " inc a", 10, " sta $22", 10, "ds2:    ldx $20", 10, " lda $22", 10, " jsr _udivmod", 10, " sta $26", 10, " lda $24", 10
        .byte  " and #3", 10, " cmp #1", 10, " beq ds_qn", 10, " cmp #2", 10, " beq ds_qn", 10, " bra ds_qok", 10, "ds_qn:  lda $26", 10, " eor #$FFFF", 10, " inc a", 10, " sta $26", 10, "ds_qok: lda $24", 10, " and #1", 10, " beq ds_rok", 10, " lda _tmp_rem & $ffff", 10, " eor #$FFFF", 10, " inc a", 10
        .byte  " sta _tmp_rem & $ffff", 10, "ds_rok: lda $26", 10, " rts", 10, "_shl16:", 10, " stx $20", 10, " and #$000F", 10, " beq shl_d", 10, " tay", 10, "shl_l:  asl $20", 10, " dey", 10, " bne shl_l", 10, " lda $20", 10, "shl_d:  rts", 10, "_shr16:", 10, " stx $20", 10, " and #$000F", 10, " beq shr_d", 10
        .byte  " tay", 10, "shr_l:  lsr $20", 10, " dey", 10, " bne shr_l", 10, " lda $20", 10, "shr_d:  rts", 10
hlp_text_len = *-hlp_text

hlp_text_ptr:
        .byte "_deref_word:", 10
        .byte " tax", 10
        .byte " cpx #$C000", 10
        .byte " bcs dw_stack", 10
        .byte " lda d:$0000,x", 10
        .byte " rts", 10
        .byte "dw_stack:", 10
        .byte " txa", 10
        .byte " and #$7FFF", 10
        .byte " tax", 10
        .byte " lda a:$0000,x", 10
        .byte " rts", 10
        .byte "_deref_char:", 10
        .byte " tax", 10
        .byte " cpx #$C000", 10
        .byte " bcs dc_stack", 10
        .byte " sep #$20", 10
        .byte " lda d:$0000,x", 10
        .byte " rep #$30", 10
        .byte " and #$00FF", 10
        .byte " rts", 10
        .byte "dc_stack:", 10
        .byte " txa", 10
        .byte " and #$7FFF", 10
        .byte " tax", 10
        .byte " sep #$20", 10
        .byte " lda a:$0000,x", 10
        .byte " rep #$30", 10
        .byte " and #$00FF", 10
        .byte " rts", 10
        .byte "_store_word:", 10
        .byte " cpx #$C000", 10
        .byte " bcs sw_stack", 10
        .byte " sta d:$0000,x", 10
        .byte " rts", 10
        .byte "sw_stack:", 10
        .byte " phx", 10
        .byte " pha", 10
        .byte " txa", 10
        .byte " and #$7FFF", 10
        .byte " tax", 10
        .byte " pla", 10
        .byte " sta a:$0000,x", 10
        .byte " plx", 10
        .byte " rts", 10
        .byte "_store_char:", 10
        .byte " cpx #$C000", 10
        .byte " bcs sc_stack", 10
        .byte " sep #$20", 10
        .byte " sta d:$0000,x", 10
        .byte " rep #$30", 10
        .byte " rts", 10
        .byte "sc_stack:", 10
        .byte " phx", 10
        .byte " pha", 10
        .byte " txa", 10
        .byte " and #$7FFF", 10
        .byte " tax", 10
        .byte " pla", 10
        .byte " sep #$20", 10
        .byte " sta a:$0000,x", 10
        .byte " rep #$30", 10
        .byte " plx", 10
        .byte " rts", 10
hlp_text_ptr_len = *-hlp_text_ptr

; D210: far pointer runtime helpers. Far pointer in = A(off)/X(bank) for
; derefs, A(val)/X(off)/Y(bank) for stores. DP scratch $20-$22 (transient,
; same convention as _mul16/_divmod16s). [dp] long-indirect: DBR untouched.
hlp_text_far:
        .byte "_fderef_word:", 10
        .byte " sta $20", 10
        .byte " stx $22", 10
        .byte " lda [$20]", 10
        .byte " rts", 10
        .byte "_fderef_char:", 10
        .byte " sta $20", 10
        .byte " stx $22", 10
        .byte " sep #$20", 10
        .byte " lda [$20]", 10
        .byte " rep #$30", 10
        .byte " and #$00FF", 10
        .byte " rts", 10
        .byte "_fstore_word:", 10
        .byte " stx $20", 10
        .byte " sty $22", 10
        .byte " sta [$20]", 10
        .byte " rts", 10
        .byte "_fstore_char:", 10
        .byte " stx $20", 10
        .byte " sty $22", 10
        .byte " sep #$20", 10
        .byte " sta [$20]", 10
        .byte " rep #$30", 10
        .byte " rts", 10
hlp_text_far_len = *-hlp_text_far

; 32-bit runtime helpers (DP scratch $40-$5F). Emitted only when the program
; declares a long/unsigned long. ABI for _add32/_sub32/_and32/_or32/_xor32:
; lhs on stack [lo][hi] (top=lo), rhs in $40(lo)/$42(hi) -> A=lo, X=hi.
; _mul32/_udivmod32/_divmod32s: lhs on stack [lo][hi], rhs in A(lo)/X(hi).
; _cmp32s/_cmp32u: lhs in $44(lo)/$46(hi), rhs in $40(lo)/$42(hi) -> A=0/1/2.
hlp_text32: .byte "_add32:", 10, " lda $44", 10, " clc", 10, " adc $40", 10, " pha", 10, " lda $46", 10, " adc $42", 10, " tax", 10, " pla", 10, " rts", 10, "_sub32:", 10, " lda $44", 10, " sec", 10, " sbc $40", 10, " pha", 10, " lda $46", 10, " sbc $42", 10, " tax", 10, " pla", 10, " rts", 10, "_and32:", 10
        .byte  " lda $44", 10, " and $40", 10, " pha", 10, " lda $46", 10, " and $42", 10, " tax", 10, " pla", 10, " rts", 10, "_or32:", 10, " lda $44", 10, " ora $40", 10, " pha", 10, " lda $46", 10, " ora $42", 10, " tax", 10, " pla", 10, " rts", 10, "_xor32:", 10, " lda $44", 10, " eor $40", 10, " pha", 10
        .byte  " lda $46", 10, " eor $42", 10, " tax", 10, " pla", 10, " rts", 10, "_neg32:", 10, " stx $42", 10, " sta $40", 10, " lda #$0000", 10, " sec", 10, " sbc $40", 10, " pha", 10, " lda #$0000", 10, " sbc $42", 10, " tax", 10, " pla", 10, " rts", 10, "_not32:", 10, " eor #$FFFF", 10, " pha", 10, " txa"
        .byte  10, " eor #$FFFF", 10, " tax", 10, " pla", 10, " rts", 10, "_inc32:", 10, " stx $42", 10, " sta $40", 10, " lda $40", 10, " clc", 10, " adc #$0001", 10, " sta $40", 10, " bcc i32d", 10, " inc $42", 10, " i32d:   lda $40", 10, " ldx $42", 10, " rts", 10, "_dec32:", 10, " stx $42", 10, " sta $40", 10
        .byte  " lda $40", 10, " sec", 10, " sbc #$0001", 10, " sta $40", 10, " bcs d32d", 10, " dec $42", 10, " d32d:   lda $40", 10, " ldx $42", 10, " rts", 10, "_mul32:", 10, " stz $48", 10, " stz $4A", 10, " ldy #32", 10, " m32_l:  lda $40", 10, " and #$0001", 10, " beq m32_s", 10, " clc", 10, " lda $48", 10
        .byte  " adc $44", 10, " sta $48", 10, " lda $4A", 10, " adc $46", 10, " sta $4A", 10, " m32_s:  asl $44", 10, " rol $46", 10, " lsr $42", 10, " ror $40", 10, " dey", 10, " bne m32_l", 10, " lda $48", 10, " ldx $4A", 10, " rts", 10, "_udivmod32:", 10, " stz $50", 10, " stz $52", 10, " stz $54", 10
        .byte  " stz $56", 10, " stz $48", 10, " stz $4A", 10, " ldy #32", 10, " u32_l:  asl $44", 10, " rol $46", 10, " rol $50", 10, " rol $52", 10, " rol $54", 10, " rol $56", 10, " lda $54", 10, " ora $56", 10, " bne u32_sub", 10, " lda $50", 10, " cmp $40", 10, " lda $52", 10, " sbc $42", 10, " bcc u32_no"
        .byte  10, " u32_sub:", 10, " lda $50", 10, " sec", 10, " sbc $40", 10, " sta $50", 10, " lda $52", 10, " sbc $42", 10, " sta $52", 10, " lda $54", 10, " sbc #$0000", 10, " sta $54", 10, " lda $56", 10, " sbc #$0000", 10, " sta $56", 10, " sec", 10, " bra u32_q", 10, " u32_no: clc", 10, " u32_q:  rol $48"
        .byte  10, " rol $4A", 10, " dey", 10, " bne u32_l", 10, " lda $48", 10, " ldx $4A", 10, " rts", 10, "_divmod32s:", 10, " stz $5C", 10, " lda $46", 10, " bpl d32s1", 10, " inc $5C", 10, " lda $44", 10, " eor #$FFFF", 10, " clc", 10, " adc #$0001", 10, " sta $44", 10, " lda $46", 10, " eor #$FFFF", 10
        .byte  " adc #$0000", 10, " sta $46", 10, " d32s1:  lda $40", 10, " bpl d32s2", 10, " lda $5C", 10, " ora #$0002", 10, " sta $5C", 10, " lda $40", 10, " eor #$FFFF", 10, " clc", 10, " adc #$0001", 10, " sta $40", 10, " lda $42", 10, " eor #$FFFF", 10, " adc #$0000", 10, " sta $42", 10
        .byte  " d32s2:  jsr _udivmod32", 10, " sta $48", 10, " stx $4A", 10, " lda $5C", 10, " and #$0003", 10, " cmp #$0001", 10, " beq d32qn", 10, " cmp #$0002", 10, " beq d32qn", 10, " bra d32qok", 10, " d32qn:  lda $48", 10, " ldx $4A", 10, " jsr _neg32", 10, " sta $48", 10, " stx $4A", 10
        .byte  " d32qok: lda $5C", 10, " and #$0001", 10, " beq d32rok", 10, " lda $50", 10, " ldx $52", 10, " jsr _neg32", 10, " sta $50", 10, " stx $52", 10, " d32rok: lda $48", 10, " ldx $4A", 10, " rts", 10, "_cmp32s:", 10, " lda $44", 10, " sec", 10, " sbc $40", 10, " sta $48", 10, " lda $46", 10, " sbc $42"
        .byte  10, " sta $4A", 10, " lda $4A", 10, " ora $48", 10, " beq c32s_eq", 10, " lda $4A", 10, " bmi c32s_lt", 10, " lda #$0002", 10, " rts", 10, " c32s_eq: lda #$0000", 10, " rts", 10, " c32s_lt: lda #$0001", 10, " rts", 10, "_cmp32u:", 10, " lda $44", 10, " sec", 10, " sbc $40", 10, " sta $48", 10
        .byte  " lda $46", 10, " sbc $42", 10, " sta $4A", 10, " bcc c32u_lt", 10, " lda $4A", 10, " ora $48", 10, " beq c32u_eq", 10, " lda #$0002", 10, " rts", 10, " c32u_eq: lda #$0000", 10, " rts", 10, " c32u_lt: lda #$0001", 10, " rts", 10, "_shl32:", 10, " lda $40", 10, " and #$001F", 10, " tay", 10
        .byte  " beq sh32_d", 10, " sh32_l: asl $44", 10, " rol $46", 10, " dey", 10, " bne sh32_l", 10, " sh32_d: lda $44", 10, " ldx $46", 10, " rts", 10, "_shr32:", 10, " lda $40", 10, " and #$001F", 10, " tay", 10, " beq sr32_d", 10, " sr32_l: lsr $46", 10, " ror $44", 10, " dey", 10, " bne sr32_l", 10
        .byte  " sr32_d: lda $44", 10, " ldx $46", 10, " rts", 10
hlp_text32_len = *-hlp_text32

ed_divs: .word 10000, 1000, 100, 10, 1

msg_pre:    .byte "cc816: line "
msg_pre_len = *-msg_pre
msg_sep:    .byte ": "
msg_sep_len = *-msg_sep
msg_indent: .byte "  "
msg_indent_len = *-msg_indent
msg_crlf:   .byte 13, 10
msg_crlf_len = *-msg_crlf
msg_syntax: .byte "syntax error", 13, 10
msg_syntax_len = *-msg_syntax
msg_div0:   .byte "division by zero", 13, 10
msg_div0_len = *-msg_div0
msg_io:     .byte "cc816: I/O error", 13, 10
msg_io_len = *-msg_io
msg_far:    .byte "cc816: far heap error", 13, 10
msg_far_len = *-msg_far
msg_source: .byte "declaration exceeds source buffer", 13, 10
msg_source_len = *-msg_source
