*
*  USQRTP.s — UniDisk FP Square Root payload (Newton-Raphson)
*
*  Payload 65C02 eseguito a $0505 sulla UniDisk 3.5 (RAM 2KB).
*  Computes sqrt(n) in Wozniak floating point with Newton iteration:
*
*      x <- 1/2 * (x + n/x)
*
*  Structure (modeled on UCALCN: 1 input, internal loop; FP primitives
*  taken verbatim from the Apple-II Floating Point Routines, S.Wozniak 1977).
*
*  Input  : n (4 Wozniak bytes: X1 exp + 3 mantissa bytes) patched
*           by the host into the 4 NDATA bytes at the end of the payload.
*  Output : sqrt(n) in FP1 (X1=$C5, M1=$C6-$C8).
*           Execute #1 ($0505)  -> A=X1, X=M1, Y=M1+1
*           Execute #2 (SECOND) -> A=M1+2
*
*  FDIV convention (Wozniak): FP1 = FP2 / FP1  (M1 = M2 / M1).
*  So for t = n/x, load x into FP1 and n into FP2.
*
*  UniDisk ZP:
*    SIGN=$C0  X2=$C1  M2=$C2-$C4  X1=$C5  M1=$C6-$C8  E=$C9-$CC
*    ITER=$CF  NSAVE=$D0-$D3 (copy of n)  XT=$D4-$D7 (copy of x)
*
*  Build:   merlin32 USQRTP.s   (run from the directory holding the sources)
*           -> raw binary to embed in USQRT.s (host $9000)
*
*  Floating Point Routines: Copyright 1977 Apple Computer Inc. / S.Wozniak
*  Newton driver + UniDisk adaptation:
*    Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC                      ; enable 65C02 opcodes (STZ/DEC A/INC A)

*--- Zero page UniDisk (workspace FP Wozniak) ---
SIGN    equ $C0
X2      equ $C1
M2      equ $C2                 ; M2,M2+1,M2+2 = $C2-$C4
X1      equ $C5
M1      equ $C6                 ; M1,M1+1,M1+2 = $C6-$C8
E       equ $C9                 ; E..E+3 = $C9-$CC

*--- sqrt driver workspace (free ZP) ---
ITER    equ $CF                 ; Newton iteration counter
NSAVE   equ $D0                 ; copy of n (4 bytes) $D0-$D3
XT      equ $D4                 ; copy of x (4 bytes) $D4-$D7

NITER   equ 5                   ; Newton iterations (full 24-bit mantissa)

        ORG $0505               ; standard UniDisk entry point

*==============================================================
*  START — Newton-Raphson driver
*==============================================================
START
*--- Copy n (NDATA) to NSAVE and to FP1 (X1/M1) ---
        ldx #$03
:cpn    lda NDATA,x
        sta NSAVE,x             ; save n for the following quotients
        sta X1,x                ; FP1 = n (X1=$C5 -> X1..M1+2 = $C5-$C8)
        dex
        bpl :cpn

*--- Special cases: n <= 0 -> result 0 ---
        lda M1                  ; mantissa hi of n
        bmi ZERO                ; bit7 = negative mantissa -> sqrt undefined
        beq ZERO                ; mantissa hi 0 -> n is zero

*--- Initial guess: halved exponent, mantissa unchanged ---
*    x0_exp = (X1 + $80) >> 1   (the overflow of the add goes into carry,
*    ROR lo puts it back into bit7 -> exact division by 2)
        lda X1
        clc
        adc #$80
        ror
        sta X1

*--- Newton loop: NITER iterations ---
        lda #NITER
        sta ITER
NLOOP
*  save current x -> XT
        ldx #$03
:svx    lda X1,x
        sta XT,x
        dex
        bpl :svx
*  FP2 = n (from NSAVE) : X2..M2+2 = $C1-$C4
        ldx #$03
:sn     lda NSAVE,x
        sta X2,x
        dex
        bpl :sn
*  FDIV -> FP1 = FP2/FP1 = n / x  = t
*  Note: the Wozniak FDIV is exact (verified in simulation against the codec of
*  Conv5p, validated on hardware with UCALCFP/FM). No exponent fixup:
*  an INC X1 here would make the loop converge to sqrt(2n).
        jsr FDIV
