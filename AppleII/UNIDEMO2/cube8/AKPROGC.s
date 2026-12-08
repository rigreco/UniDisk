*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 - https://www.gnu.org/licenses/gpl.html
*
*  AKPROGC.s - PROGRESSIVE VISUAL host, async point-cloud cube, org $8D00. CALL 36096.
*
*  Needed in Apple II RAM:  SPKERN $6000, AKCUBC $8000, AKPROGC $8D00.
*  ($8D00, not $9000: at $9000 the 1581B run past ~$9600 = ProDOS buffers -> NO BUFFERS.
*   $8D00 comes after BUF $8C00 and ends at ~$932D, below the buffers.)
*
*  Like AKPROG (knot) but with the 108-point CLOUD CUBE (9/edge, k=8): PHASE 0 = the
*  IIc computes all 108 points in assembler (GenPoint from embedded EDGES +
*  rotate/project); PHASE k = k async UniDisks (AKCUBC), fan-out 108/k points.
*  SPACE moves to the next phase (wrap > drives = 0), any other key = exit. Per-phase
*  frame counter = comparable pace. EDGES/SINQ embedded (PHASE 0); the payload in
*  the drive has its own at $0400. Engine identical to AKCUBPL (validated py65 + IIc).

        XC
        org $8D00

AKCUBC  equ $8000
MODE    equ $FA
P1      equ $FB
P2      equ $FC

SP_INIT equ $6000
SP_SCAN equ $600C
SP_DCNT equ $610A
SP_UNIT equ $610B

SEG_BUF equ $8600           ; AKCUBC read -> the drive's slice lands here
BUF     equ $8C00           ; assembled point buffer (108 * 2 = 216 bytes)
KBD     equ $C000
KBDSTRB equ $C010
NPTS    equ 108
CX      equ 140
CY      equ 96
STAT    equ $06D0           ; text row 21 (visible in mixed mode)

* --- cube kernel ZP ($C0-$DF), as AKCUBPL ---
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
* --- plotter ZP (aliases on $C0-$DF, never active with the kernel) ---
_ptr    equ $C0
_dst    equ $C2
_xbyte  equ $C4
_xrem   equ $C5
_mask   equ $C6
_xplot  equ $C7
_yplot  equ $C8
_du     equ $C9
_ndrive equ $CA
_pstart equ $CC
_pcount equ $CD
_nbytes equ $CE
_pcnt   equ $D7             ; PlotFrame point counter (free in the range)
* --- state kept between frames ($E0+) ---
_g_theta equ $E0
_g_phase equ $E1
_g_active equ $E2
_g_max   equ $E3
_g_frlo  equ $E4
_g_frhi  equ $E5
_g_du    equ $E7            ; drive index in the fan-out loops (1-based)

*=================================================================
Main
        tsx
        stx _SaveSP
        jsr SaveZP
        jsr Scan
        lda #$00
        sta _g_phase
        sta _g_active
        sta _g_theta
        jsr SetupAll
        jsr InitHGR
        jsr InitStatus
        jsr ResetFr
FrameLoop
        lda _g_phase
        beq :p0
        jsr KickActive          ; non-blocking kick to every drive
        jsr ClrHGR              ; overlap: the drives compute while I clear
        jsr ReadActive          ; fan-in -> BUF
        jmp :plot
:p0     jsr ComputeAll          ; PHASE 0: the IIc computes everything -> BUF
        jsr ClrHGR
:plot   jsr PlotFrame
        jsr IncFr
        jsr ShowStatus
        lda _g_theta
        clc
        adc #2
        and #$7F
        sta _g_theta
        lda KBD
        bpl FrameLoop
        sta KBDSTRB
        cmp #$A0                ; SPACE = next phase
        bne :quit
        jsr NextPhase
        jmp FrameLoop
:quit   jsr StopAll
        jsr ToText
        jsr RestoreZP
        ldx _SaveSP
        txs
        rts

