*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*  MANDPL.s — ASYNC MANDELBROT payload, 4.12 fixed point.
*  org $0505. Protocol = AKCUB2PL (command hook, auto-rearm):
*    $07 enter; async $07 sub=CHUNK kick / sub=$FE STATUS / sub=$FF
*    stop; $06 READ chunk.
*  CHUNK = 2 rows of 140 samples = 280 bytes of iteration counts
*  (0..31; 31 = inside the set) in $0200. After every READ the drive
*  moves on to CHUNK+1 by itself (auto-rearm) — the host reads in sequence.
*
*  --- v2: compute in SLICES OF WORK, no longer in one go ------------
*  A chunk costs ~2-4.5s of computing: doing it all at once inside
*  asyncLoop kept the host stuck in the handshake for the whole time (a
*  bug also seen on the real IIc: phase 1 of [M] seemed to "freeze").
*  ComputeChunkStep does ONE pixel per asyncLoop pass, alternating with
*  the LEAF0 poll: the drive stays responsive to STATUS/kick/stop WHILE
*  it computes. STATUS (sub $FE) answers _jact (1 = chunk in progress,
*  0 = ready) so the host can ask instead of reading blindly
*  (a READ during the compute is still valid: the firmware's
*  handshake makes it wait, as before).
*
*  Arithmetic (mirrors gen_mandel.py, bit-exact):
*    4.12 signed 16-bit; products |a|*|b| unsigned >>12 (>>11 for
*    2*zr*zi), sign applied after (truncation toward zero). CLAMP before
*    squaring: |z| >= ~4 -> out (avoids overflow past 16.0). Escape: carry
*    out of zr2+zi2 (17 bits) or sum > $4000 (4.0).
*  Fixed region: CR0=-2.2 step 88/4096, CI0=-1.15 step 102/4096.
*  No tables at $0400.

        XC
        org $0505

LEA1D    equ $EA1D
LEB08    equ $EB08
LEBFD    equ $EBFD
SelUnit0 equ $E67C
LEAF0    equ $EAF0
FwLoop   equ $E79C
SYNC     equ $C3
MAXIT    equ 31
WIDTH    equ 140
STATCMD  equ $FE             ; kick sub reserved for STATUS (chunks: 0-45)
CR0      equ $DCCD          ; -9011 = -2.2 * 4096
CRSTEP   equ 88
CI0      equ $ED9A          ; -4710 = -1.15 * 4096
CISTEP   equ 102

* --- Mandelbrot kernel ZP ($C0-$DF) ---
_chunk  equ $C0             ; chunk index (from the kick, auto-rearm +1)
_zr     equ $C2             ; 2B
_zi     equ $C4             ; 2B
_cr     equ $C6             ; 2B
_ci     equ $C8             ; 2B
_zr2    equ $CA             ; 2B (unsigned)
_zi2    equ $CC             ; 2B (unsigned)
_ma     equ $CE             ; 2B multiplier (destroyed)
_mb     equ $D0             ; 2B multiplicand
_p      equ $D2             ; 4B 32-bit product
_n      equ $D6             ; iteration counter
_xc     equ $D7             ; column counter
_rows   equ $D8             ; row counter (2)
_sgn    equ $D9             ; sign of zr*zi
_slo    equ $DA             ; escape sum lo
_shi    equ $DB             ; escape sum hi
_op     equ $DD             ; output pointer (2B)
* --- async ZP ($E0+) ---
_jact   equ $E0             ; 1 = chunk in progress (was _pending), 0 = ready
_pstart equ $E1
_pcount equ $E2
_oldL   equ $E3
_oldH   equ $E4

*=== Stable entry vector ==========================================
        jmp InstallImpl     ; $0505
        jmp RestoreImpl     ; $0508
        jmp SetParamsImpl   ; $050B  (compatibility: not used)
        jmp ComputeChunk    ; $050E  (self-test py65)

*=== Install / Restore / SetParams ================================
InstallImpl
        lda $0088
        sta _oldL
        lda $0089
        sta _oldH
        lda #<MyHook
        sta $0088
        lda #>MyHook
        sta $0089
        rts
RestoreImpl
        lda _oldL
        sta $0088
        lda _oldH
        sta $0089
        rts
SetParamsImpl
        sta _pstart
        stx _pcount
        rts

*=== MyHook (firmware mode) =======================================
MyHook
        lda $4C
        cmp #$07
        beq doEnter
        jmp $E825

setCommon
        ldx #$00
        lda $55
        cmp $0B
        beq :sc
        inx
:sc     stx $13
        lda #$80
        sta $5E
        rts

*--- SetResp: reply ptr=$0200, len = X:A (A=lo, X=hi) -------------
SetResp
        sta $3F
        stx $40
        lda #$00
        sta $25
        lda #$02
        sta $26
        rts

*--- AckSend: 1-byte reply (A) — enter/kick/stop/status ----------
*    Scratch at $04F0, NEVER $0200: that is the chunk's data buffer —
*    an ACK there during a STATUS poll overwrote the already computed
*    pixel 0 (bug found while writing the test of the STATUS sub:
*    repeated polls during the compute -> first byte of the chunk
*    read as $00).
AckSend
        sta $04F0
        jsr setCommon
        lda #$01
        sta $3F
        stz $40
        lda #$F0
        sta $25
        lda #$04
        sta $26
        jmp LEB08

