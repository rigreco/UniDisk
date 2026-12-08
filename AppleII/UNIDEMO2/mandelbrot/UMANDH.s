*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 - https://www.gnu.org/licenses/gpl.html
*
*  UMANDH.s - multi-drive async MANDELBROT host (balanced bands). org $8A00. CALL 35328.
*  Needs: SPKERN $6000, UMANDC $8000, UMANDH $8A00.
*
*  Fixed region 140x92 samples = 46 chunks of 2 rows (280 bytes each).
*  Each sample = 2x2 HGR block with Bayer dither (5 grey levels).
*  PHASE 0 = IIc only (same 4.12 kernel, ~2x slower than the drive).
*  PHASE k = k UniDisks (bands balanced on cost, see BANDS). The drives
*  AUTO-REARM: one first kick, then every READ delivers the chunk and the
*  drive computes the next one of its band by itself.
*  PHASE 4 = 3 UniDisks + the IIc (chunks interleaved, one every
*  IISTEP drive chunks) — "all together".
*  Keys: SPACE = next phase; 0-4 = DIRECT jump to that phase,
*  even while drawing (the fractal is heavy: no need to wait for
*  a phase to finish); any other key = exit.
*  The IIc computation (PHASE 0/4) checks the keyboard at every pixel
*  and stops at once: a key always answers within ~20 ms.
*  NO auxiliary memory is used.
*
*
*  --- fix: no more blocking READ -----------------------------------
*  A chunk costs seconds of computing in the drive (up to ~4.5s): NextChunk
*  did a direct READ, and the firmware keeps the host waiting in the
*  handshake for the whole time — dead keyboard, frozen screen (seen on the
*  real IIc too: PHASE 1 seemed to "freeze" after PHASE 0). Now, before
*  the READ, MODE=7 is asked (STATUS, answered by MANDPL v2): if the
*  drive is not ready, NextChunk returns AT ONCE (C=0, no work) —
*  RenderLoop checks the keyboard again and retries, maybe with
*  another drive that is already ready (BumpRR moves the round robin on).

        XC
        org $8A00

UMANDC  equ $8000
MODE    equ $FA
P1      equ $FB
P2      equ $FC

SP_INIT equ $6000
SP_SCAN equ $600C
SP_DCNT equ $610A
SP_UNIT equ $610B