*=== Scan the chain -> _g_max (cap 3) ============================
Scan
        jsr SP_INIT
        jsr SP_SCAN
        lda SP_DCNT
        cmp #4
        bcc :ok
        lda #3
:ok     sta _g_max
        rts

*=== SetupAll: download+install on drives 1.._g_max (once) =======
SetupAll
        lda _g_max
        beq :rts
        lda #1
        sta _g_du
:sl     lda _g_du
        sta SP_UNIT
        lda #0                  ; AKCUBC MODE 0 = download+install
        sta MODE
        jsr AKCUBC
        inc _g_du
        lda _g_du
        cmp _g_max
        beq :sl
        bcc :sl
:rts    rts

*=== NextPhase: next phase (wrap > max -> 0), reconfigure, clear ==
NextPhase
        lda _g_phase
        clc
        adc #1
        cmp _g_max
        bcc :set
        beq :set
        lda #0
:set    sta _g_phase
        jsr ReconfigPhase
        jsr ResetFr
        rts

*=== ReconfigPhase: async drives = 1.._g_phase, stop the old ones =
ReconfigPhase
        lda _g_active
        beq :setup
        lda #1
        sta _g_du
:stp    lda _g_du
        sta SP_UNIT
        lda #6                  ; STOP async -> firmware
        sta MODE
        jsr AKCUBC
        inc _g_du
        lda _g_du
        cmp _g_active
        beq :stp
        bcc :stp
:setup  lda _g_phase
        bne :has
        sta _g_active           ; A=0
        rts
:has    lda #1
        sta _g_du
:setl   lda _g_du
        sta SP_UNIT
        lda _g_phase
        sta _ndrive
        lda _g_du
        sta _du
        jsr PartForDrive
        lda _pstart
        sta P1
        lda _pcount
        sta P2
        lda #1                  ; SetParams
        sta MODE
        jsr AKCUBC
        lda #2                  ; ENTER async
        sta MODE
        jsr AKCUBC
        inc _g_du
        lda _g_du
        cmp _g_phase
        beq :setl
        bcc :setl
        lda _g_phase
        sta _g_active
        rts

*=== KickActive: fan-out kick to every drive 1.._g_phase =========
KickActive
        lda #1
        sta _g_du
:kl     lda _g_du
        sta SP_UNIT
        lda _g_theta
        sta P1
        lda #4                  ; KICK theta
        sta MODE
        jsr AKCUBC
        inc _g_du
        lda _g_du
        cmp _g_phase
        beq :kl
        bcc :kl
        rts

*=== ReadActive: fan-in -> SEG_BUF -> BUF (per slice) ============
ReadActive
        lda #1
        sta _g_du
:rl     lda _g_du
        sta SP_UNIT
        lda #5                  ; READ slice -> SEG_BUF
        sta MODE
        jsr AKCUBC
        lda _g_phase
        sta _ndrive
        lda _g_du
        sta _du
        jsr PartForDrive
        jsr CopySlice
        inc _g_du
        lda _g_du
        cmp _g_phase
        beq :rl
        bcc :rl
        rts

*=== StopAll: stop the active async drives + restore hook on all =
StopAll
        lda _g_active
        beq :rest
        lda #1
        sta _g_du
:stl    lda _g_du
        sta SP_UNIT
        lda #6
        sta MODE
        jsr AKCUBC
        inc _g_du
        lda _g_du
        cmp _g_active
        beq :stl
        bcc :stl
:rest   lda _g_max
        beq :rts
        lda #1
        sta _g_du
:rl     lda _g_du
        sta SP_UNIT
        lda #3                  ; AKCUBC MODE 3 = restore hook
        sta MODE
        jsr AKCUBC
        inc _g_du
        lda _g_du
        cmp _g_max
        beq :rl
        bcc :rl
:rts    rts

