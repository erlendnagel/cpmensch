; CP/Mensch Phase 1 kernel core (canvas 10/10d/10e/10f/10g/10h/10i/13/15/16/17/18)
; host-built with cc65 ca65/ld65 (tools/host/build.sh) into flat flash page 0.
; Phase 1 complete: scheduler/tick 100 Hz + sleep delta list, COP dispatch with
; parity ENOSYS, PROC 0-12 (NEW o65 loader /bin, WAIT, EXIT, YIELD, SLEEP,
; RFORK, GETPID), IPC RENDZ/NOTE, MEM bitmap regions (SBRK/SHRINK/INFO),
; OFT + fd layer + IO 60-78, UART0 con, CH376 block driver + request queue +
; write-through LRU block cache, hd6fs v3 (mount/lookup/create/read/write/
; unlink/mkdir/rmdir/readdir), pipes, /dev/con /dev/nul /dev/sd0.
        .setcpu "65816"
        .p816
        .smart  on
        .macpack longbranch

        .include "w65c265s.inc"
        .include "ch376.inc"
        .include "syscalls.inc"

; The emulator models 0xA3/0x83 as direct sr,S (no ,Y), and this code uses
; "N,s" as absolute stack offsets everywhere. lds/sts keep Y=0 at the site so
; the access is also correct on real 65816 (sr,S),Y hardware. Y is NOT
; restored; every expansion site must not need Y afterwards.
        .macro lds n
        ldy #0
        lda n,s
        .endmacro
        .macro sts n
        ldy #0
        sta n,s
        .endmacro

; ---- layout (canvas 10 bank-0 allocation + kernel data window) ----
KDP       = $0200               ; kernel direct page
PCB_POOL  = $0300               ; 32 x 48 B
OFT_POOL  = $0900               ; 64 x 12 B
SCHEDLOG  = $0C00               ; 256 B dispatch log (test-visible)
CNT       = $0E00               ; 32 B per-slot dispatch counters
MEMBIT    = $1000               ; task-region bitmap, 1008 bits (1 KB granularity)
SBUF      = $1080               ; mounted superblock copy, 64 B
SDQ       = $1100               ; SD request queue, 8 entries x 8 B
PIPETAB   = $1400               ; 4 pipes x 4 B (head/tail into PIPERINGS)
PATHBUF   = $1700               ; 128 B kernel path buffer
NAMEBUF   = $1890               ; 32 B saved name (fs_lookup_path clobbers COMPBUF, D43);
                                ; moved from $1840 in Phase 4.2 so the loader staging
                                ; read (STAGE, 144 B) cannot clobber it
STAGE     = $1800               ; 144 B loader staging (was 64 B; Phase 4.2 reads the
                                ; full header+TLV so bank maps up to 16 entries fit)
INOBUF    = $1900               ; 64 B inode buffer
ZEROBUF   = $1A00               ; 512 B zeros (MVN source)
CONRING   = $1C00               ; 64 B console RX ring
SDSCRATCH = $7000               ; 512 B scratch for raw /dev/sd0 xfers (must not
                                ; alias CACHE_DAT: entry 0 holds live cache data)
CACHE_HDR = $1E00               ; 8 x 8 B cache headers (lba u32, valid, dirty, lru)
CACHE_DAT = $3000               ; 8 x 512 B cache data
KSCRATCH_POOL = $6000           ; 32 x $80 B per-task kernel scratch pages
PIPERINGS = $7200               ; 4 x 256 B pipe rings
LOGMAX    = 200

; Bank 0 is fully packed through $7FFF. Do not casually allocate the remaining
; fragments: stack/pool growth requires moving bulk buffers to a far kernel
; bank with absolute-long addressing (documented in the ledger).

; PCB offsets (canvas 10)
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
P_RBASE = $22                   ; region base, in 1 KB blocks
P_RLEN  = $24                   ; region length, in 1 KB blocks
P_NBREAK= $1C                   ; libc near break (2 bytes)
P_IMGEND= $1E                   ; libc image end (2 bytes)
P_RESERVED= $1B                 ; unused PCB byte
P_WDELTA= $26                   ; sleep wake tick / rendz tag
P_WARG  = $28                   ; blocked IO buffer (DBR-off)
P_WLEN  = $2A                   ; blocked IO length
P_RLINK = $2C                   ; rendz list link (slot offset)
; Far-heap descriptor (24-bit, D205): base = P_FBASE << 16 | offset16,
; length = P_FLEN * 64 KiB. Bank+offset/length form (never a bit-15
; tagged pointer), so the descriptor survives the Phase 4 JSL/far-pointer
; migration unchanged. Allocation = MEM_SBRK, teardown = exit_sweep.
P_FBASE = $2E                   ; far heap base bank = descriptor bits 16-23
P_FLEN  = $2F                   ; far heap length in 64 KiB banks (byte)
P_RESUME= $13                   ; k_block_at resume label + saved user PC/PBR
                                ; ($15-$17) + saved caller DP ($18-$19) + saved
                                ; caller DBR ($1A); the shared K_TMP3 cell got
                                ; clobbered by the next blocker, K_CDP/K_CDBR by
                                ; the next COP (ledger D53)
PCB_SZ  = $30

S_NEW = 0
S_READY = 1
S_RUN = 2
S_WAIT = 3
S_DEAD = 4

; OFT entry (canvas 10)
O_REF  = $00
O_TYPE = $01
O_MODE = $02
O_POS  = $03                    ; u32
O_INO  = $07                    ; u16
O_FLAGS= $09
O_LINK = $0A
OFT_SZ = $0C
T_FILE = 1
T_DIR  = 2
T_DEV  = 3
T_PIPE = 4

QUANTUM_TICKS = 5               ; canvas 10: 50 ms per rotation @100 Hz

; errno (canvas 16)
EPERM=1
ENOENT=2
ESRCH=3
EIO=5
E2BIG=7
ENOEXEC=8
EBADF=9
ECHILD=10
EAGAIN=11
ENOMEM=12
EACCES=13
EEXIST=17
ENOTDIR=20
EISDIR=21
EINVAL=22
ENFILE=23
EMFILE=24
ENOSPC=28
ESPIPE=29
EPIPE=32
ENAMETOOLONG=36
ENOTEMPTY=39
ENOSYS=40

ERRNO_DP = $00                  ; errno cell in the caller's DP (canvas 17)
FDTBL    = $40                  ; fd table in the task DP (canvas 17)

; wchan values
WCHAN_SD    = $0001
WCHAN_SLEEP = $0002
WCHAN_WAIT  = $0003
WCHAN_CON   = $0004
WCHAN_PIPE_RD = $4000           ; | pipe id
WCHAN_PIPE_WR = $6000           ; | pipe id
WCHAN_RENDZ   = $8000           ; | tag
WCHAN_SDQ     = $0008           ; SD queue full

; open flags
O_RDONLY=$0001
O_WRONLY=$0002
O_RDWR=$0004
O_CREAT=$0100
O_TRUNC=$0200
O_APPEND=$0400
O_NONBLOCK=$0800

; ---- kernel DP cells (offsets within KDP=$0200; 16-bit cells) ----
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
JTVEC      = $07F0               ; bank-0 scratch: COP dispatch vector (jmp (abs) is absolute-only)
K_TMP2     = $17
K_TMP3     = $19
K_TMP4     = $1B
K_TMP5     = $F0                 ; 16-bit cell ($F0-$F1 free); was $1D whose high byte $1E
                                ; is K_CDBR, so 16-bit reads picked up the caller DBR bank
                                ; and child PCB fields were written to wrong offsets (D70)
K_CDBR     = $1E                 ; caller DBR saved by k_cop (handlers run with DBR=0)
K_ATMP     = $1F                 ; arg A saved by k_cop (dp, D = caller DP)
K_BM_SLOT  = $21                ; u32
K_BM_DP    = $25                ; u32
K_BM_OFT   = $29                ; u64
K_SDQ_HEAD = $31
K_SDQ_TAIL = $33
K_SDQ_BUSY = $35
K_SLEEP_HEAD = $37
K_RENDZ_HEAD = $3B
K_FS_MOUNTED = $3D
K_FS_ROOT    = $3F
K_SB_BLOCKS  = $43
K_SB_BITMAP  = $45
K_SB_BITMAPN = $47
K_SB_ISTART  = $49
K_SB_ICOUNT  = $4B
K_SB_DSTART  = $4D
K_CACHE_LRU  = $4F
K_PIPE_FREE  = $51
K_CONH       = $53
K_CONTAIL    = $55
K_SECS       = $0D00             ; u32 wall seconds (canvas 24: tick-seeded, rtc).
                                ; Bank-0 absolute ($0D00-$0DFF region is unused (below MEMBIT $1000)), NOT a
                                ; KDP cell: $40+ of KDP doubles as a task DP page, and
                                ; ktick runs in IRQ context while that task is live.
