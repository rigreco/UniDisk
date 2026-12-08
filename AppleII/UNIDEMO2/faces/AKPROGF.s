*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 - https://www.gnu.org/licenses/gpl.html
*
*  AKPROGF.s - PROGRESSIVE VISUAL host, async FILLED cube of FACES 16-bit.
*  org $8A00. CALL 35328.
*
*  Needed in Apple II RAM:  SPKERN $6000, AKFACEC $8000, AKPROGF $8A00.
*
*  = the UNIDEMO4 AKPROGF with optimizations O1/O2/O4/O5/O6
*  (see AKPROG2C.s): LUT plotter, no kick per frame (auto-rearm
*  payload), full-screen page flipping with HGR status, erase-by-points
*  on 3 rotating buffers, ComputeAll with incremental faces GenPoint.
*
*  PHASE 0 = IIc only (a fair baseline). PHASE k = k async UniDisks.
*  PHASE 4 (with 3 drives only): the 3 UniDisks compute 70 points each
*  AND the IIc the last 6 (210..215) — "all together". Estimated gain
*  ~0-1% (host almost saturated): the IIc measurement decides.

        XC
        org $8A00

AKFACEC equ $8000
MODE    equ $FA
P1      equ $FB
P2      equ $FC

SP_INIT equ $6000
SP_SCAN equ $600C
SP_DCNT equ $610A
SP_UNIT equ $610B

SEG_BUF equ $8600           ; AKCUB2C read -> the drive's slice lands here (512B)
BUFA    equ $7000           ; 3 point buffers (252*2=504B): they rotate between
BUFB    equ $7200           ; "current" and "old" of page 1/2
BUFC    equ $7400
KBD     equ $C000
KBDSTRB equ $C010
NPTS    equ 216
IICSTA  equ 210             ; PHASE 4: the IIc computes points 210..215
IICNP   equ 6               ; (drives: 70+70+70, IIc: 6)
IICOFF  equ 420             ; offset in the point buffer = 2*IICSTA
CX      equ 140
CY      equ 96

* --- cube kernel ZP ($C0-$DF), as AKCUB2PL ---
_theta  equ $C0
_pi     equ $C1
_pleft  equ $C2
_fu     equ $C3             ; faces GenPoint: u (persistent within the slice)
_fc     equ $C4             ; (free, for symmetry with the payload)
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
* --- plotter/draw ZP (aliases on $C0-$DF, never active with the kernel) ---
_ptr    equ $C0
_dst    equ $C2
_mask   equ $C6
_du     equ $C9
_ndrive equ $CA
_cnthi  equ $CB             ; CopySlice: bytes left hi (16-bit)
_pstart equ $CC
_pcount equ $CD
_nbytes equ $CE             ; CopySlice: bytes left lo
_pgoff  equ $CF             ; hi offset of the drawing page ($00/$20)
_hid    equ $D0             ; hidden page (0/1) during DrawFrame
_obuf   equ $D1             ; OLDBUF hi byte of the hidden page
_gidx   equ $D2             ; DrawStatus: glyph offset
_cellx  equ $D3             ; DrawStatus: current cell
_row    equ $D4             ; DrawStatus: current row
_pcnt   equ $D7
_fv     equ $D7             ; faces GenPoint: v (alias of _pcnt: separate phases)
* --- state kept between frames ($E0+) ---
_g_theta equ $E0
_g_phase equ $E1
_g_active equ $E2
_g_max   equ $E3
_g_frlo  equ $E4
_g_frhi  equ $E5
_g_disp  equ $E6            ; DISPLAYED page (0=$2000, 1=$4000)
_g_du    equ $E7
_bufcur  equ $E8            ; hi byte of the current point buffer
_T0      equ $E9
_T1      equ $EA
_T2      equ $EB
_old1    equ $EC            ; hi byte of the point buffer drawn on page 1
_old2    equ $ED            ; same for page 2
_ocnt    equ $EE            ; bit0/bit1: page 1/2 has points to erase
_fresh   equ $EF            ; GenPoint: !=0 -> first point of the slice

