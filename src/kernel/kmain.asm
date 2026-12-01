; CP/Mensch Phase 1 kernel core (canvas §10/§13/§15/§18) — host-built with
; cc65 ca65/ld65 (tools/host/build.sh) into a flat flash-page-0 image.
; Scope of this increment: boot -> uart0_init -> banner -> scheduler with
; tick preemption + COP dispatch + PROC_GETPID/YIELD/EXIT/WAIT + MEM_INFO.
; IPC, OFT/fd layer, CH376 block driver and hd6fs follow in later sessions.
        .setcpu "65816"
        .p816
        .smart  on

        .include "w65c265s.inc"
        .include "ch376.inc"

; ---- layout (canvas §10 bank-0 allocation) ----
KDP       = $0200               ; kernel direct page
PCB_POOL  = $0300               ; 32 x 48 B
DP_POOL   = $2000               ; 32 x 256 B
STK_POOL  = $4000               ; 32 x $200
SCHEDLOG  = $0C00               ; 256 B dispatch log (test-visible)
CNT       = $0E00               ; 32 B per-slot dispatch counters
LOGMAX    = 200

; PCB offsets (canvas §10)
P_STATE = $00
P_PID   = $01
P_PPID  = $03
P_DP    = $05
P_DBR   = $07
P_PBR   = $08
P_SP    = $09
P_WCHAN = $0B
P_EXIT  = $0D
P_QUAN  = $0F
P_NEXT  = $11
P_CWD   = $20
PCB_SZ  = $30

S_NEW = 0
S_READY = 1
S_RUN = 2
S_WAIT = 3
S_DEAD = 4

QUANTUM_TICKS = 5               ; canvas §10: 50 ms per rotation @100 Hz

; errno (canvas §16: classic 16-bit numbers)
ENOENT = 2
ECHILD = 10
EAGAIN = 11
ENOMEM = 12
EINVAL = 22
ENOSYS = 38

ERRNO_DP = $1E                  ; errno cell in the caller's DP (canvas §15)

; ---- kernel DP cells (offsets within KDP=$0200; all 16-bit cells so no
; ---- 16-bit access ever straddles a neighbour; empty queue = $FFFF)
K_CUR      = $00
K_SAVEDP   = $02
K_NEXT_PID = $04
K_TICKS    = $06
K_LOGIX    = $08
K_TMP      = $0A
K_RQ_HEAD  = $0C
K_RQ_TAIL  = $0E
K_SLOTS    = $10
K_SLOT     = $12
KSIG       = $14
K_TMP2     = $17

        .segment "CODE"

; ================= reset / k_main =================
k_reset:
        sei
        clc
        xce                     ; native mode
        rep #$30
        lda #$01FF
        tcs                     ; kernel stack at internal RAM top
        lda #KDP
        tcd
        jsr uart0_init
        jsr print_banner
        jsr sched_init
        jsr spawn_idle
        ldx #1
        lda #task1
        jsr spawn_task
        ldx #2
        lda #task2
        jsr spawn_task
        lda #QUANTUM_TICKS
        sta PCB_POOL+P_QUAN     ; slot 0 = RUN
        stz K_CUR
        cli                     ; tick IRQ live from here
        jmp switch_out          ; enter the scheduler as slot 0

; ================= scheduler =================
sched_init:
        lda #0
        ldx #0
si_clr: sta a:PCB_POOL,x
        inx
        cpx #32*PCB_SZ
        bne si_clr
        stz K_CUR
        lda #1
        sta K_NEXT_PID
        stz K_NEXT_PID+1
        stz K_TICKS
        stz K_TICKS+1
        stz K_LOGIX
        stz K_LOGIX+1
        lda #$FFFF
        sta K_RQ_HEAD
        sta K_RQ_TAIL
        stz K_SLOTS
        rts

; frame_build: K_SLOT = slot, A = entry. Builds the 11-byte frame at
; stack top-11: [DBR][X:2][Y:2][A:2][P][PCL][PCH][PBR], sets PCB sp/dp/dbr/pbr.
frame_build:
        pha
        lda K_SLOT
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; slot * $200
        clc
        adc #STK_POOL+$200-11   ; full 16-bit add
        sta K_TMP               ; 16-bit store covers K_TMP+1 too
        ldy #0
        lda #0
