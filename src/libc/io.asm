; libc/io.asm - Phase 3 step 5: file-descriptor syscall wrappers (65816).
; ABI: args in A/X/Y exactly as the COP expects; buffers are DBR-off
; (caller image bank), paths are DBR-off strings (open copies to bank 0).
; Returns: COP result in A, carry = error.
;   open:  A = flags, X = path (DBR-off) -> A = fd
;   close: A = fd
;   read:  A = fd, X = buf, Y = len    -> A = bytes read
;   write: A = fd, X = buf, Y = len    -> A = bytes written

IO_OPEN  = 60
IO_CLOSE = 62
IO_READ  = 64
IO_WRITE = 66

        .segment "CODE"


; open: A=flags, X=path DBR-off. Copies the path into DP page $48 (bank 0)
; because the kernel reads OPEN paths as bank-0 absolute (see ar.asm).
open:
        pha                     ; flags
        stx $2a                 ; path DBR-off into DP temp
        tdc
        clc
        adc #$48
        sta $2c                 ; dst 24-bit pointer = bank 0 : DP+$48
        tdc
        xba
        and #$00FF
        sta $2d
        stz $2e
        ldy #0
o_cp:
        lda ($2a),y             ; (dp),Y: 16-bit load from image bank (DBR)
        and #$00FF              ; low byte = path char (NUL ends the string)
        beq o_cd
        sta [$2c],y             ; [dp],Y long-indirect: writes the bank-0 DP page
        iny
        bra o_cp
o_cd:
        lda #0
        sta [$2c],y
        tdc
        clc
        adc #$48
        tax                     ; X = bank-0 absolute of DP$48
        pla                     ; flags
        cop #IO_OPEN            ; A=flags, X=bank-0 path -> A=fd, C=err
        rts

close:
        cop #IO_CLOSE
        rts

read:
        cop #IO_READ
        rts

write:
        cop #IO_WRITE
        rts
