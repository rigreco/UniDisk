*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*  AKCUB2PL.s — ASYNC payload, DENSE point-cloud cube, 16-bit. org $0505.
*  = the UNIDEMO4 AKCUB2PL with TWO optimizations:
*    1) AUTO-REARM (O3): after every $06 READ the drive advances by itself
*       theta += 2 and sets _pending again -> computes the next slice
*       WITHOUT waiting for the host's kick. The $07 kick still sets
*       the starting theta (and stays compatible with UNIDEMO4).
*    2) INCREMENTAL GenPoint (O6): the slice's first point is computed
*       in full (edge start + j delta steps), the following ones
*       accumulate the delta (+/-4) — bit-exact vs SMUL(delta,j) because
*       it is the same integer arithmetic mod 256, ~700 cycles less per point.
*  Refactored for space: one AckSend (enter/kick/stop), CSub for the
*  projection, setupRx tail-jumps to asyncLoop, compact Quad/ProjQ.
*
*  TABLES at $0400 (downloaded): SINQ ($0400, 33B), EDGES ($0421, 72B, k=20).
*  Protocol: $07 enter; Execute $050B SetParams; $050E ComputeSlice
*  (py65 self-test); async $07 sub=theta KICK / $FF STOP; $06 READ slice
*  (16-bit, up to 504B) + auto-rearm.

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
PPE      equ 21              ; points per edge (k=20) -> 12*21 = 252
SINQ     equ $0400
EDGES    equ $0421

* --- kernel ZP ($C0-$DF), as AKCUB2PL/UNIDEMO4 ---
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
_op     equ $DD
_mlo    equ $DF
* --- async ZP ($E0+) ---
_pending equ $E0
_pstart equ $E1
_pcount equ $E2
_oldL   equ $E3
_oldH   equ $E4
* --- incremental GenPoint ZP (free in the payload) ---
_fresh  equ $E5             ; !=0 -> first point of the slice
_eoff   equ $E6             ; current edge offset in EDGES (6*e)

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

*--- AckSend: 1-byte reply (A) — enter/kick/stop ------------------
AckSend
        sta $0200
        jsr setCommon
        lda #$01
        ldx #$00
        jsr SetResp
        jmp LEB08

*=== $07 firmware mode: ENTER the async loop ======================
doEnter
        lda #$A5
        jsr AckSend
        stz _pending
        ldx #$FF
        txs
        jmp setupRx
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
*       $06 async = READ slice (16-bit len) + AUTO-REARM theta+=2
        jsr setCommon
        lda _pcount
        asl a               ; A = lo, C = bit8
        pha
        lda #$00
        rol a               ; A = hi (0/1)
        tax
        pla                 ; A = lo
        jsr SetResp
        jsr LEB08
        lda _theta          ; auto-rearm: next frame without a kick
        clc
        adc #$02
        sta _theta
        lda #$01
        sta _pending
        jmp setupRx
:c7     lda $50
        cmp #$FF
        beq doStop
        sta _theta
        lda #$01
        sta _pending
        lda #$A5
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

*=== ComputeSlice: cube slice [_pstart.._pstart+_pcount) at theta =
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
        sta _fresh          ; A=2 (!=0): first point in full
:csl    jsr GenPoint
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
        lda #CX
        jsr CSub
        sta _sxout
        lda _y
        jsr ProjQ
        lda _xsign
        eor #$01
        sta _xsign
        lda #CY
        jsr CSub
        sta _tmp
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
:csn    dec _pleft          ; (_pi is only needed for the 1st point: GenPoint is incremental)
        beq :csd
        jmp :csl
:csd    rts

*--- CSub: A=centro; _xsign=0 -> A+_numlo, !=0 -> A-_numlo -------
CSub
        ldx _xsign
        bne :neg
        clc
        adc _numlo
        rts
:neg    sec
        sbc _numlo
        rts

*=== INCREMENTAL GenPoint: _pi -> (_x,_y,_z) from EDGES ===========
*    First point of the slice (_fresh!=0): e=pi/21, j=pi%21,
*    coord = start[e] + j delta steps (bit-exact vs SMUL:
*    same integer sum mod 256). Following points: j++ and
*    coord += delta; at the end of an edge eoff += 6 and coord = start.
GenPoint
        lda _fresh
        bne :full
        inc _j
        lda _j
        cmp #PPE
        bcc AddDelta        ; same edge: coord += delta (tail)
        stz _j              ; new edge
        lda _eoff
        clc
        adc #$06
        sta _eoff
        bra :start
:full   stz _fresh
        lda _pi
        ldx #$00
:ge     cmp #PPE
        bcc :ged
        sbc #PPE
        inx
        bne :ge
:ged    sta _j
        txa
        asl a
        sta _tmp
        asl a
        clc
        adc _tmp
        sta _eoff
:start  ldy _eoff           ; coord = start of the edge
        lda EDGES,y
        sta _x
        lda EDGES+1,y
        sta _y
        lda EDGES+2,y
        sta _z
        ldx _j              ; + j delta steps (0 for a new edge)
        beq :gd
:jl     jsr AddDelta
        dex
        bne :jl
:gd     rts

AddDelta
        ldy _eoff
        lda _x
        clc
        adc EDGES+3,y
        sta _x
        lda _y
        clc
        adc EDGES+4,y
        sta _y
        lda _z
        clc
        adc EDGES+5,y
        sta _z
        rts

*=== SMUL / MultUns (tested) =====================================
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

*=== Scale64 / ProjQ / divmod ===================================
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

*=== GetCos / GetSin / Quad (SINQ at $0400) ======================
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
:qd     tax
        lda SINQ,x
        rts