fb_z:   sta (K_TMP),y           ; DBR,X,Y,A = 0
        iny
        cpy #7
        bne fb_z
        sta (K_TMP),y           ; +7 = P = $00 (native, 16-bit A/X, I=0)
        iny
        pla
        sta (K_TMP),y           ; +8 = PCL
        iny
        xba
        sta (K_TMP),y           ; +9 = PCH
        iny
        lda #0
        sta (K_TMP),y           ; +10 = PBR = 0
        jsr slot_off
        lda K_TMP
        sec
        sbc #1                  ; SP points one below the lowest frame byte
        sta a:PCB_POOL+P_SP,x
        lda K_TMP+1
        sbc #0
        sta a:PCB_POOL+P_SP+1,x
        lda K_SLOT
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; slot * $100
        clc
        adc #DP_POOL
        sta a:PCB_POOL+P_DP,x   ; 16-bit store covers +1
        sep #$20
        stz a:PCB_POOL+P_DBR,x
        stz a:PCB_POOL+P_PBR,x
        rep #$30
        rts

; slot_off: K_SLOT -> X = K_SLOT * PCB_SZ (PCB accesses are byte offsets;
; queue links and K_CUR hold offsets, not raw slot numbers)
slot_off:
        lda K_SLOT
        asl a
        asl a
        asl a
        asl a
        asl a                   ; slot * $20
        sta K_TMP2
        lda K_SLOT
        asl a
        asl a
        asl a
        asl a                   ; slot * $10
        clc
        adc K_TMP2              ; slot * $30
        tax
        rts

; spawn_task: X = slot, A = entry. READY, linked at queue tail.
spawn_task:
        stx K_SLOT
        jsr frame_build
        jsr slot_off
        lda K_NEXT_PID
        sta a:PCB_POOL+P_PID,x
        inc K_NEXT_PID
        bne sp_noinc
        inc K_NEXT_PID+1
sp_noinc:
        stz a:PCB_POOL+P_PPID,x
        sep #$20
        sep #$20
        lda #S_READY
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        rep #$30
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,x
        inc K_SLOTS
        jsr rq_link_tail
        rts

spawn_idle:
        stz K_SLOT
        lda #idle_loop
        jsr frame_build
        ldx #0
        sep #$20
        lda #S_RUN
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        lda K_NEXT_PID
        sta a:PCB_POOL+P_PID,x   ; init slot takes pid 1
        inc K_NEXT_PID
        rts

; ================= context switch =================
; save_ctx: A/X/Y already pushed on the task stack (16-bit), D = task DP.
save_ctx:                       ; A/X/Y/DBR already pushed on the task stack
        tdc
        sta a:KDP+K_SAVEDP      ; absolute: D is still the task DP here
        lda #KDP
        tcd
        ldx K_CUR
        lda a:KDP+K_SAVEDP
        sta a:PCB_POOL+P_DP,x
        sep #$20
        lda 2,s                 ; DBR (frame: ret(2),DBR,X,Y,A,P,PC,PBR)
        sta a:PCB_POOL+P_DBR,x
        lda 12,s                ; PBR
        sta a:PCB_POOL+P_PBR,x
        rep #$30
        rts

; switch_out: dispatch the task in K_CUR via its saved frame.
switch_out:
        ldx K_CUR
        lda a:PCB_POOL+P_SP,x
        tcs
        plb                     ; DBR
        lda a:PCB_POOL+P_DP,x
        tcd
        plx
        ply
        pla
        rti

; rq_link_tail: X = slot
rq_link_tail:
        lda K_RQ_TAIL
        cmp #$FFFF
        bne lt_has
        stx K_RQ_HEAD
        bra lt_done
lt_has: tay
        txa
        sta a:PCB_POOL+P_NEXT,y
lt_done:
        stx K_RQ_TAIL
        lda K_RQ_HEAD
        sta a:PCB_POOL+P_NEXT,x
        rts

; rq_rotate: CUR -> READY at tail, then pick head.
rq_rotate:
        ldx K_CUR
        sep #$20
        sep #$20
        lda #S_READY
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        rep #$30
        jsr rq_link_tail
        ; fall through