*  FP2 = saved x (XT)
        ldx #$03
:sx2    lda XT,x
        sta X2,x
        dex
        bpl :sx2
*  FADD -> FP1 = t + x
        jsr FADD
*  halve: x = (t + x) / 2
        dec X1
*  next iteration
        dec ITER
        bne NLOOP

*--- Result in FP1: returns A=X1, X=M1, Y=M1+1 ---
        lda X1
        ldx M1
        ldy M1+1
        rts

*==============================================================
*  SECOND — second Execute: returns the 4th byte (M1+2)
*==============================================================
SECOND
        lda M1+2
        rts

*==============================================================
*  ZERO — result 0 (n <= 0)
*==============================================================
ZERO
        lda #$00
        sta X1
        sta M1
        sta M1+1
        sta M1+2
        tax
        tay
        rts

*==============================================================
*  Apple-II Floating Point Routines  (Copyright 1977 Apple/Wozniak)
*  Required subset: FADD + FDIV + shared primitives.
*  Taken verbatim from fp-operations/UnidirveG.s, with OVFL = RTS
*  (no OVLOC in this payload) and without FMUL/FLOAT/FSUB/FIX.
*==============================================================
ADD     clc                     ; 3-byte mantissa add
        ldx #$02
ADD1    lda M1,x
        adc M2,x
        sta M1,x
        dex
        bpl ADD1
        rts
MD1     asl SIGN                ; clear LSB of SIGN
        jsr ABSWAP             ; abs M1, swap; double entry via RTS
ABSWAP  bit M1
        bpl ABSWAP1
        jsr FCOMPL
        inc SIGN
ABSWAP1 sec
SWAP    ldx #$04               ; 4-byte swap X1/M1 <-> X2/M2, copy to E
SWAP1   sty E-1,x
        lda X1-1,x
        ldy X2-1,x
        sty X1-1,x
        sta X2-1,x
        dex
        bne SWAP1
        rts
NORM1   lda M1
        cmp #$C0
        bmi RTS1
        dec X1
        asl M1+2
        rol M1+1
        rol M1
NORM    lda X1
        bne NORM1
RTS1    rts
SWPALGN jsr ALGNSWP
FADD    lda X2                 ; FP1 = FP1 + FP2
        cmp X1
        bne SWPALGN
        jsr ADD
ADDEND  bvc NORM
        bvs RTLOG
ALGNSWP bcc SWAP
RTAR    lda M1
        asl
RTLOG   inc X1
        beq OVFL
RTLOG1  ldx #$FA
ROR1    ror E+3,x
        inx
        bne ROR1
        rts
MDEND   lsr SIGN
NORMX   bcc NORM
FCOMPL  sec                    ; negate mantissa (3 bytes)
        ldx #$03
COMPL1  lda #$00
        sbc X1,x
        sta X1,x
        dex
        bne COMPL1
        beq ADDEND
FDIV    jsr MD1                ; FP1 = FP2 / FP1
        sbc X1
        jsr MD2
DIV1    sec
        ldx #$02
DIV2    lda M2,x
        sbc E,x
        pha
        dex
        bpl DIV2
        ldx #$FD
DIV3    pla
        bcc DIV4
        sta M2+3,x
DIV4    inx
        bne DIV3
        rol M1+2
        rol M1+1
        rol M1
        asl M2+2
        rol M2+1
        rol M2
        bcs OVFL
        dey
        bne DIV1
        beq MDEND
MD2     stx M1+2               ; clear M1, prepare exp prod/quot
        stx M1+1
        stx M1
        bcs OVCHK
        bmi MD3
        pla
        pla
        bcc NORMX
MD3     eor #$80
        sta X1
        ldy #$17
        rts
OVCHK   bpl MD3
OVFL    rts                    ; overflow: safe return (no OVLOC)

*==============================================================
*  NDATA — operand n (patched by the host before the download)
*==============================================================
NDATA   dfb $00,$00,$00,$00    ; X1 exp, M1, M1+1, M1+2

ENDPAY  equ *                  ; for computing the payload length
