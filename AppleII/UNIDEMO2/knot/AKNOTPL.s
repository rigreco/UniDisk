*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*  AKNOTPL.s — ASYNC engine payload (Lissajous knot) for the UniDisk drive.
*  org $0505. UNIDEMO5 VERSION: "missing arc" fix — the length of the READ
*  reply is now 16-BIT (SetResp takes A=lo, X=hi, as AKCUB2PL), so a
*  single drive can serve ALL 128 points of the knot (256 bytes; the
*  8-bit version wrapped to 0 with PCOUNT=128 — that is why the knot was
*  stuck at 120 points and 6.25% of the arc, u=120..127, was missing).
*  Added the $050E -> ComputeSlice vector for the py65 self-test,
*  and AUTO-REARM as in AKCUB2PL: after every READ theta += 2 and
*  _pending=1 (the host no longer kicks every frame; the kick is still
*  used for the phase sync and overwrites theta).
*
*  Protocol:
*    firmware mode:  $07 = ENTER the async loop (ACK $A5; no $06 gate)
*    Execute $050B   = SetParams (A=PSTART, X=PCOUNT) -> this drive's slice
*    async mode:     $07 sub=theta = KICK (sets theta+pending, immediate ACK)
*                    $07 sub=$FF   = STOP (back to the firmware)
*                    $06           = READ slice (2*PCOUNT bytes from $0200, 16-bit)
*  Background (bus idle): if pending -> ComputeSlice (knot at theta) in $0200.
*  -> the drive computes while the IIc plots the previous frame = overlap.

        XC
        org $0505

LEA1D    equ $EA1D
LEB08    equ $EB08
LEBFD    equ $EBFD
SelUnit0 equ $E67C
LEAF0    equ $EAF0
FwLoop   equ $E79C
SYNC     equ $C3
CX       equ 140
CY       equ 96
KNOT_PY  equ 32
KNOT_PZ  equ 16

* --- kernel ZP ($C0-$DF), as UCLOUD/ENG3DPL ---
_theta  equ $C0
_pi     equ $C1
_pleft  equ $C2
_j      equ $C4
_ct     equ $C5
_st     equ $C6
_x      equ $C7
_y      equ $C8
_z      equ $C9
_ma     equ $CA
_mb     equ $CB
_msign  equ $CC
_mb2    equ $CD
_mphi   equ $CE
_plo    equ $CF
_phi    equ $D0
_p1lo   equ $D1
_p1hi   equ $D2
_xr     equ $D3
_zr     equ $D4
_d      equ $D5
_xsign  equ $D6
_sxout  equ $D8
_tmp    equ $D9
_numlo  equ $DA
_numhi  equ $DB
_gtmp   equ $DC
_op     equ $DD             ; output pointer (2 bytes)
_mlo    equ $DF
* --- async ZP ($E0+) ---
_pending equ $E0
_pstart equ $E1
_pcount equ $E2
_oldL   equ $E3
_oldH   equ $E4

*=== Stable entry vector ==========================================
        jmp InstallImpl     ; $0505
        jmp RestoreImpl     ; $0508
        jmp SetParamsImpl   ; $050B  (A=PSTART, X=PCOUNT)
        jmp ComputeSlice    ; $050E  (self-test py65)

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

*=== $07 firmware mode: ENTER the async loop ======================
doEnter
        jsr setCommon
        lda #$A5
        sta $0200
        lda #$01
        ldx #$00
        jsr SetResp
        jsr LEB08          ; ACK ourselves (no RTS to the firmware)
        stz _pending
        ldx #$FF
        txs
        jsr setupRx
*--- async loop: compute while the bus is idle, non-blocking peek -
asyncLoop
        lda _pending
        beq :peek
        jsr ComputeSlice
        stz _pending
:peek   jsr LEAF0
        bcs asyncLoop
        cmp #SYNC
        bne asyncLoop
        jsr LEA1D
        lda $4C
        cmp #$07
        beq :c7
*       $06 async = READ slice (already in $0200): len = 2*PCOUNT, 16 bit
        jsr setCommon
        lda _pcount
        asl a               ; A = lo, C = bit8 (PCOUNT=128 -> 256!)
        pha
        lda #$00
        rol a               ; A = hi (0/1)
        tax
        pla                 ; A = lo
        jsr SetResp
        jsr LEB08
        lda _theta          ; AUTO-REARM: next frame without a kick
        clc
        adc #$02
        sta _theta
        lda #$01
        sta _pending
        jsr setupRx
        jmp asyncLoop
:c7     lda $50            ; sub-code
        cmp #$FF
        beq doStop
        sta _theta         ; KICK: theta from the sub-code
        lda #$01
        sta _pending
        jsr setCommon
        lda #$A5
        sta $0200
        lda #$01
        ldx #$00
        jsr SetResp
        jsr LEB08
        jsr setupRx
        jmp asyncLoop
setupRx
        jsr LEBFD
        lda #$08
        jmp SelUnit0
doStop
        jsr setCommon
        lda #$5B
        sta $0200
        lda #$01
        ldx #$00
        jsr SetResp
        jsr LEB08
        jmp FwLoop

*=== ComputeSlice: knot slice [_pstart.._pstart+_pcount) at theta =
ComputeSlice
        lda _theta
        jsr GetCos
        sta _ct
        lda _theta
        jsr GetSin
        sta _st
        lda _pstart
        sta _pi
        lda _pcount
        sta _pleft
        lda #$00
        sta _op
        lda #$02
        sta _op+1