* _du 1-based, _ndrive = number of slices (1..3) -> _pstart/_pcount ---
*  cube 108: 1 drive=108, 2 drives=54/54, 3 drives=36/36/36 (all <=127).
PartForDrive
        lda _ndrive
        cmp #1
        bne :n2
        lda #0
        sta _pstart
        lda #108
        sta _pcount
        rts
:n2     cmp #2
        bne :n3
        lda _du
        cmp #1
        bne :u2
        lda #0
        sta _pstart
        jmp :c54
:u2     lda #54
        sta _pstart
:c54    lda #54
        sta _pcount
        rts
:n3     lda _du
        cmp #1
        bne :u2b
        lda #0
        sta _pstart
        jmp :c36
:u2b    cmp #2
        bne :u3b
        lda #36
        sta _pstart
        jmp :c36
:u3b    lda #72
        sta _pstart
:c36    lda #36
        sta _pcount
        rts

CopySlice
        lda #<BUF
        sta _dst
        lda #>BUF
        sta _dst+1
        lda _pstart
        asl a
        clc
        adc _dst
        sta _dst
        bcc :dc
        inc _dst+1
:dc     lda _pcount
        asl a
        sta _nbytes
        lda #<SEG_BUF
        sta _ptr
        lda #>SEG_BUF
        sta _ptr+1
        ldy #0
:cp     lda (_ptr),y
        sta (_dst),y
        iny
        cpy _nbytes
        bne :cp
        rts

*=================================================================
* ComputeAll - PHASE 0: the IIc computes the cube's 108 points at _g_theta
* into BUF. Same kernel as the drive (AKCUBPL ComputeSlice).
*=================================================================
ComputeAll
        lda _g_theta
        sta _theta
        lda _theta
        jsr GetCos
        sta _ct
        lda _theta
        jsr GetSin
        sta _st
        lda #0
        sta _pi
        lda #NPTS
        sta _pleft
        lda #<BUF
        sta _op
        lda #>BUF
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

*=== GenPoint: _pi -> (_x,_y,_z) point-cloud cube from EDGES (k=8) =
*    e=pi/9 edge, j=pi%9. point=start+delta*j. EDGES embedded.
GenPoint
        lda _pi
        ldx #$00
:ge     cmp #9
        bcc :ged
        sbc #9
        inx
        bne :ge
:ged    sta _j
        txa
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
        lda EDGES+3,y
        sta _ma
        lda _j
        sta _mb
        jsr SMUL
        lda _x
        clc
        adc _plo
        sta _x
        lda EDGES+4,y
        sta _ma
        lda _j
        sta _mb
        jsr SMUL
        lda _y
        clc
        adc _plo
        sta _y
        lda EDGES+5,y
        sta _ma
        lda _j
        sta _mb
        jsr SMUL
        lda _z
        clc
        adc _plo
        sta _z
        rts

*=== SMUL / MultUns (from AKCUBPL, MultUns fixed) ================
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

*=== Scale64 / ProjQ / divmod (from AKCUBPL) =====================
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

*=== GetCos / GetSin / Quad (from AKCUBPL) =======================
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

*=== EDGES: 12 edges x (sx,sy,sz,dx,dy,dz), k=8 (delta +/-10) ====
EDGES
        dfb $D8,$D8,$D8,$0A,$00,$00
        dfb $28,$D8,$D8,$00,$0A,$00
        dfb $28,$28,$D8,$F6,$00,$00
        dfb $D8,$28,$D8,$00,$F6,$00
        dfb $D8,$D8,$28,$0A,$00,$00
        dfb $28,$D8,$28,$00,$0A,$00
        dfb $28,$28,$28,$F6,$00,$00
        dfb $D8,$28,$28,$00,$F6,$00
        dfb $D8,$D8,$D8,$00,$00,$0A
        dfb $28,$D8,$D8,$00,$00,$0A
        dfb $28,$28,$D8,$00,$00,$0A
        dfb $D8,$28,$D8,$00,$00,$0A