*=== Entry vector ($8A00 = CALL 35328) ============================
        jmp Main            ; $8A00
        jmp ComputeAll      ; $8A03 (self-test py65)
        jmp DrawFrame       ; $8A06 (self-test py65)
        jmp ComputeIIc      ; $8A09 (py65 self-test — PHASE 4 slice)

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
        sta _g_disp
        sta _ocnt
        lda #>BUFA
        sta _bufcur
        lda #>BUFB
        sta _old1
        lda #>BUFC
        sta _old2
        jsr SetupAll
        jsr InitHGR
        jsr ResetFr
        jsr StatusBoth
FrameLoop
        lda _g_phase
        beq :p0
        jsr ReadActive      ; fan-in (the drives re-arm themselves at theta+2)
        lda _g_phase        ; PHASE 4: the IIc computes the tail while the
        cmp #4              ; drives already prepare the next frame
        bne :draw
        jsr ComputeIIc
        jmp :draw
:p0     jsr ComputeAll
:draw   jsr IncFr
        jsr DrawFrame       ; erase old / plot / status / flip / swap
        lda _g_theta
        clc
        adc #2
        and #$7F
        sta _g_theta
        lda KBD
        bpl FrameLoop
        sta KBDSTRB
        cmp #$A0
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
        cmp #3              ; with 3 drives there is also PHASE 4
        bne :pm
        lda #4
:pm     sta PMAX
        rts

*=== SetupAll: download+install on drives 1.._g_max (once) =======
SetupAll
        lda _g_max
        beq :rts
        lda #1
        sta _g_du
:sl     lda _g_du
        sta SP_UNIT
        lda #0
        sta MODE
        jsr AKFACEC
        inc _g_du
        lda _g_du
        cmp _g_max
        beq :sl
        bcc :sl
:rts    rts

*=== NextPhase ===================================================
NextPhase
        lda _g_phase
        clc
        adc #1
        cmp PMAX
        bcc :set
        beq :set
        lda #0
:set    sta _g_phase
        jsr ReconfigPhase
        jsr ResetFr
        jsr ClrBoth         ; clean pages, no old points
        stz _ocnt
        jmp StatusBoth

*=== ReconfigPhase: stop the active ones, then setpart+enter+first KICK
*    (with the auto-rearm payload the per-frame kick is no longer needed)
ReconfigPhase
        lda _g_active
        beq :setup
        lda #1
        sta _g_du
:stp    lda _g_du
        sta SP_UNIT
        lda #6
        sta MODE
        jsr AKFACEC
        inc _g_du
        lda _g_du
        cmp _g_active
        beq :stp
        bcc :stp
:setup  lda _g_phase
        bne :has
        sta _g_active
        rts
:has    cmp #4              ; active drives = min(phase,3)
        bcc :nd
        lda #3
:nd     sta NDRV
        lda #1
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
        lda #1
        sta MODE
        jsr AKFACEC
        lda #2
        sta MODE
        jsr AKFACEC
        lda _g_theta        ; first kick: from here on, auto-rearm
        sta P1
        lda #4
        sta MODE
        jsr AKFACEC
        inc _g_du
        lda _g_du
        cmp NDRV
        beq :setl
        bcc :setl
        lda NDRV
        sta _g_active
        rts

*=== ReadActive: fan-in -> SEG_BUF -> current buffer =============
ReadActive
        lda #1
        sta _g_du
:rl     lda _g_du
        sta SP_UNIT
        lda #5
        sta MODE
        jsr AKFACEC
        lda _g_phase
        sta _ndrive
        lda _g_du
        sta _du
        jsr PartForDrive
        jsr CopySlice
        inc _g_du
        lda _g_du
        cmp NDRV
        beq :rl
        bcc :rl
        rts

*=== StopAll ====================================================
StopAll
        lda _g_active
        beq :rest
        lda #1
        sta _g_du
:stl    lda _g_du
        sta SP_UNIT
        lda #6
        sta MODE
        jsr AKFACEC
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
        lda #3
        sta MODE
        jsr AKFACEC
        inc _g_du
        lda _g_du
        cmp _g_max
        beq :rl
        bcc :rl
