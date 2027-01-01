; cc816 pathname calls; kernel path pointers address bank zero.
        .setcpu "65816"
        .p816
        .smart on
        .segment "CODE"
        .include "syscalls.inc"
        .include "farcalls.inc"
        FFAR
        .global __sopen, __sopenf, __schdir, __sunlink, __smkdir, __srmdir, __sspawn, __sspawnv

__sopen:
        lda #1
        sta $06
        lda SA3,s
        bra path_open
__sopenf:
        lda SA3,s
        sta $06
        lda SA5,s
path_open:
        sta $04
        tsc
        sec
        sbc #128
        tcs
        lda $04
        jsr path_copy
        bcs path_error
        tsc
        inc a
        tax
        lda $06
        cop #IO_OPEN
        bcs path_error
        bra path_return

__schdir:
        lda #76
        sta $06
        lda SA3,s
        bra path_modify
__sunlink:
        lda #4
        sta $06
        lda SA3,s
        bra path_modify
__smkdir:
        lda #5
        sta $06
        lda SA3,s
        bra path_modify
__srmdir:
        lda #6
        sta $06
        lda SA3,s
        bra path_modify
__sspawn:
        lda #0
        sta $06
        lda SA3,s
path_modify:
        sta $04
        tsc
        sec
        sbc #128
        tcs
        lda $04
        jsr path_copy
        bcs path_error
        tsc
        inc a
        tax
        lda $06
        beq path_spawn
        cmp #76
        bne path_ctl
        cop #IO_CHDIR
        bcs path_error
        lda #0
        bra path_return
path_spawn:
        txa
        ldx #0
        ldy #0
        cop #PROC_NEW
        bcs path_error
        bra path_return
path_ctl:
        tay
        stx $02
        lda #1
        cop #IO_CTL
        bcs path_error
        lda #0
        bra path_return

path_error:
        lda #$ffff
path_return:
        tax
        tsc
        clc
        adc #128
        tcs
        txa
        FRET

; A = image-bank source, stack contains a 128-byte bank-zero destination.
path_copy:
        tay
        tsc
        clc
        adc #3
        tax
        lda #128
        sta $08
path_loop:
        sep #$20
        lda $0000,y
        sta a:$0000,x
        cmp #0
        rep #$30
        beq path_done
        inx
        iny
        dec $08
        bne path_loop
        sep #$20
        lda #36
        sta $00
        rep #$30
        sec
        rts
path_done:
        clc
        rts

; Spawn with up to 16 arguments and 112 bytes of argument strings.
; The kernel expects a DP-relative table and strings, so save and restore
; the caller's cwd/argv area while the synchronous PROC_NEW runs.
__sspawnv:
        lda SA3,s
        cmp #17
        bcc spawn_valid
        sep #$20
        lda #22
        sta $00
        rep #$30
        lda #$ffff
        FRET
spawn_valid:
        sta $1c
        lda SA5,s
        sta $1a
        lda SA7,s
        sta $18
        tsc
        sec
        sbc #272
        tcs
        jsr spawn_backup_ptr
        ldx #0
        ldy #0
spawn_save:
        sep #$20
        lda $70,x
        sta [$02],y
        rep #$30
        inx
        iny
        cpy #144
        bne spawn_save
        lda $18
        jsr path_copy
        bcs spawn_fail
        lda #0
        sta $1e
        lda #$70
        sta $20
spawn_arg:
        lda $1e
        cmp $1c
        bcs spawn_call
        asl a
        clc
        adc $1a
        tax
        lda d:$0000,x
        tay
        lda $1e
        asl a
        clc
        adc #$e0
        tax
        lda $20
        sta $00,x
        tax
spawn_char:
        cpx #$e0
        bcs spawn_toolong
        sep #$20
        lda $0000,y
        sta $00,x
        cmp #0
        rep #$30
        beq spawn_string_done
        inx
        iny
        bra spawn_char
spawn_string_done:
        inx
        stx $20
        inc $1e
        bra spawn_arg
spawn_call:
        tsc
        inc a
        ldx #$e0
        ldy $1c
        cop #PROC_NEW
        bcs spawn_fail
        sta $16
        bra spawn_restore
spawn_toolong:
        sep #$20
        lda #36
        sta $00
        rep #$30
spawn_fail:
        lda #$ffff
        sta $16
spawn_restore:
        jsr spawn_backup_ptr
        ldx #0
        ldy #0
spawn_load:
        sep #$20
        lda [$02],y
        sta $70,x
        rep #$30
        inx
        iny
        cpy #144
        bne spawn_load
        lda $16
        tax
        tsc
        clc
        adc #272
        tcs
        txa
        FRET
spawn_backup_ptr:
        tsc
        clc
        adc #131
        sta $02
        sep #$20
        stz $04
        rep #$30
        rts