*=================================================================
* Plotter (from AKNOTV / UPLOT, validated in Virtual ][)
*=================================================================
PlotFrame
        lda #<BUF
        sta _ptr
        lda #>BUF
        sta _ptr+1
        lda #NPTS
        sta _pcnt
:pl     ldy #0
        lda (_ptr),y
        tax
        iny
        lda (_ptr),y
        jsr PlotXY
        clc
        lda _ptr
        adc #2
        sta _ptr
        bcc :nc
        inc _ptr+1
:nc     dec _pcnt
        bne :pl
        rts

* PlotXY: X=x, A=y.
PlotXY
        cmp #192
        bcs :skip
        sta _yplot
        stx _xplot
        txa
        ldx #0
:xd     cmp #7
        bcc :xr
        sec
        sbc #7
        inx
        bne :xd
:xr     sta _xrem
        stx _xbyte
        lda #1
        ldy _xrem
        beq :md
:ml     asl a
        dey
        bne :ml
:md     sta _mask
        lda _yplot
        and #7
        asl a
        asl a
        clc
        adc #$20
        sta _dst+1
        stz _dst
        lda _yplot
        lsr a
        lsr a
        lsr a
        and #7
        tay
        lda _dst
        clc
        adc MidLo,y
        sta _dst
        lda _dst+1
        adc MidHi,y
        sta _dst+1
        lda _yplot
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        tay
        lda _dst
        clc
        adc RowLo,y
        sta _dst
        lda _dst+1
        adc #0
        sta _dst+1
        lda _dst
        clc
        adc _xbyte
        sta _dst
        bcc :pc
        inc _dst+1
:pc     ldy #0
        lda (_dst),y
        ora _mask
        sta (_dst),y
:skip   rts

ClrHGR
        stz _ptr
        lda #$20
        sta _ptr+1
:cl     lda #0
        ldy #0
:cl2    sta (_ptr),y
        iny
        bne :cl2
        inc _ptr+1
        lda _ptr+1
        cmp #$40
        bne :cl
        rts

InitHGR
        jsr ClrHGR
        sta $C050               ; graphics
        sta $C057               ; hires
        sta $C054               ; page 1
        sta $C053               ; mixed (4 text rows at the bottom)
        rts

ToText
        sta $C051
        sta $C054
        sta $C056
        sta $C052
        rts

*=================================================================
* Status (text row 21) + frame counter
*=================================================================
InitStatus
        ldx #19
:ic     lda StatTpl,x
        sta STAT,x
        dex
        bpl :ic
        rts

ShowStatus
        lda _g_phase
        clc
        adc #$B0
        sta STAT+6
        jsr Bin2Dec
        rts

* Bin2Dec: _g_frlo/_g_frhi -> 5 ASCII digits at STAT+14
Bin2Dec
        lda _g_frlo
        sta _T0
        lda _g_frhi
        sta _T1
        ldx #0
:eachp  lda #$B0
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
        sta STAT+15,x
        inx
        cpx #5
        bne :eachp
        rts

ResetFr
        lda #0
        sta _g_frlo
        sta _g_frhi
        rts
IncFr
        inc _g_frlo
        bne :s
        inc _g_frhi
:s      rts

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

_T0     equ $E9
_T1     equ $EA
_T2     equ $EB

MidLo   dfb $00,$80,$00,$80,$00,$80,$00,$80
MidHi   dfb $00,$00,$01,$01,$02,$02,$03,$03
RowLo   dfb $00,$28,$50
Pow10Lo dfb <10000,<1000,<100,<10,<1
Pow10Hi dfb >10000,>1000,>100,>10,>1
*       "PHASE n  FRAME nnnnn"  (n at idx6, digits at idx15-19)
StatTpl dfb $D0,$C8,$C1,$D3,$C5,$A0,$B0,$A0
        dfb $A0,$C6,$D2,$C1,$CD,$C5,$A0,$B0
        dfb $B0,$B0,$B0,$B0

_SaveSP dfb 0
_ZPsave ds 48,0