:rts    rts

* cube 216: 1=216, 2=108/108, 3=72/72/72, PHASE4=70/70/70 (+6 IIc) -
PartForDrive
        lda _ndrive
        cmp #1
        bne :n2
        lda #0
        sta _pstart
        lda #216
        sta _pcount
        rts
:n2     cmp #2
        bne :n3
        lda _du
        cmp #1
        bne :u2
        lda #0
        sta _pstart
        jmp :c108
:u2     lda #108
        sta _pstart
:c108   lda #108
        sta _pcount
        rts
:n3     cmp #4
        beq :n4
        lda _du
        cmp #1
        bne :u2b
        lda #0
        sta _pstart
        jmp :c72
:u2b    cmp #2
        bne :u3b
        lda #72
        sta _pstart
        jmp :c72
:u3b    lda #144
        sta _pstart
:c72    lda #72
        sta _pcount
        rts
:n4     lda _du             ; PHASE 4: 0/70/140, tail 210..215 to the IIc
        cmp #1
        bne :f2
        lda #0
        sta _pstart
        jmp :c70
:f2     cmp #2
        bne :f3
        lda #70
        sta _pstart
        jmp :c70
:f3     lda #140
        sta _pstart
:c70    lda #70
        sta _pcount
        rts

*=== CopySlice: copy 2*PCOUNT bytes (16-bit) to _bufcur+2*PSTART ==
CopySlice
        lda _pstart
        asl a
        sta _dst            ; (lo)
        lda #$00
        rol a
        clc
        adc _bufcur
        sta _dst+1
        lda _pcount
        asl a
        sta _nbytes         ; cnt lo
        lda #$00
        rol a
        sta _cnthi          ; cnt hi
        lda #<SEG_BUF
        sta _ptr
        lda #>SEG_BUF
        sta _ptr+1
        ldx _cnthi
        beq :rem
:pg     ldy #$00
:p1     lda (_ptr),y
        sta (_dst),y
        iny
        bne :p1
        inc _ptr+1
        inc _dst+1
        dex
        bne :pg
:rem    ldy #$00
:r1     cpy _nbytes
        beq :done
        lda (_ptr),y
        sta (_dst),y
        iny
        bne :r1
:done   rts

*=================================================================
* ComputeAll  - PHASE 0: the IIc computes ALL 216 points at _g_theta
* ComputeIIc  - PHASE 4: the IIc computes only the tail 210..215
* (same kernel as the AKFACEPL payload: incremental GenPoint)
*=================================================================
ComputeAll
        lda #0
        sta _pi
        sta _op
        lda _bufcur
        sta _op+1
        lda #NPTS
        sta _pleft
        bra CompGo
ComputeIIc
        lda #IICSTA
        sta _pi
        lda #IICNP
        sta _pleft
        lda #<IICOFF        ; offset in the buffer = 2*210 = 420
        sta _op
        lda _bufcur
        clc
        adc #>IICOFF
        sta _op+1
CompGo
        lda _g_theta
        sta _theta
        lda _theta
        jsr GetCos
        sta _ct
        lda _theta
        jsr GetSin
        sta _st
        lda #$01
        sta _fresh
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
:csn    dec _pleft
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

*=== INCREMENTAL faces GenPoint (identical to the payload) ========
*    _fu/_fv in ZP; f*9 and row start in absolute RAM (F_FB, F_RX..RZ).
GenPoint
        lda _fresh
        beq Step
        stz _fresh          ; first point of the slice:
        stz _fv             ; restart from (f=0,u=0,v=0)
        stz _fu
        stz F_FB
        jsr LoadRow         ; row = base[0], coord = row
        ldx _pi             ; ...and step _pi times
        beq :gd
:sk     phx
        jsr Step
        plx
        dex
        bne :sk
:gd     rts

