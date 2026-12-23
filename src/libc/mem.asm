; libc/mem.asm - Phase 3 step 5: MEM syscalls + malloc/free over the task
; heap (canvas 10e reference implementation, adapted: heap bank == image
; bank, so pointers are plain DBR-offs and no DBR swap is needed).
; DP temps: $20 HEAPB, $22 HEAPTOP, $24 FREEL, $26 NEED, $28 PREV,
;           $2a BLK, $2c NXTMP, $2e REMSZ, $30 KEEP.
; Block header (4 B, even addresses): +0 u16 size (incl. header),
; +2 u16 next ($0000 = list end).

        .segment "CODE"

; sbrk: A = bytes (0 = query) -> Y = old top lo, C=1 ENOMEM.
; Query also leaves DP$02 = top lo, DP$04 = top>>16 (heap bank).
sbrk:
        cop #44                 ; MEM_SBRKB
        rts

; malloc_init: HEAPB from DBR, HEAPTOP from MEM_SBRKB(0), FREEL = 0.
malloc_init:
        lda #0
        cop #44                 ; MEM_SBRKB
        bcs mi_e
        stz $20                 ; HEAPB high/low clear
        sep #$20
        phb                     ; capture live DBR = image bank
        pla
        sta $20                 ; HEAPB = DBR
        rep #$30
        lda $02                 ; DP T0 = heap top lo
        sta $22                 ; HEAPTOP
        lda #0
        sta $24                 ; FREEL = 0 (empty list)
        clc
mi_e:
        rts

; malloc: A = payload bytes -> A = payload ptr (block+4), C=1 ENOMEM
malloc:
        phx
        phy
        inc a
        and #$fffe              ; even payload size
        cmp #8
        bcs m_sz
        lda #8                  ; minimum payload
m_sz:
        clc
        adc #4
        sta $26                 ; NEED = payload + header
        lda #0
        sta $28                 ; PREV = 0 (head sentinel)
        lda $24
        tax                     ; X = first free candidate
m_scan:
        bne m_sc2
        jmp m_grow              ; list exhausted -> sbrk (far)
m_sc2:
        lda $0000,x             ; candidate size
        cmp $26
        bcc m_next              ; too small -> advance
        sec
        sbc $26
        sta $2e                 ; REMSZ = cand - NEED
        cmp #8
        bcs m_split             ; split if remainder >= 8
        bra m_take              ; else absorb slack, take whole
m_next:
        stx $28
        lda $0002,x
        tax
        bra m_scan
m_take:
        stx $30                 ; KEEP = block being taken
        lda $0002,x
        sta $2c                 ; NXTMP = its next
        ldx $28
        beq m_t0
        lda $2c
        sta $0002,x             ; prev.next = taken.next
        bra m_t1
m_t0:
        lda $2c
        sta $24                 ; FREEL = taken.next
m_t1:
        ldx $30
        txa
        clc
        adc #4
        jmp m_done
m_split:
        txa
        clc
        adc $26
        sta $2a                 ; NEWK = cand + NEED (tail block)
        lda $0002,x
        sta $2c                 ; NXTMP = cand.next
        lda $2e
        ldx $2a
        sta $0000,x             ; tail.size = REMSZ
        lda $2c
        sta $0002,x             ; tail.next = NXTMP
        ldx $28
        beq m_s0
        lda $2a
        sta $0002,x             ; prev.next = tail
        bra m_s1
m_s0:
        lda $2a
        sta $24                 ; FREEL = tail
m_s1:
        ldx $2a
        txa
        sec
        sbc $26
        tax                     ; X = cand again
        lda $26
        sta $0000,x             ; cand.size = NEED
        txa
        clc
        adc #4
        jmp m_done
m_grow:
        lda $26
        phx
        phy
        cop #44                 ; MEM_SBRKB          ; A = NEED -> Y = old break
        tya
        sta $32                 ; capture returned base before register restore
        ply
        plx
        bcs m_err
        lda $32
        tax                     ; X = new block at old top
        lda $26
        sta $0000,x             ; block.size = NEED
        lda #0
        sta $0002,x             ; block.next = 0
        txa
        clc
        adc $26
        sta $22                 ; HEAPTOP += NEED
        txa
        clc
        adc #4
        jmp m_done
m_err:
        lda #0
        sec
m_done:
        ply
        plx
        rts

; free: A = payload ptr (as returned by malloc). Pushes at the free-list
; head, coalesces with the physically adjacent next block, and shrinks the
; heap when the head reaches HEAPTOP.
free:
        sec
        sbc #4
        tax                     ; X = block
        stx $2a
        lda $0000,x
        sta $2e                 ; size
        lda $24
        sta $0002,x             ; block.next = old FREEL
        stx $24                 ; FREEL = block
        txa
        clc
        adc $2e
        cmp $0002,x             ; block+size == next ?
        bne f_nc
        ldy $0002,x
        lda $0000,y             ; next.size
        clc
        adc $2e
        sta $2e                 ; size += next.size
        lda $0002,y
        sta $0002,x             ; block.next = next.next
        lda $2e
        sta $0000,x             ; block.size = merged
f_nc:
        ; shrink if the head block reaches the heap top
        ldx $24
        beq f_d
        lda $0000,x
        sta $2c                 ; head size
        clc
        adc $24
        cmp $22                 ; FREEL + FREEL.size == HEAPTOP ?
        bne f_d
        lda $2c
        cop #46                 ; MEM_SHRINKB: clamp at P_IMGEND
        lda $22
        sec
        sbc $2c
        sta $22                 ; HEAPTOP -= size
        lda #0
        sta $24                 ; FREEL = 0
        clc
f_d:
        rts