K_T100       = $0D04             ; ticks mod 100 for the K_SECS increment
K_BOOT_TIME  = $0D08             ; optional emulator boot time, u32
K_BOOT_MAGIC = $0D0C             ; emulator boot time present when $6D74
; Phase 4.2 loader state (bank-0 absolute, in the unused $0D10-$0DFF fragment;
; accessed with a: forcing like K_SECS). Cleared/rewritten on every load_image.
LI_HEAP     = $0D10             ; u16 heap bytes (TLV type-1 payload)
LI_ENTRY    = $0D12             ; u16 entry offset within the primary bank
LI_TEXTOFF  = $0D14             ; u16 file offset of the first bank blob
LI_TLEN     = $0D16             ; u16 header tlen (primary bank flat size)
LI_HASBM    = $0D18             ; u16 1 = TLV type-2 bank map present
LI_BCOUNT   = $0D1A             ; u16 bank-map entry count
LI_BPAY     = $0D1C             ; u16 STAGE offset of bank-map entry[0]
LI_RECLEN   = $0D1E             ; u16 current TLV record payload length
LI_CUR      = $0D20             ; u16 bank-map entry index while loading
LI_FIRST    = $0D22             ; u16 first (primary) bank number
LI_PRIM     = $0D24             ; u16 primary bank (DBR/PBR, entry bank)
LI_FOFF     = $0D26             ; u16 cumulative blob file offset lo
LI_FOFFH    = $0D28             ; u16 cumulative blob file offset hi
LI_CURBANK  = $0D2A             ; u16 current entry bank
LI_CUROFF   = $0D2C             ; u16 current entry destination offset
LI_CURLEN   = $0D2E             ; u16 current entry blob length
LI_CURFLAGS = $0D30             ; u16 current entry zero-fill units (256 B each)
LI_ZOFF     = $0D32             ; u16 zero-fill destination offset cursor
LI_FIRSTBLK = $0D34             ; u16 first block of the allocated bank run
LI_INO      = $0D36             ; u16 inode of the image being loaded
; D214 loader state: TLV type-3 bank patch list (legacy single-bank far links)
LI_HASP3    = $0D38             ; u16 1 = TLV type-3 patch list present
LI_P3OFF    = $0D3A             ; u16 patch list file offset low word
LI_P3OFFH   = $0D3C             ; u16 patch list file offset high word
LI_P3COUNT  = $0D3E             ; u16 total patch entries
LI_P3DONE   = $0D40             ; u16 entries applied so far
LI_P3CURB   = $0D42             ; u16 bytes in the current STAGE chunk
LI_P3BANK   = $0D44             ; u16 primary/load bank (saved at brfix0_18)
; D217: PROC_NEW argv/argc live in statics across load_image. K_P10/K_P11
; are fs_read scratch (li_patch and the type-2 blob reader set K_P11 to the
; offset high word before jsr fs_read), which zeroed argc for every
; type-2/type-3 image (multi-bank and far-call) and broke main(argc, argv).
LI_SARGV    = $0D46             ; u16 saved argv table offset (caller DP)
LI_SARGC    = $0D48             ; u16 saved argc
; NB: $40-$9F of KDP doubles as a task DP page (the shell runs with DP=$0200),
; and the kernel owns task-DP $40+ (FDTBL $40, cwd $60). SD/IO working cells
; therefore live at $A8+ so they can never alias a task's fd table or cwd
; (ledger D53: K_LBA at $60 clobbered the shell's cwd[0]).
K_LBA        = $A8              ; u32 SD lba
K_DST        = $AC              ; u16 bank-0 destination
K_OP         = $AE
K_CDP        = $B0              ; caller DP page (bank-0 addr), saved by k_cop
K_FDP        = $B2              ; callerDP+FDTBL, set by k_cop
K_P0  = $B8
K_P1  = $BA
K_P2  = $BC
K_P3  = $BE
K_P4  = $C0
K_P5  = $C2
K_P6  = $C4
K_P7  = $C6
K_P8  = $C8
K_P9  = $CA
K_P10 = $CC
K_P11 = $CE
K_L0  = $D0                 ; handler-local cells, never touched by helpers
K_L1  = $D2
K_L2  = $D4
K_L3  = $D6
K_L4  = $D8
K_L5  = $DA
K_L6  = $DC
K_L7  = $DE
K_L8  = $E0
K_L9  = $E2
K_CADDR = $E4               ; cache_get output: cache data offset (bank 0)
K_PTR  = $E8                ; 3-byte source pointer for copy24
K_PTR2 = $EC                ; 3-byte dest pointer for copy24
K_TRACE = $F2               ; heap trace level: 0 off, 1 summary, 2 per-call
K_TCOUNT = $F4              ; 16-bit heap syscall call counter

        .segment "CODE"

; ================= reset / k_main =================
k_reset:
        sei
        clc
        xce                     ; native mode
        rep #$30
        stz a:KDP+K_TRACE
        stz a:KDP+K_TCOUNT
        lda #$01FF
        tcs
        lda #KDP
        tcd
        sta a:KDP+K_CDP
        lda #KDP+FDTBL
        sta a:KDP+K_FDP
        jsr uart0_init
        jsr sched_init
        ; console OFT entry 0 = /dev/con (pre-bound into every task's fd 0-2)
        sep #$20
        stz a:OFT_POOL+O_REF
        lda #T_DEV
        sta a:OFT_POOL+O_TYPE
        lda #O_RDWR
        sta a:OFT_POOL+O_MODE
        stz a:OFT_POOL+O_POS
        stz a:OFT_POOL+O_POS+1
        stz a:OFT_POOL+O_POS+2
        stz a:OFT_POOL+O_POS+3
        stz a:OFT_POOL+O_INO
        stz a:OFT_POOL+O_INO+1
        lda #1
        sta a:KDP+K_BM_OFT
        rep #$30
        jsr spawn_idle
        ldx #1
        lda #task1
        jsr spawn_task
        ldx #2
        lda #task2
        jsr spawn_task
        jsr sd_init             ; boot-time poll mount (canvas 10h caveat 4)
        bcs k_no_sd
        jsr fs_mount
        bcs k_no_sd
        bra k_sd_ok
k_no_sd:
        lda #0
        sta a:KDP+K_FS_MOUNTED
        bra k_boot_task
k_sd_ok:
        lda #1
        sta a:KDP+K_FS_MOUNTED
        ; every task starts at the fs root: P_CWD = K_FS_ROOT in all slots
        ; (boot_spawn runs before K_CUR is set, so load_image inheriting the
        ; "parent" cwd would read slot 0's zeroed P_CWD -- ledger D13/D14)
        lda K_FS_ROOT
        ldx #0
kb_cwd: sta a:PCB_POOL+P_CWD,x
        txa
        clc
        adc #PCB_SZ
        tax
        cpx #32*PCB_SZ
        bne kb_cwd
k_boot_task:
        jsr print_banner        ; after the mount attempt: SD line reflects K_FS_MOUNTED
        jsr boot_spawn          ; PROC_NEW equivalent for /bin/main.x65

        lda #$FFFF
        sta K_CUR               ; no current task yet
        lda #QUANTUM_TICKS
        sta PCB_POOL+P_QUAN     ; slot 0 quantum
        cli                     ; tick + CH376 + UART RX IRQs live from here
        jsr rq_pick
        jmp switch_out

; ================= scheduler =================
sched_init:
        lda #0
        ldx #0
si_clr: sta a:PCB_POOL,x
        inx
        cpx #32*PCB_SZ
        bne si_clr
        ; clear OFT pool
        ldx #0
si_oft: sta a:OFT_POOL,x
        inx
        cpx #64*OFT_SZ
        bne si_oft
        ; bitmaps: slots/DP all free, OFT all free, region bitmap all free
        lda #$0001              ; slot/DP bitmaps: 1 = used; slot 0 + DP page 0 reserved
        sta a:KDP+K_BM_SLOT
        sta a:KDP+K_BM_SLOT+2
        sta a:KDP+K_BM_DP
        sta a:KDP+K_BM_DP+2
        ldx #0
        lda #0                  ; OFT bitmap: 1 = used (entry 0 set by k_reset)
si_bm:  sta a:KDP+K_BM_OFT,x
        inx
        inx
        cpx #8
        bne si_bm
        lda #0
        ldx #MEMBIT
si_mb:  sta a:0,x
        inx
        cpx #MEMBIT+128
        bne si_mb
        sep #$20
        lda #$FF
        sta a:MEMBIT+126
        sta a:MEMBIT+127
        rep #$30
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
        sta K_SLEEP_HEAD
        sta K_RENDZ_HEAD
        stz K_SLOTS
        stz a:KDP+K_SDQ_HEAD
        stz a:KDP+K_SDQ_TAIL
        stz a:KDP+K_SDQ_BUSY
        stz a:KDP+K_CONH
        stz a:KDP+K_CONTAIL
        stz a:K_SECS
        stz a:K_SECS+2
        stz a:K_T100
        lda a:K_BOOT_MAGIC
        cmp #$6D74
        bne si_no_boot_time
        lda a:K_BOOT_TIME
        sta a:K_SECS
        lda a:K_BOOT_TIME+2
        sta a:K_SECS+2
        stz a:K_BOOT_MAGIC
si_no_boot_time:
        stz a:KDP+K_PIPE_FREE
        stz a:KDP+K_FS_MOUNTED
        ; zero per-task name slots (scratch page +$60..$6F) so a reused slot
        ; never shows a stale name (procstat sig 48); 16-bit stz clears 2 B
        ldx #KSCRATCH_POOL
si_nm:  stz a:$60,x
        stz a:$62,x
        stz a:$64,x
        stz a:$66,x
        txa
        clc
        adc #$80
        tax
        cpx #KSCRATCH_POOL+32*$80
        bne si_nm
        rts

; frame_build: K_SLOT = slot, A = entry PC (16-bit), K_TMP3 = PBR/DBR bank byte.
; Builds the 11-byte frame at stack top-11, sets PCB sp/dp/dbr/pbr.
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
        adc #STK_POOL+$200-11
        sta K_TMP
        ldy #0
        sep #$20
        lda K_TMP3
        sta (K_TMP),y           ; +0 = DBR = image bank (applets address data DBR-relative)
        rep #$30
        lda #0
fb_z:   iny
        sta (K_TMP),y           ; +1..+6 = X,Y,A = 0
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
        lda K_TMP3
        sta (K_TMP),y           ; +10 = PBR
        jsr slot_off
        lda K_TMP
        sec
        sbc #1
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
        sta a:PCB_POOL+P_DP,x
        sep #$20
        lda K_TMP3
        sta a:PCB_POOL+P_DBR,x
        sta a:PCB_POOL+P_PBR,x
        rep #$30
        rts

STK_POOL = $4000
DP_POOL  = $2000

; slot_off: K_SLOT -> X = K_SLOT * PCB_SZ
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

; spawn_task: X = slot, A = entry, K_TMP3 = bank. READY, linked at queue tail.
spawn_task:
        stx K_SLOT
        pha                     ; entry (bm_set_slot clobbers A)
        lda K_SLOT
        jsr bm_set_slot         ; mark slot used (1 = used)
        jsr bm_set_dp           ; DP page index == slot (frame_build invariant)
        pla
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
        lda #S_READY
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,x
        inc K_SLOTS
        jsr rq_link_tail
        rts

spawn_idle:
        stz K_SLOT
        stz K_TMP3
        lda #idle_loop
        jsr frame_build
        ldx #0
        sep #$20
        lda #S_READY
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        lda K_NEXT_PID
        sta a:PCB_POOL+P_PID,x
        inc K_NEXT_PID
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,x
        rts                       ; idle (slot 0) is never in the READY queue:
                                  ; rq_pick's empty-queue fallback dispatches it (ledger D33)

; ================= context switch =================
save_ctx:                       ; A/X/Y/DBR pushed on the task stack, D = task DP, DBR = 0
        tdc
        sta a:KDP+K_SAVEDP
        lda #KDP
        tcd
        ldx K_CUR
        lda a:KDP+K_SAVEDP
        sta a:PCB_POOL+P_DP,x
        sep #$20
        lds 3                 ; DBR (both callers: ret 1-2, DBR 3, X 4-5, Y 6-7, A 8-9,
        sta a:PCB_POOL+P_DBR,x ; P 10, PC 11-12, PBR 13 -- lds 0 read below-stack garbage, D74)
        lds 13                ; PBR
        sta a:PCB_POOL+P_PBR,x
        rep #$30
        rts

switch_out:
        ldx K_CUR
        lda a:PCB_POOL+P_SP,x
        tcs
        lda a:PCB_POOL+P_DP,x   ; DBR still 0 here: abs is DBR-relative (ledger D11)
        tcd
        plb                     ; DBR = task's bank
        plx
        ply
        pla
        rti

rq_link_tail:                   ; X = slot offset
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

rq_rotate:                      ; CUR -> READY at tail, then pick head
        ldx K_CUR
        sep #$20
        lda #S_READY
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        cpx #0
        beq rq_pick               ; never enqueue idle: empty queue means slot 0 (ledger D33)
        jsr rq_link_tail
        ; fall through
rq_pick:                        ; queue head -> RUN; empty queue -> idle slot 0
        lda K_RQ_HEAD
        cmp #$FFFF
        bne rp_head
        ldx #0
        bra rp_set
rp_head:tax                     ; X = old head; unlink it via the tail (ring is circular)
        lda a:PCB_POOL+P_NEXT,x
        sta K_RQ_HEAD           ; new head
        cpx K_RQ_HEAD
        bne rp_unlink
        lda #$FFFF              ; single node: queue empty
        sta K_RQ_HEAD
        sta K_RQ_TAIL
        bra rp_set
rp_unlink:
        ldy K_RQ_TAIL
        lda K_RQ_HEAD
        sta a:PCB_POOL+P_NEXT,y ; tail -> new head (drops old head)
rp_set: stx K_CUR
        sep #$20
        lda #S_RUN
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,x
        rts

; k_block: blocking-syscall tail; resumes in USER code after the COP.
; k_block_at: same, but the saved frame's PC is patched to K_TMP3, so the
;   handler resumes at that label with the COP frame back on the stack top
;   minus 10 bytes (resume code: tsc/sec/sbc #10/tcs, then jmp kop_exit).
; Both entered with the JSR (KJTAB,x) ret at 0-1,S. State/wchan set by caller.
k_block:
        pla                     ; drop KJTAB dispatch ret
        phb
        lda a:KDP+K_CDP         ; COP handlers run with D=KDP: restore the caller
        tcd                     ; DP so save_ctx stores the task's real P_DP
        jsr save_ctx
        tsc
        ldx K_CUR
        sta a:PCB_POOL+P_SP,x
        sep #$20
        lda a:PCB_POOL+P_STATE,x
        cmp #S_RUN
        bne kb_nolink           ; state still RUN = yield: stay in the run queue
        lda #S_READY
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        jsr rq_link_tail        ; X = K_CUR
        bra kb_go
kb_nolink:
        rep #$30
kb_go:  jsr rq_pick
        jmp switch_out
k_block_at:
        pla
        jsr k_scratch_save
        phb
        lda a:KDP+K_CDP         ; COP handlers run with D=KDP: restore the caller
        tcd                     ; DP so save_ctx stores the task's real P_DP
        jsr save_ctx
        tsc
        ldx K_CUR
        sta a:PCB_POOL+P_SP,x
        lda K_TMP3
        sta a:PCB_POOL+P_RESUME,x   ; per-task resume label (ledger D29)
        lda a:PCB_POOL+P_SP,x
        sta K_TMP
        ldy #9                  ; frame from P_SP (S points one below top byte):
                                ; DBR 1, X 2-3, Y 4-5, A 6-7, P 8, PC 9-10, PBR 11
        sep #$20
        lda (K_TMP),y           ; save the user resume PC/PBR: cop_resume restores
        sta a:PCB_POOL+P_RESUME+2,x ; them into the frame before jumping to the
        iny                     ; resume label (the patch below clobbers them)
        lda (K_TMP),y
        sta a:PCB_POOL+P_RESUME+3,x
        iny
        lda (K_TMP),y
        sta a:PCB_POOL+P_RESUME+4,x
        rep #$30
        lda a:KDP+K_CDP         ; caller DP: K_CDP is shared and the next COP
        sta a:PCB_POOL+P_RESUME+5,x ; clobbers it before resume (ledger D53)
        sep #$20
        lda a:KDP+K_CDBR        ; caller DBR: K_CDBR likewise (shell resumed in
        sta a:PCB_POOL+P_RESUME+7,x ; the wrong bank and closed fd 0)
        rep #$30
        ldy #9
        lda #cop_resume
        sta (K_TMP),y           ; frame PC lo+hi (16-bit store)
        iny
        lda #cop_resume>>8
        sta (K_TMP),y           ; frame PC hi + PBR 0
        jsr rq_pick
        jmp switch_out

; wake_slot: X = slot offset: WAIT -> READY at tail with fresh quantum
wake_slot:
        sep #$20
        lda #S_READY
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,x
        jsr rq_link_tail
        rts

; patch_frame: X = slot offset; A/Y/P in K_P0/K_P1/K_P2 patch the blocked
; task's saved frame (A at sp+6, Y at sp+4, P at sp+8)
patch_frame:
        lda a:PCB_POOL+P_SP,x
        sta K_TMP
        ldy #6
        lda K_P0
        sta (K_TMP),y           ; A
        ldy #4
        lda K_P1
        sta (K_TMP),y           ; Y
        ldy #8
        lda (K_TMP),y
        and #$FFFE              ; C = 0
        sta (K_TMP),y           ; P
        rts

; ================= IRQ poll chain (canvas 18) =================
; IRQ_STAT bits: 1 = tick, 2 = UART0 RX, 4 = CH376 INT#. Handle all set.
k_irq:
        rep #$30
        pha
        phy
        phx
        phb
        sep #$20
        lda #0
        pha
        plb                     ; DBR = 0 (balanced 8-bit push/pop): kernel abs refs -> bank 0
        rep #$30
        lda K_CUR
        cmp #$FFFF
        beq irq_boot            ; K_CUR=$FFFF sentinel (pre-dispatch): skip PCB stores --
                                ; abs,X with X=$FFFF wraps $0305+$FFFF into bank 1 and
                                ; zeroes the boot task image (ledger D10)
        jsr save_ctx
        tsc
        ldx K_CUR
        sta a:PCB_POOL+P_SP,x
irq_boot:
        lda a:IRQ_STAT
        and #$0001
        beq irq_no_tick
        jsr ktick
irq_no_tick:
        lda a:IRQ_STAT
        and #$0002
        beq irq_no_uart
        jsr uart0_rx_isr
irq_no_uart:
        lda a:IRQ_STAT
        and #$0004
        beq irq_no_ch
        jsr sd_isr
irq_no_ch:
        lda K_CUR
        cmp #$FFFF
        bne irq_switch
        plb                     ; boot not yet dispatched (K_CUR=$FFFF): run handlers,
        plx                     ; then just return to the interrupted boot code
        ply
        pla
        rti
irq_switch:
        jmp switch_out

; ktick: sleep list service, then quantum rotation (canvas 10)
ktick:
        inc K_TICKS
        bne kt_sl
        inc K_TICKS+1
kt_sl:  inc a:K_T100            ; wall clock: K_SECS++ every 100 ticks (canvas 24)
        lda a:K_T100
        cmp #100
        bcc kt_sec
        stz a:K_T100
        inc a:K_SECS
        bne kt_sec
        inc a:K_SECS+2
kt_sec: lda K_SLEEP_HEAD
        cmp #$FFFF
        beq kt_sl_done
        lda K_TICKS
        ldx K_SLEEP_HEAD
        sec
        sbc a:PCB_POOL+P_WDELTA,x
        bmi kt_sl_done          ; wrap-safe: due when (i16)(now-due) >= 0
kt_wake:
        lda a:PCB_POOL+P_RLINK,x
        sta K_SLEEP_HEAD
        jsr wake_slot
        lda K_SLEEP_HEAD
        cmp #$FFFF
        beq kt_sl_done
        tax
        lda K_TICKS
        sec
        sbc a:PCB_POOL+P_WDELTA,x
        bpl kt_wake
kt_sl_done:
        lda K_CUR
        cmp #$FFFF
        beq kt_out              ; boot not yet dispatched: no quantum to count down
        ldx K_CUR
        dec a:PCB_POOL+P_QUAN,x
        bne kt_out
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,x
        jsr rq_rotate
kt_out: rts

; ================= COP dispatch (canvas 15) =================
; Frame at handler entry (JSR ret at 0-1,S): X 2-3, Y 4-5, A 6-7, P 8,
; PC 9-10, PBR 11. Handlers write results: A -> 6,S, Y -> 4,S, X -> 2,S.
k_cop:
        rep #$30                ; first stack-modifying instruction
        sei
        sta f:KDP+K_ATMP        ; arg A -> bank-0 cell (long abs: dp store would hit caller DP)
        phb                     ; save caller DBR, run handler with DBR=0 (kernel abs refs)
        sep #$20
        pla
        pha                     ; keep caller DBR (8-bit) across the DBR switch
        lda #0
        pha
        plb                     ; DBR = 0 (abs stores below land in bank 0)
        pla
        sta a:KDP+K_CDBR        ; caller DBR -> bank-0 cell $021E
        rep #$30
        lda f:KDP+K_ATMP        ; arg A (long abs)
        pha                     ; frame push A
        ; per-task syscall frame snapshot: arg A/X/Y into the task's scratch
        ; page $57/$59/$5B (DBR=0 here; D still caller DP, so K_CUR/K_PTR are
        ; read with the a: abs form to hit bank 0; X/Y preserved via K_PTR temps)
        lda a:KDP+K_CUR
        cmp #$FFFF
        beq kcop_fs_done        ; idle (boot) has no scratch page
        stx a:KDP+K_PTR
        sty a:KDP+K_PTR2
        jsr slot_page
        tax
        lda a:KDP+K_PTR
        sta a:$59,x             ; frame X
        lda a:KDP+K_PTR2
        sta a:$5B,x             ; frame Y
        lda f:KDP+K_ATMP
        sta a:$57,x             ; frame A
        ldx a:KDP+K_PTR
        ldy a:KDP+K_PTR2
kcop_fs_done:
        tdc                     ; D = caller DP still
        sta a:KDP+K_CDP         ; save caller DP page (abs, DBR=0 -> bank 0)
        clc
        adc #FDTBL
        sta a:KDP+K_FDP         ; caller fd-table pointer
        lda #KDP
        tcd                     ; handlers run with D = KDP (kernel dp cells)
        phy
        phx                     ; (after the dispatch return addr) the frame is
                                ; ret 0-1, X 2-3, Y 4-5, A 6-7, P 8, PC 9-10, PBR 11
        sep #$20
        lds 10                ; frame PBR
        sta KSIG+2
        rep #$30
        lds 8                 ; return PC (16-bit)
        dec a
        sta KSIG
        sep #$20
        lda [KSIG]              ; signature byte at PBR:(retPC-1)
        sta KSIG+3
        rep #$30
        stz KSIG+4              ; zero high byte (cell pair read 16-bit below)
        lda KSIG+3
        tax
        lsr a                   ; C = 1 for odd signatures
        bcc cop_dispatch
        jmp kop_enosys
cop_dispatch:
        rep #$30
        lda KSIG+3
        tax                     ; X = sig (byte offset into KJTAB: entries are words, sigs even)
        lda KJTAB,x
        sta JTVEC               ; 16-bit load/store moves the whole handler address
        lda #cop_ret
        pha                     ; handler return addr; frame: ret 0-1, X 2-3, Y 4-5, A 6-7
        ldy #0                  ; (sr,S),Y needs Y=0; arg A loaded last so the
        lda 3,s                 ; handler still enters with Y = arg Y
        tax                     ; arg X
        lda 5,s
        tay                     ; arg Y
        lda 7,s                 ; arg A (load last: nothing may clobber it now)
        jmp (JTVEC)
cop_ret:
        bra kop_exit
kop_enosys:
        lda #ENOSYS
        sec
kop_exit:
        bcc ke_ok
        ldy #0
        sep #$20
        sta (K_CDP),y           ; errno -> caller DP $00 (8-bit: DP $01 holds flags)
        rep #$30
ke_ok:  plx
        ply
        sty K_TMP2            ; save result Y: the sts pseudo (LDY #0 + store) zeroes
        sep #$20              ; Y, so sts 3 below would eat it (ledger D21)
        lds 3                 ; stacked P (kop_exit frame: X 1-2, Y 3-4, A 5-6, P 7; after plx/ply: P 3)
        bcc ke_clr
        ora #1
        bra ke_st
ke_clr: and #$FE
ke_st:  sts 3                 ; propagate handler C into stacked P
        rep #$30
        ldy K_TMP2            ; restore result Y
        lda a:KDP+K_CDP         ; 16-bit: full DP page (sep above made A 8-bit)
        tcd                     ; restore caller DP for the task
        sep #$20
        lda a:KDP+K_CDBR        ; abs (DBR=0): bank byte, 8-bit load is enough
        pha
        plb                     ; restore caller DBR
        rep #$30
        pla                     ; A = handler result (pulled last, unclobbered)
        rti

; cop_resume: entered via rti from switch_out after k_block_at.
; PBR=0, DBR=task bank, D=task DP here; handlers need DBR=0, D=KDP.
cop_resume:
        sei                     ; no IRQ between the dispatch rti and kop_exit:
                                ; k_irq would save_ctx with D=KDP into P_DP
        rep #$30                ; the blocked task may have been in 8-bit mode at
                                ; its COP (shell read_line does sep #$20): force
                                ; 16-bit or lda #KDP below loads only the low byte
                                ; and the byte stream desyncs into BRK -> halt
        phb
        lda #0
        pha
        plb                     ; DBR = 0
        lda #KDP
        tcd                     ; D = KDP
        tsc
        sec
        sbc #10                 ; drop phb/pha + saved frame: leave s at the COP
        tcs                     ; handler-entry frame base so sts/rts hit the cells
        jsr k_scratch_restore
        ldx K_CUR
        lda a:PCB_POOL+P_RESUME+5,x ; restore this task's caller DP into K_CDP so
        sta a:KDP+K_CDP         ; kop_exit's tcd returns to the right DP page
        lda a:PCB_POOL+P_RESUME+7,x ; and caller DBR into K_CDBR so kop_exit's
        sta a:KDP+K_CDBR        ; plb returns to the right bank
        sep #$20
        lda #<cop_ret
        sta 1,s                 ; restore the dispatch ret k_block_at clobbered
        lda #>cop_ret
        sta 2,s
        lda a:PCB_POOL+P_RESUME+2,x ; restore the user resume PC/PBR saved by
        sta 10,s                ; k_block_at, so kop_exit's rti returns to the
        lda a:PCB_POOL+P_RESUME+3,x ; task code after the COP
        sta 11,s
        lda a:PCB_POOL+P_RESUME+4,x
        sta 12,s
        rep #$30
        lda a:PCB_POOL+P_RESUME,x
        sta JTVEC
        lda a:PCB_POOL+P_RESUME+1,x
        sta JTVEC+1
        jmp (JTVEC)


KJTAB:  .word k_new, k_wait, k_exit, k_yield        ; 0,2,4,6
        .word k_sleep, k_rfork, k_getpid, kop_enosys ; 8,10,12,14
        .word kop_enosys, kop_enosys                 ; 16,18
        .word k_rendz, k_note, kop_enosys, kop_enosys ; 20,22,24,26
        .word kop_enosys, kop_enosys, kop_enosys, kop_enosys, kop_enosys, kop_enosys ; 28-38
        .word k_sbrk, k_shrink, k_meminfo, kop_enosys ; 40,42,44,46
        .word k_procstat, k_sbrkb, k_shrinkb, k_fread, k_fwrite, kop_enosys ; 48-58
        .word k_open, k_close, k_read, k_write, k_seek, k_ctl, k_dup, k_pipe ; 60-74
        .word k_chdir, k_getwd, kop_enosys, kop_enosys ; 76-82
        .word kop_enosys, kop_enosys                 ; 84,86

; ---- PROC handlers ----
; args arrive in A/X/Y registers; results go to the COP frame (6,S A, 4,S Y)
k_getpid:                       ; sig 12: A = pid, Y = ppid
        ldx K_CUR
        lda a:PCB_POOL+P_PID,x
        sts 7
        lda a:PCB_POOL+P_PPID,x
        sts 5
        clc
        rts

k_yield:                        ; sig 6
        lda #QUANTUM_TICKS
        ldx K_CUR
        sta a:PCB_POOL+P_QUAN,x
        jmp k_block

k_exit:                         ; sig 4: A = status; never returns
        sta K_P0                ; exit status
        ldx K_CUR
        lda K_P0
        sta a:PCB_POOL+P_EXIT,x
        sep #$20
        lda #S_DEAD
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        dec K_SLOTS
        jsr exit_sweep          ; free region + drop fd refcounts
        ldx K_CUR
        lda a:PCB_POOL+P_PPID,x
        beq ke_nowait           ; ppid 0 (RFNOWAIT): no parent will ever reap,
                                ; so free the slot now instead of leaking it
        sta K_P1
        jsr find_by_pid         ; X = parent slot offset, C=1 none
        bcs ke_no_wake
        lda a:PCB_POOL+P_STATE,x
        and #$00FF              ; byte cell: 16-bit load would include P_PID lo
        cmp #S_WAIT
        bne ke_no_wake
        lda a:PCB_POOL+P_WCHAN,x
        beq ke_wake             ; wchan 0 = any child
        ldy K_CUR
        cmp a:PCB_POOL+P_PID,y
        bne ke_no_wake
ke_wake:jsr wake_slot          ; parent rescans on resume (canvas 10)
ke_no_wake:
        jmp k_block             ; never returns to the caller
ke_nowait:
        ldx K_CUR
        jsr child_free          ; release the slot now, state -> S_NEW (DP bit
        jmp k_block             ; already freed by exit_sweep): k_block will not
                                ; relink us (state != S_RUN), never returns

; exit_sweep: free region bitmap, drop all fd refcounts (K_CUR = exiting)
exit_sweep:
        ldx K_CUR
        lda a:PCB_POOL+P_FBASE,x
        xba
        and #$00FF
        beq es_image
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_P1
        lda a:PCB_POOL+P_FBASE,x
        and #$00FF
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_P0
es_far: lda K_P0
        jsr bm_clear
        inc K_P0
        dec K_P1
        bne es_far
        ldx K_CUR
        stz a:PCB_POOL+P_FBASE,x
es_image:
        lda a:PCB_POOL+P_RBASE,x
        sta K_P0
        lda a:PCB_POOL+P_RLEN,x
        sta K_P1
        beq es_fds
es_l2:  lda K_P0
        jsr bm_clear
        inc K_P0
        dec K_P1
        bne es_l2
es_fds: ldx K_CUR
        lda a:PCB_POOL+P_DP,x
        sta K_P3                ; task DP page (bank 0)
        ldy #0
es_fd:  lda K_P3
        clc
        adc #FDTBL
        sta K_TMP
        tya
        asl a
        clc
        adc K_TMP
        sta K_TMP
        phy
        ldy #0
        lda (K_TMP),y
        ply
        cmp #$00FF
        beq es_next
        and #$00FF
        tax
        jsr oft_ref_dec
es_next:iny
        cpy #16
        bne es_fd
        ; release the DP page at exit time: a zombie only needs PID/PPID/EXIT
        ; for wait, and with 32 DP pages unreaped zombies would block PROC_NEW
        ldx K_CUR
        lda a:PCB_POOL+P_DP,x
        sec
        sbc #DP_POOL
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a                   ; /256 = DP page index
        pha
        and #$0007
        tay
        pla
        pha
        lsr a
        lsr a
        lsr a                   ; /8 = bitmap byte index
        tax
        pla
        and #$0007
        tay
        lda bitmask,y
        sep #$20                ; byte-bitmap RMW: 8-bit so the adjacent byte is
        eor #$FF                ; untouched (16-bit sta would clobber it)
        and a:KDP+K_BM_DP,x
        sta a:KDP+K_BM_DP,x
        rep #$30
        rts

; bm_set/bm_clear: A = block number (1 KB region block), MEMBIT bitmap
bm_set:
        pha
        and #$FFF8
        ; bit = blk; byte = MEMBIT + blk/8; mask = 1<<(blk%8)
        pla
        pha
        lsr a
        lsr a
        lsr a
        tax                     ; blk/8
        pla
        and #$0007
        tay
        lda bitmask,y
        sep #$20                ; byte-bitmap RMW: 8-bit so the adjacent byte is
        ora a:MEMBIT,x          ; untouched
        sta a:MEMBIT,x
        rep #$30
        rts
bm_clear:
        pha
        and #$FFF8
        pla
        pha
        lsr a
        lsr a
        lsr a
        tax
        pla
        and #$0007
        tay
        lda bitmask,y
        sep #$20                ; byte-bitmap RMW: 8-bit. In 16-bit mode eor #$FFFF
        eor #$FF                ; then and #$00FF zeroes the mask hi byte, and the
        and a:MEMBIT,x          ; 16-bit sta would clear the whole adjacent byte
        sta a:MEMBIT,x
        rep #$30
        rts
bitmask: .byte $01,$02,$04,$08,$10,$20,$40,$80

; find_by_pid: K_P1 = pid -> X = slot offset, C=1 if none
find_by_pid:
        lda #0
        sta K_SLOT
fbp_l:  jsr slot_off
        lda a:PCB_POOL+P_STATE,x
        and #$00FF              ; byte cell: 16-bit load spans P_PID lo (ledger D32)
        beq fbp_skip            ; S_NEW = unused slot: stale PID must not match
        lda a:PCB_POOL+P_PID,x
        cmp K_P1
        beq fbp_found
fbp_skip:
        inc K_SLOT
        lda K_SLOT
        cmp #32
        bne fbp_l
        sec
        rts
fbp_found:
        clc
        rts

; slot_off_x: X = slot offset from slot number in X (clobbers K_SLOT)
slot_off_x:
        stx K_SLOT
        jsr slot_off
        rts

; oft_ref_dec: X = OFT index (0..63); refcount--, free bitmap bit at 0
oft_ref_dec:
        phy
        stx K_TMP2
        jsr oft_index
        stx K_TMP3
        sep #$20
        dec a:OFT_POOL+O_REF,x
        rep #$30
        bne ord_chk
        lda K_TMP2
        lsr a
        lsr a
        lsr a
        tax                     ; byte within K_BM_OFT
        lda K_TMP2
        and #$0007
        tay
        lda bitmask,y
        sep #$20                ; byte-bitmap RMW: 8-bit
        eor #$FF
        and a:KDP+K_BM_OFT,x
        sta a:KDP+K_BM_OFT,x
        rep #$30
        ldx K_TMP3
ord_chk: lda a:OFT_POOL+O_REF,x
        and #$00FF
        bne ord_done
        lda a:OFT_POOL+O_TYPE,x
        and #$00FF
        cmp #T_PIPE
        bne ord_done
        lda a:OFT_POOL+O_INO,x
        sta K_TMP5
        sep #$20
        lda a:OFT_POOL+O_MODE,x
        sta K_TMP4
        rep #$30
        lda K_TMP5
        ldy K_TMP4
        jsr pipe_endpoint_close
ord_done:
        ply
        rts

; oft_index: X = OFT index; return X = byte offset
oft_index:
        txa
        asl a
        asl a                   ; *4
        sta K_TMP
        asl a                   ; *8
        clc
        adc K_TMP               ; *12 = byte offset
        tax
        rts

; pipe_oft_alive: A=pipe id, Y=mode (0=any); C=1 if a matching OFT is open.
pipe_oft_alive:
        sta K_TMP5
        sty K_TMP4
        ldx #0
poa_loop:
        sep #$20
        lda a:OFT_POOL+O_TYPE,x
        cmp #T_PIPE
        bne poa_next
        lda a:OFT_POOL+O_INO,x
        cmp K_TMP5
        bne poa_next
        lda K_TMP4
        beq poa_ref
        lda a:OFT_POOL+O_MODE,x
        cmp K_TMP4
        bne poa_next
poa_ref:
        lda a:OFT_POOL+O_REF,x
        beq poa_next
        rep #$30
        sec
        rts
poa_next:
        rep #$30
        txa
        clc
        adc #12
        tax
        cpx #768
        bcc poa_loop
        clc
        rts

; pipe_endpoint_close: A=pipe id, Y=closed mode; release the slot after both
; endpoint OFT entries have reached zero references.
pipe_endpoint_close:
        sta K_TMP5
        sty K_TMP4
        lda K_TMP4
        and #$00FF
        cmp #O_WRONLY
        bne pec_test
        jsr wake_pipe_readers
pec_test:
        lda K_TMP5
        ldy #0
        jsr pipe_oft_alive
        bcs pec_done
        lda K_TMP5
        jsr kpp_rel_pipe
pec_done:
        rts

k_wait:                         ; sig 2: A = pid (0 = any); block until dead child
        sta K_P0
        ldx K_CUR
        sta a:PCB_POOL+P_WCHAN,x   ; wchan = requested pid, stored before the
kw_retry:                       ; block: on resume K_P0 is scratch-clobbered, so
        ldx K_CUR               ; the key is reloaded from P_WCHAN (ledger D29)
        lda a:PCB_POOL+P_WCHAN,x
        sta K_P0
        jsr child_scan          ; X = dead child slot offset, C=1 none
        bcc kw_reap
        jsr child_exists        ; clobbers X: reload K_CUR before the state store
        bcs kw_echild
        ldx K_CUR
        sep #$20
        lda #S_WAIT
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        lda #kw_retry
        sta K_TMP3
        jmp k_block_at
kw_reap:lda a:PCB_POOL+P_PID,x
        sts 7                 ; A = reaped pid
        lda a:PCB_POOL+P_EXIT,x
        sts 5                 ; Y = exit status
        jsr child_free
        clc
        rts
kw_echild:
        lda #ECHILD
        sec
        rts

; child_scan: K_P0 = pid (0=any) -> X = slot offset of DEAD child, C=1 none
child_scan:
        lda #0
        sta K_SLOT
cs_l:   jsr slot_off
        sep #$20
        lda a:PCB_POOL+P_STATE,x
        cmp #S_DEAD
        rep #$30
        bne cs_next
        ldx K_CUR
        lda a:PCB_POOL+P_PID,x
        sta K_TMP
        jsr slot_off
        lda a:PCB_POOL+P_PPID,x
        cmp K_TMP               ; child ppid == our pid?
        bne cs_next
        lda K_P0
        beq cs_found
        ldx K_SLOT
        jsr slot_off
        lda a:PCB_POOL+P_PID,x
        cmp K_P0
        beq cs_found
cs_next:inc K_SLOT
        lda K_SLOT
        cmp #32
        bne cs_l
        sec
        rts
cs_found:clc
        rts

; child_exists: C=0 if a live child of K_CUR matches K_P0 (0 = any);
; same pid filter as child_scan so wait(pid) ignores unrelated children
child_exists:
        lda #0
        sta K_SLOT
ce_l:   jsr slot_off
        lda a:PCB_POOL+P_STATE,x
        beq ce_next
        ldx K_CUR
        lda a:PCB_POOL+P_PID,x
        sta K_TMP
        jsr slot_off
        lda a:PCB_POOL+P_PPID,x
        cmp K_TMP
        bne ce_next
        lda K_P0
        beq ce_found
        ldx K_SLOT
        jsr slot_off
        lda a:PCB_POOL+P_PID,x
        cmp K_P0
        beq ce_found
        bra ce_next
ce_found:clc
        rts
ce_next:inc K_SLOT
        lda K_SLOT
        cmp #32
        bne ce_l
        sec
        rts

; child_free: X = slot offset: free the slot bitmap bit. The DP page bit is
; already cleared by exit_sweep at exit time -- clearing it here again could
; free a DP page that a newer task has since been allocated (ledger D62).
child_free:
        stx K_TMP4              ; K_SLOT = X / PCB_SZ (slot_off clobbers K_TMP2/X)
        lda #0
        sta K_SLOT
cf_ix:  jsr slot_off            ; X = K_SLOT * PCB_SZ
        cpx K_TMP4
        beq cf_have
        inc K_SLOT
        bra cf_ix
cf_have:lda K_SLOT
        pha
        lsr a
        lsr a
        lsr a                   ; /8 = bitmap byte index
        tax
        pla
        and #$0007
        tay
        lda bitmask,y
        sep #$20                ; byte-bitmap RMW: 8-bit so the adjacent byte is
        eor #$FF                ; untouched
        and a:KDP+K_BM_SLOT,x
        sta a:KDP+K_BM_SLOT,x
        rep #$30
        ldx K_TMP4              ; child slot offset (X was the bitmap byte index)
        sep #$20
        lda #S_NEW
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        rts

k_sleep:                        ; sig 8: A = ticks (0 = yield)
        bne brfix0_0
        jmp k_yield
brfix0_0:
        cmp #$8000              ; clamp: wrap-safe wake test assumes delay < $8000
        bcc ks_cl
        lda #$7FFF
ks_cl:  clc
        adc K_TICKS
        sta K_P0                ; wake tick (u16)
        ldx K_CUR
        lda K_P0
        sta a:PCB_POOL+P_WDELTA,x
        sep #$20
        lda #S_WAIT
        sta a:PCB_POOL+P_STATE,x
        lda #WCHAN_SLEEP
        sta a:PCB_POOL+P_WCHAN,x
        stz a:PCB_POOL+P_WCHAN+1,x  ; 8-bit mode: hi byte must be 0, not a repeat
        rep #$30                     ; of the lo byte (ledger D29)
        jsr sq_insert
        lda #ks_resume
        sta K_TMP3
        jmp k_block_at
ks_resume:                       ; woken (full sleep or early note): A = 0 remaining
        ; S already at the COP handler-entry frame base (cop_resume's sbc #10)
        lda #0
        sts 7                 ; frame A = 0
        clc
        jmp switch_out          ; K_CUR = self: re-pops frame, RTI to user

; sq_insert: current slot (K_CUR) into the sleep list, sorted by P_WDELTA
sq_insert:
        ldx K_CUR
        lda a:PCB_POOL+P_WDELTA,x
        sta K_P0
        lda K_SLEEP_HEAD
        cmp #$FFFF
        bne sq_w
        stx K_SLEEP_HEAD
        lda #$FFFF
        sta a:PCB_POOL+P_RLINK,x
        rts
sq_w:   lda #$FFFF
        sta K_TMP               ; prev = none
        lda K_SLEEP_HEAD
        sta K_TMP2              ; cur
sq_l:   ldx K_TMP2
        lda a:PCB_POOL+P_WDELTA,x
        cmp K_P0
        bcc sq_adv
        ldx K_CUR
        lda K_TMP2
        sta a:PCB_POOL+P_RLINK,x    ; new->link = cur
        lda K_TMP
        cmp #$FFFF
        bne sq_p2
        lda K_CUR
        sta K_SLEEP_HEAD            ; new head
        rts
sq_p2:  ldy K_TMP
        lda K_CUR
        sta a:PCB_POOL+P_RLINK,y    ; prev->link = new
        rts
sq_adv: lda K_TMP2
        sta K_TMP
        ldx K_TMP2
        lda a:PCB_POOL+P_RLINK,x
        cmp #$FFFF
        beq sq_app
        sta K_TMP2
        bra sq_l
sq_app: ldx K_CUR
        lda #$FFFF
        sta a:PCB_POOL+P_RLINK,x
        ldy K_TMP
        txa
        sta a:PCB_POOL+P_RLINK,y
        rts

; ---- slot / DP allocators ----
; slot_alloc: -> K_SLOT = slot, X = slot offset, C=1 if none
slot_alloc:
        lda #0
sa_l:   jsr bm_test_slot
        bcs sa_next
        sta K_SLOT
        jsr bm_set_slot
        jsr slot_off
        clc
        rts
sa_next:inc a
        cmp #32
        bne sa_l
        sec
        rts
bm_test_slot:                   ; A = slot -> C=1 if used; preserves A
        pha
        lsr a
        lsr a
        lsr a
        tax
        pla
        pha
        and #$07
        tay
        lda bitmask,y
        sep #$20                ; byte test: 16-bit and would also test the next
        and a:KDP+K_BM_SLOT,x   ; bitmap byte, misreporting Z when it is nonzero
        rep #$30
        beq bts_free            ; branch on Z before pla clobbers flags
        pla
        sec                     ; bit set = used
        rts
bts_free:
        pla
        clc
        rts
bm_set_slot:
        pha
        lsr a
        lsr a
        lsr a
        tax
        pla
        and #$07
        tay
        lda bitmask,y
        sep #$20                ; byte-bitmap set: 8-bit so the adjacent byte survives
        ora a:KDP+K_BM_SLOT,x
        sta a:KDP+K_BM_SLOT,x
        rep #$30
        rts
bm_set_dp:
        pha
        lsr a
        lsr a
        lsr a
        tax
        pla
        and #$07
        tay
        lda bitmask,y
        sep #$20                ; byte-bitmap set: 8-bit so the adjacent byte survives
        ora a:KDP+K_BM_DP,x
        sta a:KDP+K_BM_DP,x
        rep #$30
        rts
; alloc_dp: A = slot -> A = DP page (slot*$100+DP_POOL), K_BM_DP bit set
alloc_dp:
        pha
        jsr bm_set_dp
        pla
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc #DP_POOL
        rts
; dp_alloc: -> K_P3 = DP page address, C=1 none
dp_alloc:
        lda #0
        sta K_TMP               ; candidate (16-bit cell, stack-free: ledger D12/13)
da_l:   lda K_TMP
        cmp #32
        bcs da_full
        lsr a
        lsr a
        lsr a
        tax                     ; bitmap byte
        lda K_TMP
        and #$07
        tay                     ; bit
        lda bitmask,y
        sep #$20                ; byte test: 16-bit and would include the adjacent byte
        and a:KDP+K_BM_DP,x
        rep #$30
        bne da_busy             ; bit set = in use
        lda K_TMP
        lsr a
        lsr a
        lsr a
        tax
        lda K_TMP
        and #$07
        tay
        lda bitmask,y
        sep #$20                ; byte-bitmap set: 8-bit so the adjacent byte survives
        ora a:KDP+K_BM_DP,x
        sta a:KDP+K_BM_DP,x
        rep #$30
        lda K_TMP
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; *256
        clc
        adc #DP_POOL
        sta K_P3
        clc
        rts
da_busy:
        inc K_TMP
        bra da_l
da_full:
        sec
        rts

; region_alloc64: allocate one 64 KB region (64 consecutive 1 KB blocks,
; 64 KB-aligned). -> K_P5 = base address (24-bit: K_P7 bank, K_P6 off), C=1
region_alloc64:                 ; -> K_P4 = base block, K_P7 = bank, C=1 if none
        lda #64                 ; first candidate block
        sta K_TMP
ra_l:   lda K_TMP
        cmp #1008
        bcs ra_full
        lda #0
        sta K_TMP2              ; i
ra_c:   lda K_TMP
        clc
        adc K_TMP2
        jsr bm_test
        bcs ra_next             ; used
        inc K_TMP2
        lda K_TMP2
        cmp #64
        bne ra_c
        ; found: mark [K_TMP, K_TMP+64)
        lda #0
        sta K_TMP2
ra_m:   lda K_TMP
        clc
        adc K_TMP2
        jsr bm_set
        inc K_TMP2
        lda K_TMP2
        cmp #64
        bne ra_m
        lda K_TMP
        sta K_P4                ; base block
        ; base addr = block << 10; bank = block >> 6
        asl a
        asl a
        sta K_P6
        lda K_P4
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        sta K_P7
        clc
        rts
ra_next:
        lda K_TMP
        clc
        adc #64
        sta K_TMP
        bra ra_l
ra_full:
        sec
        rts
; bm_test/bm_set on MEMBIT: A = block -> C=1 if used
bm_test:
        pha
        lsr a
        lsr a
        lsr a
        tax
        pla
        and #$07
        tay
        lda bitmask,y
        sep #$20                ; byte test: 16-bit and would include the adjacent byte
        and a:MEMBIT,x
        rep #$30
        beq bt_free
        sec
        rts
bt_free:clc
        rts

; region_alloc_at: K_P4 = first block, K_P5 = block count. Marks the run in
; MEMBIT if every block is free (Phase 4.2 fixed-bank allocation for type-2
; images). -> C=1 if any block is already used (nothing marked); K_P7 = first
; bank on success.
region_alloc_at:
        lda K_P4
        sta K_TMP
        stz K_TMP2
raa_c:  lda K_TMP
        jsr bm_test
        bcs raa_fail
        inc K_TMP
        inc K_TMP2
        lda K_TMP2
        cmp K_P5
        bne raa_c
        lda K_P4
        sta K_TMP
        stz K_TMP2
raa_m:  lda K_TMP
        jsr bm_set
        inc K_TMP
        inc K_TMP2
        lda K_TMP2
        cmp K_P5
        bne raa_m
        lda K_P4
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        sta K_P7
        clc
        rts
raa_fail:
        sec
        rts

; li_bm_validate: validate the TLV type-2 bank map before any slot/region is
; allocated (Phase 4.2). Entries [bank u8][off u16][len u16][flags u8] live at
; STAGE+LI_BPAY+6*i; bank numbers are ABSOLUTE hardware banks and must form an
; ascending contiguous run (so P_RBASE/P_RLEN and exit_sweep cover the whole
; image without a PCB change). Bank 0 is the kernel; the run must fit the
; 1008-block MEMBIT window (last bank <= 14). Per entry, off+len+flags*256
; must not exceed 64 KB (flags = zero-fill units of 256 B). Bad image ->
; li_enoexec. Clobbers K_TMP/K_TMP2/K_TMP5, X, Y; preserves K_TMP3/K_TMP4.
li_bm_validate:
        lda a:LI_BCOUNT
        jeq li_enoexec          ; count 0 -> corrupt
        ; entry[0] bank -> LI_FIRST/LI_PRIM
        lda a:LI_BPAY
        clc
        adc #STAGE
        tax
        lda a:$0000,x
        and #$00FF
        sta a:LI_FIRST
        sta a:LI_PRIM
        cmp #1
        jcc li_enoexec          ; bank 0 is the kernel
        lda #1
        sta a:LI_CUR
li_vloop:
        lda a:LI_CUR
        cmp a:LI_BCOUNT
        bcs li_vdone
        ; X = entry address = STAGE + LI_BPAY + 6*LI_CUR
        lda a:LI_CUR
        asl a
        sta K_TMP2
        asl a
        clc
        adc K_TMP2              ; 6*i
        clc
        adc a:LI_BPAY
        clc
        adc #STAGE
        tax
        lda a:$0000,x           ; bank byte (16-bit read, masked)
        and #$00FF
        sta K_TMP
        lda a:LI_FIRST
        clc
        adc a:LI_CUR
        cmp K_TMP
        jne li_enoexec          ; banks must be ascending contiguous
        inx                     ; X -> off lo (+1)
        lda a:$0000,x           ; off u16 (+1,+2)
        sta K_TMP2
        inx
        inx                     ; X -> len lo (+3)
        lda a:$0000,x           ; len u16 (+3,+4)
        clc
        adc K_TMP2
        sta K_TMP               ; lo of off+len
        lda #0
        adc #0
        sta K_TMP5              ; hi of off+len (0 or 1)
        inx
        inx                     ; X -> flags (+5)
        lda a:$0000,x
        and #$00FF              ; flags = zero-fill units of 256 B
        xba                     ; flags << 8 = flags*256
        and #$FF00
        clc
        adc K_TMP
        sta K_TMP               ; lo of off+len+flags*256
        lda #0
        adc K_TMP5
        sta K_TMP5              ; hi of the 17-bit sum
        ; legal iff sum <= $10000: hi==0, or hi==1 with lo==0
        lda K_TMP5
        beq li_vok
        cmp #1
        jne li_enoexec
        lda K_TMP
        jne li_enoexec
li_vok: inc a:LI_CUR
        bra li_vloop
li_vdone:
        ; last bank = first + count - 1 must be <= 14 (run fits MEMBIT)
        lda a:LI_FIRST
        clc
        adc a:LI_BCOUNT
        dec a
        cmp #15
        jcs li_enoexec
        rts

; li_bm_alloc: allocate the fixed contiguous bank run named by the validated
; bank map (Phase 4.2). -> K_P4 = first block, K_P7 = primary bank,
; C=1 if any named bank is busy (nothing marked).
li_bm_alloc:
        lda a:LI_FIRST
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                  ; first bank * 64 blocks
        sta a:LI_FIRSTBLK
        sta K_P4               ; region_alloc_at input: first block
        lda a:LI_BCOUNT
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                  ; count * 64 blocks
        sta K_P5               ; region_alloc_at input: block count
        jsr region_alloc_at
        bcs li_ba_busy
        lda a:LI_FIRSTBLK
        sta K_P4               ; out: base block
        lda a:LI_PRIM
        sta K_P7               ; out: primary bank
        clc
        rts
li_ba_busy:
        sec
        rts

; li_bm_load: load each type-2 entry blob from the file into its absolute
; bank via fs_read (u32 file offset: multi-bank files exceed 64 KB), then
; zero-fill flags*256 bytes at (bank, off+len) from ZEROBUF via copy24
; (Phase 4.2). Entries at STAGE+LI_BPAY+6*i, in file order. Inputs:
; LI_INO = ino, LI_* statics. Clobbers K_P*/K_L* scratch.
li_bm_load:
        stz a:LI_CUR
        stz a:LI_FOFF
        stz a:LI_FOFFH
li_bl_loop:
        lda a:LI_CUR
        cmp a:LI_BCOUNT
        jcs li_bl_done
        ; X = entry address = STAGE + LI_BPAY + 6*LI_CUR
        lda a:LI_CUR
        asl a
        sta K_TMP2
        asl a
        clc
        adc K_TMP2
        clc
        adc a:LI_BPAY
        clc
        adc #STAGE
        tax
        lda a:$0000,x           ; bank byte (16-bit read, masked)
        and #$00FF
        sta a:LI_CURBANK
        inx                     ; X -> off lo (+1)
        lda a:$0000,x           ; off u16 (+1,+2)
        sta a:LI_CUROFF
        inx
        inx                     ; X -> len lo (+3)
        lda a:$0000,x           ; len u16 (+3,+4)
        sta a:LI_CURLEN
        inx
        inx                     ; X -> flags (+5)
        lda a:$0000,x
        and #$00FF
        sta a:LI_CURFLAGS
        ; fs_read: K_P3=ino, K_P11:K_P4=u32 off, K_P5=len, K_P6=dst bank,
        ; K_P7=dst off
        lda a:LI_INO
        sta K_P3
        lda a:LI_TEXTOFF
        clc
        adc a:LI_FOFF
        sta K_P4
        lda #0
        adc a:LI_FOFFH
        sta K_P11
        lda a:LI_CURLEN
        sta K_P5
        lda a:LI_CURBANK
        sta K_P6
        lda a:LI_CUROFF
        sta K_P7
        jsr fs_read
        ; zero-fill flags*256 bytes at (bank, off+len)
        lda a:LI_CURFLAGS
        beq li_bl_next
        lda a:LI_CUROFF
        clc
        adc a:LI_CURLEN
        sta a:LI_ZOFF
li_zf:   lda #0
        sta K_P1                ; src bank 0
        lda #ZEROBUF
        sta K_P2                ; src off
        lda a:LI_CURBANK
        sta K_P3                ; dst bank
        lda a:LI_ZOFF
        sta K_P4                ; dst off
        lda #256
        sta K_P0                ; count = one 256 B unit
        jsr copy24
        lda a:LI_ZOFF
        clc
        adc #256
        sta a:LI_ZOFF
        dec a:LI_CURFLAGS
        bne li_zf
li_bl_next:
        ; cumulative blob file offset += len (17-bit into LI_FOFF/LI_FOFFH)
        lda a:LI_FOFF
        clc
        adc a:LI_CURLEN
        sta a:LI_FOFF
        lda a:LI_FOFFH
        adc #0
        sta a:LI_FOFFH
        inc a:LI_CUR
        jmp li_bl_loop
li_bl_done:
        rts

; li_patch: apply the TLV type-3 bank patch list (D214). Legacy single-bank
; far-call images carry same-bank LONG relocation bank bytes emitted as 0
; (link-time bank 0); the list follows the primary blob at file offset
; LI_TEXTOFF+LI_TLEN as [count u16][off u16 * count], offsets bank-relative.
; Each site byte is rebased read-modify-write (+= load bank, preserving any
; bank addend). Chunks are read into STAGE (unused here: type-3 images have
; no bank map). All loop state lives in LI_* statics (fs_read clobbers K_L*,
; ledger D12). Input: LI_P3BANK = primary bank (saved at brfix0_18).
; Clobbers K_P*/K_L*/K_PTR, A/X/Y.
li_patch:
        rep #$30
        stz a:LI_P3DONE
        ; list file offset (17-bit) = LI_TEXTOFF + LI_TLEN
        lda a:LI_TEXTOFF
        clc
        adc a:LI_TLEN
        sta a:LI_P3OFF
        lda #0
        adc #0
        sta a:LI_P3OFFH
        ; read the count u16
        lda a:LI_INO
        sta K_P3
        lda a:LI_P3OFF
        sta K_P4
        lda a:LI_P3OFFH
        sta K_P11
        lda #2
        sta K_P5
        lda #0
        sta K_P6
        lda #STAGE
        sta K_P7
        jsr fs_read
        rep #$30
        lda K_L2
        cmp #2
        jcc li_pdone            ; short read: no list
        lda a:STAGE
        sta a:LI_P3COUNT
        jeq li_pdone
        ; advance the list offset past the count word
        lda a:LI_P3OFF
        clc
        adc #2
        sta a:LI_P3OFF
        lda a:LI_P3OFFH
        adc #0
        sta a:LI_P3OFFH
li_ploop:
        lda a:LI_P3DONE
        cmp a:LI_P3COUNT
        jcs li_pdone
        ; chunk entries = min(COUNT-DONE, 64)
        lda a:LI_P3COUNT
        sec
        sbc a:LI_P3DONE
        cmp #65
        bcc li_pchunk
        lda #64
li_pchunk:
        asl a
        sta a:LI_P3CURB         ; bytes this chunk (entries * 2)
        ; read the chunk into STAGE
        lda a:LI_INO
        sta K_P3
        lda a:LI_P3OFF
        sta K_P4
        lda a:LI_P3OFFH
        sta K_P11
        lda a:LI_P3CURB
        sta K_P5
        lda #0
        sta K_P6
        lda #STAGE
        sta K_P7
        jsr fs_read
        rep #$30
        lda K_L2
        cmp a:LI_P3CURB
        jcc li_pdone            ; short read: truncated list, stop
        ; apply: RMW each site byte += load bank
        ldx #0
li_papply:
        cpx a:LI_P3CURB
        bcs li_pchunk_done
        lda a:STAGE,x           ; site offset u16 (bank-relative)
        sta K_PTR
        sep #$20
        lda a:LI_P3BANK
        sta K_PTR+2
        lda [K_PTR]
        clc
        adc a:LI_P3BANK
        sta [K_PTR]
        rep #$30
        inx
        inx
        bra li_papply
li_pchunk_done:
        ; DONE += chunk entries; OFF += chunk bytes
        lda a:LI_P3CURB
        lsr a
        clc
        adc a:LI_P3DONE
        sta a:LI_P3DONE
        lda a:LI_P3OFF
        clc
        adc a:LI_P3CURB
        sta a:LI_P3OFF
        lda a:LI_P3OFFH
        adc #0
        sta a:LI_P3OFFH
        jmp li_ploop
li_pdone:
        rep #$30
        rts

; blk2addr: A = 1 KB block number -> K_P1 = bank, K_P2 = 16-bit offset
blk2addr:
        pha
        asl a
        asl a                   ; block << 10, low 16 bits
        sta K_P2
        pla
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a                   ; block >> 6 = bank
        sta K_P1
        rts

; copy24: K_P0 = count (0 = 65536), K_P1 = src bank, K_P2 = src off,
;          K_P3 = dst bank, K_P4 = dst off. Clobbers A/X/Y, K_TMP/K_TMP2.
copy24:
        rep #$30                ; 16-bit A/X/Y
        lda K_P1
        ora K_P3
        bne c24_slow            ; cross-bank: byte loop (MVN banks are immediates)
        lda K_P0
        dec a                   ; count-1; 0 -> $FFFF = 65536 bytes
        ldx K_P2                ; src off
        ldy K_P4                ; dst off
        phb                     ; MVN sets DBR = dst bank
        mvn $00,$00             ; bank-0 -> bank-0 block move, one instruction (ledger D37)
        plb
        rts
c24_slow:
        lda K_P0
        tax                     ; X = byte counter (0 = 65536, do-while)
        sep #$20                ; 8-bit A: exact byte copy, explicit pointer bytes (ledger D11)
        lda K_P2
        sta K_PTR
        lda K_P2+1
        sta K_PTR+1
        lda K_P1
        sta K_PTR+2
        lda K_P4
        sta K_PTR2
        lda K_P4+1
        sta K_PTR2+1
        lda K_P3
        sta K_PTR2+2
        ldy #0
c24_l:  lda [K_PTR]
        sta [K_PTR2]
        inc K_PTR
        bne c24_a
        inc K_PTR+1
        bne c24_a
        inc K_PTR+2
c24_a:  inc K_PTR2
        bne c24_b
        inc K_PTR2+1
        bne c24_b
        inc K_PTR2+2
c24_b:  dex
        bne c24_l
        rep #$30
        rts

; ================= PROC_RFORK (sig 10) =================
RFMEM=$0001
RFCFDG=$0002
RFNOWAIT=$0004
k_rfork:                        ; Y = flags; parent A = child pid, child A = 0
        tya
        and #$FFF8
        beq brfix0_1
        jmp rf_inval
brfix0_1:
        sty K_L0                ; flags
        jsr slot_alloc
        bcc brfix0_2
        jmp rf_again
brfix0_2:
        lda K_SLOT
        jsr alloc_dp            ; DP page index == slot (frame_build invariant)
        sta K_P3
brfix0_3:
        lda K_SLOT
        sta K_TMP4              ; child slot
        jsr slot_off
        stx K_TMP5              ; 16-bit cell $F0 (ledger D70)
        ; ppid / pid
        lda K_L0
        and #RFNOWAIT
        bne rf_wn0
        ldx K_CUR
        lda a:PCB_POOL+P_PID,x
        bra rf_pp
rf_wn0: lda #0
rf_pp:  ldy K_TMP5
        sta a:PCB_POOL+P_PPID,y
        lda K_NEXT_PID
        sta a:PCB_POOL+P_PID,y
        inc K_NEXT_PID
        bne rf_ni
        inc K_NEXT_PID+1
rf_ni:  ; cwd + dp
        ldx K_CUR
        lda a:PCB_POOL+P_CWD,x
        ldy K_TMP5
        sta a:PCB_POOL+P_CWD,y
        lda K_P3
        sta a:PCB_POOL+P_DP,y
        lda #0
        sta a:PCB_POOL+P_FBASE,y
        ; memory + banks
        lda K_L0
        and #RFMEM
        bne rf_share
        ; Phase 4.2: multi-bank images are position-fixed and own a contiguous
        ; run; the copy-fork path allocates a single 64 KB region, so refuse
        ; to copy-fork them (shared RFMEM forks are unaffected).
        ldx K_CUR
        lda a:PCB_POOL+P_RLEN,x
        cmp #64
        jne rf_again
        jsr region_alloc64      ; K_P4 = base block, K_P7 = bank
        bcc brfix0_4
        jmp rf_again
brfix0_4:
        lda K_P4
        ldy K_TMP5
        sta a:PCB_POOL+P_RBASE,y
        lda #64
        sta a:PCB_POOL+P_RLEN,y
        lda a:PCB_POOL+P_NBREAK,x
        sta a:PCB_POOL+P_NBREAK,y
        lda a:PCB_POOL+P_IMGEND,x
        sta a:PCB_POOL+P_IMGEND,y
        sep #$20
        lda K_P7
        sta a:PCB_POOL+P_DBR,y
        sta a:PCB_POOL+P_PBR,y
        rep #$30
        ; copy parent region content into child region
        ldx K_CUR
        lda a:PCB_POOL+P_RBASE,x
        jsr blk2addr            ; K_P1 = src bank, K_P2 = src off
        lda K_P1
        sta K_L1
        lda K_P2
        sta K_L2
        lda K_P4                ; child base block
        jsr blk2addr
        lda K_P1
        sta K_P3                ; dst bank
        lda K_P2
        sta K_P4                ; dst off
        lda K_L1
        sta K_P1                ; src bank
        lda K_L2
        sta K_P2                ; src off
        ldx K_CUR
        lda a:PCB_POOL+P_RLEN,x
        jsr cnt_sh10
        sta K_P0                ; count (0 = 65536)
        jsr copy24
        bra rf_dpcopy
rf_share:
        ldx K_CUR
        lda a:PCB_POOL+P_RBASE,x
        ldy K_TMP5
        sta a:PCB_POOL+P_RBASE,y
        lda a:PCB_POOL+P_RLEN,x
        sta a:PCB_POOL+P_RLEN,y
        lda a:PCB_POOL+P_NBREAK,x
        sta a:PCB_POOL+P_NBREAK,y
        lda a:PCB_POOL+P_IMGEND,x
        sta a:PCB_POOL+P_IMGEND,y
        sep #$20
        lda a:PCB_POOL+P_DBR,x
        ldy K_TMP5
        sta a:PCB_POOL+P_DBR,y
        lda a:PCB_POOL+P_PBR,x
        sta a:PCB_POOL+P_PBR,y
        rep #$30
rf_dpcopy:
        ; copy DP page: parent DP -> child DP (K_P3), 256 B, bank 0
        ldx K_CUR
        lda a:PCB_POOL+P_DP,x
        sta K_P2                ; src off
        lda #0
        sta K_P1                ; src bank
        lda K_P3
        sta K_P4                ; dst off
        sta K_P3
        lda #0
        sta K_P3
        lda #256
        sta K_P0
        jsr copy24
        ; fd refcounts: child cells were copied; refcount each open OFT entry
        ldx K_CUR
        lda a:PCB_POOL+P_DP,x
        sta K_TMP
        ldy #0
rf_fdl: cpy #16
        bcs rf_fdone
        lda K_TMP
        clc
        adc #FDTBL
        sta K_TMP2
        tya
        asl a
        clc
        adc K_TMP2
        sta K_TMP2
        phy
        ldy #0
        lda (K_TMP2),y
        ply
        cmp #$00FF
        beq rf_fn
        and #$00FF
        tax
        jsr oft_ref_inc
rf_fn:  iny
        bra rf_fdl
rf_fdone:
        lda K_L0
        and #RFCFDG
        beq rf_stk
        ; RFCFDG: zero child fd cells (refcounts were taken above; drop them)
        ldy K_TMP5
        lda a:PCB_POOL+P_DP,y
        sta K_TMP
        ldy #0
rf_fz:  cpy #16
        bcs rf_stk
        tya
        asl a
        clc
        adc #FDTBL
        clc
        adc K_TMP
        sta K_TMP2
        phy
        ldy #0
        lda (K_TMP2),y
        cmp #$00FF
        beq rf_fz2
        and #$00FF
        tax
        jsr oft_ref_dec
rf_fz2: phy
        ldy #0
        lda #$00FF
        sta (K_TMP2),y
        ply
        iny
        bra rf_fz
rf_stk:  ; copy stack frame: [S .. parent_top) -> child slice; patch A=0,Y=0
        ; parent top = STK_POOL + curslot*$200 + $200
        ldx K_CUR
        lda a:PCB_POOL+P_SP,x
        sta K_P4                ; parent saved sp (frame base)
        ; count = top - S  (S at handler entry includes jsr ret; copy from S)
        tsc
        sta K_P5
        lda #STK_POOL+$200
        sec
        sbc K_P5
        ; add curslot*$200
        ldx K_CUR
        ; curslot = K_CUR / 48 ... easier: K_CUR is offset; slot = offset/$30
        lda K_CUR
        ; offset / $30: use loop
        ldx #0
rf_cs:  cmp #48
        bcc rf_cs_d
        sec
        sbc #48
        inx
        bra rf_cs
rf_cs_d:txa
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
        adc #STK_POOL+$200
        sec
        sbc K_P5
        sta K_P0                ; count
        cmp #$0200              ; frame deeper than one $200 slice: cap the count only --
        bcc rf_ck               ; src stays at the frame base S, else the child slice
        lda #$0200              ; underflows into the parent's (ledger D75)
        sta K_P0                ; count = $200
rf_ck:  ; child frame = switch_out layout [DBR 1, X 2-3, Y 4-5, A 6-7, P 8,
        ; PC 9-10, PBR 11]; parent COP frame has a dispatch ret word at S+1-2
        ; instead of DBR: copy from S+3 to child_sp+2, store DBR at sp+1 (D75)
        lda #0
        sta K_P1                ; src bank
        lda K_P5
        clc
        adc #3
        sta K_P2                ; src off = S+3
        lda K_P0
        sec
        sbc #3
        sta K_P0                ; len = count-3
        lda K_TMP4
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; child slot * $200
        clc
        adc #STK_POOL+$200      ; child_top
        sec
        sbc K_P0
        sec
        sbc #1
        sta K_P4                ; dst = child_top - len - 1 = child_sp + 2
        sec
        sbc #2
        sta K_TMP2              ; child sp = child_top - count
        lda #0
        sta K_P3                ; dst bank
        jsr copy24              ; clobbers A/X/Y, K_TMP/K_TMP2 -- use K_P4 (= child_sp+2)
        lda K_P4
        sec
        sbc #1
        sta K_TMP
        sep #$20
        ldy #0
        lda a:KDP+K_CDBR
        sta (K_TMP),y           ; DBR at child_sp+1
        rep #$30
        ; patch child frame: A (sp+6) = 0, Y (sp+4) = 0
        lda K_P4
        clc
        adc #2
        sta K_TMP               ; = child_sp+4
        ldy #0
        lda #0
        sta (K_TMP),y           ; Y at child_sp+4-5
        ldy #2
        sta (K_TMP),y           ; A at child_sp+6-7
        ; PCB sp
        ldy K_TMP5
        lda K_P4
        sec
        sbc #2
        sta a:PCB_POOL+P_SP,y   ; child_sp = K_P4-2
        sep #$20
        lda #S_READY
        sta a:PCB_POOL+P_STATE,y
        rep #$30
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,y
        inc K_SLOTS
        ldx K_TMP5
        jsr rq_link_tail
        lda K_NEXT_PID
        sec
        sbc #1                  ; child pid (we incremented after storing)
        sts 7                 ; parent A = child pid
        clc
        rts
rf_inval:
        lda #EINVAL
        sec
        rts
rf_again:
        lda #EAGAIN
        sec
        rts

; cnt_sh10: A = blocks -> A = blocks << 10 (low 16 bits)
cnt_sh10:
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        rts

; oft_ref_inc: X = OFT index
oft_ref_inc:
        jsr oft_index
        sep #$20
        inc a:OFT_POOL+O_REF,x
        rep #$30
        rts

; ================= PROC_NEW (sig 0) + o65 loader (canvas 10b/19) =================
; A = name (DBR-off, 8-char), X = argv, Y = argc -> A = pid
k_new:
        sta K_P0
        stx a:LI_SARGV          ; argv (D217: statics; K_P10/K_P11 are fs_read
        sty a:LI_SARGC          ; scratch and die inside load_image, ledger D18)
        ; a name with a leading '/' is a direct path; else /bin/<name>.x65
        sep #$20
        ldy #0
        lda (K_P0),y
        cmp #'/'
        beq kn_abs
        rep #$30
        jsr build_bin_path
        bcs kn_err
        bra kn_go
kn_abs: rep #$30
        jsr build_abs_path      ; PATHBUF = <name>.x65 (ledger D58)
        bcs kn_err
kn_go:  ; stash the 8-char name into the parent's scratch page +$70 so
        ; load_image can stamp it into the child's page (K_P0 dies there)
        lda K_CUR
        cmp #$FFFF
        beq kn_gonm             ; boot (no current task): nothing to stage
        jsr slot_page           ; A = parent scratch page (clobbers A,X)
        clc
        adc #$70
        tax
        ldy #0
kn_ns:  lda (K_P0),y
        sep #$20
        sta a:$0000,x
        rep #$30
        inx
        iny
        cpy #8
        bne kn_ns
kn_gonm: jsr fs_lookup_path      ; K_P3 = ino, C=1
        bcs kn_enoent
        jsr load_image
        bcs kn_err
        lda K_P8
        sts 7                 ; A = pid
        clc
        rts
kn_enoent:
        jmp ko_enoent
kn_err: lda K_P9
        sec
        rts

; build_bin_path: name at (K_P0),y -> PATHBUF = "/bin/<name>.x65"
build_bin_path:
        sep #$20                ; byte-wise string copy
        lda #<PATHBUF
        sta K_TMP
        lda #>PATHBUF
        sta K_TMP+1
        ldx #0
bb_p:   lda path_pre,x
        beq bb_n
        ldy #0
        sta (K_TMP),y
        inc K_TMP
        bne bb_p2
        inc K_TMP+1
bb_p2:  inx
        bra bb_p
bb_n:   ldy #0
bb_c:   cpy #8
        bcs bb_x
        lda (K_P0),y
        beq bb_x
        cmp #' '
        beq bb_x
        sta (K_TMP),y           ; dest = K_TMP+y (K_TMP stays put; y advances)
        iny
        bra bb_c
bb_x:   tya                     ; advance K_TMP past the copied name
        clc
        adc K_TMP
        sta K_TMP
        ldx #0
bb_s:   lda path_suf,x
        beq bb_z
        ldy #0
        sta (K_TMP),y
        inc K_TMP
        bne bb_s2
        inc K_TMP+1
bb_s2:  inx
        bra bb_s
bb_z:   ldy #0
        lda #0
        sta (K_TMP),y
        rep #$30
        clc
        rts
path_pre: .byte "/bin/",0
path_suf: .byte ".x65",0

; build_abs_path: name at (K_P0),y -> PATHBUF = "<name>.x65" (no /bin/ prefix)
build_abs_path:
        sep #$20
        lda #<PATHBUF
        sta K_TMP
        lda #>PATHBUF
        sta K_TMP+1
        ldy #0
ba_c:   lda (K_P0),y
        beq ba_x
        cmp #' '
        beq ba_x
        sta (K_TMP),y
        inc K_TMP
        bne ba_c2
        inc K_TMP+1
ba_c2:  iny
        bra ba_c
ba_x:   tya
        clc
        adc K_TMP
        sta K_TMP
        ldx #0
ba_s:   lda path_suf,x
        beq ba_z
        ldy #0
        sta (K_TMP),y
        inc K_TMP
        bne ba_s2
        inc K_TMP+1
ba_s2:  inx
        bra ba_s
ba_z:   ldy #0
        lda #0
        sta (K_TMP),y
        rep #$30
        clc
        rts

; load_image: K_P3 = ino -> K_L9 = pid, C=1 (K_P9 = errno)
load_image:
        lda K_P3
        sta K_L8                ; ino (fs_read clobbers K_L0, ledger D12)
        sta a:LI_INO            ; Phase 4.2: static copy, immune to fs clobbers
        rep #$30
        ; zero the staging window so a short read leaves $00 terminators and
        ; the TLV walk always terminates inside it (Phase 4.2)
        ldx #0
li_zst: stz a:STAGE,x
        inx
        inx
        cpx #144
        bcc li_zst
        ; read header + full TLV into STAGE (144 B; was 32 B in Phase 4.2)
        lda #0
        sta K_P4
        lda #144
        sta K_P5
        lda #0
        sta K_P6
        lda #STAGE
        sta K_P7
        jsr fs_read16           ; returns bytes read in K_L2 (no carry signaling)
brfix0_5:
        sep #$20                ; header fields are bytes (ledger D11)
        ; validate magic $01,$00,"o65"
        lda a:STAGE
        cmp #$01
        beq brfix0_6
        jmp li_enoexec
brfix0_6:
        lda a:STAGE+1
        beq brfix0_7
        jmp li_enoexec
brfix0_7:
        lda a:STAGE+2
        cmp #$6F
        beq brfix0_8
        jmp li_enoexec
brfix0_8:
        lda a:STAGE+3
        cmp #$36
        beq brfix0_9
        jmp li_enoexec
brfix0_9:
        lda a:STAGE+4
        cmp #$35
        beq brfix0_10
        jmp li_enoexec
brfix0_10:
        ; mode word: require CPU65816(15), simple(11), bsszero(9); reject obj(12), bit13
        lda a:STAGE+7
        tay
        and #$10
        beq brfix0_11
        jmp li_enoexec
brfix0_11:
        tya
        and #$08
        bne brfix0_12
        jmp li_enoexec
brfix0_12:
        tya
        and #$02
        bne brfix0_13
        jmp li_enoexec
brfix0_13:
        tya
        and #$80
        bne brfix0_14
        jmp li_enoexec
brfix0_14:
        tya
        and #$20
        beq brfix0_15
        jmp li_enoexec
brfix0_15:
        lda a:STAGE+6
        and #$F0
        beq bf0_0          ; CPU2 subtype must be native (0000)
        jmp li_enoexec
bf0_0:
        rep #$30
        ; tlen -> K_L1 and LI_TLEN (16-bit load/store: K_L cells are 2 B apart,
        ; ledger D13); LI_TLEN survives the fs_read clobbers (ledger D12)
        lda a:STAGE+$0A
        sta K_L1
        sta a:LI_TLEN
        ; ---- TLV walk (Phase 4.2): dynamic [len][type][payload] records,
        ; skipping unknown types, capturing type-1 heap/entry and the type-2
        ; bank map, and deriving the text offset from the terminator position
        ; (replaces the hardcoded STAGE+27..+31 reads and the stop-after-
        ; type-1 behavior). Runs in 16-bit mode; byte fields are extracted
        ; with and #$00FF because a 16-bit read also touches the next byte.
        stz a:LI_HEAP
        stz a:LI_ENTRY
        stz a:LI_TEXTOFF
        stz a:LI_HASBM
        stz a:LI_HASP3
        stz a:LI_BCOUNT
        stz a:LI_BPAY
        stz a:LI_RECLEN
        ldy #26
li_tlv:  cpy #143
        jcs li_enoexec          ; len byte must stay inside the staging window
        lda a:STAGE,y
        and #$00FF
        beq li_tlv_done         ; len 0 = terminator; Y = terminator position
        sta a:LI_RECLEN
        ; the whole record (len+type+payload) must fit the staging window so
        ; no capture read can touch past STAGE+143
        tya
        clc
        adc a:LI_RECLEN
        inc a                   ; A = last payload byte index + 1
        cmp #144
        jcs li_enoexec
        iny                     ; Y -> type byte
        cpy #143
        jcs li_enoexec          ; type byte read must not touch STAGE+144
        lda a:STAGE,y
        and #$00FF
        cmp #1
        beq li_t1
        cmp #2
        beq li_t2
        cmp #3
        beq li_t3
        bra li_next             ; unknown type: skip payload
li_t1:   ; payload at Y+1: heap u16, entry u16 (record fit checked above)
        tya
        inc a
        tax                     ; X = payload offset
        lda a:STAGE,x           ; heap u16
        sta a:LI_HEAP
        inx
        inx
        lda a:STAGE,x           ; entry u16
        sta a:LI_ENTRY
        bra li_next
li_t2:   ; payload at Y+1: count u8, then count 6-byte bank entries
        tya
        inc a
        tax
        lda a:STAGE,x
        and #$00FF              ; count byte
        sta a:LI_BCOUNT
        cmp #17
        jcs li_enoexec          ; more than 16 banks -> corrupt
        inx
        stx a:LI_BPAY           ; STAGE offset of entry[0]
        lda #1
        sta a:LI_HASBM
        bra li_next
li_t3:   ; D214: payload at Y+1: version byte (0). The patch list itself
        ; follows the primary bank blob at file offset LI_TEXTOFF+LI_TLEN.
        lda #1
        sta a:LI_HASP3
        bra li_next
li_next: ; Y at type byte; next record len byte at Y+1+len
        tya
        clc
        adc a:LI_RECLEN
        inc a
        tay
        jmp li_tlv
li_tlv_done:
        ; first bank blob file offset = terminator position + 1
        tya
        inc a
        sta a:LI_TEXTOFF
        ; validate the bank map before any slot/region is allocated, so a
        ; corrupt image cannot leak them (Phase 4.2)
        lda a:LI_HASBM
        beq li_novm
        jsr li_bm_validate
li_novm:
        ; allocate slot / dp / region
        jsr slot_alloc
        bcc brfix0_16
        jmp li_eagain
brfix0_16:
        lda K_SLOT
        sta K_TMP3              ; slot number (K_L* clobbered by fs_read, ledger D12)
        jsr alloc_dp            ; A = dp page = slot*$100+DP_POOL (frame_build invariant)
        sta K_P3
brfix0_17:
        lda K_P3
        sta K_TMP4              ; dp page
        ; --- region allocation (Phase 4.2) ---
        lda a:LI_HASBM
        bne li_bmregion
        jsr region_alloc64      ; legacy: any free 64 KB region
        bcc brfix0_18
        jmp li_enomem
li_bmregion:
        jsr li_bm_alloc         ; fixed contiguous run named by the bank map
        bcc brfix0_18
        jmp li_enomem           ; named banks busy
brfix0_18:
        lda K_P4
        sta K_P9                ; base block
        lda K_P7
        sta K_P8                ; primary bank
        sta a:LI_P3BANK         ; D214: preserve for the patch pass
        ; --- blob load (Phase 4.2) ---
        lda a:LI_HASBM
        bne li_bmload
        ; legacy single-blob load (unchanged semantics; offsets from the
        ; walk-captured cells instead of hardcoded STAGE reads)
        lda a:LI_INO
        sta K_P3
        lda a:LI_TLEN
        sta K_P5                ; len = tlen (u16)
        lda a:LI_TEXTOFF
        sta K_P4                ; off lo = first blob file offset
        lda K_P8
        sta K_P6                ; dst bank = primary
        lda #0
        sta K_P7                ; dst off = 0 (u16)
        sep #$20
        stz K_P4+1              ; off hi = 0 (8-bit store: 16-bit sta would hit K_P5 lo)
        rep #$30
        lda a:LI_INO
        sta K_P3
        jsr fs_read16           ; no carry signaling
        bra brfix0_19
li_bmload:
        jsr li_bm_load          ; per-entry blobs + zero-fill (routine)
brfix0_19:
        ; D214: rebase same-bank LONG-reloc bank bytes for legacy single-bank
        ; far-call images (TLV type-3 patch list); no-op otherwise
        lda a:LI_HASP3
        beq li_nopatch
        lda a:LI_HASBM
        bne li_nopatch
        jsr li_patch
        lda a:LI_P3BANK
        sta K_P8                ; restore (fs_read may clobber K_P8)
li_nopatch:
        ; zero heap tail [tlen, tlen+heap) in the PRIMARY bank from ZEROBUF;
        ; tlen/heap come from the walk-captured cells (Phase 4.2: the old
        ; hardcoded STAGE+27/+28 reads are gone)
        lda a:LI_TLEN
        sta K_L6                ; cur off in primary bank = tlen
        lda a:LI_HEAP
        sta K_L7                ; remaining = heap
li_zl:  lda K_L7
        beq li_pcbfill
        lda #512
        cmp K_L7
        bcs li_zn
        lda K_L7
li_zn:  sta K_P0                ; count n
        lda #0
        sta K_P1                ; src bank
        lda #ZEROBUF
        sta K_P2                ; src off
        lda K_P8
        sta K_P3                ; dst bank
        lda K_L6
        sta K_P4                ; dst off
        jsr copy24
        lda K_P0
        clc
        adc K_L6
        sta K_L6
        lda K_L7
        sec
        sbc K_P0
        sta K_L7
        bra li_zl
li_pcbfill:
        ; --- PCB ---
        lda K_TMP3
        sta K_SLOT
        lda K_TMP4
        sta K_L6                ; dp page
        lda K_P9
        sta K_L4                ; base block
        lda K_P8
        sta K_L5                ; bank
        jsr slot_off
        stx K_TMP5              ; 16-bit cell $F0 (ledger D70)
        lda K_NEXT_PID
        sta a:PCB_POOL+P_PID,x
        sta K_P8                ; pid out
        inc K_NEXT_PID
        bne li_ni
        inc K_NEXT_PID+1
li_ni:  ldx K_CUR
        lda a:PCB_POOL+P_PID,x
        pha                     ; parent pid
        jsr slot_off            ; X = child slot offset (K_SLOT still intact);
        txa                     ; (K_TMP5 is a clean 16-bit cell since ledger D70; kept)
        tay                     ; txa kept from the D29 workaround
        pla
        sta a:PCB_POOL+P_PPID,y
        ldx K_CUR
        cpx #$FFFF
        bne li_cwd_par
        lda K_FS_ROOT
        bra li_cwd_set
li_cwd_par:
        lda a:PCB_POOL+P_CWD,x
li_cwd_set:
        sta a:PCB_POOL+P_CWD,y  ; Y still holds the child slot offset
        lda #0
        sta a:PCB_POOL+P_FBASE,y
        lda K_L4
        sta a:PCB_POOL+P_RBASE,y
        ; Phase 4.2: multi-bank images own a contiguous run of 64*count blocks
        lda a:LI_HASBM
        beq li_rlen64
        lda a:LI_BCOUNT
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                  ; 64 * count blocks
        bra li_rlen_set
li_rlen64:
        lda #64
li_rlen_set:
        sta a:PCB_POOL+P_RLEN,y
        lda a:LI_TLEN
        clc
        adc a:LI_HEAP
        sta a:PCB_POOL+P_NBREAK,y
        sta a:PCB_POOL+P_IMGEND,y
        lda K_L6
        sta a:PCB_POOL+P_DP,y
        sep #$20
        lda K_L5
        sta a:PCB_POOL+P_DBR,y
        sta a:PCB_POOL+P_PBR,y
        lda #S_READY
        sta a:PCB_POOL+P_STATE,y
        rep #$30
        lda #QUANTUM_TICKS
        sta a:PCB_POOL+P_QUAN,y
        inc K_SLOTS
        ; stamp the child's 8-char name into its scratch page +$60, staged by
        ; k_new in the parent's page +$70 (zero it for the boot caller)
        lda K_CUR
        cmp #$FFFF
        beq li_nmz
        jsr slot_page           ; A = parent scratch page (clobbers A,X)
        clc
        adc #$70
        sta K_TMP
        lda K_TMP5
        jsr slot_page           ; A = child scratch page (K_TMP5 = slot offset)
        clc
        adc #$60
        tax                     ; X = child page+$60
        ldy #0
        sep #$20
li_nm:  lda (K_TMP),y
        sta a:$0000,x
        inx
        iny
        cpy #8
        bne li_nm
        rep #$30
        bra li_nmd
li_nmz: lda K_TMP5
        jsr slot_page
        clc
        adc #$60
        tax
        lda #0
        ldy #8
        sep #$20
li_nmz2: sta a:$0000,x
        inx
        dey
        bne li_nmz2
        rep #$30
li_nmd:
        ; --- DP page: zero, then identity + fd table ---
        lda K_L6
        sta K_TMP
        sep #$30                ; 8-bit A and index: iny wraps at 256 (ledger D11)
        ldy #0
        lda #0
li_dpz: sta (K_TMP),y
        iny
        bne li_dpz
        rep #$30
        ; fd cells (u16, $FFFF = closed) at DP+$40..$5F; the child inherits the
        ; caller's fd 0/1/2 (stdin/stdout/stderr, canvas 17) so shell-wired
        ; redirection/pipeline ends reach external commands; cells 3-15 start
        ; closed -- inheriting raw pipe fds would keep pipe endpoint references
        ; alive and readers would never see EOF (ledger D21)
        ldy #0
li_fd:  tya
        asl a
        clc
        adc K_L6
        clc
        adc #FDTBL
        sta K_TMP2
        phy
        ldy #0
        lda #$00FF
        sta (K_TMP2),y
        ply
        iny
        cpy #16
        bne li_fd
        ; at boot (K_CUR=$FFFF) the caller "fd table" K_FDP=KDP+$40 aliases
        ; kernel statics (K_SB_* at $43+), so bind con directly like the P_CWD
        ; boot special-case above (ledger D21)
        ldy #0
        ldx K_CUR
        cpx #$FFFF
        bne li_fdc
        lda K_L6
        clc
        adc #FDTBL
        sta K_TMP
        ldy #0
        lda #0
        sta (K_TMP),y
        ldy #2
        sta (K_TMP),y
        ldy #4
        sta (K_TMP),y
        lda #3
        sta K_P0
li_cr:  lda #0
        tax
        jsr oft_ref_inc
        dec K_P0
        bne li_cr
        bra li_fd_done
li_fdc: phy                   ; save loop counter BEFORE tay modifies Y (D80 fix:
                              ; the old code pushed Y after doubling, so the loop
                              ; counter went 0->1->3 and fd 2 was never copied)
        tya
        asl a
        tay                   ; Y = 2*fd
        lda (K_FDP),y         ; caller fd cell (u16 OFT index)
        sta K_P0
        tya                   ; A = 2*fd for child cell address
        clc
        adc K_L6
        clc
        adc #FDTBL
        sta K_TMP2            ; child cell addr (bank 0)
        ldy #0
        lda K_P0
        sta (K_TMP2),y
        cmp #$00FF            ; closed-cell value (matches li_fd init + fd_to_oft)
        beq li_fdnr
        tax                   ; X = OFT index (oft_ref_inc clobbers K_TMP/K_TMP2/X)
        jsr oft_ref_inc
li_fdnr: ply                  ; restore loop counter
        iny
        cpy #3
        bne li_fdc
li_fd_done:
        ; cwd = "/" at DP $60 (16-bit store writes '/',0)
        lda K_L6
        clc
        adc #$60
        sta K_TMP
        ldy #0
        lda #'/'
        sta (K_TMP),y
        ; pid/ppid/argc/argv cells (canvas 17)
        rep #$30
        lda a:LI_SARGV
        sta K_L8                ; argv table offset (statics survive fs_read)
        lda a:LI_SARGC
        sta K_L9                ; argc
        lda K_L6
        clc
        adc #$0C
        sta K_TMP
        ldy #0
        lda K_P8
        sep #$20
        sta (K_TMP),y           ; DP+$0C = pid lo
        ldx K_CUR
        lda a:PCB_POOL+P_PID,x
        pha                     ; parent pid: lda K_L6 below would clobber A (ledger D72)
        lda K_L6
        clc
        adc #$0D
        sta K_TMP
        pla
        sta (K_TMP),y           ; DP+$0D = ppid lo
        lda K_L6
        clc
        adc #$10
        sta K_TMP
        lda K_L9
        sta (K_TMP),y           ; DP+$10 = argc
        rep #$30
        lda K_L6
        clc
        adc #$12
        sta K_TMP
        lda #$00E0
        ldy #0
        sta (K_TMP),y           ; DP+$12 = argv table offset in child DP ($E0)
        ; --- argv copy: K_L8 = argv table offset (caller-DP-relative, u16 string
        ; offsets), K_L9 = argc. Strings land at child DP $70.., table at $E0.. ---
        ldx K_CUR
        lda a:PCB_POOL+P_DP,x
        sta K_P0                ; caller DP base (bank 0)
        lda K_L8
        clc
        adc K_P0
        sta K_P2                ; src argv table (bank-0 address)
        lda K_L6
        clc
        adc #$0070
        sta K_P1                ; child string cursor (absolute bank-0: handlers run DBR=0)
        ldy #0
li_av:  cpy K_L9
        bcs li_av_d
        sty K_P4                ; save arg index (y gets reused as string index)
        tya
        asl a
        clc
        adc K_P2
        sta K_TMP               ; K_TMP = src table entry addr (bank 0); was stx (ledger D18)
        ldy #0
        lda (K_TMP),y           ; src string DP offset (u16)
        clc
        adc K_P0
        sta K_TMP2              ; src string bank-0 address
        lda K_L6
        clc
        adc #$00E0
        sta K_TMP
        lda K_P4
        asl a
        clc
        adc K_TMP
        sta K_TMP               ; K_TMP = child table entry addr (bank 0); was stx (ledger D18)
        ldy #0
        lda K_P1
        sec
        sbc K_L6
        sta (K_TMP),y           ; child table[argi] = child string DP offset
        lda K_P1
        sta K_TMP               ; dest cursor (absolute bank-0)
        ldy #0
li_avc: sep #$20                ; byte-wise copy, single index: a 16-bit access
        lda (K_TMP2),y          ; with ptr+y both advancing misses an odd-offset
        sta (K_TMP),y           ; NUL (stale bytes past it decide termination)
        rep #$30
        beq li_avn
        iny
        tya
        clc
        adc K_P1
        sec
        sbc K_L6
        cmp #$00E0              ; strings must not overrun the argv table at DP $E0
        bcs li_avt              ; (or the next task's DP page past $FF) (ledger D72)
        bra li_avc
li_avt: sep #$20
        lda #0
        sta (K_TMP),y           ; terminate truncated string
        rep #$30
li_avn: tya                     ; y = NUL index; next word starts after it
        clc
        adc K_P1
        inc a
        sta K_P1
        ldy K_P4
        iny
        bra li_av
li_av_d:
        ; --- start frame: entry PC, bank, X=argv, Y=argc, A=0 ---
        ; K_L7 is the heap-zero counter here; the slot lives in K_TMP3 (brfix0_16).
        ; Entry offset comes from the walk-captured LI_ENTRY cell (Phase 4.2:
        ; the old STAGE+30/+31 reload is gone; K_L5 = primary bank).
        lda a:LI_ENTRY
        sta K_L3
        lda K_TMP3
        sta K_SLOT
        lda K_L5
        sta K_TMP3
        lda K_L3
        jsr frame_build         ; preserves K_SLOT/K_TMP3 (writes K_TMP only)
        jsr slot_off
        lda a:PCB_POOL+P_SP,x
        sta K_TMP
        ldy #2
        lda #$00E0
        sta (K_TMP),y           ; frame X = argv table (child DP $E0)
        ldy #4
        lda K_L9
        sta (K_TMP),y           ; frame Y = argc
        jsr rq_link_tail
        clc
        rts
li_enoexec:
        rep #$30                ; magic-check block is 8-bit; error paths assume 16-bit
        lda #ENOEXEC
        sta K_P9
        sec
        rts
li_eagain:
        rep #$30
        lda #EAGAIN
        sta K_P9
        sec
        rts
li_enomem:
        rep #$30
        lda #ENOMEM
        sta K_P9
        sec
        rts
li_eio: rep #$30
        lda #EIO
        sta K_P9
        sec
        rts

; ================= IPC (canvas 10/10d) =================
k_rendz:                        ; sig 20: A = tag, X = value
        sta K_P0
        stx K_P1
        lda K_RENDZ_HEAD
        cmp #$FFFF
        beq kr_block
        sta K_TMP               ; prev
        tax                     ; cur
kr_l:   lda a:PCB_POOL+P_WCHAN,x
        and #$7FFF
        cmp K_P0
        beq kr_found
        lda a:PCB_POOL+P_RLINK,x
        cmp #$FFFF
        beq kr_block
        sta K_TMP
        tax
        bra kr_l
kr_found:
        lda K_TMP
        cmp #$FFFF
        bne kr_unp
        lda a:PCB_POOL+P_RLINK,x
        sta K_RENDZ_HEAD
        bra kr_go
kr_unp: lda a:PCB_POOL+P_RLINK,x
        ldy K_TMP
        sta a:PCB_POOL+P_RLINK,y
kr_go:  lda a:PCB_POOL+P_WARG,x
        sta K_P2                ; peer value (what they sent)
        lda a:PCB_POOL+P_PID,x
        sta K_P3                ; peer pid
        ; deliver my value/pid into the peer's PCB for its resume
        stx K_TMP2
        lda K_P1
        sta a:PCB_POOL+P_WARG,x  ; peer P_WARG = my value
        ldx K_CUR
        lda a:PCB_POOL+P_PID,x
        ldx K_TMP2
        sta a:PCB_POOL+P_WDELTA,x ; peer P_WDELTA = my pid
        jsr wake_slot
        lda K_P2
        sts 7                 ; A = peer value
        lda K_P3
        sts 5                 ; Y = peer pid
        clc
        rts
kr_block:
        ldx K_CUR
        lda K_P0
        ora #$8000
        sta a:PCB_POOL+P_WCHAN,x
        lda K_P1
        sta a:PCB_POOL+P_WARG,x
        lda K_RENDZ_HEAD
        sta a:PCB_POOL+P_RLINK,x
        stx K_RENDZ_HEAD
        sep #$20
        lda #S_WAIT
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        lda #kr_resume
        sta K_TMP3
        jmp k_block_at
kr_resume:                       ; peer delivered value/pid in our PCB
        ; S already at the COP handler-entry frame base (cop_resume's sbc #10)
        ldx K_CUR
        lda a:PCB_POOL+P_WARG,x
        sts 7                 ; A = peer value
        lda a:PCB_POOL+P_WDELTA,x
        sts 5                 ; Y = peer pid
        clc
        jmp switch_out

k_note:                         ; sig 22: A = pid, X = note value
        sta K_P1
        stx K_P2
        jsr find_by_pid
        bcs kn_esrch
        stx K_TMP2
        lda a:PCB_POOL+P_DP,x
        clc
        adc #$0E
        sta K_TMP
        ldy #0
        sep #$20
        lda #1
        sta (K_TMP),y           ; note-pending = 1
        rep #$30                ; 16-bit: the 8-bit address math below read only
        lda a:PCB_POOL+P_DP,x   ; P_DP's low byte and left K_TMP's high byte
        clc                     ; stale after the stray K_P2 store (D85)
        adc #$14
        sta K_TMP
        sep #$20
        lda K_P2
        sta (K_TMP),y           ; note value
        rep #$30
        ldx K_TMP2
        lda a:PCB_POOL+P_STATE,x
        cmp #S_WAIT
        bne kn_ok
        stx K_TMP2
        lda #0
        sta K_P0
        sta K_P1
        ldx K_TMP2
        jsr patch_frame
        jsr wake_slot
kn_ok:  clc
        rts
kn_esrch:
        lda #ESRCH
        sec
        rts

kc_ctl_extended:
        cmp #10
        beq kc_getstat
        cmp #11
        beq kc_dstrace_off
        cmp #12
        beq kc_dstrace1
        cmp #13
        beq kc_dstrace2
        cmp #CTL_SETMTIME
        beq kc_setmtime
        lda #ENOSYS
        sec
        rts
kc_setmtime:
        ldx K_L3
        lda a:OFT_POOL+O_INO,x
        pha
        sta K_P3
        jsr fs_inode_read
        jsr fs_stamp_mtime
        pla
        sta K_P3
        jsr fs_inode_write
        clc
        rts
kc_ctl_extended_end:

kc_dstrace_off:
        stz a:KDP+K_TRACE
        stz a:KDP+K_TCOUNT
        clc
        rts
kc_dstrace1:
        lda #1
        sta a:KDP+K_TRACE
        clc
        rts
kc_dstrace2:
        lda #2
        sta a:KDP+K_TRACE
        clc
        rts

kc_getstat:
        ldx K_L3
        lda a:OFT_POOL+O_INO,x
        pha
        sta K_P3
        jsr fs_inode_read
        lda a:KDP+K_CDP
        clc
        adc #$08
        tay
        ldx #INOBUF
        lda #7
        mvn $00,$00
        lda a:KDP+K_CDP
        clc
        adc #$10
        tay
        ldx #(INOBUF+32)
        lda #3
        mvn $00,$00
        pla
        sts 7
        clc
        rts
kc_getstat_end:

        .res $C7A-(kc_getstat_end-kc_getstat)-(kc_ctl_extended_end-kc_ctl_extended) ; retain
                                ; the old layout padding; code now ends below $C000
                                ; and build.sh checks the actual $DF00 I/O window

; ================= MEM (canvas 10d/10e) =================
; ks_top: -> K_P3 = top lo, K_P4 = top hi (top = (rbase+rlen) << 10)
ks_top:
        ldx K_CUR
        lda a:PCB_POOL+P_RBASE,x
        clc
        adc a:PCB_POOL+P_RLEN,x
        pha
        asl a
        asl a
        xba
        and #$FC00
        sta K_P3
        pla
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        sta K_P4
        rts

; ---- Far-heap access (D205) ---------------------------------------------
; 24-bit descriptor contract: a far address is P_FBASE << 16 | offset16
; (bank + offset, never a bit-15 tagged pointer); heap length is
; P_FLEN * 64 KiB. Allocation/teardown reuse MEM_SBRK/MEM_SHRINK and
; exit_sweep unchanged; these two calls only move bytes between the
; caller's image bank and its far heap.
;
; far_check: A = offset, Y = length -> C=0 ok, C=1 with A = errno.
; Saves offset in K_L0, length in K_L1; clobbers K_L2/K_L3 and X.
far_check:
        sta K_L0
        sty K_L1
        ldx K_CUR
        lda a:PCB_POOL+P_FLEN,x
        and #$00FF
        beq fc_nomem              ; no far heap allocated
        sta K_L2                  ; banks
        lda K_L0
        clc
        adc K_L1
        sta K_L3                  ; sum low word
        bcc fc_ok                 ; sum < 64 KiB <= any nonempty heap
        lda K_L2
        cmp #2
        bcs fc_ok                 ; >= 2 banks: sum < 128 KiB always fits
        lda K_L3
        bne fc_inval              ; 1 bank: sum must not exceed 64 KiB
fc_ok:  clc
        rts
fc_inval:
        lda #EINVAL
        sec
        rts
fc_nomem:
        lda #ENOMEM
        sec
        rts

; k_fread (54): A = far offset, X = image (DBR) destination, Y = length.
; Copies far heap -> image bank. User A/X/Y preserved (no frame results).
k_fread:
        stx K_L4                  ; image address (far_check clobbers X)
        jsr far_check
        bcs kf_err
        lda K_L1
        sta K_P0                  ; count
        ldx K_CUR
        lda a:PCB_POOL+P_FBASE,x
        and #$00FF
        sta K_P1                  ; src bank = far base
        lda K_L0
        sta K_P2                  ; src off = far offset
        lda K_CDBR
        and #$00FF
        sta K_P3                  ; dst bank = caller image bank
        lda K_L4
        sta K_P4                  ; dst off = image address
        jsr copy24
        clc
        rts

; k_fwrite (56): A = far offset, X = image (DBR) source, Y = length.
; Copies image bank -> far heap. User A/X/Y preserved.
k_fwrite:
        stx K_L4
        jsr far_check
        bcs kf_err
        lda K_L1
        sta K_P0                  ; count
        lda K_CDBR
        and #$00FF
        sta K_P1                  ; src bank = caller image bank
        lda K_L4
        sta K_P2                  ; src off = image address
        ldx K_CUR
        lda a:PCB_POOL+P_FBASE,x
        and #$00FF
        sta K_P3                  ; dst bank = far base
        lda K_L0
        sta K_P4                  ; dst off = far offset
        jsr copy24
        clc
        rts
kf_err: rts                       ; far_check set C and A = errno

k_sbrk:                         ; sig 40: A = banks; return A/T1 = bank, Y/T0 = 0
        sta K_L0
        inc a:KDP+K_TCOUNT
        lda #(ktr_sbrk & $ffff)
        ldx #ktr_sbrk_len
        jsr k_trace_heap
        lda K_L0
        bne ks_nonzero
        jmp ks_query
ks_nonzero:
        sta K_L0                ; requested banks (full 16-bit argument)
        cmp #16
        bcc ks_request_ok
        jmp ks_nomem
ks_request_ok:
        ldx K_CUR
        lda a:PCB_POOL+P_FBASE,x
        and #$FF00
        sta K_L1                ; nonzero means extension only
        beq ks_first
        xba
        sta K_P0
        lda a:PCB_POOL+P_FBASE,x
        and #$00FF
        clc
        adc K_P0
        sta K_P0                ; adjacent bank
        bra ks_candidate
ks_first:
        lda #1                  ; bank 0 contains the kernel
        sta K_P0
ks_candidate:
        lda K_P0
        clc
        adc K_L0
        cmp #16                 ; end is exclusive; bank 15 is partial
        bcc ks_check
        jmp ks_nomem
ks_check:
        lda K_P0
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_P1
        lda K_L0
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_L2                ; blocks remaining
ks_ck:  lda K_P1
        jsr bm_test
        bcs ks_busy
        inc K_P1
        dec K_L2
        bne ks_ck
        lda K_P0
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_P1
        lda K_L0
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_L2
ks_mk:  lda K_P1
        jsr bm_set
        inc K_P1
        dec K_L2
        bne ks_mk
        ldx K_CUR
        lda K_L1
        bne ks_extend
        lda K_L0
        xba
        ora K_P0
        sta a:PCB_POOL+P_FBASE,x
        bra ks_return
ks_extend:
        lda K_L0
        xba
        sta K_L2
        lda a:PCB_POOL+P_FBASE,x
        clc
        adc K_L2
        sta a:PCB_POOL+P_FBASE,x
        bra ks_return
ks_busy:
        lda K_L1
        bne ks_nomem
        inc K_P0
        bra ks_candidate
ks_query:
        ldx K_CUR
        lda a:PCB_POOL+P_FBASE,x
        pha
        xba
        and #$00FF
        sta K_P0
        pla
        and #$00FF
        clc
        adc K_P0
        sta K_P0
ks_return:
        lda K_P0
        sts 7                   ; A = returned bank
        lda #0
        sts 5                   ; Y = returned offset
        ldy #2
        sta (K_CDP),y           ; T0 = returned offset
        ldy #4
        lda K_P0
        sta (K_CDP),y           ; T1 = returned bank
        clc
        rts
ks_nomem:
        jsr ks_diagnostic
        lda #ENOMEM
        sec
        rts

; Count wholly free banks and their largest run, then print decimal statistics.
ks_diagnostic:
        stz K_L3                ; free banks
        stz K_L4                ; current run
        stz K_L5                ; largest run
        lda #1
        sta K_L6                ; bank 0 is kernel-owned
ks_diag_bank:
        lda K_L6
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_P1
        lda #64
        sta K_L7
ks_diag_block:
        lda K_P1
        jsr bm_test
        bcs ks_diag_busy
        inc K_P1
        dec K_L7
        bne ks_diag_block
        inc K_L3
        inc K_L4
        lda K_L4
        cmp K_L5
        bcc ks_diag_next
        sta K_L5
        bra ks_diag_next
ks_diag_busy:
        stz K_L4
ks_diag_next:
        inc K_L6
        lda K_L6
        cmp #15
        bne ks_diag_bank
        ldx #0
        jsr ks_diag_string
        lda K_L0
        jsr ks_diag_number
        ldx #ks_diag_middle-ks_diag_text
        jsr ks_diag_string
        lda K_L5
        jsr ks_diag_number
        ldx #ks_diag_free-ks_diag_text
        jsr ks_diag_string
        lda K_L3
        jsr ks_diag_number
        lda #13
        jsr putc
        lda #10
        jmp putc
ks_diag_string:
        lda ks_diag_text,x
        and #$00FF
        beq ks_diag_string_done
        jsr putc
        inx
        bra ks_diag_string
ks_diag_string_done:
        rts
ks_diag_number:
        sta K_L8
        stz K_L9                ; emitted any non-leading digit
        ldx #0
ks_diag_digit:
        lda #0
        sta K_P2
ks_diag_sub:
        lda K_L8
        cmp ks_diag_divisors,x
        bcc ks_diag_emit
        sec
        sbc ks_diag_divisors,x
        sta K_L8
        inc K_P2
        bra ks_diag_sub
ks_diag_emit:
        lda K_P2
        bne ks_diag_print
        lda K_L9
        bne ks_diag_print
        cpx #8
        bne ks_diag_advance
ks_diag_print:
        inc K_L9
        lda K_P2
        clc
        adc #'0'
        jsr putc
ks_diag_advance:
        inx
        inx
        cpx #10
        bne ks_diag_digit
        rts
ks_diag_divisors: .word 10000,1000,100,10,1
ks_diag_text: .byte "k_sbrk: need ",0
ks_diag_middle: .byte " contiguous, largest run ",0
ks_diag_free: .byte ", free ",0

k_trace_heap:
        lda a:KDP+K_TRACE
        beq kth_done
        sta K_TMP2
        stx K_P11
        sta K_TMP
        tax
        ldy #0
kth_loop:
        cpy K_P11
        bcs kth_cr
        sep #$20
        lda a:$0000,x
        sta U0_TXD
kth_wait:
        lda U0_STS
        and #STS_TX_EMPTY
        beq kth_wait
        rep #$30
        inx
        iny
        bra kth_loop
kth_cr:
        sep #$20
        lda #13
        sta U0_TXD
kth_wait_cr:
        lda U0_STS
        and #STS_TX_EMPTY
        beq kth_wait_cr
        lda #10
        sta U0_TXD
kth_wait_lf:
        lda U0_STS
        and #STS_TX_EMPTY
        beq kth_wait_lf
        rep #$30
kth_done:
        rts

ktr_sbrk:    .byte "[heap MEM_SBRK]"
ktr_sbrk_len = * - ktr_sbrk
ktr_shrink:  .byte "[heap MEM_SHRINK]"
ktr_shrink_len = * - ktr_shrink
ktr_meminfo: .byte "[heap MEM_INFO]"
ktr_meminfo_len = * - ktr_meminfo
ktr_sbrkb:   .byte "[heap MEM_SBRKB]"
ktr_sbrkb_len = * - ktr_sbrkb
ktr_shrinkb: .byte "[heap MEM_SHRINKB]"
ktr_shrinkb_len = * - ktr_shrinkb

k_sbrkb:                        ; sig 50: near break from P_IMGEND
        sta K_P0
        inc a:KDP+K_TCOUNT
        lda #(ktr_sbrkb & $ffff)
        ldx #ktr_sbrkb_len
        jsr k_trace_heap
        lda K_P0
        bne kb_grow
        jmp kb_query
kb_grow:
        sta K_P0
        ldx K_CUR
        lda a:PCB_POOL+P_NBREAK,x
        sta K_P1                ; pre-growth break returned to the caller
        clc
        adc K_P0
        bcs kb_nomem
        cmp #$FFFF
        bcs kb_nomem
        sta a:PCB_POOL+P_NBREAK,x
        lda K_P1
        sts 5
        ldy #2
        sta (K_CDP),y
        ldy #4
        lda #0
        sta (K_CDP),y
        clc
        rts
kb_query:
        ldx K_CUR
        lda a:PCB_POOL+P_NBREAK,x
        sts 5
        ldy #2
        sta (K_CDP),y
        ldy #4
        lda #0
        sta (K_CDP),y
        clc
        rts
kb_nomem:
        lda #ENOMEM
        sec
        rts

k_shrinkb:                      ; sig 52: clamp break to P_IMGEND
        sta K_P0
        inc a:KDP+K_TCOUNT
        lda #(ktr_shrinkb & $ffff)
        ldx #ktr_shrinkb_len
        jsr k_trace_heap
        lda K_P0
        beq kb_sh_done
        sta K_P0
        ldx K_CUR
        lda a:PCB_POOL+P_NBREAK,x
        sec
        sbc K_P0
        bcs kb_sh_ok
        lda #0
kb_sh_ok:
        cmp a:PCB_POOL+P_IMGEND,x
        bcs kb_sh_set
        lda a:PCB_POOL+P_IMGEND,x
kb_sh_set:
        sta a:PCB_POOL+P_NBREAK,x
kb_sh_done:
        clc
        rts

k_shrink:                       ; sig 42: A = banks to release
        sta K_L0
        inc a:KDP+K_TCOUNT
        lda #(ktr_shrink & $ffff)
        ldx #ktr_shrink_len
        jsr k_trace_heap
        lda K_L0
        beq kh_done
        sta K_L0
        ldx K_CUR
        lda a:PCB_POOL+P_FBASE,x
        xba
        and #$00FF
        beq kh_done
        cmp K_L0
        bcs kh_count_ok
        sta K_L0
kh_count_ok:
        sta K_P0                ; old length
        lda a:PCB_POOL+P_FBASE,x
        and #$00FF
        clc
        adc K_P0
        sec
        sbc K_L0
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_P1
        lda K_L0
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_P0
kh_l:   lda K_P1
        jsr bm_clear
        inc K_P1
        dec K_P0
        bne kh_l
        ldx K_CUR
        lda K_L0
        xba
        sta K_L1
        lda a:PCB_POOL+P_FBASE,x
        sec
        sbc K_L1
        cmp #$0100
        bcs kh_store
        lda #0
kh_store:
        sta a:PCB_POOL+P_FBASE,x
kh_done:clc
        rts

k_meminfo:                      ; sig 44: X = buffer (bank-0 abs); writes 7 u16
        stx K_TMP
        inc a:KDP+K_TCOUNT
        lda #(ktr_meminfo & $ffff)
        ldx #ktr_meminfo_len
        jsr k_trace_heap
        lda K_TMP
        tax                     ; restore bank-0 buffer pointer
                                ; fields, y advancing 2 per field (ledger D29):
        ldy #0                  ; +0 slots used, +2 slots free, +4 free 1 KB
        lda K_SLOTS             ; region blocks, +6 next pid, +8 ticks,
        and #$00FF              ; +10 rbase, +12 rlen (byte cells need masking
        sta (K_TMP),y           ; in 16-bit mode)
        iny
        iny
        lda K_SLOTS
        and #$00FF
        sta K_TMP2
        lda #32
        sec
        sbc K_TMP2
        sta (K_TMP),y
        iny
        iny
        ; free 1 KB region blocks (count clear bits in MEMBIT, 0..1007)
        lda #0
        sta K_P0
        lda #0
        sta K_P1
km_f:   lda K_P1
        cmp #1008
        bcs km_fd
        lda K_P1
        jsr bm_test
        bcs km_fn
        inc K_P0
km_fn:  inc K_P1
        bra km_f
km_fd:  ldy #4                  ; bm_test clobbered Y in the count loop
        lda K_P0
        sta (K_TMP),y
        iny
        iny
        lda K_NEXT_PID
        sta (K_TMP),y
        iny
        iny
        lda K_TICKS
        sta (K_TMP),y
        iny
        iny
        ldx K_CUR
        lda a:PCB_POOL+P_RBASE,x
        sta (K_TMP),y
        iny
        iny
        lda a:PCB_POOL+P_RLEN,x
        sta (K_TMP),y
        iny
        iny
        clc
        rts

k_procstat:                     ; sig 48: A = slot, X = bank-0 buffer (16 B);
        stx K_TMP               ; +0 state u16, +2 pid, +4 ppid, +6..+13 name;
        cmp #32                 ; A out = state (0 = free slot)
        bcs kps_err
        sta K_SLOT
        jsr slot_off            ; X = PCB offset
        stx K_TMP2
        ldy K_TMP
        lda a:PCB_POOL+P_STATE,x
        and #$00FF
        sta a:$0000,y           ; state
        lda a:PCB_POOL+P_PID,x
        iny
        iny
        sta a:$0000,y           ; pid
        lda a:PCB_POOL+P_PPID,x
        iny
        iny
        sta a:$0000,y           ; ppid
        lda K_TMP2
        jsr slot_page           ; A = scratch page
        clc
        adc #$60
        sta K_TMP3              ; src = page+$60 (name)
        lda K_TMP
        clc
        adc #6
        tax                     ; X = dst+6
        ldy #0
kps_nm: lda (K_TMP3),y
        sep #$20
        sta a:$0000,x
        rep #$30
        inx
        iny
        cpy #8
        bne kps_nm
        ldx K_TMP2
        lda a:PCB_POOL+P_STATE,x
        and #$00FF
        sts 7                   ; A = state
        clc
        rts
kps_err:
        lda #ENOENT
        sec
        rts

; ================= CH376 block driver + request queue (canvas 10f/10h) =====
; SDQ entry (8 B at SDQ+idx*8): +0 lba lo, +1 lba hi, +2 dst lo, +3 dst hi,
;   +4 op (0=read,1=write), +5 owner slot
sd_init:                        ; boot-time polling init; C=1 = no card
        sep #$20                ; 8-bit port accesses (M/X discipline, ledger D11)
        lda #CMD_SET_USB_MODE
        sta a:CH_CMD
        lda #$06
        sta a:CH_CMD
        jsr sd_poll
        rep #$30
        cmp #USB_INT_SUCCESS
        bne sd_fail
        sep #$20
        lda #CMD_DISK_CONNECT
        sta a:CH_CMD
        jsr sd_poll
        rep #$30
        cmp #USB_INT_SUCCESS
        bne sd_fail
        sep #$20
        lda #CMD_DISK_MOUNT
        sta a:CH_CMD
        jsr sd_poll
        rep #$30
        cmp #USB_INT_SUCCESS
        bne sd_fail
        clc
        rts
sd_fail:
        sec
        rts
sd_poll:                        ; poll CH_CMD until status != 0 (boot only)
        sep #$20
        lda a:CH_CMD
        beq sd_poll
        and #$00FF
        rep #$30
        rts

; sd_start: start the request at queue head (index K_SDQ_HEAD)
sd_start:
        lda K_SDQ_HEAD
        asl a
        asl a
        asl a                   ; *8
        tax                     ; X = entry offset in SDQ
        lda a:SDQ+4,x
        and #$00FF              ; op byte only: 16-bit load spans the owner byte (ledger D30)
        beq ss_read
        lda #CMD_DISK_WRITE
        bra ss_cmd
ss_read:lda #CMD_DISK_READ
ss_cmd: sta a:CH_CMD
        sep #$20
        lda a:SDQ,x
        sta a:CH_CMD
        lda a:SDQ+1,x
        sta a:CH_CMD
        lda #0
        sta a:CH_CMD
        sta a:CH_CMD
        rep #$30
        lda #1
        sta K_SDQ_BUSY
        rts

; cur_slot: A = slot number of K_CUR (offset / 48)
cur_slot:
        lda K_CUR
        ldx #0
cs_l2:  cmp #48
        bcc cs_d2
        sec
        sbc #48
        inx
        bra cs_l2
cs_d2:  txa
        rts

; slot_page: A = K_CUR slot OFFSET (slot*48) -> A = that task's kernel
; scratch page (KSCRATCH_POOL + slot*$80). Clobbers A and X.
slot_page:
        ldx #0
sp_l:   cmp #48
        bcc sp_d
        sec
        sbc #48
        inx
        bra sp_l
sp_d:   txa
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; slot * $80
        clc
        adc #KSCRATCH_POOL
        rts

k_scratch_save:
        lda K_CUR
        jsr slot_page
        sta K_SAVEDP
        lda K_SAVEDP
        tay                     ; dst = page+$00
        ldx #KDP+$0A
        lda #1                  ; 2 B: K_TMP
        mvn 0,0
        lda K_SAVEDP
        clc
        adc #$02
        tay                     ; dst = page+$02
        ldx #KDP+$17
        lda #8                  ; 9 B: K_TMP2..K_ATMP ($17-$1F)
        mvn 0,0
        lda K_SAVEDP
        clc
        adc #$0B
        tay                     ; dst = page+$0B
        ldx #KDP+$A8
        lda #$49                ; $4A B: K_LBA..K_PTR2 ($A8-$F1)
        mvn 0,0
        rts

k_scratch_restore:
        lda K_CUR
        jsr slot_page
        sta K_SAVEDP
        lda K_SAVEDP
        tax                     ; src = page+$00
        ldy #KDP+$0A
        lda #1
        mvn 0,0
        lda K_SAVEDP
        clc
        adc #$02
        tax                     ; src = page+$02
        ldy #KDP+$17
        lda #8
        mvn 0,0
        lda K_SAVEDP
        clc
        adc #$0B
        tax                     ; src = page+$0B
        ldy #KDP+$A8
        lda #$49
        mvn 0,0
        rts

; sd_request: K_LBA (u32) / K_DST (u16 bank 0) / K_OP (0 rd, 1 wr).
; Enqueues, starts if idle, then blocks the caller on WCHAN_SD.
sd_request:
        lda K_SDQ_TAIL
        inc a
        and #$07
        cmp K_SDQ_HEAD
        bne sr_notfull
        ; queue full: block until sd_complete pops an entry (ledger D38)
        lda #sr_retry
        sta K_TMP3
        ldx K_CUR
        sep #$20
        lda #S_WAIT
        sta a:PCB_POOL+P_STATE,x
        lda #WCHAN_SDQ
        sta a:PCB_POOL+P_WCHAN,x
        stz a:PCB_POOL+P_WCHAN+1,x
        rep #$30
        jmp k_block_at
sr_retry:
        ; S already at the COP handler-entry frame base (cop_resume's sbc #10)
        jmp sd_request
sr_notfull:
        jsr cur_slot
        sta K_TMP               ; owner slot (cur_slot clobbers X: compute before tax)
        lda K_SDQ_TAIL
        asl a
        asl a
        asl a
        tax                     ; X = entry offset in SDQ
        sep #$20                ; byte-wide field stores: 16-bit stores overlap the
        lda K_LBA               ; 8 B entry fields (+0..+5) (ledger D30)
        sta a:SDQ,x
        lda K_LBA+1
        sta a:SDQ+1,x
        lda K_DST
        sta a:SDQ+2,x
        lda K_DST+1
        sta a:SDQ+3,x
        lda K_OP
        sta a:SDQ+4,x
        lda K_TMP
        sta a:SDQ+5,x
        rep #$30
        lda K_SDQ_TAIL
        inc a
        and #$07
        sta K_SDQ_TAIL
        lda K_SDQ_BUSY
        bne sr_queued
        jsr sd_start
sr_queued:
        ldx K_CUR
        sep #$20
        lda #S_WAIT
        sta a:PCB_POOL+P_STATE,x
        lda #WCHAN_SD
        sta a:PCB_POOL+P_WCHAN,x
        stz a:PCB_POOL+P_WCHAN+1,x  ; 8-bit mode: hi byte 0 (ledger D29)
        rep #$30
        jmp k_block_at          ; caller set K_TMP3 = resume label

; sd_read_block / sd_write_block: K_LBA, K_DST.
; Phase 1: synchronous poll xfer (ledger D9) - the emulator's CH376 completes
; instantly, and syscalls are SEI-masked so the async queue has no interleaving
; to absorb here; the queue + P56 ISR path (sd_request/sd_isr/sd_complete)
; remains for hardware latency.
sd_read_block:
        lda #0
        sta K_OP
        jmp sd_xfer_sync
sd_write_block:
        lda #1
        sta K_OP
        jmp sd_xfer_sync

; sd_isr: CH376 INT# handler (canvas 10h). DP = kernel page.
sd_isr:
        sep #$20
        lda a:CH_CMD            ; status, clears INT# (8-bit port)
        cmp #USB_INT_DISK_READ
        beq si_rd_chk
        cmp #USB_INT_DISK_WRITE
        beq si_wr_chk
        cmp #USB_INT_SUCCESS
        beq si_done_chk
        rep #$30
        jmp si_err
si_stray:                       ; no async request in flight: just clear INT# and leave
        rep #$30
        rts
si_done_chk:
        lda a:KDP+K_SDQ_BUSY
        beq si_stray
        rep #$30
        jmp si_done8
si_rd_chk:                      ; data phase only valid for an in-flight async request;
        lda a:KDP+K_SDQ_BUSY   ; a stray INT# after a sync xfer must not copy (bank-0 dst)
        beq si_stray
        rep #$30
        jmp si_rd
si_wr_chk:
        lda a:KDP+K_SDQ_BUSY
        beq si_stray
        rep #$30
        jmp si_wr
si_done8:
        rep #$30
        bra si_done
si_rd:  rep #$30
        lda #CMD_RD_USB_DATA0
        sta a:CH_CMD
        ; copy 512 bytes CH_DATA -> request dst (bank 0)
        phb
        sep #$20
        lda #0
        pha
        plb
        rep #$30
        lda K_SDQ_HEAD
        asl a
        asl a
        asl a
        tax
        lda a:SDQ+2,x
        sta K_TMP
        ldy #0
si_rl:  sep #$20
        lda a:CH_DATA
        rep #$30
        sta (K_TMP),y
        iny
        cpy #512
        bne si_rl
        plb
        rts                     ; next INT# (SUCCESS) completes
si_wr:  rep #$30
        lda #CMD_WR_REQ_DATA
        sta a:CH_CMD
        phb
        sep #$20
        lda #0
        pha
        plb
        rep #$30
        lda K_SDQ_HEAD
        asl a
        asl a
        asl a
        tax
        lda a:SDQ+2,x
        sta K_TMP
        ldy #0
si_wl:  lda (K_TMP),y
        sep #$20
        sta a:CH_DATA
        rep #$30
        iny
        cpy #512
        bne si_wl
        plb
        rts
si_done:
        jsr sd_complete
        rts
si_err: ; unknown status: complete with error (owner sees EIO via wchan wake)
        lda a:KDP+K_SDQ_BUSY   ; stray status with no async request: nothing to complete
        beq si_err_out
        jsr sd_complete
si_err_out:
        rts

; sd_complete: wake owner of head request, pop, start next if queued
sd_complete:
        lda K_SDQ_HEAD
        asl a
        asl a
        asl a
        tax
        lda a:SDQ+5,x
        and #$00FF              ; owner byte only: 16-bit load spans stale +6 (ledger D30)
        pha                     ; owner slot
        ; advance head
        lda K_SDQ_HEAD
        inc a
        and #$07
        sta K_SDQ_HEAD
        stz K_SDQ_BUSY
        pla
        ; slot -> offset
        sta K_SLOT
        jsr slot_off
        jsr wake_slot
        ; a popped entry frees a slot: wake any task blocked on a full queue
        lda #0
        sta K_SLOT
sc_w:   jsr slot_off
        sep #$20
        lda a:PCB_POOL+P_STATE,x
        cmp #S_WAIT
        rep #$30
        bne sc_wn
        lda a:PCB_POOL+P_WCHAN,x
        cmp #WCHAN_SDQ
        bne sc_wn
        jsr wake_slot
sc_wn:  inc K_SLOT
        lda K_SLOT
        cmp #32
        bne sc_w
        lda K_SDQ_HEAD
        cmp K_SDQ_TAIL
        beq sc_idle
        jsr sd_start
sc_idle:rts

; ================= block cache (canvas 10f): 8 entries, write-through, LRU ==
; cache header (8 B at CACHE_HDR+i*8): +0 lba lo, +2 lba hi, +4 valid, +5 dirty,
;   +6 lru lo, +7 lru hi.  Data at CACHE_DAT+i*512 (bank 0).
; cache_get: K_LBA -> K_CADDR = data offset; may block (SD) with caller's
;   K_TMP3 resume label; safe to re-run on resume (entry pre-marked).
; (miss pre-marks the victim so a resume re-run hits)
; cg_addr: Y = entry index -> K_CADDR = CACHE_DAT + i*512
cg_addr:
        tya
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; *512
        clc
        adc #CACHE_DAT
        sta K_CADDR
        rts

cache_find:
        ldy #0
cf_l:   cpy #8
        bcs cf_miss
        tya
        asl a
        asl a
        asl a
        tax
        lda a:CACHE_HDR+4,x
        beq cf_next
        lda a:CACHE_HDR,x
        cmp K_LBA
        bne cf_next
        lda a:CACHE_HDR+2,x
        cmp K_LBA+2
        beq cf_hit
cf_next:iny
        bra cf_l
cf_hit: inc K_CACHE_LRU
        bne cf_h2
        inc K_CACHE_LRU+1
cf_h2:  lda K_CACHE_LRU
        sta a:CACHE_HDR+6,x     ; single 16-bit store covers +6,+7 (D46)
        tya
        jsr cg_addr
        clc
        rts
cf_miss:
        ldy #0
        lda #$FFFF
        sta K_P0
        sty K_P1
cf_v:   cpy #8
        bcs cf_vd
        tya
        asl a
        asl a
        asl a
        tax
        lda a:CACHE_HDR+6,x
        cmp K_P0
        bcs cf_vn
        sta K_P0
        sty K_P1
cf_vn:  iny
        bra cf_v
cf_vd:  lda K_P1
        tay
        tya
        asl a
        asl a
        asl a
        tax
        lda #1
        sta a:CACHE_HDR+4,x
        stz a:CACHE_HDR+5,x
        lda K_LBA
        sta a:CACHE_HDR,x
        lda K_LBA+2
        sta a:CACHE_HDR+2,x
        inc K_CACHE_LRU
        bne cf_m2
        inc K_CACHE_LRU+1
cf_m2:  lda K_CACHE_LRU
        sta a:CACHE_HDR+6,x     ; single 16-bit store covers +6,+7 (D46)
        tya
        jsr cg_addr
        sec
        rts

; cache_get: K_LBA -> K_CADDR; on miss reads the block via SD (may block)
cache_get:
        jsr cache_find
        bcc cg_done
        lda K_CADDR
        sta K_DST
        jsr sd_read_block       ; blocks with caller's K_TMP3 resume label
cg_done:rts

; cache_write: K_LBA, K_DST = src (bank 0): copy into cache, write SD through
cache_write:
        jsr cache_find
        lda #512
        sta K_P0
        lda #0
        sta K_P1
        lda K_DST
        sta K_P2
        lda #0
        sta K_P3
        lda K_CADDR
        sta K_P4
        jsr copy24
        lda K_CADDR
        sta K_DST
        jsr sd_write_block
        rts

; sd_xfer_sync: K_LBA, K_DST, K_OP; boot-time polling xfer (canvas 10h c4)
sd_xfer_sync:
        sep #$20
        lda K_OP
        beq sx_rd0
        lda #CMD_DISK_WRITE
        bra sx_c0
sx_rd0: lda #CMD_DISK_READ
sx_c0:  sta a:CH_CMD
        lda K_LBA
        sta a:CH_CMD
        lda K_LBA+1
        sta a:CH_CMD
        lda K_LBA+2
        sta a:CH_CMD
        lda #0
        sta a:CH_CMD
        rep #$30
sx_p:   sep #$20
        lda a:CH_CMD
        beq sx_p
        cmp #USB_INT_DISK_READ
        beq sx_rd
        cmp #USB_INT_DISK_WRITE
        beq sx_wr
        cmp #USB_INT_SUCCESS
        beq sx_ok8
        rep #$30
        sec
        rts
sx_ok8: rep #$30
        clc
        rts
sx_rd:  sep #$20
        lda #CMD_RD_USB_DATA0
        sta a:CH_CMD
        rep #$30
        phb
        sep #$20
        lda #0
        pha
        plb
        rep #$30
        ldy #0
sx_rl:  sep #$20
        lda a:CH_DATA
        sta (K_DST),y         ; 8-bit store: 16-bit would spill into K_DST+y+1
        rep #$30              ; (last byte of the block clobbered the next one,
        iny                   ;  e.g. pipe ring at $7200 when K_DST=$7000)
        cpy #512
        bne sx_rl
        plb
        bra sx_p2
sx_wr:  sep #$20
        lda #CMD_WR_REQ_DATA
        sta a:CH_CMD
        rep #$30
        phb
        sep #$20
        lda #0
        pha
        plb
        rep #$30
        ldy #0
sx_wl:  lda (K_DST),y
        sep #$20
        sta a:CH_DATA
        rep #$30
        iny
        cpy #512
        bne sx_wl
        plb
sx_p2:  sep #$20
        lda a:CH_CMD
        beq sx_p2
        cmp #USB_INT_SUCCESS
        beq sx_ok2
        rep #$30
        sec
        rts
sx_ok2: rep #$30
        clc
        rts

; ================= hd6fs v3 (canvas 10g) =================
DIRBUF  = $1940                 ; 32 B dirent staging
COMPBUF = $1960                 ; 32 B path component

; fs_mount: superblock in block 1 -> SBUF; validate; C=1 fail
fs_mount:
        jsr cache_init
        lda #1
        sta K_LBA
        stz K_LBA+1
        stz K_LBA+2
        jsr cache_get
        ; copy superblock fields to SBUF
        lda #64
        sta K_P0
        lda #0
        sta K_P1
        lda K_CADDR
        sta K_P2
        lda #0
        sta K_P3
        lda #SBUF
        sta K_P4
        jsr copy24
        sep #$20                ; magic/version are byte fields (ledger D11)
        lda a:SBUF
        cmp #$48                ; "HD6F" magic lo
        bne fm_fail
        lda a:SBUF+1
        cmp #$36
        bne fm_fail
        lda a:SBUF+2
        cmp #$44
        bne fm_fail
        lda a:SBUF+3
        cmp #$46
        bne fm_fail
        lda a:SBUF+4
        cmp #3
        bne fm_fail
        ; copy fields to KDP cells, byte-wide: in 16-bit mode each +1 store
        ; spans two bytes and the last one clobbers K_CACHE_LRU lo (ledger D36)
        ; superblock fields are u32 LE (mksd): low u16 hi byte is at +1, not +2
        ; (reading +2 took the high word of the u32 -- icount=1024 loaded as 0)
        sep #$20
        lda a:SBUF+8
        sta K_SB_BLOCKS
        lda a:SBUF+9
        sta K_SB_BLOCKS+1
        lda a:SBUF+12
        sta K_SB_BITMAP
        lda a:SBUF+13
        sta K_SB_BITMAP+1
        lda a:SBUF+16
        sta K_SB_BITMAPN
        lda a:SBUF+17
        sta K_SB_BITMAPN+1
        lda a:SBUF+20
        sta K_SB_ISTART
        lda a:SBUF+21
        sta K_SB_ISTART+1
        lda a:SBUF+24
        sta K_SB_ICOUNT
        lda a:SBUF+25
        sta K_SB_ICOUNT+1
        lda a:SBUF+28
        sta K_SB_DSTART
        lda a:SBUF+29
        sta K_SB_DSTART+1
        rep #$30
        lda #1
        sta K_FS_ROOT
        sta K_FS_MOUNTED
        clc
        rts
fm_fail:
        rep #$30
        sec
        rts

cache_init:
        ldx #0
        lda #0
ci_l:   sta a:CACHE_HDR+4,x     ; valid = 0
        txa
        clc
        adc #8
        tax
        cpx #64
        bne ci_l
        stz K_CACHE_LRU
        stz K_CACHE_LRU+1
        rts

; fs_inode_read: K_P3 = ino -> INOBUF (64 B)
fs_inode_read:
        lda K_P3
        pha                     ; ino: cache_get clobbers K_P3 (ledger D16d)
        lsr a
        lsr a
        lsr a                   ; ino/8
        clc
        adc K_SB_ISTART
        sta K_LBA
        sep #$20                ; hi byte only: 16-bit load would span into the
        lda K_SB_ISTART+1       ; next K_SB cell (ledger D16)
        adc #0
        sta K_LBA+2
        rep #$30
        jsr cache_get
        ; copy 64 B from cache + (ino%8)*64 to INOBUF
        pla
        and #$07
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a                   ; *64
        clc
        adc K_CADDR
        sta K_P2
        lda #64
        sta K_P0
        lda #0
        sta K_P1
        lda #INOBUF
        sta K_P4
        lda #0
        sta K_P3
        jsr copy24
        rts

; fs_inode_write: INOBUF -> inode block of K_P3
fs_inode_write:
        lda K_P3
        pha                     ; ino: cache_get clobbers K_P3 (ledger D16d)
        lsr a
        lsr a
        lsr a
        clc
        adc K_SB_ISTART
        sta K_LBA
        sep #$20                ; hi byte only (ledger D16)
        lda K_SB_ISTART+1
        adc #0
        sta K_LBA+2
        rep #$30
        jsr cache_get
        pla
        and #$07
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        clc
        adc K_CADDR
        sta K_DST
        lda #INOBUF
        sta K_P2
        ; copy INOBUF -> cache entry, then write block through
        lda #64
        sta K_P0
        lda #0
        sta K_P1
        lda #INOBUF
        sta K_P2
        lda #0
        sta K_P3
        lda K_DST
        sta K_P4
        jsr copy24
        lda K_CADDR
        sta K_DST               ; sd_write_block wants the 512-byte block base,
        jsr sd_write_block      ; not base+slot (ledger D17)
        rts

; fs_size: K_P3 = ino -> K_P4 = size lo, K_P5 = size hi
fs_size:
        jsr fs_inode_read
        lda a:INOBUF+4
        sta K_P4
        lda a:INOBUF+6
        sta K_P5
        rts

; fs_offset_fb: K_P11:K_L1 = byte offset -> A = 512-byte file block index
fs_offset_fb:
        lda K_P11
        cmp #130
        bcc fsfb_ok
        lda #$FFFF
        rts
fsfb_ok:
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_P0
        lda K_L1
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        ora K_P0
        rts

; fs_get_ptr: INOBUF loaded, A = file block -> K_P6 = fs block (0 = hole)
fs_get_ptr:
        sta K_P7
        cmp #3
        bcs fgp_ind
fgp_dir:
        lda K_P7
        asl a
        asl a
        clc
        adc #8
        tax
        lda a:INOBUF,x
        sta K_P6                ; ptr fits 16 bits (images < 32 MB); ledger D13
        beq fgp_hole
fgp_d:  sec
        lda K_P6
        sbc #1
        sta K_P6
        rts
fgp_hole:
        stz K_P6
        rts
fgp_ind:
        lda K_P7
        sec
        sbc #3
        cmp #128
        bcc fgp_single
        jmp fgp_dind
fgp_single:
        sta K_P7
        ; single indirect: iptr at INOBUF+20
        lda a:INOBUF+20
        sta K_P0
        bne fgp_single_ptr
        jmp fgp_hole2
fgp_single_ptr:
        ; ind block = iptr-1
        sec
        lda K_P0
        sbc #1
        sta K_LBA
        stz K_LBA+2
        jsr cache_get
        lda K_P7
        asl a
        asl a
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        lda (K_TMP),y
        sta K_P6
        beq fgp_hole2
fgp_d2: sec
        lda K_P6
        sbc #1
        sta K_P6
        rts
fgp_dind:
        sec
        sbc #128
        cmp #16384
        bcs fgp_hole2
        sta K_P7                ; index within double-indirect range
        lda a:INOBUF+24
        beq fgp_hole2
        sec
        sbc #1
        sta K_LBA
        stz K_LBA+2
        jsr cache_get           ; root table
        lda K_P7
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        asl a
        asl a
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        lda (K_TMP),y
        beq fgp_hole2
        sec
        sbc #1
        sta K_LBA
        stz K_LBA+2
        jsr cache_get           ; leaf table
        lda K_P7
        and #$007F
        asl a
        asl a
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        lda (K_TMP),y
        sta K_P6
        beq fgp_hole2
        sec
        sbc #1
        sta K_P6
        rts
fgp_hole2:
        stz K_P6
        rts

; ---- fs free-space bitmap (4 KB granularity, 8 blocks per bit) ----
; fs_alloc_chunk: -> K_P4 = first fs block of a free 4 KB chunk, C=1 ENOSPC
fs_alloc_chunk:
        lda K_SB_DSTART
        lsr a
        lsr a
        lsr a                   ; first bit (chunk-aligned since dstart%8==0)
        sta K_L8                ; scan bit in K_L8: cache_find clobbers K_P0/K_P1
        lda K_SB_BLOCKS         ; (LRU min/slot), so the first cold-cache scan died
        lsr a                   ; as ENOSPC after one bitmap read (ledger D20)
        lsr a
        lsr a
        sta K_L9                ; bitmap byte count (exclusive bound: K_L8 is a
                                ; bitmap BYTE index, so bytes 0..K_L9-1 are all
                                ; valid; the loop below tests each of them, D87)
fac_l:  lda K_L8
        cmp K_L9
        bcs fac_full
        ; test bit K_L8: byte = K_L8/8, mask = 1<<(K_L8%8)
        lda K_L8
        pha
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a                   ; bit/4096 = bitmap block index (ledger D20)
        clc
        adc K_SB_BITMAP
        sta K_LBA
        sep #$20                ; hi byte only: 16-bit load at BITMAP+1 spans
        lda K_SB_BITMAP+1       ; into BITMAPN (ledger D16)
        adc #0
        sta K_LBA+2
        rep #$30
        jsr cache_get
        pla
        and #$07
        tay
        lda bitmask,y
        and #$00FF              ; bitmask is a byte table; 16-bit load spans 2 entries
        pha
        lda K_L8
        lsr a
        lsr a
        lsr a
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        pla
        sep #$20                ; 8-bit and: 16-bit would test the next bitmap byte too
        and (K_TMP),y           ; (ledger D20)
        rep #$30
        bne fac_next
        ; free: set bit, write bitmap block through
        lda K_L8
        pha
        lsr a
        lsr a
        lsr a
        clc
        adc K_CADDR
        sta K_TMP
        pla
        and #$07
        tay
        lda bitmask,y
        and #$00FF              ; 16-bit load spans 2 entries; kill hi byte
        pha
        ldy #0
        pla
        sep #$20                ; 8-bit ora/sta: 16-bit would set a bit in the
        ora (K_TMP),y           ; next bitmap byte (ledger D20)
        sta (K_TMP),y
        rep #$30
        ; write block through
        lda K_CADDR
        sta K_DST
        jsr sd_write_block
        ; chunk block = K_L8 * 8
        lda K_L8
        asl a
        asl a
        asl a
        sta K_P4
        clc
        rts
fac_next:
        inc K_L8
        bra fac_l
fac_full:
        sec
        rts

; fs_bm_set: A = fs block (mark used, write bitmap through)
fs_bm_set:
        pha                     ; block: cache_get clobbers K_P3 (ledger D20)
        jsr bm_addr
        jsr cache_get
        pla
        sta K_P3
        lsr a
        lsr a
        lsr a
        and #$07                ; bit in byte = (block/8)%8 (ledger D20)
        tay
        lda bitmask,y
        and #$00FF              ; bitmask is a byte table; kill spanned hi byte (D20)
        pha
        lda K_P3
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a                   ; byte = block/64 (ledger D20)
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        pla
        sep #$20                ; 8-bit ora/sta: 16-bit would set a bit in the
        ora (K_TMP),y           ; next bitmap byte (ledger D20)
        sta (K_TMP),y
        rep #$30
        lda K_CADDR
        sta K_DST
        jmp sd_write_block
; fs_bm_clear: A = fs block
fs_bm_clear:
        pha                     ; block: cache_get clobbers K_P3 (ledger D20)
        jsr bm_addr
        jsr cache_get
        pla
        sta K_P3
        lsr a
        lsr a
        lsr a
        and #$07                ; bit in byte = (block/8)%8 (ledger D20)
        tay
        lda bitmask,y
        eor #$FFFF
        and #$00FF
        pha
        lda K_P3
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a                   ; byte = block/64 (ledger D20)
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        pla
        sep #$20                ; 8-bit: 16-bit and/sta would zero the next bitmap byte
        and (K_TMP),y           ; (ledger D20)
        sta (K_TMP),y
        rep #$30
        lda K_CADDR
        sta K_DST
        jmp sd_write_block
; bm_addr: A = block -> K_LBA = bitmap block, K_TMP unused
bm_addr:
        pha
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a                   ; block/32768 = bitmap block index (byte = block/64, ledger D20)
        clc
        adc K_SB_BITMAP
        sta K_LBA
        sep #$20                ; hi byte only (ledger D16)
        lda K_SB_BITMAP+1
        adc #0
        sta K_LBA+2
        rep #$30
        pla
        rts

; fs_alloc_inode: -> K_P3 = ino, C=1 if table full
fs_alloc_inode:
        rep #$30                ; 16-bit scan counter/cmp regardless of caller mode
        lda #1
        pha                     ; scan counter on the stack: fs_inode_read zeroes K_P3
fai_l:  pla                     ; (its copy24 dst bank), so K_P3 cannot hold the counter
        cmp K_SB_ICOUNT         ; (ledger D15: K_P3 stuck at 1 -> infinite scan)
        bcs fai_full
        pha                     ; keep counter across the call
        sta K_P3
        jsr fs_inode_read
        lda a:INOBUF
        ora a:INOBUF+1
        beq fai_found
        pla
        inc a
        pha
        bra fai_l
fai_found:
        pla                     ; A = counter = free ino (callers store A too)
        sta K_P3
        clc
        rts
fai_full:
        sec
        rts

; ---- fs_read: K_P3=ino, K_P11:K_P4=u32 off, K_P5=len, K_P6=dst bank, K_P7=dst off ----
fs_read:
        ; fs_inode_read clobbers K_P3/K_P4 (ledger D12); K_P11 holds offset high.
        lda K_P4
        pha                     ; off (16-bit)
        jsr fs_inode_read
        pla
        sta K_L1                ; cur off
        lda K_P5
        sta K_L7                ; orig len
        sta K_L2                ; remaining
        lda K_P7
        sta K_L3                ; cur dst off
        lda K_P6
        sta K_L4                ; dst bank
fr_check:
        lda K_P11
        cmp a:INOBUF+6
        bcc fr_inrange
        beq fr_same_hi_eof
        jmp fr_eof
fr_same_hi_eof:
        lda K_L1
        cmp a:INOBUF+4
        bcc fr_inrange
        jmp fr_eof
fr_inrange:
        lda K_L2
        bne fr_loop
        jmp fr_done
fr_loop:
        ; fb = (offset >> 9), including the high offset word.
        jsr fs_offset_fb
        jsr fs_get_ptr
        lda K_P6                ; fs block
        sta K_L5
        lda K_L1
        and #$01FF
        sta K_L6                ; boff
        ; n = min(512-boff, remaining, size-cur)
        lda #512
        sec
        sbc K_L6
        sta K_P7                ; n1
        lda K_L2
        cmp K_P7
        bcc fr_n1
        lda K_P7
fr_n1:  sta K_P7                ; n
        ; Cap n at EOF only when fewer than 512 bytes remain.  If the high
        ; word differs by more than one, at least 64 KB remain.
        lda a:INOBUF+6
        sec
        sbc K_P11
        beq fr_same_hi
        cmp #1
        bne fr_n2
        lda a:INOBUF+4
        cmp K_L1
        bcs fr_n2
fr_same_hi:
        lda a:INOBUF+4
        sec
        sbc K_L1
        cmp K_P7
        bcs fr_n2
        sta K_P7
fr_n2:  lda K_L5
        beq fr_zero
        ; cache_get(K_L5) -> K_CADDR; copy n from K_CADDR+K_L6 to K_L4:K_L3
        sta K_LBA
        stz K_LBA+2
        jsr cache_get
        lda K_P7
        sta K_P0
        lda #0
        sta K_P1
        lda K_CADDR
        clc
        adc K_L6
        sta K_P2
        lda K_L4
        sta K_P3
        lda K_L3
        sta K_P4
        jsr copy24
        bra fr_adv
fr_zero: ; hole: zero n bytes at dst
        lda K_P7
        sta K_P0
        lda #ZEROBUF
        sta K_P2
        lda #0
        sta K_P1
        lda K_L4
        sta K_P3
        lda K_L3
        sta K_P4
        ; copy from ZEROBUF (512 zero bytes, n<=512)
        jsr copy24
fr_adv: lda K_P7
        clc
        adc K_L1
        sta K_L1
        bcc fr_no_carry
        inc K_P11
fr_no_carry:
        lda K_L2
        sec
        sbc K_P7
        sta K_L2
        lda K_P7
        clc
        adc K_L3
        sta K_L3
        jmp fr_check
fr_eof: ; Preserve any bytes already read; an initial EOF has remaining = orig.
fr_done: ; K_L2 = bytes read = orig len - remaining
        lda K_L7
        sec
        sbc K_L2
        sta K_L2
        rts

; fs_read16: legacy low-word offset caller; preserve its K_P11 scratch cell.
fs_read16:
        lda K_P11
        pha
        stz K_P11
        jsr fs_read
        pla
        sta K_P11
        rts

; ---- fs_write: K_P3=ino, K_P11:K_P4=u32 off, K_P5=len, K_P6=src bank, K_P7=src off ----
; -> K_L2 = bytes written
fs_write:
        ; fs_inode_read clobbers K_P3/K_P4 (ledger D12): keep ino on the stack
        ; until fw_upd, save low offset across the call
        lda K_P3
        sta K_P8                ; ino: callees clobber K_P3 (ledger D16c)
        pha                     ; ino (pulled at fw_upd/fw_nospc)
        lda K_P4
        pha                     ; off (16-bit)
        jsr fs_inode_read
        pla
        sta K_L1                ; cur
        lda K_P5
        sta K_L2                ; remaining
        lda K_P5
        sta K_L7                ; orig len
        lda K_P7
        sta K_L3                ; src off
        lda K_P6
        sta K_L4                ; src bank
fw_l:   lda K_L2
        bne brfix0_24
        jmp fw_upd
brfix0_24:
        lda K_P11
        cmp #130
        bcc fw_off_ok
        jmp fw_nospc
fw_off_ok:
        jsr fs_offset_fb
        cmp #16515
        bcc fw_fb_ok
        jmp fw_nospc
fw_fb_ok:
        jsr fs_get_ptr          ; K_P6 = fs block (0 = hole)
        lda K_P6
        beq brfix0_25
        jmp fw_have
brfix0_25:
        ; allocate a chunk and link it
        jsr fs_alloc_chunk
        bcc brfix0_26
        jmp fw_nospc
brfix0_26:
        sta K_L5                ; chunk block
        ; mark all 8 blocks used (counter on the stack: fs_bm_set clobbers
        ; Y, so a Y loop counter never terminates -- ledger D15)
        lda #8
        pha
fw_bm:  lda K_L5
        jsr fs_bm_set
        inc K_L5
        pla
        dec a
        pha
        bne fw_bm
        pla
        ; link ptr for fb (INOBUF loaded)
        jsr fs_offset_fb
        sta K_P7
        lda K_P7
        cmp #3
        bcs fw_ind
        lda K_P7
        asl a
        asl a
        clc
        adc #8
        tax
        lda K_L5
        sec
        sbc #8                  ; chunk base
        clc
        adc #1                  ; stored ptr = block+1
        sta a:INOBUF,x
        lda #0
        sta a:INOBUF+2,x
        lda K_P8
        sta K_P3
        jsr fs_inode_write
        jmp fw_re
fw_ind:
        ; save this fb's data chunk ptr (K_L5 = datbase+8 here): the ind-block
        ; allocation below overwrites K_L5 (ledger D35)
        lda K_L5
        sec
        sbc #7
        sta K_L6                ; datbase+1
        lda K_P7
        cmp #131
        bcc fw_single
        jmp fw_dind
fw_single:
        ; single indirect
        lda a:INOBUF+20
        ora a:INOBUF+22
        bne fw_ind2
        jsr fw_alloc_table
        bcc fw_si_allocated
        jmp fw_nospc
fw_si_allocated:
        adc #1
        sta a:INOBUF+20         ; stored ptr = indbase+1
        stz a:INOBUF+22
        lda K_P8
        sta K_P3
        jsr fs_inode_write
fw_ind2:
        lda a:INOBUF+20
        sta K_LBA
        stz K_LBA+2
        ; ind block = iptr-1
        sec
        sbc #1
        sta K_LBA
        jsr cache_get
        lda K_P7
        sec
        sbc #3
        asl a
        asl a
        clc
        adc K_CADDR
        sta K_TMP
        rep #$30
        lda K_L6                ; data chunk ptr (datbase+1), not the ind block (ledger D35)
        ldy #0
        sta (K_TMP),y           ; 16-bit store covers +0,+1
        iny
        iny
        lda #0
        sta (K_TMP),y           ; zero the upper word; iny once would hit the hi byte
        lda K_CADDR
        sta K_DST
        jsr sd_write_block
        lda K_P8
        sta K_P3                ; cache_get above clobbered K_P3 (ledger D16d)
        jsr fs_inode_read
        jmp fw_re
fw_dind:
        ; double-indirect indexes begin at file block 131.
        lda K_P7
        sec
        sbc #131
        sta K_P7
        ; Allocate the double-indirect root table on first use.
        lda a:INOBUF+24
        ora a:INOBUF+26
        beq fw_di_newroot
        jmp fw_di_root
fw_di_newroot:
        jsr fw_alloc_table
        bcc fw_di_root_allocated
        jmp fw_nospc
fw_di_root_allocated:
        adc #1
        sta a:INOBUF+24
        stz a:INOBUF+26
        lda K_P8
        sta K_P3
        jsr fs_inode_write
fw_di_root:
        lda a:INOBUF+24
        sec
        sbc #1
        sta K_LBA
        stz K_LBA+2
        jsr cache_get
        lda K_P7
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        asl a
        asl a
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        lda (K_TMP),y
        bne fw_di_leaf
        ; Allocate and zero a leaf table, then link it in the root.
        jsr fw_alloc_table
        bcc fw_di_child_allocated
        jmp fw_nospc
fw_di_child_allocated:
        pha                     ; leaf table base
        lda a:INOBUF+24
        sec
        sbc #1
        sta K_LBA
        stz K_LBA+2
        jsr cache_get
        lda K_P7
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        asl a
        asl a
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        pla
        clc
        adc #1
        sta (K_TMP),y
        iny
        iny
        lda #0
        sta (K_TMP),y
        lda K_CADDR
        sta K_DST
        jsr sd_write_block
fw_di_leaf:
        lda a:INOBUF+24
        sec
        sbc #1
        sta K_LBA
        stz K_LBA+2
        jsr cache_get
        lda K_P7
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        asl a
        asl a
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        lda (K_TMP),y
        bne fw_di_child_found
        jmp fw_nospc           ; root/leaf pointer must have been linked
fw_di_child_found:
        sec
        sbc #1
        sta K_LBA
        stz K_LBA+2
        jsr cache_get
        lda K_P7
        and #$007F
        asl a
        asl a
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        lda K_L6
        sta (K_TMP),y
        iny
        iny
        lda #0
        sta (K_TMP),y
        lda K_CADDR
        sta K_DST
        jsr sd_write_block
        lda K_P8
        sta K_P3
        jsr fs_inode_read
        jmp fw_re
fw_re:  jsr fs_offset_fb
        jsr fs_get_ptr
fw_have:lda K_P6
        sta K_LBA
        stz K_LBA+2
        jsr cache_get
        ; n = min(512-boff, remaining)
        lda K_L1
        and #$01FF
        sta K_L6
        lda #512
        sec
        sbc K_L6
        sta K_P7
        lda K_L2
        cmp K_P7
        bcc fw_n1
        lda K_P7
fw_n1:  sta K_P7
        ; copy n from src to cache+boff
        lda K_P7
        sta K_P0
        lda K_L4
        sta K_P1
        lda K_L3
        sta K_P2
        lda #0
        sta K_P3
        lda K_CADDR
        clc
        adc K_L6
        sta K_P4
        jsr copy24
        lda K_CADDR
        sta K_DST
        jsr sd_write_block
        ; advance
        lda K_P7
        clc
        adc K_L1
        sta K_L1
        bcc fw_no_carry
        inc K_P11
fw_no_carry:
        lda K_L2
        sec
        sbc K_P7
        sta K_L2
        lda K_P7
        clc
        adc K_L3
        sta K_L3
        jmp fw_l
fw_nospc:
fw_upd: ; update size and mtime after any bytes written
        pla                     ; drop stacked ino
        lda K_L7
        cmp K_L2
        bne fw_changed
        stz K_L2
        rts
fw_changed:
        lda K_P11
        pha                     ; current high offset
        lda K_L1
        pha                     ; current low offset
        lda K_P8
        sta K_P3                ; ino (K_P8 survives the loop, ledger D16c)
        jsr fs_inode_read
        lds 3                   ; current high word
        cmp a:INOBUF+6
        bcc fw_stamp
        bne fw_setsize
        lds 1                   ; current low word
        cmp a:INOBUF+4
        bcc fw_stamp
fw_setsize:
        lds 1
        sta a:INOBUF+4
        lds 3
        sta a:INOBUF+6
fw_stamp:
        jsr fs_stamp_mtime
        lda K_P8
        sta K_P3
        jsr fs_inode_write
        pla                     ; drop current low offset
        pla                     ; drop current high offset
        lda K_L7
        sec
        sbc K_L2
        sta K_L2
        rts

; fs_write16: legacy low-word offset caller; preserve its K_P11 scratch cell.
fs_write16:
        lda K_P11
        pha
        stz K_P11
        jsr fs_write
        pla
        sta K_P11
        rts
; Snapshot the wall clock without a tick interrupt between the two words.
fs_stamp_mtime:
        php
        sei
        lda a:K_SECS
        sta a:INOBUF+32
        lda a:K_SECS+2
        sta a:INOBUF+34
        plp
        rts

; fw_alloc_table: allocate and zero one indirect-table chunk; A = base block.
fw_alloc_table:
        jsr fs_alloc_chunk
        bcs fw_at_fail
        sta K_L5
        lda #8
        pha
fw_at_mark:
        lda K_L5
        jsr fs_bm_set
        inc K_L5
        pla
        dec a
        pha
        bne fw_at_mark
        pla
        lda K_L5
        sec
        sbc #8
        sta K_L5
        sta K_LBA
        stz K_LBA+2
        jsr cache_get
        lda #512
        sta K_P0
        stz K_P1
        lda #ZEROBUF
        sta K_P2
        stz K_P3
        lda K_CADDR
        sta K_P4
        jsr copy24
        lda K_CADDR
        sta K_DST
        jsr sd_write_block
        lda K_L5
        clc
        rts
fw_at_fail:
        sec
        rts

; ---- directory ops ----
; fs_dir_find: K_P3 = dir ino, COMPBUF (+0 len, +1.. name) -> K_P4 = dirent
; offset, K_P3 = child ino, C=1 if not found
fs_dir_find:
        sta K_L8                ; dir ino (K_L0-7 are clobbered by fs_read/fs_size)
        lda K_L8
        sta K_P3
        jsr fs_size             ; K_P4 = size lo
        lda K_P4
        pha                     ; size on stack: K_L8 = dir ino here, K_L* die in fs_read
        lda #0
        sta K_P8                ; off
fd_l:   lds 1                   ; A = size
        sec
        sbc K_P8                ; size - off; C=0 iff size < off
        bcc fd_nf               ; off > size: past end
        beq fd_nf               ; off == size: at end
        ; read dirent at off
        lda K_L8
        sta K_P3
        lda K_P8
        sta K_P4
        lda #32
        sta K_P5
        lda #0
        sta K_P6
        lda #DIRBUF
        sta K_P7
        jsr fs_read16
        sep #$30                ; dirent fields are bytes (ledger D11)
        lda a:DIRBUF
        beq fd_next8
        ; compare name: DIRBUF+0 len vs COMPBUF+0, chars at +4 vs +1
        lda a:DIRBUF
        cmp a:COMPBUF
        bne fd_next8
        ldy #0
fd_c:   cpy a:COMPBUF
        bcs fd_match
        lda a:DIRBUF+4,y
        cmp a:COMPBUF+1,y
        bne fd_next8
        iny
        bra fd_c
fd_match:
        rep #$30
        lda K_P8
        sta K_P4
        lda a:DIRBUF+2
        sta K_P3
        pla                     ; drop stacked size
        clc
        rts
fd_next8:
        rep #$30
fd_next:
        lda K_P8
        clc
        adc #32
        sta K_P8
        bra fd_l
fd_nf:  pla                     ; drop stacked size
        sec
        rts

; fs_lookup_path: PATHBUF (bank 0, null-term) -> K_P3 = ino, K_P4 = type, C=1
fs_lookup_path:
        sep #$30                ; byte-wise path parsing (M/X discipline, ledger D11)
        ldy #0
        lda a:PATHBUF,y
        cmp #'/'
        beq fl_abs
        rep #$30
        ldx K_CUR
        lda a:PCB_POOL+P_CWD,x
        sta K_P3
        sep #$30
        ldy #0
        bra fl_comp
fl_abs: rep #$30
        lda K_FS_ROOT
        sta K_P3
        sep #$30
        ldy #1
fl_comp: ; Y = path index, K_P3 = current ino (K_L5-7 die inside fs_dir_find/fs_read)
fl_skip:
        lda a:PATHBUF,y
        beq fl_done0
        cmp #'/'
        bne fl_cp
        iny
        bra fl_skip
fl_cp:  lda #0
        sta K_L6                ; comp len
fl_c2:  lda a:PATHBUF,y
        beq fl_cend
        cmp #'/'
        beq fl_cend
        pha                     ; save char FIRST: lda K_L6 below clobbers A (ledger D73)
        lda K_L6
        cmp #31                 ; COMPBUF is 32 B incl. len byte: cap at 31 chars
        bcs fl_c2p              ; (unbounded copy ran into PATHBUF2)
        clc
        adc #1
        sta a:COMPBUF
        tax
        pla
        sta a:COMPBUF,x
        inc K_L6
        iny
        bra fl_c2
fl_c2p: pla
        iny
        bra fl_c2
fl_cend:
        lda a:COMPBUF
        beq fl_done
        ; current must be a dir; keep dir ino + path index on the stack
        ; (K_P3/K_L* are clobbered by fs_inode_read/fs_dir_find, ledger D12)
        rep #$30
        tya
        pha                     ; path index (16-bit)
        lda K_P3
        pha                     ; dir ino (16-bit)
        jsr fs_inode_read
        sep #$30
        lda a:INOBUF
        cmp #T_DIR
        bne fl_notdir2
        ; find component
        rep #$30
        pla
        jsr fs_dir_find         ; A = dir ino
        bcs fl_nf2
        pla
        tay
        sep #$30
        bra fl_comp
fl_nf2: pla                     ; discard path index
fl_nf:  rep #$30
        sec
        rts
fl_notdir2:
        rep #$30
        pla
        pla
fl_notdir:
        sec
        rts
fl_done:rep #$30
        lda K_P3
        sta K_P4
        pha                     ; result ino (fs_inode_read clobbers K_P3, ledger D12)
        jsr fs_inode_read
        pla
        sta K_P3
        lda a:INOBUF
        and #$00FF
        sta K_P4                ; type
        clc
        rts
fl_done0:
        rep #$30
        lda K_P3
        pha
        jsr fs_inode_read
        pla
        sta K_P3
        lda a:INOBUF
        and #$00FF
        sta K_P4
        clc
        rts

PATHBUF2 = $1980                 ; 128 B dir-part staging

; fs_split_path: PATHBUF -> PATHBUF2 = dir part, COMPBUF = name (+0 len).
; K_L1 = 1 if a '/' was present, else 0 (relative single component)
fs_split_path:
        sep #$30                ; byte-wise path splitting (ledger D11)
        ; strip trailing slashes first (except root "/"): "/tmp/" splits as
        ; dir "/", name "tmp" — without this the name part came out empty
        ldy #0
fsp_l:  lda a:PATHBUF,y
        beq fsp_le
        iny
        bra fsp_l
fsp_le: cpy #1
        bcc fsp_scan            ; empty path
fsp_strip:
        dey
        beq fsp_scan            ; path was "/": keep
        lda a:PATHBUF,y
        cmp #'/'
        bne fsp_scan            ; last char not a slash
        lda #0
        sta a:PATHBUF,y
        bra fsp_strip
fsp_scan:
        lda #$FF
        sta K_L0                ; last slash idx = -1 (byte cell, bmi tests sign)
        lda #0
        sta K_L1
        ldy #0
fsp_s:  lda a:PATHBUF,y
        beq fsp_e
        cmp #'/'
        bne fsp_n
        sty K_L0
        lda #1
        sta K_L1
fsp_n:  iny
        bra fsp_s
fsp_e:  ; dir part = PATHBUF[0..K_L0] (empty if K_L0<0)
        ldy #0
        lda K_L0
        bmi fsp_dir_empty
fsp_c:  lda a:PATHBUF,y
        sta a:PATHBUF2,y
        iny
        cpy K_L0
        beq fsp_c               ; dir part includes the last slash itself,
        bcc fsp_c               ; so "/f.txt" splits to dir "/" (ledger D14)
fsp_cd: lda #0
        sta a:PATHBUF2,y
        bra fsp_name
fsp_dir_empty:
        lda #0
        sta a:PATHBUF2,y
fsp_name:
        lda K_L0
        bmi fsp_rel
        tax
        inx
        bra fsp_n2
fsp_rel:ldx #0
fsp_n2: lda #0
        sta a:COMPBUF
        ldy #0
fsp_n3: lda a:PATHBUF,x
        beq fsp_ne
        cpy #31                 ; same COMPBUF cap (ledger D73)
        bcs fsp_n3s
        pha
        tya
        clc
        adc #1
        sta a:COMPBUF
        tay
        pla
        sta a:COMPBUF,y
fsp_n3s:inx                     ; no iny: Y already holds the new len (ledger D15b)
        bra fsp_n3
fsp_ne: ldy #0
fsp_sv: lda a:COMPBUF,y
        sta a:NAMEBUF,y
        iny
        cpy #32
        bne fsp_sv
        rep #$30
        rts

fs_restore_name:
        pha
        sep #$30
        ldy #0
frn_l:  lda a:NAMEBUF,y
        sta a:COMPBUF,y
        iny
        cpy #32
        bne frn_l
        rep #$30
        pla
        rts

; fs_create_inode: K_L2 = dir ino, COMPBUF = name, A = type -> K_P3 = new ino
fs_create_inode:
        sta K_P8                ; type (K_L0-7 clobbered by fs_write below)
        lda K_L2
        sta K_L8                ; dir ino
        jsr fs_alloc_inode
        bcs fci_full
        sta K_L9                ; new ino
        sta K_P3
        jsr fs_inode_read       ; zeros (clobbers K_P3, ledger D16)
        lda K_L9
        sta K_P3
        lda K_P8
        sta a:INOBUF
        lda #1
        sta a:INOBUF+2          ; nlink
        jsr fs_stamp_mtime
        jsr fs_inode_write
        ; build dirent (byte-wise, ledger D11)
        sep #$30
        lda a:COMPBUF
        sta a:DIRBUF
        lda K_P8
        sta a:DIRBUF+1
        lda K_L9
        sta a:DIRBUF+2
        lda K_L9+1
        sta a:DIRBUF+3
        ldy #0
fci_n:  cpy a:COMPBUF
        bcs fci_nd
        lda a:COMPBUF+1,y
        sta a:DIRBUF+4,y
        iny
        bra fci_n
fci_nd: rep #$30
        ; append at dir size (dir ino in K_L2, not K_L8: fs_write clobbers K_L*)
        lda K_L2
        sta K_P3
        jsr fs_size
        lda K_P4
        sta K_L7                ; dir size = append offset
        lda K_L2
        sta K_P3
        lda K_L7
        sta K_P4
        lda #32
        sta K_P5
        lda #0
        sta K_P6
        lda #DIRBUF
        sta K_P7
        lda K_L9
        pha                     ; new ino: fs_write clobbers K_L* (ledger D16b)
        jsr fs_write16
        pla
        sta K_P3
        clc
        rts
fci_full:
        sec
        rts

; fs_create_path / fs_mkdir_path: PATHBUF -> K_P3 = ino, C=1 (K_P9 = errno).
; Shared fs_create_common; A = type (T_FILE / T_DIR) selects the variant.
fs_create_path:
        lda #T_FILE
        bra fs_create_common
fs_mkdir_path:
        lda #T_DIR
fs_create_common:
        rep #$30
        and #$00FF
        pha                     ; type
        jsr fs_split_path
        lda K_L1
        beq fcc_cwd
        ; copy PATHBUF2 to PATHBUF and look up
        sep #$30
        ldy #0
fcc_c:  lda a:PATHBUF2,y
        sta a:PATHBUF,y
        beq fcc_cd
        iny
        bra fcc_c
fcc_cd: rep #$30
        jsr fs_lookup_path
        bcs fcc_enoent
        lda K_P4
        cmp #T_DIR
        bne fcc_notdir
        lda K_P3
        sta K_L2
        bra fcc_chk
fcc_cwd:ldx K_CUR
        lda a:PCB_POOL+P_CWD,x
        sta K_L2
fcc_chk:lda K_L2
        pha                     ; dir ino: fs_dir_find/fs_read clobber K_L* (ledger D16b)
        sta K_P3
        jsr fs_restore_name
        lda K_P3
        jsr fs_dir_find
        bcc fcc_eexist_pop
        pla
        sta K_L2
        pla                     ; type
        jmp fs_create_inode
fcc_eexist_pop:
        pla
        pla                     ; type
        bra fcc_eexist
fcc_enoent:
        pla
        lda #ENOENT
        sta K_P9
        sec
        rts
fcc_notdir:
        pla
        lda #ENOTDIR
        sta K_P9
        sec
        rts
fcc_eexist:
        lda #EEXIST
        sta K_P9
        sec
        rts

; fs_dir_empty: A = dir ino -> C=1 if no non-zero dirent, else C=0.
; Clobbers K_P3-10, K_L0-7; preserves K_L8/K_L9.
fs_dir_empty:
        sta K_P8
        sta K_P3
        jsr fs_size
        lda K_P4
        sta K_P9
        lda #0
        sta K_P10
fde_l:  lda K_P10
        cmp K_P9
        bcs fde_yes
        lda K_P8
        sta K_P3
        lda K_P10
        sta K_P4
        lda #32
        sta K_P5
        lda #0
        sta K_P6
        lda #DIRBUF
        sta K_P7
        jsr fs_read16
        lda a:DIRBUF
        bne fde_no
        lda K_P10
        clc
        adc #32
        sta K_P10
        bra fde_l
fde_yes: sec
        rts
fde_no:  clc
        rts

; fs_unlink_checks: A = mode (0 unlink, 1 rmdir), K_L9 = child ino.
; -> C=1 ok / C=0 + K_P9 errno. Preserves K_L8/K_L9. (D43)
fs_unlink_checks:
        pha
        lda K_L8
        pha
        lda K_L9
        pha
        lda K_L9
        sta K_P3
        jsr fs_inode_read
        lda a:INOBUF
        cmp #T_DIR
        beq fuc_dir
        lds 5
        bne fuc_notdir
        bra fuc_ok
fuc_dir:
        lds 5
        beq fuc_isdir
        lda K_L9
        jsr fs_dir_empty
        bcs fuc_ok
        lda #ENOTEMPTY
        sta K_P9
        clc
        bra fuc_x
fuc_notdir:
        lda #ENOTDIR
        sta K_P9
        clc
        bra fuc_x
fuc_isdir:
        lda #EISDIR
        sta K_P9
        clc
        bra fuc_x
fuc_ok: sec
fuc_x:  pla
        sta K_L9
        pla
        sta K_L8
        pla
        rts

; fs_size_blocks: INOBUF size -> A = ceil(size/512), capped to addressable blocks.
fs_size_blocks:
        lda a:INOBUF+6
        cmp #130
        bcc fsb_calc
        lda #16515
        rts
fsb_calc:
        lda a:INOBUF+4
        clc
        adc #511
        sta K_P0
        lda a:INOBUF+6
        adc #0
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        sta K_P1
        lda K_P0
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        ora K_P1
        cmp #16515
        bcc fsb_done
        lda #16515
fsb_done:
        rts

; fs_free_inode: K_P3 = ino -> frees data + indirect blocks, zeroes inode. (D43)
fs_free_inode:
        pha
        sta K_P3
        jsr fs_truncate
        pla
        pha
        sta K_P3
        jsr fs_inode_read
        pla
        stz a:INOBUF
        stz a:INOBUF+1
        sta K_P3
        jmp fs_inode_write

; fs_unlink_path: PATHBUF -> C=0/1 (K_P9)
fs_unlink_path:
        jsr fs_split_path
        lda K_L1
        beq fu_cwd
        sep #$30
        ldy #0
fu_c:   lda a:PATHBUF2,y
        sta a:PATHBUF,y
        beq fu_cd
        iny
        bra fu_c
fu_cd: rep #$30
        jsr fs_lookup_path
        bcc brfix0_30
        jmp fu_enoent
brfix0_30:
        lda K_P4
        cmp #T_DIR
        beq brfix0_31
        jmp fu_notdir
brfix0_31:
        lda K_P3
        sta K_L2
        bra fu_chk
fu_cwd: ldx K_CUR
        lda a:PCB_POOL+P_CWD,x
        sta K_L2
fu_chk: lda K_L2
        pha                     ; dir ino: fs_dir_find clobbers K_L0-7 (ledger D16b)
        sta K_P3
        jsr fs_restore_name
        lda K_P3
        jsr fs_dir_find
        bcc brfix0_43
        pla
        jmp fu_enoent
brfix0_43:
        lda K_P4
        sta K_TMP5              ; fs_dir_empty clobbers K_P8 during rmdir
        lda K_P3
        sta K_L9                ; child ino
        pla
        sta K_L8                ; dir ino
        lds 3                   ; A = mode (1,s = jsr retaddr)
        jsr fs_unlink_checks
        bcc fu_err
fu_zero:
        ; zero the dirent
        lda K_L8
        sta K_P3
        lda K_TMP5
        sta K_P4
        lda #32
        sta K_P5
        lda #0
        sta K_P6
        lda #ZEROBUF
        sta K_P7
        jsr fs_write16
        ; free child blocks + inode (incl. indirect block, D43). Open-fd
        ; writes on the freed inode are rejected in kw_file (type == 0).
        lda K_L9
        sta K_P3
        jsr fs_free_inode
        clc
        rts
fu_err: sec
        rts
fu_enoent:
        lda #ENOENT
        sta K_P9
        sec
        rts
fu_notdir:
        lda #ENOTDIR
        sta K_P9
        sec
        rts

; fs_truncate: K_P3 = ino -> size = 0, all data blocks + indirect freed (ledger D20)
fs_truncate:
        lda K_P3
        pha                     ; fs_get_ptr/fs_bm_clear clobber inode registers
        jsr fs_inode_read
        jsr fs_size_blocks
        sta K_L7
        stz K_L8
ft_fb:  lda K_L8
        cmp K_L7
        bcs ft_fi
        lda K_L8
        jsr fs_get_ptr          ; K_P6 = fs block (INOBUF stays loaded)
        lda K_P6
        beq ft_fn
        jsr fs_bm_clear
ft_fn:  inc K_L8
        bra ft_fb
ft_fi:  ; release the single-indirect table if allocated
        lda a:INOBUF+20
        beq ft_double
        sec
        sbc #1
        jsr fs_bm_clear
ft_double:
        lda a:INOBUF+24
        beq ft_zero
        stz K_L8
ft_di_l:
        lda K_L8
        cmp #128
        bcs ft_di_root
        lda a:INOBUF+24
        sec
        sbc #1
        sta K_LBA
        stz K_LBA+2
        jsr cache_get
        lda K_L8
        asl a
        asl a
        clc
        adc K_CADDR
        sta K_TMP
        ldy #0
        lda (K_TMP),y
        beq ft_di_next
        sec
        sbc #1
        jsr fs_bm_clear
ft_di_next:
        inc K_L8
        bra ft_di_l
ft_di_root:
        lda a:INOBUF+24
        sec
        sbc #1
        jsr fs_bm_clear
ft_zero: ; zero size + pointers through double-indirect, then write inode back
        pla
        pha
        sta K_P3
        jsr fs_inode_read
        sep #$20
        lda #0
        ldy #4
ft_z:   sta a:INOBUF,y
        iny
        cpy #28
        bne ft_z
        rep #$30
        jsr fs_stamp_mtime
        pla
        sta K_P3
        jsr fs_inode_write
        rts

; ================= IO layer (canvas 10d/10a) =================
; get_dbr: A = caller DBR (handler runs with caller's DBR active)
get_dbr:                        ; -> A = caller's DBR (handlers run with DBR=0)
        rep #$30
        lda K_CDBR              ; dp: D = KDP in handlers
        and #$00FF
        rts

; fd_to_oft: A = fd -> X = OFT byte offset, C=1 EBADF
fd_to_oft:
        cmp #16
        bcs f2o_bad
        asl a
        tay                     ; y = 2*fd
        lda (K_FDP),y           ; caller fd table (D = caller DP)
        cmp #$00FF
        beq f2o_bad
        and #$00FF
        sta K_TMP
        asl a
        asl a
        asl a                   ; idx*8
        sta K_TMP2
        lda K_TMP
        asl a
        asl a                   ; idx*4
        clc
        adc K_TMP2              ; idx*12
        tax
        clc
        rts
f2o_bad:sec
        rts

; fd_alloc: -> A = lowest free fd, C=1 EMFILE (D = caller DP)
fd_alloc:
        ldy #0
fa_l:   cpy #32
        bcs fa_full
        lda (K_FDP),y
        cmp #$00FF
        beq fa_found
        iny
        iny
        bra fa_l
fa_found:tya
        lsr a
        clc
        rts
fa_full:sec
        rts

; fd_set: A = fd, X = OFT idx (D = caller DP)
fd_set:
        pha
        asl a
        tay
        txa
        sta (K_FDP),y
        pla
        rts

; oft_alloc: -> A = idx, X = byte offset, C=1 ENFILE
oft_alloc:
        ldy #0
oa_l:   cpy #64
        bcs oa_full
        tya
        pha
        lsr a
        lsr a
        lsr a
        tax
        pla
        pha
        and #$07
        tay
        lda bitmask,y
        sep #$20                ; byte test: 16-bit and would include the adjacent byte
        and a:KDP+K_BM_OFT,x
        rep #$30
        beq oa_free
        pla
        iny
        bra oa_l
oa_free:pla                     ; idx
        pha
        pha
        lsr a
        lsr a
        lsr a
        tax
        pla
        and #$07
        tay
        lda bitmask,y
        sep #$20                ; byte-bitmap set: 8-bit so the adjacent byte survives
        ora a:KDP+K_BM_OFT,x
        sta a:KDP+K_BM_OFT,x
        rep #$30
        pla                     ; idx
        sta K_TMP
        asl a
        asl a
        asl a                   ; idx*8
        sta K_TMP2
        lda K_TMP
        asl a
        asl a                   ; idx*4
        clc
        adc K_TMP2              ; idx*12
        tax
        lda K_TMP
        clc
        rts
oa_full:sec
        rts

devtab: .byte "con",0,"nul",0,"sd0",0,"rtc",0,0,0,0,0,0,0,0

; dev_lookup: PATHBUF+5.. -> A = dev id, C=1. 16-bit throughout; byte tests
; mask the low byte (a bare beq on a 16-bit load compares both bytes).
dev_lookup:
        ldx #0
dl_l:   lda devtab,x
        and #$00FF
        beq dl_next
        ldy #5
        stx K_TMP
dl_c:   lda a:PATHBUF,y
        and #$00FF
        sta K_TMP2
        lda devtab,x
        and #$00FF
        cmp K_TMP2
        bne dl_mismatch
        iny
        inx
        lda devtab,x
        and #$00FF
        bne dl_c
        ; matched entry (devtab,x now 0); id = (entry start)/4 (K_TMP is the
        ; entry start; x-K_TMP is the name length, not the id)
        lda K_TMP
        lsr a
        lsr a
        clc
        rts
dl_mismatch:
        ldx K_TMP
dl_next:
        txa
        clc
        adc #4
        tax
        lda devtab,x
        and #$00FF
        bne dl_l
        sec
        rts

; The $DF00-$DF1F internal I/O window shadows image offsets $5F00-$5F1F:
; code/data there executes as I/O register garbage. Code now ends below $C000;
; build.sh verifies this window stays fill. Keep the existing layout padding
; before k_open because its short branches reach the ko_* labels after it.
; copy_path_in: X = path (DBR-off) -> PATHBUF; C=1 ENAMETOOLONG
copy_path_in:
        stx K_P0
        sep #$20                ; byte-wise: a 16-bit lda/beq would miss the NUL
        ldy #0                  ; when the byte after it is nonzero (stale DP)
cpi_l:  lda (K_P0),y
        sta a:PATHBUF,y
        beq cpi_d
        iny
        cpy #128
        bne cpi_l
        rep #$30
        sec
        rts
cpi_d:  rep #$30
        clc
        rts

; k_open (60): X = path, A = flags -> A = fd
k_open:
        sta K_P10               ; flags first: lda #k_open below clobbers A (ledger D20)
        lda #k_open
        sta K_TMP3
        stx K_P0
        sta K_L0
        jsr copy_path_in
        bcc brfix0_32
        jmp ko_ntl
brfix0_32:
        ; /dev/ prefix? (compare low bytes: a bare 16-bit cmp would see
        ; PATHBUF's next char against dev_pre's NUL at y=4 and never match)
        ldy #0
ko_dv:  lda a:PATHBUF,y
        and #$00FF
        sta K_TMP2
        lda dev_pre,y
        and #$00FF
        cmp K_TMP2
        bne ko_fs
        iny
        cpy #5
        bne ko_dv
        jsr dev_lookup
        bcc brfix0_33
        jmp ko_enoent
brfix0_33:
        sta K_L1
        jsr oft_alloc
        bcc brfix0_34
        jmp ko_enfile
brfix0_34:
        sta K_L2                ; idx
        sep #$20
        lda #1
        sta a:OFT_POOL+O_REF,x
        lda #T_DEV
        sta a:OFT_POOL+O_TYPE,x
        lda #O_RDWR
        sta a:OFT_POOL+O_MODE,x
        stz a:OFT_POOL+O_POS,x
        stz a:OFT_POOL+O_POS+1,x
        stz a:OFT_POOL+O_POS+2,x
        stz a:OFT_POOL+O_POS+3,x
        lda K_L1
        sta a:OFT_POOL+O_INO,x
        stz a:OFT_POOL+O_INO+1,x
        rep #$30
        jsr fd_alloc
        bcc brfix0_35
        jmp ko_emfile_oft
brfix0_35:
        pha
        ldx K_L2
        jsr fd_set
        pla
        sts 7
        clc
        rts
ko_fs:  jsr fs_lookup_path
        bcc brfix0_44
        jmp ko_maybe_create
brfix0_44:
        lda K_P4
        cmp #T_DIR
        bne brfix0_36
        lda K_P10
        and #O_WRONLY|O_RDWR
        beq brfix0_36
        jmp ko_eisdir
brfix0_36:
ko_have:lda K_P3
        sta K_L1                ; ino
        lda K_P4
        sta K_L4                ; type
        sta K_P9                ; type (survives fs_truncate)
        lda K_P10                ; flags
        and #O_TRUNC
        beq ko_hv_notr
        lda K_P10
        and #O_WRONLY|O_RDWR
        beq ko_hv_notr
        lda K_L1
        sta K_P8                ; ino (survives fs_truncate)
        sta K_P3
        jsr fs_truncate         ; clobbers K_L1/K_L4: reload (ledger D20)
        lda K_P8
        sta K_L1
        lda K_P9
        sta K_L4
ko_hv_notr:
        jsr oft_alloc
        bcc brfix0_37
        jmp ko_enfile
brfix0_37:
        sta K_L2
        sep #$20
        lda #1
        sta a:OFT_POOL+O_REF,x
        lda K_L4
        sta a:OFT_POOL+O_TYPE,x
        lda K_P10
        and #$07
        sta a:OFT_POOL+O_MODE,x
        stz a:OFT_POOL+O_POS,x
        stz a:OFT_POOL+O_POS+1,x
        stz a:OFT_POOL+O_POS+2,x
        stz a:OFT_POOL+O_POS+3,x
        lda K_L1
        sta a:OFT_POOL+O_INO,x
        stz a:OFT_POOL+O_INO+1,x
        rep #$30
        jsr fd_alloc
        bcs ko_emfile_oft
        pha
        ldx K_L2
        jsr fd_set
        pla
        sts 7
        clc
        rts
ko_maybe_create:
        lda K_P10
        and #O_CREAT
        beq ko_enoent
        jsr fs_create_path
        bcs ko_err
        lda K_P3
        sta K_L1
        lda #T_FILE
        sta K_L4
        jsr oft_alloc
        bcs ko_enfile
        sta K_L2
        sep #$20
        lda #1
        sta a:OFT_POOL+O_REF,x
        lda #T_FILE
        sta a:OFT_POOL+O_TYPE,x
        lda K_P10
        and #$07
        sta a:OFT_POOL+O_MODE,x
        stz a:OFT_POOL+O_POS,x
        stz a:OFT_POOL+O_POS+1,x
        stz a:OFT_POOL+O_POS+2,x
        stz a:OFT_POOL+O_POS+3,x
        lda K_L1
        sta a:OFT_POOL+O_INO,x
        stz a:OFT_POOL+O_INO+1,x
        rep #$30
        jsr fd_alloc
        bcs ko_emfile_oft
        pha
        ldx K_L2
        jsr fd_set
        pla
        sts 7
        clc
        rts
ko_enoent:
        lda #ENOENT
        sec
        rts
ko_ntl:
        lda #ENAMETOOLONG
        sec
        rts
ko_enfile:
        lda #ENFILE
        sec
        rts
ko_emfile_oft:                  ; fd_alloc failed after oft_alloc: free the OFT
        ldx K_L2                ; (idx; O_REF was 1) so it does not leak (ledger D61)
        jsr oft_ref_dec
ko_emfile:
        lda #EMFILE
        sec
        rts
ko_eisdir:
        jmp kr_eisdir
ko_err:
        lda K_P9
        sec
        rts

dev_pre: .byte "/dev/"

; k_close (62): A = fd -> C=0
k_close:
        sta K_L0
        jsr fd_to_oft           ; X = offset, K_TMP = idx
        bcs kc_bad
        stx K_L1
        lda K_L0
        asl a
        tay
        lda #$00FF
        sta (K_FDP),y           ; caller fd table
        ldx K_TMP
        jsr oft_ref_dec
        clc
        rts
kc_bad: lda #EBADF
        sec
        rts

; k_read (64): A = fd, X = buf, Y = len -> A = bytes read
k_read:
        pha                     ; save arg A = fd
        lda #k_read_resume
        sta K_TMP3              ; resume after prologue: K_L* restored by k_scratch_restore
        pla
        sta K_L0
        stx K_L1
        sty K_L2
k_read_resume:
        lda K_L0                ; fd for fd_to_oft (A clobbered by cop_resume on wake)
        jsr fd_to_oft
        bcs kr_badf
        stx K_L3                ; oft offset
        sep #$20
        lda a:OFT_POOL+O_TYPE,x
        rep #$30
        and #$00FF
        cmp #T_DEV
        beq kr_dev
        cmp #T_FILE
        beq kr_file
        cmp #T_DIR
        beq kr_eisdir
        cmp #T_PIPE
        bne brfix0_38
        ldx K_L3
        sep #$20
        lda a:OFT_POOL+O_MODE,x
        rep #$30
        and #$00FF
        cmp #O_WRONLY
        beq kr_badf
        jmp kr_pipe
brfix0_38:
        lda #EINVAL
        sec
        rts
kr_badf: jmp kc_bad
kr_eisdir:
        lda #EISDIR
        sec
        rts
kr_file:
        ldx K_L3
        lda a:OFT_POOL+O_INO,x
        sta K_P3
        lda a:OFT_POOL+O_POS,x
        sta K_P4
        lda a:OFT_POOL+O_POS+2,x
        sta K_P11
        lda K_L2
        sta K_P5
        jsr get_dbr
        sta K_P6
        lda K_L1
        sta K_P7
        lda K_L3
        pha                     ; fs_read clobbers K_L3 (ledger D12): save OFT off
        jsr fs_read
        ; K_L2 = bytes read; advance pos
        pla
        tax
        lda a:OFT_POOL+O_POS,x
        clc
        adc K_L2
        sta a:OFT_POOL+O_POS,x
        lda a:OFT_POOL+O_POS+2,x
        adc #0
        sta a:OFT_POOL+O_POS+2,x
        lda K_L2
        sts 7
        clc
        rts
kr_dev: ldx K_L3
        lda a:OFT_POOL+O_INO,x
        beq kr_con
        cmp #1
        beq kr_nul
        cmp #3
        bne kr_sd0
        jmp kr_rtc
kr_sd0: ; sd0: raw block at position
        lda a:OFT_POOL+O_POS,x
        sta K_LBA
        stz K_LBA+2
        lda #SDSCRATCH
        sta K_DST
        jsr sd_read_block
        bcs kr_eio
        ; copy 512 (or len) to buf
        lda K_L2
        cmp #512
        bcc kr_sd_n
        lda #512
kr_sd_n:sta K_P0
        lda #0
        sta K_P1
        lda #SDSCRATCH
        sta K_P2
        jsr get_dbr
        sta K_P3
        lda K_L1
        sta K_P4
        jsr copy24
        ldx K_L3
        inc a:OFT_POOL+O_POS,x
        lda K_P0
        sts 7
        clc
        rts
kr_eio: lda #EIO
        sec
        rts
kr_nul: lda #0
        sts 7
        clc
        rts
kr_con: ; console read from CONRING; block if empty
        lda K_CONH
        cmp K_CONTAIL
        beq kr_con_empty
        jmp kr_con_have
kr_con_empty:
        ; empty: block unless nonblocking
        ldy #1
        lda (K_CDP),y           ; caller DP flags bit 0 = stdin nonblocking
        and #$01
        beq kr_con_blk
        jmp kr_eagain          ; rel8 can't reach kr_eagain past kr_con_have
kr_con_blk:
        ldx K_CUR
        sep #$20
        lda #S_WAIT
        sta a:PCB_POOL+P_STATE,x
        lda #WCHAN_CON
        sta a:PCB_POOL+P_WCHAN,x
        stz a:PCB_POOL+P_WCHAN+1,x  ; 8-bit mode: hi byte 0 (ledger D29)
        rep #$30
        lda K_L1
        sta a:PCB_POOL+P_WARG,x
        lda K_L2
        sta a:PCB_POOL+P_WLEN,x
        jmp k_block_at
kr_con_have:
        ; avail = (tail - head) & $3F; ring is 64 B. Without the mask a
        ; wrapped ring (tail < head) yields a huge avail (D87).
        lda K_CONTAIL
        sec
        sbc K_CONH
        and #$3F
        sta K_P7
        lda K_L2
        cmp K_P7
        bcc kr_con_n
        lda K_P7
kr_con_n:sta K_P6               ; n = min(len, avail) (survives copy24)
        ; slice1 = min(n, 64 - head): bytes up to the ring end
        lda #64
        sec
        sbc K_CONH
        sta K_P7
        lda K_P6
        cmp K_P7
        bcc kr_con_s1
        lda K_P7
kr_con_s1:sta K_P5               ; slice1 len
        lda #0
        sta K_P1                ; src bank 0
        lda K_CONH
        clc
        adc #CONRING
        sta K_P2                ; src off = ring + head
        jsr get_dbr
        sta K_P3
        lda K_L1
        sta K_P4
        lda K_P5
        sta K_P0
        jsr copy24
        ; slice2 = n - slice1: the wrapped part from ring base
        lda K_P6
        sec
        sbc K_P5
        beq kr_con_adv
        sta K_P0
        lda #0
        sta K_P1
        lda #CONRING
        sta K_P2
        jsr get_dbr
        sta K_P3
        lda K_L1
        clc
        adc K_P5
        sta K_P4
        jsr copy24
kr_con_adv:
        ; advance head, masked to the 64 B ring
        lda K_CONH
        clc
        adc K_P6
        and #$3F
        sta K_CONH
        lda K_P6
        sts 7
        clc
        rts
kr_eagain:
        lda #EAGAIN
        sec
        rts
kr_rtc: ; rtc (dev 3): read = 4 B LE wall seconds (canvas 24, K_SECS)
        lda K_L2
        cmp #4
        bcc kr_rtc_n
        lda #4
kr_rtc_n:sta K_P0               ; n = min(len, 4)
        lda #0
        sta K_P1               ; src bank 0
        lda #K_SECS             ; bank-0 abs of the seconds cell
        sta K_P2
        jsr get_dbr
        sta K_P3
        lda K_L1
        sta K_P4
        jsr copy24
        lda K_P0
        sts 7
        clc
        rts
kr_pipe:
        ldx K_L3
        lda a:OFT_POOL+O_INO,x
        sta K_L5                ; pipe id
        ; ring head/tail at PIPETAB+id*4
        lda K_L5
        jsr pipe_tab_ptr
        ldy #0
        lda (K_TMP),y
        sta K_L6                ; head
        iny
        iny
        lda (K_TMP),y
        sta K_L7                ; tail
        lda K_L6
        cmp K_L7
        bne krp_have
        ; empty: EOF if no writer OFT remains, else block
        lda K_L5
        ldy #O_WRONLY
        jsr pipe_oft_alive
        bcc krp_eof
        ldy #1
        lda (K_CDP),y           ; caller DP flags: bit 0 = stdin nonblocking
        and #$01
        beq krp_blk
        jmp kr_eagain
krp_blk: lda #$4000
        jmp pipe_block
krp_eof: lda #0
        sts 7
        clc
        rts
krp_have:
        ; avail = tail - head (mod 256)
        lda K_L7
        sec
        sbc K_L6
        and #$00FF
        sta K_P7
        lda K_L2
        cmp K_P7
        bcc krp_n
        lda K_P7
krp_n: sta K_P0                ; n
        ; src 24-bit = PIPERINGS + id*256 + head ; dst = DBR:buf
        lda K_L5
        ldy K_L6
        jsr pipe_ring_ptr
        ; dst (16-bit sta K_PTR2 covers lo+hi; a stz of +1 would truncate the
        ; offset to 8 bits -- buf lives at $0xxx, not $00xx -- ledger D21)
        jsr get_dbr
        sta K_PTR2+2
        lda K_L1
        sta K_PTR2
        ldy #0
krp_l:  cpy K_P0
        bcs krp_ld
        sep #$20
        lda [K_PTR]
        sta [K_PTR2]
        rep #$20
        inc K_PTR
        lda K_PTR
        and #$00FF
        bne krp_a
        jsr pipe_ring_wrap
krp_a:  inc K_PTR2
        bne krp_b
        inc K_PTR2+1
        bne krp_b
        inc K_PTR2+2
krp_b:  iny
        bra krp_l
krp_ld: ; advance head, wake writers
        lda K_L6
        clc
        adc K_P0
        and #$00FF
        sta K_L6
        lda K_L5
        jsr pipe_tab_ptr
        ldy #0
        lda K_L6
        sta (K_TMP),y
        jsr wake_pipe_writers
        lda K_P0
        sts 7
        clc
        rts

; pipe_tab_ptr: A = pipe id; K_TMP = PIPETAB + id*4
pipe_tab_ptr:
        asl a
        asl a
        clc
        adc #PIPETAB
        sta K_TMP
        rts

; pipe_ring_ptr: A = pipe id, Y = ring offset; K_PTR = ring address in bank 0
pipe_ring_ptr:
        clc
        adc #(PIPERINGS >> 8)
        sep #$20
        sta K_PTR+1
        tya
        sta K_PTR
        stz K_PTR+2
        rep #$30
        rts

; Reset the ring pointer after its low byte wraps, preserving Y.
pipe_ring_wrap:
        lda K_L5
        xba
        and #$FF00
        clc
        adc #PIPERINGS
        sta K_PTR
        rts

; Wake WAIT tasks matching the pipe-wait class in K_TMP4.
wake_pipe_waiters:
        sta K_TMP4
        lda #0
        sta K_SLOT
wpw_l:  jsr slot_off
        sep #$20
        lda a:PCB_POOL+P_STATE,x
        cmp #S_WAIT
        rep #$30
        bne wpw_n
        lda a:PCB_POOL+P_WCHAN,x
        and #$FC00
        cmp K_TMP4
        bne wpw_n
        jsr wake_slot
wpw_n:  inc K_SLOT
        lda K_SLOT
        cmp #32
        bne wpw_l
        rts

; wake_pipe_writers: wake tasks waiting to write to a pipe
wake_pipe_writers:
        lda #$6000
        jmp wake_pipe_waiters

; k_write (66): A = fd, X = buf, Y = len -> A = bytes written
k_write:
        pha                     ; save arg A = fd
        lda #k_write_resume
        sta K_TMP3              ; resume after prologue: K_L* restored by k_scratch_restore
        pla
        sta K_L0
        stx K_L1
        sty K_L2
k_write_resume:
        lda K_L1                ; re-run KSIG setup on resume (KSIG not scratch-saved)
        sta KSIG                ; 24-bit buf pointer (caller DBR:K_L1) for kw_con
        lda K_L1+1
        sta KSIG+1
        lda K_CDBR
        and #$00FF              ; byte cell; 16-bit load would read into K_ATMP
        sta KSIG+2
        lda K_L0                ; restore fd (the KSIG setup clobbered A)
        jsr fd_to_oft
        bcs kw_badf
        stx K_L3
        sep #$20
        lda a:OFT_POOL+O_TYPE,x
        rep #$30
        and #$00FF
        cmp #T_DEV
        bne kw_notdev
        jmp kw_dev
kw_notdev:
        cmp #T_FILE
        bne kw_notfile
        jmp kw_file
kw_notfile:
        cmp #T_PIPE
        beq kw_pipe_mode
        jmp brfix0_39
kw_pipe_mode:
        ldx K_L3
        sep #$20
        lda a:OFT_POOL+O_MODE,x
        rep #$30
        and #$00FF
        cmp #O_RDONLY
        beq kw_badf
        jmp kw_pipe
brfix0_39:
        cmp #T_DIR
        beq kw_eisdir
        lda #EINVAL
        sec
        rts
kw_badf: jmp kc_bad
kw_eisdir:
        jmp kr_eisdir
kw_file:
        ldx K_L3
        txa
        pha                     ; OFT off on stack: helpers clobber K_L* (D12)
        lda a:OFT_POOL+O_INO,x
        sta K_P3
        jsr fs_inode_read       ; guard: inode freed by a concurrent unlink (D43)
        lda a:INOBUF
        bne kw_go
        pla
        lda #ENOENT
        sec
        rts
kw_go:  pla
        tax                     ; X = OFT off
        lda a:OFT_POOL+O_INO,x
        sta K_P3
        lda a:OFT_POOL+O_POS,x
        sta K_P4
        lda a:OFT_POOL+O_POS+2,x
        sta K_P11
        lda K_L2
        sta K_P5
        jsr get_dbr
        sta K_P6
        lda K_L1
        sta K_P7
        txa
        pha                     ; fs_write clobbers K_L3: save OFT off
        jsr fs_write
        pla
        tax
        lda a:OFT_POOL+O_POS,x
        clc
        adc K_L2
        sta a:OFT_POOL+O_POS,x
        lda a:OFT_POOL+O_POS+2,x
        adc #0
        sta a:OFT_POOL+O_POS+2,x
        lda K_L2
        sts 7
        clc
        rts
kw_dev: ldx K_L3
        lda a:OFT_POOL+O_INO,x
        beq kw_con
        cmp #1
        beq kw_nul
        cmp #3
        bne kw_sd0
        jmp kw_rtc
kw_sd0: ; sd0 raw block write
        lda a:OFT_POOL+O_POS,x
        sta K_LBA
        stz K_LBA+2
        lda K_L2
        cmp #512
        bcc kw_sd_n
        lda #512
kw_sd_n:sta K_P0
        ; zero the scratch block first: a partial (<512 B) write must pad
        ; with zeros, not stale SDSCRATCH contents (D85)
        lda #0
        ldy #0
kwsd_z: sta a:SDSCRATCH,y       ; 16-bit store: 256 iters cover 512 B
        iny
        cpy #256
        bcc kwsd_z
        ; copy buf -> SDSCRATCH (src bank = caller DBR, dst bank 0)
        jsr get_dbr
        sta K_P1
        lda K_L1
        sta K_P2
        lda #0
        sta K_P3
        lda #SDSCRATCH
        sta K_P4
        jsr copy24
        lda #SDSCRATCH
        sta K_DST
        jsr sd_write_block
        bcs kw_eio
        ldx K_L3
        inc a:OFT_POOL+O_POS,x
        lda K_P0
        sts 7
        clc
        rts
kw_eio: jmp kr_eio
kw_nul: lda K_L2
        sts 7
        clc
        rts
kw_con: ; write bytes to console (polled)
        ldy #0
kwc_l:  cpy K_L2
        bcs kwc_d
        lda [KSIG],y            ; 24-bit caller-DBR buffer pointer
        and #$00FF
        jsr putc
        iny
        bra kwc_l
kwc_d:  lda K_L2
        sts 7
        clc
        rts
kw_rtc: ; rtc (dev 3): write = set wall seconds from 4 B LE in buf (canvas 24)
        lda K_L2
        cmp #4
        bcc kw_rtc_n
        lda #4
kw_rtc_n:sta K_P0               ; n = min(len, 4)
        jsr get_dbr
        sta K_P1               ; src bank = caller DBR
        lda K_L1
        sta K_P2
        lda #0
        sta K_P3               ; dst bank 0
        lda #K_SECS
        sta K_P4
        jsr copy24
        lda K_P0
        sts 7
        clc
        rts
kw_pipe:
        ldx K_L3
        lda a:OFT_POOL+O_INO,x
        sta K_L5                ; pipe id
        lda K_L5
        jsr pipe_tab_ptr
        ldy #0
        lda (K_TMP),y
        sta K_L6                ; head
        iny
        iny
        lda (K_TMP),y
        sta K_L7                ; tail
        ; space = 255 - (tail-head mod 256)
        lda K_L7
        sec
        sbc K_L6
        and #$00FF
        sta K_TMP
        lda #255
        sec
        sbc K_TMP
        sta K_P7                ; space
        lda K_L2
        cmp K_P7
        bcc kwp_n
        lda K_P7
        bne kwp_n
        jmp kwp_block
kwp_n: sta K_P0                ; n
        ; copy buf -> ring[tail..]
        jsr get_dbr
        sta K_PTR2+2
        lda K_L1
        sta K_PTR2
        lda K_L5
        ldy K_L7
        jsr pipe_ring_ptr
        ldy #0
kwp_l:  cpy K_P0
        bcs kwp_ld
        sep #$20
        lda [K_PTR2]
        sta [K_PTR]
        rep #$20
        inc K_PTR
        lda K_PTR
        and #$00FF
        bne kwp_a
        jsr pipe_ring_wrap
kwp_a:  inc K_PTR2
        bne kwp_b
        inc K_PTR2+1
        bne kwp_b
        inc K_PTR2+2
kwp_b:  iny
        bra kwp_l
kwp_ld: ; advance tail, wake readers
        lda K_L7
        clc
        adc K_P0
        and #$00FF
        sta K_L7
        lda K_L5
        jsr pipe_tab_ptr
        ldy #2
        lda K_L7
        sta (K_TMP),y
        jsr wake_pipe_readers
        lda K_P0
        sts 7
        clc
        rts
kwp_block:
        ldy #1
        lda (K_CDP),y           ; caller DP flags: bit 1 = stdout nonblocking
        and #$02
        beq kwp_blk
        jmp kr_eagain
kwp_blk: lda #$6000
        jmp pipe_block

; pipe_block: A = wait-channel class; record the pipe I/O arguments and block.
pipe_block:
        pha
        ldx K_CUR
        sep #$20
        lda #S_WAIT
        sta a:PCB_POOL+P_STATE,x
        rep #$30
        pla
        clc
        adc K_L5
        sta K_TMP
        ldx K_CUR
        sep #$20
        lda K_TMP
        sta a:PCB_POOL+P_WCHAN,x
        lda K_TMP+1
        sta a:PCB_POOL+P_WCHAN+1,x
        rep #$30
        lda K_L1
        sta a:PCB_POOL+P_WARG,x
        lda K_L2
        sta a:PCB_POOL+P_WLEN,x
        jmp k_block_at

; wake_pipe_readers: wake tasks waiting to read from a pipe
wake_pipe_readers:
        lda #$4000
        jmp wake_pipe_waiters

; k_seek (68): A = fd, X:Y = 32-bit offset -> C=0/ESPIPE
k_seek:
        sta K_L0
        stx K_L1
        sty K_L2
        jsr fd_to_oft
        bcs ks_badf
        stx K_L3
        sep #$20
        lda a:OFT_POOL+O_TYPE,x
        rep #$30
        and #$00FF
        cmp #T_FILE
        beq ksk_file
        cmp #T_DIR
        beq ksk_file
        lda #ESPIPE
        sec
        rts
ks_badf: jmp kc_bad
ksk_file:
        ldx K_L3
        lda K_L1
        sta a:OFT_POOL+O_POS,x      ; 16-bit store covers +0,+1 (ledger D31)
        lda K_L2
        sta a:OFT_POOL+O_POS+2,x    ; 16-bit store covers +2,+3; stz here would
        clc                         ; clear two bytes and destroy the stored word
        rts

; k_ctl (70): A = fd, Y = cmd. 1 GETDEV 2 REWINDDIR 3 READDIR 4 UNLINK 5 MKDIR 6 RMDIR
k_ctl:  ; path args via DP $02 (DBR-off ptr)
        sta K_L0
        sty K_L1
        jsr fd_to_oft
        bcs kc2_badf
        stx K_L3
        lda K_L1
        cmp #1
        beq kc_getdev
        cmp #2
        beq kc_rewind
        cmp #3
        beq kc_readdir
        cmp #4
        bne brfix0_40
        jmp kc_unlink
brfix0_40:
        cmp #5
        bne brfix0_41
        jmp kc_mkdir
brfix0_41:
        cmp #6
        bne brfix0_42
        jmp kc_rmdir
brfix0_42:
        jmp kc_ctl_extended
kc2_badf:
        jmp kc_bad
kc_rd_notdir:
        lda #ENOTDIR
        sec
        rts
kc_getdev:
        ldx K_L3
        lda a:OFT_POOL+O_INO,x
        sts 7
        clc
        rts
kc_rewind:
        ldx K_L3
        stz a:OFT_POOL+O_POS,x      ; 16-bit stz clears +0,+1 (ledger D31)
        stz a:OFT_POOL+O_POS+2,x    ; ... and +2,+3; four 8-bit-style stz would
        clc                         ; also clear O_INO lo at O_POS+4
        rts
kc_readdir:
        ; copy next dirent (32 B) at pos into caller DP $08; A = ino or 0
        ldx K_L3
        lda a:OFT_POOL+O_TYPE,x
        and #$00FF              ; byte cell: 16-bit load spans O_MODE
        cmp #T_DIR
        bne kc_rd_notdir        ; READDIR on a file must error (ls -f test),
        lda a:OFT_POOL+O_INO,x  ; not return the file content as dirents
        sta K_P3
        lda a:OFT_POOL+O_POS,x
        sta K_L4                ; pos for the end check (fs_size clobbers K_P4)
        lda a:OFT_POOL+O_POS+2,x
        pha
        jsr fs_size             ; K_P4/K_P5 = size
        pla
        cmp K_P5
        bcc kc_rd_has
        bne kc_rd_end
        lda K_L4
        cmp K_P4
        bcs kc_rd_end           ; pos >= size -> end
kc_rd_has:
        ldx K_L3
        lda a:OFT_POOL+O_INO,x
        sta K_P3
        lda a:OFT_POOL+O_POS,x
        sta K_P4
        lda a:OFT_POOL+O_POS+2,x
        sta K_P11
        lda #32
        sta K_P5
        lda #0
        sta K_P6
        lda #DIRBUF
        sta K_P7
        lda K_L3
        pha                     ; fs_read clobbers K_L3 (ledger D12): save OFT off
        jsr fs_read
        pla
        tax                     ; X = OFT offset
        ; copy DIRBUF -> caller DP $08 (32 B)
        lda a:KDP+K_CDP
        clc
        adc #$08
        sta K_TMP
        ldy #0
kc_rdc:lda a:DIRBUF,y
        sta (K_TMP),y
        iny
        cpy #32
        bne kc_rdc
        ; advance pos
        lda a:OFT_POOL+O_POS,x
        clc
        adc #32
        sta a:OFT_POOL+O_POS,x
        lda a:OFT_POOL+O_POS+2,x
        adc #0
        sta a:OFT_POOL+O_POS+2,x
        ; A = ino (DIRBUF+2)
        lda a:DIRBUF+2
        sts 7
        clc
        rts
kc_rd_end:
        lda #0
        sts 7
        clc
        rts
kc_unlink:
        lda #0                  ; mode 0 = unlink
        pha                     ; mode on stack for fs_unlink_path (D43)
        bra kc_ur
kc_ur:  ldy #2
        lda (K_CDP),y
        tax                     ; copy_path_in takes the path ptr in X (D41)
        jsr copy_path_in
        bcs kc_ur_ntl
        jsr fs_unlink_path
        pla
        bcs kc_err
        clc
        rts
kc_ur_ntl:
        pla
        bra kc_ntl
kc_mkdir:
        ldy #2
        lda (K_CDP),y
        tax                     ; copy_path_in takes the path ptr in X (D41)
        jsr copy_path_in
        bcs kc_ntl
        jsr fs_mkdir_path
        bcs kc_err
        clc
        rts
kc_rmdir:
        lda #1                  ; mode 1 = rmdir
        pha
        bra kc_ur
kc_ntl: lda #ENAMETOOLONG
        sec
        rts
kc_err: lda K_P9
        sec
        rts

; k_dup (72): A = fd, X = target ($FF = lowest free) -> A = new fd
k_dup:
        sta K_L0
        stx K_L1
        jsr fd_to_oft
        bcs kd_badf
        lda K_TMP
        sta K_L2                ; src idx
        lda K_L1
        cmp #$00FF
        beq kd_low
        cmp #16
        bcs kd_inval
        sta K_L3                ; target fd
        ; close target if open
        jsr fd_to_oft_t
        bcc kd_ct
        bra kd_set
kd_ct:  pha
        lda K_TMP
        tax
        jsr oft_ref_dec
        pla
kd_set: lda K_L3
        ldx K_L2
        jsr fd_set
        ldx K_L2
        jsr oft_ref_inc
        lda K_L3
        sts 7
        clc
        rts
kd_low: jsr fd_alloc
        bcs kd_emfile
        sta K_L3
        bra kd_set
kd_badf: jmp kc_bad
kd_inval:
        lda #EINVAL
        sec
        rts
kd_emfile:
        lda #EMFILE
        sec
        rts
; fd_to_oft_t: like fd_to_oft but A = fd in K_L3
fd_to_oft_t:
        lda K_L3
        jmp fd_to_oft

; k_pipe (74): -> A = read fd, Y = write fd
k_pipe:
        ; find free pipe id 0-3 in K_PIPE_FREE
        ldy #0
kpp_l:  cpy #4
        bcc kpp_try
        jmp kpp_full
kpp_try:
        lda bitmask,y
        sep #$20                ; byte-bitmap test: 16-bit and/sta would touch the
        and K_PIPE_FREE         ; neighbouring DP cell (K_CONH area)
        rep #$30
        beq kpp_found
        iny
        bra kpp_l
kpp_found:
        tya
        sta K_L0
        lda bitmask,y
        sep #$20
        ora K_PIPE_FREE
        sta K_PIPE_FREE
        rep #$30
        ; zero ring head/tail
        lda K_L0
        jsr pipe_tab_ptr
        ldy #0
        lda #0
        sta (K_TMP),y
        iny
        iny
        sta (K_TMP),y
        ; read-side OFT entry
        jsr oft_alloc
        bcs kpp_enfile
        sta K_L1
        lda #O_RDONLY
        jsr kpp_oft_init
        ; read fd
        jsr fd_alloc
        bcs kpp_emfile_oft
        sta K_L2              ; read fd
        ldx K_L1
        jsr fd_set
        ; write-side OFT entry
        jsr oft_alloc
        bcs kpp_emfile_readfd
        sta K_L3
        lda #O_WRONLY
        jsr kpp_oft_init
        ; write fd
        jsr fd_alloc
        bcs kpp_emfile_fd
        sta K_L4              ; write fd
        ldx K_L3
        jsr fd_set
        lda K_L2
        sts 7                 ; A = read fd
        lda K_L4
        sts 5                 ; Y = write fd
        clc
        rts
kpp_oft_init:
        sep #$20
        sta a:OFT_POOL+O_MODE,x
        lda #1
        sta a:OFT_POOL+O_REF,x
        lda #T_PIPE
        sta a:OFT_POOL+O_TYPE,x
        lda K_L0
        sta a:OFT_POOL+O_INO,x
        stz a:OFT_POOL+O_INO+1,x
        rep #$30
        rts
kpp_enfile:
        ; oft_alloc failed after the pipe id bit was set: release it (D87)
        lda K_L0
        jsr kpp_rel_pipe
kpp_full:
        jmp ko_enfile
kpp_emfile_oft:
        ; first fd_alloc failed: the last endpoint releases the pipe id
        ldx K_L1
        jsr oft_ref_dec
        jmp ko_emfile
kpp_emfile_readfd:
        ; write OFT allocation failed: uninstall the read fd and free read OFT
        jsr kpp_drop_read
        jmp ko_enfile
kpp_emfile_fd:
        ; second fd_alloc failed: free write OFT, then use common read cleanup
        ldx K_L3
        jsr oft_ref_dec
        jsr kpp_drop_read
        jmp ko_emfile
kpp_drop_read:
        lda K_L2
        ldx #$00FF
        jsr fd_set
        ldx K_L1
        jmp oft_ref_dec
; kpp_rel_pipe: A = pipe id; clear its allocation bit (D87)
kpp_rel_pipe:
        tay
        lda bitmask,y
        sep #$20
        eor #$FF
        and K_PIPE_FREE
        sta K_PIPE_FREE
        rep #$30
        rts

; k_chdir (76): X = path -> C=0
k_chdir:
        stx K_P0
        jsr copy_path_in
        bcs kcd_ntl
        jsr fs_lookup_path
        bcs kcd_enoent
        lda K_P4
        cmp #T_DIR
        bne kcd_notdir
        ldx K_CUR
        lda K_P3
        sta a:PCB_POOL+P_CWD,x
        ; store path string into DP $60
        lda a:KDP+K_CDP
        clc
        adc #$60
        sta K_TMP
        ldy #0
        sep #$20                ; byte-wise: 16-bit lda/sta reads/writes 2 bytes per
kcd_s:  lda a:PATHBUF,y        ; y++ and would miss a single-NUL terminator
        sta (K_TMP),y
        beq kcd_d
        iny
        cpy #127
        bne kcd_s
kcd_d:  rep #$30
        clc
        rts
kcd_ntl: jmp ko_ntl
kcd_enoent:
        jmp ko_enoent
kcd_notdir:
        lda #ENOTDIR
        sec
        rts

; k_getwd (78): X = buf -> A = cwd ino, path copied
k_getwd:
        stx K_P0
        lda a:KDP+K_CDP
        clc
        adc #$60
        sta K_TMP               ; caller DP $60 (cwd path)
        ldy #0
        sep #$20                ; byte-wise: 16-bit lda/sta reads/writes 2 bytes per
kgw_l:  lda (K_TMP),y          ; y++ and requires two zero bytes to terminate
        sta (K_P0),y
        beq kgw_d
        iny
        cpy #127
        bne kgw_l
kgw_d:  rep #$30
        ldx K_CUR
        lda a:PCB_POOL+P_CWD,x
        sts 7
        clc
        rts

; ================= UART0 + banner =================
uart0_init:
        rep #$30
        lda #CSR_9600_8N1
        sta a:U0_CSR
        lda #IER_RX_EN
        sta a:U0_IER
        rts

putc:                           ; A = byte, 16-bit context; polled TX
        pha
pc_w:   lda a:U0_STS
        and #$0080
        beq pc_w
        pla
        sta a:U0_TXD
        rts

; uart0_rx_isr: drain RX into CONRING, wake console readers
uart0_rx_isr:
        sep #$20
        lda a:U0_STS
        and #$01
        beq uis_d
        rep #$30
        lda a:U0_RXD
        and #$00FF
        sep #$20
        ldx K_CONTAIL
        sta a:CONRING,x
        inx
        txa
        and #$3F
        cmp K_CONH
        beq uis_drop
        sta K_CONTAIL
uis_drop:
        bra uart0_rx_isr
uis_d:  rep #$30
        jsr wake_con_readers
        rts

wake_con_readers:
        lda #0
        sta K_SLOT
wcr_l:  jsr slot_off
        sep #$20
        lda a:PCB_POOL+P_STATE,x
        cmp #S_WAIT
        rep #$30
        bne wcr_n
        lda a:PCB_POOL+P_WCHAN,x
        cmp #WCHAN_CON
        bne wcr_n
        jsr wake_slot
wcr_n:  inc K_SLOT
        lda K_SLOT
        cmp #32
        bne wcr_l
        rts

; ================= boot spawn + demo tasks =================
boot_spawn:
        sep #$30                ; byte-wise path copy (ledger D11)
        ldx #0
bs_l:   lda bootpath,x
        sta a:PATHBUF,x
        beq bs_d
        inx
        bra bs_l
bs_d:   rep #$30
        stz a:LI_SARGV           ; boot shell: no args (D217 statics)
        stz a:LI_SARGC
        jsr fs_lookup_path
        bcc bs_go
        rts
bs_go:  ; stage the name "sh" in slot 0's scratch page +$70 (K_CUR=0 here) so
        ; load_image stamps it into the shell's page +$60
        lda #0
        jsr slot_page
        clc
        adc #$70
        tax
        sep #$20
        lda #'s'
        sta a:$0000,x
        lda #'h'
        sta a:$0001,x
        lda #0
        sta a:$0002,x
        rep #$30
        jsr load_image
        rts
bootpath: .byte "/bin/sh.x65",0

idle_loop:
        ldx #0
        jsr log_slot
        cop #PROC_YIELD         ; console RX belongs to the shell now
        bra idle_loop

task1:  ldx #1
        bra demo
task2:  ldx #2
demo:   jsr log_slot
        sep #$20                ; 8-bit: one-byte counter per slot, no overlap
        lda CNT,x               ; (16-bit lda/sta made adjacent slots' counters
        inc a                   ;  share a byte -- ledger D37)
        sta CNT,x
        rep #$30
        cop #PROC_YIELD
        bra demo

log_slot:
        lda a:KDP+K_LOGIX
        cmp #LOGMAX
        bcs ls_done
        tay
        txa
        sta SCHEDLOG,y
        inc a:KDP+K_LOGIX
ls_done: rts

print_banner:
        ldx #0
pb_l:   lda banner,x
        and #$00FF
        beq pb_sd
        jsr putc
        inx
        bra pb_l
pb_sd:  lda a:KDP+K_FS_MOUNTED
        and #$00FF
        beq pb_nsd
        ldx #0
pb_m:   lda sd_mounted,x
        and #$00FF
        beq pb_pr
        jsr putc
        inx
        bra pb_m
pb_nsd: ldx #0
pb_n:   lda sd_none,x
        and #$00FF
        beq pb_pr
        jsr putc
        inx
        bra pb_n
pb_pr:  ldx #0
pb_p:   lda prompt,x
        and #$00FF
        beq pb_pd
        jsr putc
        inx
        bra pb_p
pb_pd:  rts

banner:
        .byte $1b,$5b,$33,$33,$6d,$20,$20,$5f,$5f,$5f,$5f,$5f,$20,$20,$20,$5f
        .byte $5f,$5f,$5f,$20,$20,$20,$20,$20,$20,$20,$20,$2f,$20,$20,$20,$5f
        .byte $5f,$20,$20,$5f,$5f,$20,$20,$20,$5f,$5f,$5f,$5f,$5f,$20,$20,$20
        .byte $20,$5f,$20,$20,$20,$5f,$20,$20,$20,$20,$20,$5f,$5f,$5f,$5f,$20
        .byte $20,$20,$20,$5f,$5f,$5f,$5f,$5f,$20,$20,$20,$5f,$20,$20,$20,$5f
        .byte $0d,$0a,$1b,$5b,$33,$33,$6d,$20,$2f,$20,$5f,$5f,$5f,$5f,$7c,$20
        .byte $7c,$20,$20,$5f,$20,$5c,$20,$20,$20,$20,$20,$20,$2f,$20,$20,$20
        .byte $7c,$20,$20,$5c,$2f,$20,$20,$7c,$20,$7c,$20,$20,$5f,$5f,$5f,$7c
        .byte $20,$20,$7c,$20,$5c,$20,$7c,$20,$7c,$20,$20,$20,$2f,$20,$5f,$5f
        .byte $5f,$7c,$20,$20,$2f,$20,$5f,$5f,$5f,$5f,$7c,$20,$7c,$20,$7c,$20
        .byte $7c,$20,$7c,$0d,$0a,$1b,$5b,$31,$3b,$33,$33,$6d,$20,$7c,$20,$7c
        .byte $20,$20,$20,$20,$20,$7c,$20,$7c,$5f,$29,$20,$7c,$20,$20,$20,$20
        .byte $2f,$20,$20,$20,$20,$7c,$20,$7c,$5c,$2f,$7c,$20,$7c,$20,$7c,$20
        .byte $7c,$5f,$20,$20,$20,$20,$20,$7c,$20,$20,$5c,$7c,$20,$7c,$20,$20
        .byte $20,$5c,$5f,$5f,$5f,$20,$5c,$20,$20,$7c,$20,$7c,$20,$20,$20,$20
        .byte $20,$7c,$20,$7c,$5f,$7c,$20,$7c,$0d,$0a,$1b,$5b,$33,$33,$3b,$34
        .byte $33,$6d,$20,$7c,$20,$7c,$5f,$5f,$5f,$20,$20,$7c,$20,$20,$5f,$5f
        .byte $2f,$20,$20,$20,$20,$2f,$20,$20,$20,$20,$20,$7c,$20,$7c,$20,$20
        .byte $7c,$20,$7c,$20,$7c,$20,$7c,$5f,$5f,$5f,$20,$20,$20,$7c,$20,$7c
        .byte $5c,$20,$20,$7c,$20,$20,$20,$20,$5f,$5f,$5f,$29,$20,$7c,$20,$7c
        .byte $20,$7c,$5f,$5f,$5f,$20,$20,$7c,$20,$20,$5f,$20,$20,$7c,$0d,$0a
        .byte $1b,$5b,$33,$33,$3b,$34,$33,$6d,$20,$5c,$5f,$5f,$5f,$5f,$5f,$7c
        .byte $20,$7c,$5f,$7c,$20,$20,$20,$20,$20,$2f,$20,$20,$20,$20,$20,$20
        .byte $20,$7c,$5f,$7c,$20,$20,$7c,$5f,$7c,$20,$7c,$5f,$5f,$5f,$5f,$5f
        .byte $7c,$20,$20,$7c,$5f,$7c,$20,$5c,$5f,$7c,$20,$20,$20,$7c,$5f,$5f
        .byte $5f,$5f,$2f,$20,$20,$5c,$5f,$5f,$5f,$5f,$5f,$7c,$20,$7c,$5f,$7c
        .byte $20,$7c,$5f,$7c,$0d,$0a,$1b,$5b,$30,$6d,$20,$20,$20,$20,$43,$50
        .byte $2f,$4d,$45,$4e,$53,$43,$48,$20,$52,$45,$56,$20,$41,$20,$2d,$2d
        .byte $20,$4d,$49,$43,$52,$4f,$43,$4f,$4d,$50,$55,$54,$45,$52,$20,$44
        .byte $49,$53,$4b,$20,$4f,$50,$45,$52,$41,$54,$49,$4e,$47,$20,$53,$59
        .byte $53,$54,$45,$4d,$0d,$0a,$20,$20,$20,$20,$36,$35,$38,$31,$36,$20
        .byte $40,$20,$33,$2e,$36,$38,$36,$34,$20,$4d,$48,$5a,$20,$20,$20,$31
        .byte $20,$4d,$42,$20,$52,$41,$4d,$20,$20,$20,$33,$32,$20,$54,$41,$53
        .byte $4b,$53,$20,$20,$20,$31,$30,$30,$20,$48,$5a,$20,$54,$49,$43,$4b
        .byte $0d,$0a,$00

sd_mounted:
        .byte $20,$20,$20,$20,$53,$44,$3a,$20,$4d,$4f,$55,$4e,$54,$45
        .byte $44,$20,$28,$68,$64,$36,$66,$73,$20,$76,$33,$29,$0d,$0a,$00
sd_none:
        .byte $20,$20,$20,$20,$53,$44,$3a,$20,$4e,$4f,$20,$43,$41,$52,$44
        .byte $0d,$0a,$00

prompt: .byte "/>", $00

halt:   bra halt

; ================= vectors =================
        .segment "VECTORS"
        .word $0000, $0000
        .word k_cop
        .word halt
        .word halt
        .word halt
        .word $0000
        .word k_irq
        .word $0000, $0000, $0000, $0000, $0000, $0000
        .word k_reset
        .word $0000