Step
        inc _fv
        lda _fv
        cmp #$06
        bcc AddDV           ; v-step: coord += dv (tail)
        stz _fv
        inc _fu
        lda _fu
        cmp #$06
        bcc AdvU            ; u-step: row += du, coord = row
        stz _fu
        lda F_FB            ; new face
        clc
        adc #$09
        sta F_FB
LoadRow ldy F_FB            ; row = base of the face
        lda FACES,y
        sta F_RX
        lda FACES+1,y
        sta F_RY
        lda FACES+2,y
        sta F_RZ
        bra RowToC
AdvU    ldy F_FB            ; row += du
        lda F_RX
        clc
        adc FACES+3,y
        sta F_RX
        lda F_RY
        clc
        adc FACES+4,y
        sta F_RY
        lda F_RZ
        clc
        adc FACES+5,y
        sta F_RZ
RowToC  lda F_RX            ; coord = row
        sta _x
        lda F_RY
        sta _y
        lda F_RZ
        sta _z
        rts
AddDV   ldy F_FB            ; coord += dv
        lda _x
        clc
        adc FACES+6,y
        sta _x
        lda _y
        clc
        adc FACES+7,y
        sta _y
        lda _z
        clc
        adc FACES+8,y
        sta _z
        rts

F_FB    dfb 0               ; current face offset (f*9)
F_RX    dfb 0               ; current row start (row)
F_RY    dfb 0
F_RZ    dfb 0

*=== SMUL / MultUns =============================================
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

*=== GetCos / GetSin / Quad =====================================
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
SINQ
        dfb $00,$03,$06,$09,$0C,$10,$13,$16
        dfb $18,$1B,$1E,$21,$24,$26,$29,$2B
        dfb $2D,$2F,$31,$33,$35,$37,$38,$3A
        dfb $3B,$3C,$3D,$3E,$3F,$3F,$40,$40
        dfb $40

*=== FACES: 6 faces x (bx,by,bz,dux,duy,duz,dvx,dvy,dvz), k=6 ====
FACES
        dfb $28,$D8,$D8,$00,$10,$00,$00,$00,$10
        dfb $D8,$D8,$D8,$00,$10,$00,$00,$00,$10
        dfb $D8,$28,$D8,$10,$00,$00,$00,$00,$10
        dfb $D8,$D8,$D8,$10,$00,$00,$00,$00,$10
        dfb $D8,$D8,$28,$10,$00,$00,$00,$10,$00
        dfb $D8,$D8,$D8,$10,$00,$00,$00,$10,$00

*=================================================================
* DrawFrame: erase old points (hidden page) / plot current ones /
* status / flip / buffer rotation.  O1+O4+O5.
*=================================================================
DrawFrame
        lda _g_disp
        eor #$01
        sta _hid            ; hidden page: we draw on it
        beq :pg1
        lda #$20
        bra :po
:pg1    lda #$00
:po     sta _pgoff
        ldx _old1           ; OLDBUF of the hidden page
        lda _hid
        beq :ob
        ldx _old2
:ob     stx _obuf
        lda _ocnt           ; was this page drawn before?
        ldx _hid
        beq :b0
        and #$02
        bra :chk
:b0     and #$01
:chk    beq :noer
        lda _obuf
        jsr EraseBuf        ; erase the old points of this page
:noer   lda _bufcur
        jsr PlotBuf         ; draw the current frame
        jsr ShowStatus      ; phase+frame on the hidden page
        lda _hid            ; flip: show the page just drawn
        sta _g_disp
        beq :s1
        sta $C055
        bra :sw
:s1     sta $C054
:sw     lda _hid            ; swap: bufcur <-> old[shown page]
        beq :sw1
        ldx _bufcur
        lda _old2
        sta _bufcur
        stx _old2
        lda _ocnt
        ora #$02
        sta _ocnt
        rts
:sw1    ldx _bufcur
        lda _old1
        sta _bufcur
        stx _old1
        lda _ocnt
        ora #$01
        sta _ocnt
        rts

*=== PlotBuf: plot NPTS points (x,y) from buffer A=hi ============
PlotBuf
        sta _ptr+1
        stz _ptr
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