SEG_BUF equ $8600           ; current chunk (read from the drive or the IIc's)
RES     equ $8900           ; UMANDC reply (STATUS: RES=0 ready)
KBD     equ $C000
KBDSTRB equ $C010
CHUNKS  equ 46
WIDTH   equ 140
MAXIT   equ 31
CR0     equ $DCCD           ; -2.2 * 4096
CRSTEP  equ 88
CI0     equ $ED9A           ; -1.15 * 4096
CISTEP  equ 102

* --- Mandelbrot kernel ZP ($C2-$DD), as MANDPL (chunk in MCHUNK) ---
_zr     equ $C2
_zi     equ $C4
_cr     equ $C6
_ci     equ $C8
_zr2    equ $CA
_zi2    equ $CC
_ma     equ $CE
_mb     equ $D0
_p      equ $D2
_n      equ $D6
_xc     equ $D7
_rows   equ $D8
_sgn    equ $D9
_slo    equ $DA
_shi    equ $DB
_op     equ $DD
* --- draw ZP (aliases, never active with the kernel) ---
_ptr    equ $C0             ; chunk data pointer
_dst    equ $C2             ; HGR row pointer
_maskc  equ $D0             ; mask of the current subpixel
_colc   equ $D1             ; column of the current subpixel
_col    equ $C5             ; HGR column of the current block (0..39)
_py     equ $C6             ; screen y of the sample (0,2,..182)
_lvl    equ $C7             ; level 0..4
_m0     equ $C8             ; mask of the block's left pixel
_xc2    equ $C9
_rr2    equ $CA
_gidx   equ $CB             ; DrawStatus
_cellx  equ $CC
_row    equ $CD
_mapp   equ $CE             ; iter->level map pointer (2B, from MAPSL/H)
* --- persistent state ($E0+) ---
_g_phase equ $E1
_g_max   equ $E3
_g_du    equ $E7
_kab     equ $E8            ; 1 = ComputeChunkH interrupted by a key
_T0      equ $E9
_T1      equ $EA
_T2      equ $EB

*=== Entry vector ($8A00 = CALL 35328) ============================
        jmp Main            ; $8A00
        jmp ComputeChunkH   ; $8A03 (A = chunk -> SEG_BUF; py65 self-test)
        jmp PlotChunk       ; $8A06 (A = chunk, data in SEG_BUF -> HGR)

*=================================================================
Main
        tsx
        stx _SaveSP
        jsr SaveZP
        jsr Scan
        stz _g_phase
        stz ENTD
        stz ENTD+1
        stz ENTD+2
        jsr SetupAll
        jsr InitHGR
RunPhase
        jsr StartRender
RenderLoop
        jsr NextChunk
        bcs :done
        lda KBD
        bpl RenderLoop
        sta KBDSTRB
        jsr KeyCmd
        cpx #1
        bcc RenderLoop      ; X=0: key ignored, go on
        beq NewPhase        ; X=1: phase in _g_phase
        jmp Quit
:done   lda KBD             ; picture complete: wait for a command
        bpl :done
        sta KBDSTRB
        jsr KeyCmd
        cpx #1
        bcc :done
        beq NewPhase
        jmp Quit
NewPhase
        jsr StopActive
        jmp RunPhase

*=== KeyCmd: A = key -> X = 0 ignore / 1 new phase / 2 exit =======
KeyCmd
        cmp #$A0            ; SPACE = next phase (wraps to 0)
        bne :dig
        lda _g_phase
        clc
        adc #1
        cmp PMAX
        bcc :set
        beq :set
        lda #0
        bra :set
:dig    cmp #$B0            ; '0'..'4' = direct jump to the phase
        bcc :quit
        cmp #$B5
        bcs :quit
        sec
        sbc #$B0
        cmp PMAX            ; phase beyond PMAX: ignore
        bcc :set
        beq :set
        ldx #0
        rts
:set    sta _g_phase
        ldx #1
        rts
:quit   ldx #2
        rts

Quit
        jsr StopActive
        jsr RestoreAll
        jsr ToText
        jsr RestoreZP
        ldx _SaveSP
        txs
        rts

*=== Scan the chain -> _g_max (cap 3); PMAX = last phase =========
Scan
        jsr SP_INIT
        jsr SP_SCAN
        lda SP_DCNT
        cmp #4
        bcc :ok
        lda #3
:ok     sta _g_max
        cmp #3
        bne :pm
        lda #4
:pm     sta PMAX
        rts

*=== SetupAll: download+install on drives 1.._g_max ==============
SetupAll
        lda _g_max
        beq :rts
        lda #1
        sta _g_du
:sl     lda _g_du
        sta SP_UNIT
        lda #0
        sta MODE
        jsr UMANDC
        inc _g_du
        lda _g_du
        cmp _g_max
        beq :sl
        bcc :sl
:rts    rts

*=== RestoreAll: MODE 3 (restore hook) on every drive ============
RestoreAll
        lda _g_max
        beq :rts
        lda #1
        sta _g_du
:rl     lda _g_du
        sta SP_UNIT
        lda #3
        sta MODE
        jsr UMANDC
        inc _g_du
        lda _g_du
        cmp _g_max
        beq :rl
        bcc :rl
:rts    rts

*=== StopActive: MODE 6 only on the drives that ENTERED async =====
*    Y does NOT survive UMANDC: the SmartPort call returns the transfer
*    count in X/Y (spec), so Y=0 on return. Without phy/ply this loop
*    cleared ENTD[0] instead of ENTD[y] and with TWO active drives it
*    never ended: ENTD[1] stayed 1, iny found it again, STOP forever.
*    See the same fix in StartRender (:kl).
StopActive
        ldy #$00
:sl     lda ENTD,y
        beq :nx
        tya
        clc
        adc #1
        sta SP_UNIT
        lda #6
        sta MODE
        phy
        jsr UMANDC
        ply
        lda #$00
        sta ENTD,y
:nx     iny
        cpy #$03
        bne :sl
        rts

*=== StartRender: bands per phase, enter+kick, clear screen =======
StartRender
        stz DCNT
        stz DONE
        stz RRD
        lda #IISTEP
        sta INEXT
        lda _g_phase
        bne :hasph
        stz NDRV            ; PHASE 0: everything to the IIc
        stz ICUR
        lda #CHUNKS
        sta IREM
        bra :vis
:hasph  cmp #4
        bcc :nd
        lda #3
:nd     sta NDRV
        lda _g_phase        ; band table base = (phase-1)*8
        sec
        sbc #1
        asl a
        asl a
        asl a
        tax
        ldy #$00
:bl     lda BANDS,x
        sta CURD,y
        inx
        lda BANDS,x
        sta REMD,y
        inx
        iny
        cpy #$03
        bne :bl
        lda BANDS,x
        sta ICUR
        inx
        lda BANDS,x
        sta IREM
        ldy #$00            ; enter+kick on the drives with a non-empty band
*    phy/ply are needed: UMANDC goes through SP_DISPATCH and the
*    SmartPort call returns the transfer count in X/Y, so Y=0 on return.
*    Without them, from the SECOND drive on: `lda CURD,y` took drive 1's
*    band, `sta ENTD,y` marked ENTD[0], and `iny/bne :kl` always found
*    the same drive again -> ENTER repeated forever, RenderLoop never
*    reached, keyboard never read. That was the PHASE 2+ hang (with one
*    drive it did not show: the following iterations find REMD=0).
:kl     lda REMD,y
        beq :ks
        tya
        clc
        adc #1
        sta SP_UNIT
        lda #2              ; ENTER async
        sta MODE
        phy
        jsr UMANDC
        ply
        lda CURD,y          ; KICK the first chunk (then auto-rearm)
        sta P1
        lda #4
        sta MODE
        phy
        jsr UMANDC
        ply
        lda #$01
        sta ENTD,y
:ks     iny
        cpy #$03
        bne :kl
:vis    jsr ClrHGR
        jmp ShowStatus

*=== NextChunk: make+draw the next chunk; C=1 = finished =========
NextChunk
        lda NDRV
        beq :iic            ; PHASE 0: IIc only
        lda IREM            ; IIc's turn? (PHASE 4, every IISTEP drive chunks)
        beq :drv
        lda DCNT
        cmp INEXT
        bcc :drv
        lda INEXT
        clc
        adc #IISTEP
        sta INEXT
        bra :iic
:drv    ldx #$03            ; drives in round robin with band left
:fd     ldy RRD
        lda REMD,y
        bne :got
        jsr BumpRR
        dex
        bne :fd
        lda IREM            ; drives finished: is the IIc left?
        bne :iic
        sec
        rts
:got    tya
        clc
        adc #1
        sta SP_UNIT
        lda #7              ; STATUS: is the chunk ready? (0 yes, 1 no)
        sta MODE
        jsr UMANDC
        lda RES
        beq :ready
        jsr BumpRR          ; not ready: NO work this pass —
        clc                 ; RenderLoop checks KBD again and retries (maybe
        rts                 ; another drive, ready in the meantime)
:ready  lda #5              ; READ chunk -> SEG_BUF
        sta MODE
        jsr UMANDC
        ldy RRD
        lda CURD,y
        sta PCHUNK
        clc
        adc #1
        sta CURD,y
        lda REMD,y
        sec
        sbc #1
        sta REMD,y
        jsr BumpRR
        inc DCNT
        bra :plot
:iic    lda IREM
        beq :none
        lda ICUR
        sta PCHUNK
        jsr ComputeChunkH   ; the IIc computes ITS chunk (A = index)
        lda _kab            ; interrupted by a key: chunk NOT counted
        bne :brk            ; (RenderLoop reads it again at once)
        inc ICUR
        dec IREM
        bra :plot
:none   sec
        rts
:brk    clc
        rts
:plot   lda PCHUNK
        jsr PlotChunk
        inc DONE
        jsr ShowStatus
        clc
        rts

BumpRR
        lda RRD
        clc
        adc #1
        cmp #$03
        bcc :s
        lda #0
:s      sta RRD
        rts

*=== PlotChunk: SEG_BUF (280 iter) -> 2x2 blocks with Bayer ======
*    PCHUNK -> screen rows 4*chunk..4*chunk+3. x goes up to 279:
*    no 8-bit LUT, the (column, mask) pair moves on
*    incrementally along the row. 2x2 Bayer thresholds:
*    (left,top)=0  (right,top)=2  (left,bot)=3  (right,bot)=1  — on if
*    level > threshold; level 0 = all off (inside the set).
PlotChunk               ; A = chunk index
        asl a
        asl a
        sta _py             ; y base (0..180)
        lda #<MAPLEV1       ; iter->level map (cyclic bands)
        sta _mapp
        lda #>MAPLEV1
        sta _mapp+1
        lda #<SEG_BUF
        sta _ptr
        lda #>SEG_BUF
        sta _ptr+1
        lda #$02
        sta _rr2
:rl     stz _col            ; start of row: column 0, mask $01
        lda #$01
        sta _m0
        lda #WIDTH
        sta _xc2
:xl     lda (_ptr)
        tay
        lda (_mapp),y       ; level 0..4
        sta _lvl
        lda _m0             ; left subpixel
        sta _maskc
        lda _col
        sta _colc
        lda _lvl            ; LEFT-TOP: threshold 0 -> on if lvl >= 1
        cmp #$01
        lda _py
        jsr PutCM
        lda _lvl            ; LEFT-BOT: threshold 3 -> on if lvl >= 4
        cmp #$04
        lda _py
        inc a
        jsr PutCM
        jsr Shft1           ; right subpixel
        lda _lvl            ; RIGHT-TOP: threshold 2 -> on if lvl >= 3
        cmp #$03
        lda _py
        jsr PutCM
        lda _lvl            ; RIGHT-BOT: threshold 1 -> on if lvl >= 2
        cmp #$02
        lda _py
        inc a
        jsr PutCM
        jsr Shft1           ; next block (new left pixel)
        lda _colc
        sta _col
        lda _maskc
        sta _m0
        inc _ptr
        bne :np
        inc _ptr+1
:np     dec _xc2
        bne :xl
        inc _py
        inc _py
        dec _rr2
        bne :rl
        rts

*--- Shft1: (_colc,_maskc) -> next pixel --------------------------
Shft1
        asl _maskc
        lda _maskc
        cmp #$80
        bne :ok
        lda #$01
        sta _maskc
        inc _colc
:ok     rts

*--- PutCM: A=y, C=1 on / C=0 off, at (_colc,_maskc) --------------
PutCM
        bcs :set
        tay
        lda HGRYLO,y
        sta _dst
        lda HGRYHI,y
        sta _dst+1
        lda _maskc
        eor #$FF
        ldy _colc
        and (_dst),y
        sta (_dst),y
        rts
:set    tay
        lda HGRYLO,y
        sta _dst
        lda HGRYHI,y
        sta _dst+1
        ldy _colc
        lda (_dst),y
        ora _maskc
        sta (_dst),y
        rts

*=== ComputeChunkH: chunk MCHUNK -> SEG_BUF (kernel = MANDPL) =====
*    Interruptible: checks KBD at every pixel; if a key is
*    waiting it leaves at once with _kab=1 (the chunk is recomputed).
ComputeChunkH           ; A = chunk index
        stz _kab
        asl a
        tax
        lda #<CI0
        sta _ci
        lda #>CI0
        sta _ci+1
        cpx #$00
        beq :cid
:cil    clc
        lda _ci
        adc #<CISTEP
        sta _ci
        lda _ci+1
        adc #>CISTEP
        sta _ci+1
        dex
        bne :cil
:cid    lda #<SEG_BUF
        sta _op
        lda #>SEG_BUF
        sta _op+1
        lda #$02
        sta _rows
:rowl   lda #<CR0
        sta _cr
        lda #>CR0
        sta _cr+1
        lda #WIDTH
        sta _xc
:pixl   bit KBD             ; key waiting? interrupt the chunk
        bmi :brk
        jsr IterPix
        sta (_op)
        inc _op
        bne :nc
        inc _op+1
:nc     clc
        lda _cr
        adc #<CRSTEP
        sta _cr
        lda _cr+1
        adc #>CRSTEP
        sta _cr+1
        dec _xc
        bne :pixl
        clc
        lda _ci
        adc #<CISTEP
        sta _ci
        lda _ci+1
        adc #>CISTEP
        sta _ci+1
        dec _rows
        bne :rowl
        rts
:brk    lda #1              ; key pressed: drop the chunk
        sta _kab
        rts

*=== IterPix / IterStep / Clamp4 / AbsMA / UMul (= MANDPL) ========
IterPix
        stz _zr
        stz _zr+1
        stz _zi
        stz _zi+1
        stz _n
:t      jsr IterStep
        bcc :t
        rts

IterStep
        lda _zr+1
        jsr Clamp4
        bcs :esc
        lda _zi+1
        jsr Clamp4
        bcs :esc
        lda _zr
        sta _ma
        lda _zr+1
        sta _ma+1
        jsr AbsMA
        lda _ma
        sta _mb
        lda _ma+1
        sta _mb+1
        jsr UMulF12
        lda _p+1
        sta _zr2
        lda _p+2
        sta _zr2+1
        lda _zi
        sta _ma
        lda _zi+1
        sta _ma+1
        jsr AbsMA
        lda _ma
        sta _mb
        lda _ma+1
        sta _mb+1
        jsr UMulF12
        lda _p+1
        sta _zi2
        lda _p+2
        sta _zi2+1
        clc
        lda _zr2
        adc _zi2
        sta _slo
        lda _zr2+1
        adc _zi2+1
        sta _shi
        bcs :esc
        sec
        lda _slo
        sbc #$01
        lda _shi
        sbc #$40
        bcs :esc
        bra :upd
:esc    lda _n
        sec
        rts
:upd    lda _zr+1
        eor _zi+1
        and #$80
        sta _sgn
        lda _zi
        sta _ma
        lda _zi+1
        sta _ma+1
        jsr AbsMA
        lda _ma
        sta _mb
        lda _ma+1
        sta _mb+1
        lda _zr
        sta _ma
        lda _zr+1
        sta _ma+1
        jsr AbsMA
        jsr UMulF11
        lda _p+1
        sta _zi
        lda _p+2
        sta _zi+1
        bit _sgn
        bpl :zpos
        sec
        lda #$00
        sbc _zi
        sta _zi
        lda #$00
        sbc _zi+1
        sta _zi+1
:zpos   clc
        lda _zi
        adc _ci
        sta _zi
        lda _zi+1
        adc _ci+1
        sta _zi+1
        sec
        lda _zr2
        sbc _zi2
        sta _zr
        lda _zr2+1
        sbc _zi2+1
        sta _zr+1
        clc
        lda _zr
        adc _cr
        sta _zr
        lda _zr+1
        adc _cr+1
        sta _zr+1
        inc _n
        lda _n
        cmp #MAXIT
        bcc :more
        lda #MAXIT
        sec
        rts
:more   clc
        rts

Clamp4
        bpl :pos
        cmp #$C1
        bcc :out
        clc
        rts
:pos    cmp #$40
        bcs :out
        clc
        rts
:out    sec
        rts

AbsMA
        lda _ma+1
        bpl :ok
        sec
        lda #$00
        sbc _ma
        sta _ma
        lda #$00
        sbc _ma+1
        sta _ma+1
:ok     rts

UMulF12
        jsr UMul16
        ldx #$04
        bra ShrX
UMulF11
        jsr UMul16
        ldx #$03
ShrX
:sh     lsr _p+3
        ror _p+2
        ror _p+1
        dex
        bne :sh
        rts
UMul16
        stz _p+2
        stz _p+3
        ldx #16
:ml     lsr _ma+1
        ror _ma
        bcc :ns
        clc
        lda _p+2
        adc _mb
        sta _p+2
        lda _p+3
        adc _mb+1
        sta _p+3
:ns     ror _p+3
        ror _p+2
        ror _p+1
        ror _p
        dex
        bne :ml
        rts

*=== ClrHGR / InitHGR / ToText ===================================
ClrHGR
        stz _ptr
        lda #$20
        sta _ptr+1
        lda #$00
:cl     ldy #$00
:c2     sta (_ptr),y
        iny
        bne :c2
        inc _ptr+1
        ldx _ptr+1
        cpx #$40
        bne :cl
        rts

InitHGR
        jsr ClrHGR
        sta $C050
        sta $C057
        sta $C054
        sta $C052
        rts

ToText
        sta $C051
        sta $C054
        sta $C056
        sta $C052
        rts

*=== HGR status: "Pp Fddddd" (chunks done), cols 1-9, rows 184-191 =
ShowStatus
        lda #10             ; 'P'
        sta STATBUF
        lda _g_phase
        sta STATBUF+1
        lda #12             ; blank
        sta STATBUF+2
        lda #11             ; 'F'
        sta STATBUF+3
        lda DONE
        sta _T0
        stz _T1
        ldx #0
:eachp  lda #$00
        sta _T2
:trys   sec
        lda _T0
        sbc Pow10Lo,x
        tay
        lda _T1
        sbc Pow10Hi,x
        bcc :nop
        sta _T1
        sty _T0
        inc _T2
        jmp :trys
:nop    lda _T2
        sta STATBUF+4,x
        inx
        cpx #5
        bne :eachp
DrawStatus
        ldx #$00
:dc     stx _cellx
        lda STATBUF,x
        asl a
        asl a
        asl a
        sta _gidx
        ldy #$00
:dr     sty _row
        tya
        clc
        adc #184
        tay
        lda HGRYLO,y
        sta _dst
        lda HGRYHI,y
        sta _dst+1
        lda _row
        clc
        adc _gidx
        tay
        lda FONT,y
        ldy _cellx
        iny
        sta (_dst),y
        ldy _row
        iny
        cpy #$08
        bne :dr
        ldx _cellx
        inx
        cpx #$09
        bne :dc
        rts

*=================================================================
SaveZP
        ldx #0
:s      lda $C0,x
        sta _ZPsave,x
        inx
        cpx #48
        bne :s
        rts
RestoreZP
        ldx #0
:r      lda _ZPsave,x
        sta $C0,x
        inx
        cpx #48
        bne :r
        rts

*=== State (absolute RAM) =========================================
IISTEP  equ 5               ; PHASE 4: one IIc chunk every IISTEP drive chunks
PMAX    dfb 0               ; last phase (3 drives -> 4)
NDRV    dfb 0               ; drives used in the current phase
ENTD    ds 3,0              ; flag: drive entered async
CURD    ds 3,0              ; next chunk per drive
REMD    ds 3,0              ; chunks left per drive
ICUR    dfb 0               ; next IIc chunk
IREM    dfb 0               ; IIc chunks left
DCNT    dfb 0               ; drive chunks completed (for interleave)
INEXT   dfb 0               ; threshold for the next IIc chunk (PHASE 4)
DONE    dfb 0               ; total chunks completed (status)
RRD     dfb 0               ; drive round robin (0..2)
PCHUNK  dfb 0               ; chunk being drawn
STATBUF ds 9,0
_SaveSP dfb 0
_ZPsave ds 48,0

* bands per phase: (start,count) x d1,d2,d3,IIc — 8 bytes per phase
*
* Bands BALANCED on the measured cost of each chunk (UNIDEMO6):
* 2.0 s at the edges, 9.2 s in the middle, because the inside of the
* set is all in the middle rows. Before, the slices had the same
* number of chunks: in PHASE 3 the middle drive (16..30) got 50% of
* the work and 3 drives were no faster than 2.
* Slices chosen with a simulator from the measured cost per chunk:
*   PHASE 2  23+23            already optimal
*   PHASE 3  18+10+18         bottleneck 87 s  (was 125 s: -30%)
*   PHASE 4  18+9+15 + IIc 4  bottleneck 83 s  (was 118 s), IIc every 5 chunks
BANDS   dfb 0,46, 0,0, 0,0, 0,0
        dfb 0,23, 23,23, 0,0, 0,0
        dfb 0,18, 18,10, 28,18, 0,0
        dfb 0,18, 18,9, 27,15, 42,4

* iterations -> level 0..4 mapping: cyclic bands (black inside)
MAPLEV1 dfb 1,2,3,4,1,2,3,4
        dfb 1,2,3,4,1,2,3,4
        dfb 1,2,3,4,1,2,3,4
        dfb 1,2,3,4,1,2,3,0

Pow10Lo dfb <10000,<1000,<100,<10,<1
Pow10Hi dfb >10000,>1000,>100,>10,>1

* 5x7 FONT: 0-9, P(10), F(11), blank(12) — bit0 = left pixel
FONT
        dfb $0E,$11,$19,$15,$13,$11,$0E,$00
        dfb $04,$06,$04,$04,$04,$04,$0E,$00
        dfb $0E,$11,$10,$0C,$02,$01,$1F,$00
        dfb $0E,$11,$10,$0C,$10,$11,$0E,$00
        dfb $08,$0C,$0A,$09,$1F,$08,$08,$00
        dfb $1F,$01,$0F,$10,$10,$11,$0E,$00
        dfb $0C,$02,$01,$0F,$11,$11,$0E,$00
        dfb $1F,$10,$08,$04,$02,$02,$02,$00
        dfb $0E,$11,$11,$0E,$11,$11,$0E,$00
        dfb $0E,$11,$11,$1E,$10,$04,$06,$00
        dfb $0F,$11,$11,$0F,$01,$01,$01,$00
        dfb $1F,$01,$01,$0F,$01,$01,$01,$00
        dfb $00,$00,$00,$00,$00,$00,$00,$00

*=== HGR tables (gen_hgrtab.py) ===================================
HGRYLO
        dfb $00,$00,$00,$00,$00,$00,$00,$00
        dfb $80,$80,$80,$80,$80,$80,$80,$80
        dfb $00,$00,$00,$00,$00,$00,$00,$00
        dfb $80,$80,$80,$80,$80,$80,$80,$80
        dfb $00,$00,$00,$00,$00,$00,$00,$00
        dfb $80,$80,$80,$80,$80,$80,$80,$80
        dfb $00,$00,$00,$00,$00,$00,$00,$00
        dfb $80,$80,$80,$80,$80,$80,$80,$80
        dfb $28,$28,$28,$28,$28,$28,$28,$28
        dfb $A8,$A8,$A8,$A8,$A8,$A8,$A8,$A8
        dfb $28,$28,$28,$28,$28,$28,$28,$28
        dfb $A8,$A8,$A8,$A8,$A8,$A8,$A8,$A8
        dfb $28,$28,$28,$28,$28,$28,$28,$28
        dfb $A8,$A8,$A8,$A8,$A8,$A8,$A8,$A8
        dfb $28,$28,$28,$28,$28,$28,$28,$28
        dfb $A8,$A8,$A8,$A8,$A8,$A8,$A8,$A8
        dfb $50,$50,$50,$50,$50,$50,$50,$50
        dfb $D0,$D0,$D0,$D0,$D0,$D0,$D0,$D0
        dfb $50,$50,$50,$50,$50,$50,$50,$50
        dfb $D0,$D0,$D0,$D0,$D0,$D0,$D0,$D0
        dfb $50,$50,$50,$50,$50,$50,$50,$50
        dfb $D0,$D0,$D0,$D0,$D0,$D0,$D0,$D0
        dfb $50,$50,$50,$50,$50,$50,$50,$50
        dfb $D0,$D0,$D0,$D0,$D0,$D0,$D0,$D0

HGRYHI
        dfb $20,$24,$28,$2C,$30,$34,$38,$3C
        dfb $20,$24,$28,$2C,$30,$34,$38,$3C
        dfb $21,$25,$29,$2D,$31,$35,$39,$3D
        dfb $21,$25,$29,$2D,$31,$35,$39,$3D
        dfb $22,$26,$2A,$2E,$32,$36,$3A,$3E
        dfb $22,$26,$2A,$2E,$32,$36,$3A,$3E
        dfb $23,$27,$2B,$2F,$33,$37,$3B,$3F
        dfb $23,$27,$2B,$2F,$33,$37,$3B,$3F
        dfb $20,$24,$28,$2C,$30,$34,$38,$3C
        dfb $20,$24,$28,$2C,$30,$34,$38,$3C
        dfb $21,$25,$29,$2D,$31,$35,$39,$3D
        dfb $21,$25,$29,$2D,$31,$35,$39,$3D
        dfb $22,$26,$2A,$2E,$32,$36,$3A,$3E
        dfb $22,$26,$2A,$2E,$32,$36,$3A,$3E
        dfb $23,$27,$2B,$2F,$33,$37,$3B,$3F
        dfb $23,$27,$2B,$2F,$33,$37,$3B,$3F
        dfb $20,$24,$28,$2C,$30,$34,$38,$3C
        dfb $20,$24,$28,$2C,$30,$34,$38,$3C
        dfb $21,$25,$29,$2D,$31,$35,$39,$3D
        dfb $21,$25,$29,$2D,$31,$35,$39,$3D
        dfb $22,$26,$2A,$2E,$32,$36,$3A,$3E
        dfb $22,$26,$2A,$2E,$32,$36,$3A,$3E
        dfb $23,$27,$2B,$2F,$33,$37,$3B,$3F
        dfb $23,$27,$2B,$2F,$33,$37,$3B,$3F