; rq_pick: queue head -> RUN, K_CUR = head. Empty queue: keep CUR.
rq_pick:
        lda K_RQ_HEAD
        cmp #$FFFF
        beq rp_keep
        tax
        lda a:PCB_POOL+P_NEXT,x
        sta K_RQ_HEAD
        cpx K_RQ_HEAD
        bne rp_set
        lda #$FFFF              ; was the only entry
        sta K_RQ_HEAD
        sta K_RQ_TAIL
rp_set: stx K_CUR
        sep #$20
        sep #$20
        lda #S_RUN
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        rep #$30
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,x
rp_keep: rts

; ================= IRQ (canvas §18 poll chain; Phase 1: tick only) =====
k_irq:
        rep #$30
        pha
        phy
        phx
        phb
        jsr save_ctx
        tsc                     ; inline: JSR ret addr already popped
        ldx K_CUR
        sta a:PCB_POOL+P_SP,x
        inc K_TICKS
        bne irq_tk
        inc K_TICKS+1
irq_tk: dec a:PCB_POOL+P_QUAN,x
        bne irq_out
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,x
        jsr rq_rotate
irq_out:
        jmp switch_out

; ================= COP dispatch (canvas §15) =================
k_cop:
        rep #$30                ; first stack-modifying instruction
        sei
        pha
        phy
        phx
        sep #$20
        lda 10,s                ; frame PBR (X,Y,A pushed: P=7, PC=8..9, PBR=10)
        sta KSIG+2
        rep #$30
        lda 8,s                 ; return PC (16-bit)
        dec a
        sta KSIG
        sep #$20
        lda [KSIG]              ; signature byte at PBR:(retPC-1), 8-bit
        tax                     ; zero-extends into 16-bit X (canvas §15 VERIFY)
        lsr a                   ; C = 1 for odd signatures
        bcc cop_dispatch
        jmp kop_enosys          ; odd signature -> ENOSYS (parity rule)
cop_dispatch:
        rep #$30
        jsr (KJTAB,x)
        bra kop_exit
kop_enosys:
        lda #ENOSYS
        sec
kop_exit:
        bcc ke_ok
        sta ERRNO_DP            ; D = caller DP here; C=1 => errno != 0 (§16)
ke_ok:  plx
        ply
        pla
        rti

KJTAB:  .word k_new, k_wait, k_exit, k_yield        ; 0,2,4,6
        .word k_sleep, k_rfork, k_getpid, kop_enosys ; 8,10,12,14
        .word kop_enosys, kop_enosys                 ; 16,18
        .word k_rendz, k_note, kop_enosys, kop_enosys ; 20,22,24,26
        .word kop_enosys, kop_enosys, kop_enosys, kop_enosys, kop_enosys, kop_enosys ; 28-38
        .word k_sbrk, k_shrink, k_meminfo, kop_enosys ; 40,42,44,46
        .word kop_enosys, kop_enosys, kop_enosys, kop_enosys, kop_enosys, kop_enosys ; 48-58
        .word kop_enosys, kop_enosys, kop_enosys, kop_enosys, kop_enosys, kop_enosys ; 60-70
        .word kop_enosys, kop_enosys, kop_enosys, kop_enosys, kop_enosys, kop_enosys ; 72-82
        .word kop_enosys, kop_enosys                 ; 84,86

; ---- PROC handlers ----
k_getpid:                       ; sig 12: A = pid, Y = ppid
        ldx K_CUR
        lda a:PCB_POOL+P_PID,x
        ldy a:PCB_POOL+P_PPID,x
        clc
        rts

k_yield:                        ; sig 6: rotate now, fresh quantum
        pla                     ; drop the KJTAB dispatch ret (2 B = one 16-bit pull)
        phb
        jsr save_ctx
        tsc
        ldx K_CUR
        sta a:PCB_POOL+P_SP,x
        ldx K_CUR
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,x
        jsr rq_rotate
        jmp switch_out

k_exit:                         ; sig 4: A = status; never returns
        pla
        phb
        jsr save_ctx
        tsc
        ldx K_CUR
        sta a:PCB_POOL+P_SP,x
        ldx K_CUR
        lda 5,s                 ; saved A = exit status
        sta a:PCB_POOL+P_EXIT,x
        sep #$20
        sep #$20
        lda #S_DEAD
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        rep #$30
        dec K_SLOTS
        jsr rq_pick             ; dead task is not re-linked
        jmp switch_out

k_wait:                         ; sig 2: no children in this increment
        lda #ECHILD
        sec
        rts