:csl    jsr GenPointKnot
        lda _x
        sta _ma
        lda _ct
        sta _mb
        jsr SMUL
        lda _plo
        sta _p1lo
        lda _phi
        sta _p1hi
        lda _z
        sta _ma
        lda _st
        sta _mb
        jsr SMUL
        sec
        lda _p1lo
        sbc _plo
        sta _plo
        lda _p1hi
        sbc _phi
        sta _phi
        jsr Scale64
        sta _xr
        lda _x
        sta _ma
        lda _st
        sta _mb
        jsr SMUL
        lda _plo
        sta _p1lo
        lda _phi
        sta _p1hi
        lda _z
        sta _ma
        lda _ct
        sta _mb
        jsr SMUL
        clc
        lda _p1lo
        adc _plo
        sta _plo
        lda _p1hi
        adc _phi
        sta _phi
        jsr Scale64
        sta _zr
        lda _zr
        clc
        adc #128
        sta _d
        lda _xr
        jsr ProjQ
        lda _xsign
        beq :xa
        sec
        lda #CX
        sbc _numlo
        jmp :xs
:xa     clc
        lda #CX
        adc _numlo
:xs     sta _sxout
        lda _y
        jsr ProjQ
        lda _xsign
        bne :yb
        sec
        lda #CY
        sbc _numlo
        jmp :ys
:yb     clc
        lda #CY
        adc _numlo
:ys     sta _tmp
        ldy #$00
        lda _sxout
        sta (_op),y
        iny
        lda _tmp
        sta (_op),y
        clc
        lda _op
        adc #$02
        sta _op
        bcc :csn
        inc _op+1
:csn    inc _pi
        dec _pleft
        beq :csd
        jmp :csl
:csd    rts

*=== GenPointKnot (from UCLOUD, tested with py65) =================
GenPointKnot
        lda _pi
        asl a
        clc
        adc _pi
        and #$7F
        jsr KnotCoord
        sta _x
        lda _pi
        asl a
        clc
        adc #KNOT_PY
        and #$7F
        jsr KnotCoord
        sta _y
        lda _pi
        clc
        adc #KNOT_PZ
        and #$7F
        jsr KnotCoord
        sta _z
        rts
KnotCoord
        jsr GetSin
        sta _ma
        lda #40
        sta _mb
        jsr SMUL
        jsr Scale64
        rts

*=== SMUL / MultUns (tested with py65) ============================
SMUL
        lda _ma
        eor _mb
        and #$80
        sta _msign
        lda _ma
        bpl :am
        eor #$FF
        clc
        adc #$01
:am     pha
        lda _mb
        bpl :bm
        eor #$FF
        clc
        adc #$01
:bm     tax
        pla
        jsr MultUns
        sta _plo
        lda _mphi
        sta _phi
        lda _msign
        beq :sd
        sec
        lda #$00
        sbc _plo
        sta _plo
        lda #$00
        sbc _phi
        sta _phi
:sd     rts
MultUns
        stx _mb2
        sta _mlo
        lda #$00
        sta _plo
        ldx #$08
:ml     lsr _mlo
        bcc :ms
        clc
        adc _mb2
:ms     ror a
        ror _plo
        dex
        bne :ml
        sta _mphi
        lda _plo
        rts

*=== Scale64 / ProjQ / divmod ====================================
Scale64
        lda _phi
        bpl :pos
        sec
        lda #$00
        sbc _plo
        sta _plo
        lda #$00
        sbc _phi
        sta _phi
        jsr Shr6
        lda _plo
        eor #$FF
        clc
        adc #$01
        rts
:pos    jsr Shr6
        lda _plo
        rts
Shr6    ldx #$06
:sh     lsr _phi
        ror _plo
        dex
        bne :sh
        rts
ProjQ
        bpl :pp
        eor #$FF
        clc
        adc #$01
        ldx #$01
        bne :pq
:pp     ldx #$00
:pq     stx _xsign
        lsr a
        sta _numhi
        lda #$00
        ror a
        sta _numlo
        jmp divmod
divmod
        lda #$00
        ldx #16
:dl     asl _numlo
        rol _numhi
        rol a
        bcs :sub
        cmp _d
        bcc :ds
:sub    sbc _d
        inc _numlo
:ds     dex
        bne :dl
        rts

*=== GetCos / GetSin / Quad ======================================
GetCos
        clc
        adc #32
GetSin
        and #$7F
        cmp #64
        bcc :gh
        sec
        sbc #64
        jsr Quad
        eor #$FF
        clc
        adc #$01
        rts
:gh     jsr Quad
        rts
Quad
        cmp #33
        bcc :qd
        sta _gtmp
        lda #64
        sec
        sbc _gtmp
        tax
        lda SINQ,x
        rts
:qd     tax
        lda SINQ,x
        rts

SINQ
        dfb $00,$03,$06,$09,$0C,$10,$13,$16
        dfb $18,$1B,$1E,$21,$24,$26,$29,$2B
        dfb $2D,$2F,$31,$33,$35,$37,$38,$3A
        dfb $3B,$3C,$3D,$3E,$3F,$3F,$40,$40
        dfb $40