*=== EraseBuf: erase NPTS points (x,y) from buffer A=hi ==========
EraseBuf
        sta _ptr+1
        stz _ptr
        lda #NPTS
        sta _pcnt
:el     ldy #0
        lda (_ptr),y
        tax
        iny
        lda (_ptr),y
        jsr EraseXY
        clc
        lda _ptr
        adc #2
        sta _ptr
        bcc :nc
        inc _ptr+1
:nc     dec _pcnt
        bne :el
        rts

*=== PlotXY (O1): A=y, X=x — LUT, page _pgoff ====================
PlotXY
        cmp #192
        bcs :skip
        tay
        lda HGRYLO,y
        sta _dst
        lda HGRYHI,y
        clc
        adc _pgoff
        sta _dst+1
        lda XMASK,x
        sta _mask
        lda XDIV7,x
        tay
        lda (_dst),y
        ora _mask
        sta (_dst),y
:skip   rts

*=== EraseXY: like PlotXY but clears the pixel ===================
EraseXY
        cmp #192
        bcs :skip
        tay
        lda HGRYLO,y
        sta _dst
        lda HGRYHI,y
        clc
        adc _pgoff
        sta _dst+1
        lda XMASK,x
        eor #$FF
        sta _mask
        lda XDIV7,x
        tay
        lda (_dst),y
        and _mask
        sta (_dst),y
:skip   rts

*=== ClrBoth / InitHGR / ToText =================================
ClrBoth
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
        cpx #$60
        bne :cl
        rts

InitHGR
        jsr ClrBoth
        sta $C050           ; graphics
        sta $C057           ; hires
        sta $C054           ; page 1
        sta $C052           ; FULL screen (counter in HGR, not mixed)
        rts

ToText
        sta $C051
        sta $C054
        sta $C056
        sta $C052
        rts

*=================================================================
* Status in HGR (O4): "Pn Fddddd" cols 1-9, scanlines 184-191,
* 5x7 font (bit0 = left pixel), on both pages.
*=================================================================
ShowStatus                  ; on the current _pgoff page
        jsr FillStat
        jmp DrawStatus

StatusBoth                  ; on both pages (init / phase change)
        jsr FillStat
        lda #$00
        sta _pgoff
        jsr DrawStatus
        lda #$20
        sta _pgoff
        jmp DrawStatus

FillStat
        lda #10             ; 'P'
        sta STATBUF
        lda _g_phase
        sta STATBUF+1
        lda #12             ; blank
        sta STATBUF+2
        lda #11             ; 'F'
        sta STATBUF+3
* Bin2Dec: _g_fr -> 5 digits (values 0-9) in STATBUF+4..8
        lda _g_frlo
        sta _T0
        lda _g_frhi
        sta _T1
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
        rts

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
        clc
        adc _pgoff
        sta _dst+1
        lda _row
        clc
        adc _gidx
        tay
        lda FONT,y
        ldy _cellx
        iny                 ; columns 1..9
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

Pow10Lo dfb <10000,<1000,<100,<10,<1
Pow10Hi dfb >10000,>1000,>100,>10,>1
STATBUF ds 9,0
PMAX    dfb 0               ; last phase (3 drives -> 4)
NDRV    dfb 0               ; active drives in the current phase
_SaveSP dfb 0
_ZPsave ds 48,0

*=== HGR tables (gen_hgrtab.py) + 5x7 font ========================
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