; stubs until the fs/IPC phases land
k_new:    lda #ENOSYS
          sec
          rts
k_sleep:  lda #ENOSYS
          sec
          rts
k_rfork:  lda #ENOSYS
          sec
          rts
k_rendz:  lda #ENOSYS
          sec
          rts
k_note:   lda #ENOSYS
          sec
          rts
k_sbrk:   lda #ENOSYS
          sec
          rts
k_shrink: lda #ENOSYS
          sec
          rts

k_meminfo:                      ; sig 44: X = buffer (DBR-relative)
        stx K_TMP
        ldy #0
        lda K_SLOTS
        sta (K_TMP),y
        iny
        lda #32
        sec
        sbc K_SLOTS
        sta (K_TMP),y
        iny
        lda K_NEXT_PID
        sta (K_TMP),y
        iny
        lda K_NEXT_PID+1
        sta (K_TMP),y
        iny
        lda K_TICKS
        sta (K_TMP),y
        iny
        lda K_TICKS+1
        sta (K_TMP),y
        clc
        rts

; ================= demo tasks =================
idle_loop:
        ldx #0
        jsr log_slot
        bra idle_loop

task1:  ldx #1
        bra demo
task2:  ldx #2
demo:   jsr log_slot
        lda CNT,x
        inc a
        sta CNT,x
        cop #$06                ; PROC_YIELD
        bra demo

log_slot:                       ; X = slot: append to SCHEDLOG
        lda a:KDP+K_LOGIX       ; absolute: task DP is not the kernel DP
        cmp #LOGMAX
        bcs ls_done
        tay
        txa
        sta SCHEDLOG,y
        inc a:KDP+K_LOGIX
ls_done: rts

; ================= uart0 + banner (Phase 0 path, colored §11) =========
uart0_init:
        rep #$30
        lda #CSR_9600_8N1
        sta a:U0_CSR
        lda #0
        sta a:U0_IER
        rts

putc:                           ; A = byte, 16-bit context; polled TX
        pha
pc_w:   lda a:U0_STS
        and #$0080              ; STS_TX_EMPTY (bit 7 of low byte)
        beq pc_w
        pla
        sta a:U0_TXD
        rts

print_banner:
        ldx #0
pb_l:   lda banner,x
        and #$00FF
        beq pb_done
        jsr putc
        inx
        bra pb_l
pb_done:
        rts

banner:
        .byte $1b,"[33m"
        .byte "  _____   ____        /   __  __   _____    _   _     ____    _____   _   _\r\n"
        .byte $1b,"[33m"
        .byte " / ____| |  _ \\      /   |  \\/  | |  ___|  | \\ | |   / ___|  / ____| | | | |\r\n"
        .byte $1b,"[1;33m"
        .byte " | |     | |_) |    /    | |\\/| | | |_     |  \\| |   \\___ \\  | |     | |_| |\r\n"
        .byte $1b,"[33;43m"
        .byte " | |___  |  __/    /     | |  | | | |___   | |\\  |    ___) | | |___  |  _  |\r\n"
        .byte $1b,"[33;43m"
        .byte " \\_____| |_|     /       |_|  |_| |_____|  |_| \\_|   |____/  \\_____| |_| |_|\r\n"
        .byte $1b,"[0m"
        .byte "    CP/MENSCH REV A -- MICROCOMPUTER DISK OPERATING SYSTEM\r\n"
        .byte "    65816 @ 3.6864 MHZ   1 MB RAM   64 TASKS   100 HZ TICK\r\n"
        .byte "    SD: MOUNTED (hd6fs v3)\r\n"
        .byte $1b,"[33m/>"
        .byte 0

halt:   bra halt

; ================= vectors (flash page 0, canvas §15/§26b) =============
        .segment "VECTORS"
        .word $0000, $0000     ; $FFE0/$FFE2 reserved
        .word k_cop             ; $FFE4 COP
        .word halt              ; $FFE6 BRK
        .word halt              ; $FFE8 ABORT
        .word halt              ; $FFEA NMI
        .word $0000             ; $FFEC reserved
        .word k_irq             ; $FFEE IRQ
        .word $0000, $0000, $0000, $0000, $0000, $0000  ; $FFF0-$FFFB
        .word k_reset           ; $FFFC RESET
        .word $0000             ; $FFFE