*=== $07 firmware mode: ENTER the async loop ======================
doEnter
        lda #$A5
        jsr AckSend
        stz _jact
        ldx #$FF
        txs
        jmp setupRx
asyncLoop
        lda _jact
        beq :peek
        jsr ComputeChunkStep   ; ONE pixel per pass: stays responsive
:peek   jsr LEAF0
        bcs asyncLoop
        cmp #SYNC
        bne asyncLoop
        jsr LEA1D
        lda $4C
        cmp #$07
        beq :c7
*       $06 async = READ chunk (280 bytes) + AUTO-REARM chunk+1.
*       If the chunk is not ready yet (a host that reads without
*       asking STATUS first) the READ finishes the compute here —
*       the same blocking contract as always. STATUS is still the only
*       way NOT to wait.
:waitc  lda _jact
        beq :rdy
        jsr ComputeChunkStep
        bra :waitc
:rdy    jsr setCommon
        lda #<280
        ldx #>280
        jsr SetResp
        jsr LEB08
        inc _chunk          ; auto-rearm: next chunk without a kick
        jsr ComputeChunkInit
        jmp setupRx
:c7     lda $50
        cmp #$FF
        beq doStop
        cmp #STATCMD        ; STATUS: is it ready? (_jact: 1 in progress, 0 ready)
        beq doStatus
        sta _chunk
        jsr ComputeChunkInit
        lda #$A5
        jsr AckSend
        jmp setupRx
doStatus
        lda _jact
        jsr AckSend
        jmp setupRx
setupRx
        jsr LEBFD
        lda #$08
        jsr SelUnit0
        jmp asyncLoop
doStop
        lda #$5B
        jsr AckSend
        jmp FwLoop

*=== ComputeChunkInit: set up ci/op/rows/xc/cr for _chunk; _jact=1 =
ComputeChunkInit
        lda _chunk          ; ci = CI0 + (2*chunk)*CISTEP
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
:cid    stz _op
        lda #$02
        sta _op+1
        lda #$02
        sta _rows
        lda #<CR0
        sta _cr
        lda #>CR0
        sta _cr+1
        lda #WIDTH
        sta _xc
        lda #$01
        sta _jact
        rts

*=== ComputeChunkStep: ONE pixel; when the chunk is done _jact=0 ====
*    Same sequence as ComputeChunk (below), split into single
*    steps: bit-exact, checked against gen_mandel.py.
ComputeChunkStep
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
        bne :rts            ; more pixels in this row
        lda #WIDTH          ; row done: set up the next one
        sta _xc
        lda #<CR0
        sta _cr
        lda #>CR0
        sta _cr+1
        clc
        lda _ci
        adc #<CISTEP
        sta _ci
        lda _ci+1
        adc #>CISTEP
        sta _ci+1
        dec _rows
        bne :rts            ; more rows
        stz _jact           ; CHUNK COMPLETE
:rts    rts

*=== ComputeChunk: SYNCHRONOUS wrapper (py65 self-test, $050E) =====
*    Init + Step loop until the chunk is complete: same result as
*    before, for compatibility with the existing self-test.
ComputeChunk
        jsr ComputeChunkInit
:lp     jsr ComputeChunkStep
        lda _jact
        bne :lp
        rts

*=== IterPix: A = iterations(cr,ci), 0..31 ========================
IterPix
        stz _zr
        stz _zr+1
        stz _zi
        stz _zi+1
        stz _n
:t      jsr IterStep        ; C=1 -> done (A = n)
        bcc :t
        rts

*--- IterStep: one step; C=0 continue, C=1 end with A=n -----------
IterStep
        lda _zr+1           ; clamp |zr| >= ~4 -> out
        jsr Clamp4
        bcs :esc
        lda _zi+1           ; clamp |zi|
        jsr Clamp4
        bcs :esc
        lda _zr             ; zr2 = (|zr|*|zr|) >> 12 (unsigned)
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
        lda _zi             ; zi2 = (|zi|*|zi|) >> 12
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
        clc                 ; s = zr2+zi2: carry (>=16.0) -> out
        lda _zr2
        adc _zi2
        sta _slo
        lda _zr2+1
        adc _zi2+1
        sta _shi
        bcs :esc
        sec                 ; s > 4.0 ($4000) -> out
        lda _slo
        sbc #$01
        lda _shi
        sbc #$40
        bcs :esc
        bra :upd
:esc    lda _n
        sec
        rts
:upd    lda _zr+1           ; zi' = trunc(zr*zi/2048) + ci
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
        sec                 ; sign: negate (truncation toward zero)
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
        sec                 ; zr' = zr2 - zi2 + cr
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

*--- Clamp4: A = signed high byte; C=1 if |v| >= ~4.0 ------------
Clamp4
        bpl :pos
        cmp #$C1
        bcc :out            ; < $C1 -> v <= -3.996 -> out
        clc
        rts
:pos    cmp #$40
        bcs :out            ; >= 4.0 -> out
        clc
        rts
:out    sec
        rts

*--- AbsMA: _ma (16-bit signed) -> |_ma| -------------------------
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

*--- UMulF12/F11: (_ma * _mb) unsigned -> _p, then >>12 / >>11 ----
*    16-bit result in _p+1/_p+2. _ma destroyed.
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