XDIV7
        dfb $00,$00,$00,$00,$00,$00,$00,$01
        dfb $01,$01,$01,$01,$01,$01,$02,$02
        dfb $02,$02,$02,$02,$02,$03,$03,$03
        dfb $03,$03,$03,$03,$04,$04,$04,$04
        dfb $04,$04,$04,$05,$05,$05,$05,$05
        dfb $05,$05,$06,$06,$06,$06,$06,$06
        dfb $06,$07,$07,$07,$07,$07,$07,$07
        dfb $08,$08,$08,$08,$08,$08,$08,$09
        dfb $09,$09,$09,$09,$09,$09,$0A,$0A
        dfb $0A,$0A,$0A,$0A,$0A,$0B,$0B,$0B
        dfb $0B,$0B,$0B,$0B,$0C,$0C,$0C,$0C
        dfb $0C,$0C,$0C,$0D,$0D,$0D,$0D,$0D
        dfb $0D,$0D,$0E,$0E,$0E,$0E,$0E,$0E
        dfb $0E,$0F,$0F,$0F,$0F,$0F,$0F,$0F
        dfb $10,$10,$10,$10,$10,$10,$10,$11
        dfb $11,$11,$11,$11,$11,$11,$12,$12
        dfb $12,$12,$12,$12,$12,$13,$13,$13
        dfb $13,$13,$13,$13,$14,$14,$14,$14
        dfb $14,$14,$14,$15,$15,$15,$15,$15
        dfb $15,$15,$16,$16,$16,$16,$16,$16
        dfb $16,$17,$17,$17,$17,$17,$17,$17
        dfb $18,$18,$18,$18,$18,$18,$18,$19
        dfb $19,$19,$19,$19,$19,$19,$1A,$1A
        dfb $1A,$1A,$1A,$1A,$1A,$1B,$1B,$1B
        dfb $1B,$1B,$1B,$1B,$1C,$1C,$1C,$1C
        dfb $1C,$1C,$1C,$1D,$1D,$1D,$1D,$1D
        dfb $1D,$1D,$1E,$1E,$1E,$1E,$1E,$1E
        dfb $1E,$1F,$1F,$1F,$1F,$1F,$1F,$1F
        dfb $20,$20,$20,$20,$20,$20,$20,$21
        dfb $21,$21,$21,$21,$21,$21,$22,$22
        dfb $22,$22,$22,$22,$22,$23,$23,$23
        dfb $23,$23,$23,$23,$24,$24,$24,$24

XMASK
        dfb $01,$02,$04,$08,$10,$20,$40,$01
        dfb $02,$04,$08,$10,$20,$40,$01,$02
        dfb $04,$08,$10,$20,$40,$01,$02,$04
        dfb $08,$10,$20,$40,$01,$02,$04,$08
        dfb $10,$20,$40,$01,$02,$04,$08,$10
        dfb $20,$40,$01,$02,$04,$08,$10,$20
        dfb $40,$01,$02,$04,$08,$10,$20,$40
        dfb $01,$02,$04,$08,$10,$20,$40,$01
        dfb $02,$04,$08,$10,$20,$40,$01,$02
        dfb $04,$08,$10,$20,$40,$01,$02,$04
        dfb $08,$10,$20,$40,$01,$02,$04,$08
        dfb $10,$20,$40,$01,$02,$04,$08,$10
        dfb $20,$40,$01,$02,$04,$08,$10,$20
        dfb $40,$01,$02,$04,$08,$10,$20,$40
        dfb $01,$02,$04,$08,$10,$20,$40,$01
        dfb $02,$04,$08,$10,$20,$40,$01,$02
        dfb $04,$08,$10,$20,$40,$01,$02,$04
        dfb $08,$10,$20,$40,$01,$02,$04,$08
        dfb $10,$20,$40,$01,$02,$04,$08,$10
        dfb $20,$40,$01,$02,$04,$08,$10,$20
        dfb $40,$01,$02,$04,$08,$10,$20,$40
        dfb $01,$02,$04,$08,$10,$20,$40,$01
        dfb $02,$04,$08,$10,$20,$40,$01,$02
        dfb $04,$08,$10,$20,$40,$01,$02,$04
        dfb $08,$10,$20,$40,$01,$02,$04,$08
        dfb $10,$20,$40,$01,$02,$04,$08,$10
        dfb $20,$40,$01,$02,$04,$08,$10,$20
        dfb $40,$01,$02,$04,$08,$10,$20,$40
        dfb $01,$02,$04,$08,$10,$20,$40,$01
        dfb $02,$04,$08,$10,$20,$40,$01,$02
        dfb $04,$08,$10,$20,$40,$01,$02,$04
        dfb $08,$10,$20,$40,$01,$02,$04,$08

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
