*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*  AKCUBPL.s — ASYNC engine payload (point-cloud cube) for the UniDisk drive.
*  org $0505. = AKNOTPL (async loop validated on the IIc) with ONE piece changed:
*  GenPoint builds the point-cloud cube from the EDGES table (12 edges),
*  instead of the knot. The rest (SMUL/MultUns/Scale64/ProjQ/ComputeSlice rotate+
*  project, GetSin) is IDENTICAL to AKNOTPL/ENG3DPL (both validated).
*
*  TABLES OUTSIDE THE PAYLOAD (RAM persistence test 12/12 on the IIc):
*    SINQ  -> $0400 (33B)   ; EDGES -> $0421 (72B)
*  The host downloads them once to $0400; the payload (code only) fits in 763B.
*
*  Protocol (same as AKNOTPL):
*    firmware mode:  $07 = ENTER the async loop (ACK $A5)
*    Execute $050B   = SetParams (A=PSTART, X=PCOUNT) -> this drive's slice
*    Execute $050E   = ComputeSlice (py65 SELF-TEST: uses _theta/_pstart/_pcount)
*    async mode:     $07 sub=theta = KICK ; sub=$FF = STOP ; $06 = READ slice
*  Background (bus idle): if pending -> ComputeSlice (cube at theta) in $0200.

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
SINQ     equ $0400          ; quarter-wave sine table (33B, downloaded)
EDGES    equ $0421          ; 12 edges x (sx,sy,sz,dx,dy,dz) (72B, downloaded)

* --- kernel ZP ($C0-$DF), as AKNOTPL/ENG3DPL ---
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

*--- SetResp: reply ptr=$0200, len=A ----------------------------
SetResp
        sta $3F
        lda #$00
        sta $40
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
*       $06 async = READ slice (already in $0200)
        jsr setCommon
        lda _pcount
        asl a
        jsr SetResp
        jsr LEB08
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
        jsr SetResp
        jsr LEB08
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

*=== GenPoint: _pi -> (_x,_y,_z) point-cloud cube from EDGES =====
*    (from ENG3DPL). e=pi/9 edge, j=pi%9. point=start+delta*j.
*    9 points per edge (k=8) -> 12*9 = 108 points (1 drive <=127/read).
GenPoint
        lda _pi
        ldx #$00
:ge     cmp #9
        bcc :ged
        sbc #9              ; carry set by cmp (9 points per edge)
        inx
        bne :ge
:ged    sta _j              ; j = pi mod 9
        txa                 ; e*6 -> Y
        asl a
        sta _tmp
        asl a
        clc
        adc _tmp
        tay
        lda EDGES,y
        sta _x
        lda EDGES+1,y
        sta _y
        lda EDGES+2,y
        sta _z
        lda EDGES+3,y       ; x += dx*j
        sta _ma
        lda _j
        sta _mb
        jsr SMUL
        lda _x
        clc
        adc _plo
        sta _x
        lda EDGES+4,y       ; y += dy*j
        sta _ma
        lda _j
        sta _mb
        jsr SMUL
        lda _y
        clc
        adc _plo
        sta _y
        lda EDGES+5,y       ; z += dz*j
        sta _ma
        lda _j
        sta _mb
        jsr SMUL
        lda _z
        clc
        adc _plo
        sta _z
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

*=== GetCos / GetSin / Quad (SINQ a $0400) =======================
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
