*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*  AKTORPL.s — ASYNC payload, TORUS of points, 16-bit. org $0505.
*  = AKCUB2PL (same protocol: auto-rearm, 16-bit READ) with a TORUS
*  GenPoint: 16x16 grid = 256 points, symmetry axis along Z so the
*  Y rotation makes it tumble. For each row v (16 points) rho and z are
*  constant and are computed once (row caching).
*    rho = R1 + (r*cos(8v))/64 ; z = (r*sin(8v))/64
*    x = (rho*cos(8u))/64 ; y = (rho*sin(8u))/64
*  256 points = 512 bytes: PCOUNT=0 means 256 (special case in READ).
*  TABLES at $0400: SINQ only (33B). Vector $050E = ComputeSlice (py65).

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
TOR_R1   equ 25              ; major radius
TOR_R    equ 12              ; tube radius
SINQ     equ $0400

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
* --- torus GenPoint ZP (free in the payload) ---
_fresh  equ $E5             ; !=0 -> first point of the slice
_tu     equ $E6             ; current u (0..15)
_rho    equ $E7             ; R1 + r*cos(av)/64 (constant along the row)
_rz     equ $E8             ; r*sin(av)/64 (z constant along the row)
_av     equ $E9             ; row angle (8*v)
_au     equ $EA             ; point angle (8*u)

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
*       PCOUNT=0 = 256 points -> len 512 ($0200)
        jsr setCommon
        lda _pcount
        bne :n256
        ldx #$02            ; 512 bytes
        lda #$00
        bra :sr
:n256   asl a               ; A = lo, C = bit8
        pha
        lda #$00
        rol a               ; A = hi (0/1)
        tax
        pla                 ; A = lo
:sr     jsr SetResp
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
:csl    jsr GenPointTor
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

*=== GenPointTor: _pi -> (_x,_y,_z) on the 16x16 torus ============
*    First point of the slice: v=pi/16 (shift), u=pi&15, row+point.
*    Then: u++; at the end of a row (u=16) av += 8 and rho/z are recomputed.
*    PCOUNT=0 (full slice of 256) works: _pleft starts at 0 and
*    dec makes it loop 256 times.
GenPointTor
        lda _fresh
        bne :full
        inc _tu
        lda _tu
        cmp #$10
        bcc :pt             ; same row
        stz _tu             ; new row
        lda _av
        clc
        adc #$08
        sta _av
        bra :row
:full   stz _fresh
        lda _pi
        and #$0F
        sta _tu
        lda _pi
        lsr a
        and #$78            ; av = (pi/16)*8 = (pi>>1) AND $78
        sta _av
:row    lda _av             ; rho = R1 + (r*cos(av))/64
        jsr GetCos
        jsr TorMulR
        clc
        adc #TOR_R1
        sta _rho
        lda _av             ; row z = (r*sin(av))/64
        jsr GetSin
        jsr TorMulR
        sta _rz
:pt     lda _tu             ; au = 8*u
        asl a
        asl a
        asl a
        sta _au
        jsr GetCos          ; x = (rho*cos(au))/64
        sta _ma
        lda _rho
        sta _mb
        jsr SMUL
        jsr Scale64
        sta _x
        lda _au
        jsr GetSin          ; y = (rho*sin(au))/64
        sta _ma
        lda _rho
        sta _mb
        jsr SMUL
        jsr Scale64
        sta _y
        lda _rz
        sta _z
        rts

TorMulR                     ; A(signed) -> trunc(A*r/64)
        sta _ma
        lda #TOR_R
        sta _mb
        jsr SMUL
        jmp Scale64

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
