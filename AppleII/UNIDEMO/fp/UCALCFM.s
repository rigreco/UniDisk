*
*  UCALCFM.s — UniDisk FP Multiplication (classic, with SPKERN)
*
*  Identical to UCALCFP, but the payload uses JSR FMUL.
*  Reads FP1 from $FA-$FD, FP2 from $EC-$EF (written by Conv3p ENTRY1).
*  Result in RSLT ($7000-$7003) via 2 Executes + SP_READREG.
*
*  UniDisk payload (198 bytes @ $0505):
*    $0505-$0518: Main        (20B) — copy 8B→ZP, JSR FMUL, output
*    $0519-$051B: SECOND      (3B)
*    $051C-$0528: ADD         (13B)
*    $0529-$0538: SWAP        (16B)
*    $0539-$054B: NORM1/NORM  (19B)
*    $054C-$055C: ALGNSWP+    (17B)
*    $055D-$056C: FADD+       (16B) — also used internally
*    $056D:       OVFL        (1B)
*    $056E-$057B: FCOMPL      (14B)
*    $057C-$058D: MD1/ABSWAP  (18B)
*    $058E-$05A1: FMUL        (20B)
*    $05A2-$05A8: MDEND/NORMX (7B)
*    $05A9-$05C2: MD2/MD3     (26B)
*    $05C3-$05CA: DATA        (8B)
*
*  UniDisk ZP: SIGN=$C0, X2=$C1, M2=$C2-$C4, X1=$C5, M1=$C6-$C8, E=$C9
*
*  Build:   merlin32 UCALCFM.s
*  BASIC:   BLOAD /UNIDEMO/FP/UCALCFM,A$9000 : CALL 36864
*
*  Copyright (C) 2014,2025  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api
        PUT ../smartport

FP1_A2  equ $FA
FP2_A2  equ $EC
RSLT    equ $7000

        org $9000

*--- Patch unit byte
        lda SP_UNIT
        sta _DownloadPB+1
        sta _ExePB+1

*--- Patch the 8 operand bytes (FP2[0-3], FP1[0-3] → $C1-$C8)
        lda FP2_A2
        sta _FP2U
        lda FP2_A2+1
        sta _FP2U+1
        lda FP2_A2+2
        sta _FP2U+2
        lda FP2_A2+3
        sta _FP2U+3
        lda FP1_A2
        sta _FP1U
        lda FP1_A2+1
        sta _FP1U+1
        lda FP1_A2+2
        sta _FP1U+2
        lda FP1_A2+3
        sta _FP1U+3

*--- Eject + set addr $0505
        jsr SP_INITDEV

*--- Download payload (198 bytes)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DownloadPB

*--- 1° Execute: Main ($0505) → FMUL, returns A=X1, X=M1, Y=M1+1
        lda #$05
        sta _Exe_PCLO
        lda #$05
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read result 1° Execute
        jsr SP_READREG
        lda SP_ACC
        sta RSLT
        lda SP_XRES
        sta RSLT+1
        lda SP_YRES
        sta RSLT+2

*--- 2° Execute: SECOND ($0519) → returns A=M1+2
        lda #$19
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read result 2° Execute
        jsr SP_READREG
        lda SP_ACC
        sta RSLT+3

        rts

*==============================================================
*  DOWNLOAD block — FP MUL payload (198 bytes)
*==============================================================
_DownloadPB
        dfb 3
        dfb 1               ; unit (patched)
        dw  _DloadCNTL
        dfb DWLoad

_DloadCNTL
        dfb 198,0           ; payload length

*--------------------------------------------------------------
* $0505: Main (20B) — loop copies 8B DATA→ZP $C1-$C8, JSR FMUL, output
*--------------------------------------------------------------
        dfb $A2,$07         ; LDX #$07
        dfb $BD,$C3,$05     ; LDA $05C3,X   (DATA base)
        dfb $95,$C1         ; STA $C1,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL $0507     (-8)
        dfb $20,$8E,$05     ; JSR $058E     (FMUL)
        dfb $A5,$C5         ; LDA $C5       (X1)
        dfb $A6,$C6         ; LDX $C6       (M1)
        dfb $A4,$C7         ; LDY $C7       (M1+1)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0519: SECOND (3B)
*--------------------------------------------------------------
        dfb $A5,$C8         ; LDA $C8       (M1+2)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $051C: ADD (13B) — 3-byte mantissa addition
*--------------------------------------------------------------
        dfb $18             ; CLC
        dfb $A2,$02         ; LDX #$02
        dfb $B5,$C6         ; LDA $C6,X     (M1,X)
        dfb $75,$C2         ; ADC $C2,X     (M2,X)
        dfb $95,$C6         ; STA $C6,X
        dfb $CA             ; DEX
        dfb $10,$F7         ; BPL $051F     (-9 → ADD1)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0529: SWAP (16B) — 4-byte swap X1/M1 ↔ X2/M2, copy to E
*--------------------------------------------------------------
        dfb $A2,$04         ; LDX #$04
        dfb $94,$C8         ; STY $C8,X     (E-1,X)
        dfb $B5,$C4         ; LDA $C4,X     (X1-1,X)
        dfb $B4,$C0         ; LDY $C0,X     (X2-1,X)
        dfb $94,$C4         ; STY $C4,X
        dfb $95,$C0         ; STA $C0,X
        dfb $CA             ; DEX
        dfb $D0,$F3         ; BNE $052B     (-13 → SWAP1)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0539: NORM1/NORM/RTS1 (19B)
*--------------------------------------------------------------
        dfb $A5,$C6         ; LDA $C6       (M1)     — NORM1
        dfb $C9,$C0         ; CMP #$C0
        dfb $30,$0C         ; BMI $054B     (+12 → RTS1)
        dfb $C6,$C5         ; DEC $C5       (X1)
        dfb $06,$C8         ; ASL $C8       (M1+2)
        dfb $26,$C7         ; ROL $C7       (M1+1)
        dfb $26,$C6         ; ROL $C6       (M1)
        dfb $A5,$C5         ; LDA $C5       — NORM ($0547)
        dfb $D0,$EE         ; BNE $0539     (-18 → NORM1)
        dfb $60             ; RTS           — RTS1

*--------------------------------------------------------------
* $054C: ALGNSWP/RTAR/RTLOG/RTLOG1/ROR1 (17B)
*--------------------------------------------------------------
        dfb $90,$DB         ; BCC $0529     (-37 → SWAP) — ALGNSWP
        dfb $A5,$C6         ; LDA $C6       — RTAR ($054E)
        dfb $0A             ; ASL A
        dfb $E6,$C5         ; INC $C5       — RTLOG ($0551)
        dfb $F0,$18         ; BEQ $056D     (+24 → OVFL)
        dfb $A2,$FA         ; LDX #$FA     — RTLOG1 ($0555)
        dfb $76,$CC         ; ROR $CC,X     — ROR1 ($0557)
        dfb $E8             ; INX
        dfb $D0,$FB         ; BNE $0557     (-5 → ROR1)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $055D: SWPALGN/FADD/ADDEND (16B)
*--------------------------------------------------------------
        dfb $20,$4C,$05     ; JSR $054C     (ALGNSWP) — SWPALGN
        dfb $A5,$C1         ; LDA $C1       (X2) — FADD ($0560)
        dfb $C5,$C5         ; CMP $C5       (X1)
        dfb $D0,$F7         ; BNE $055D     (-9 → SWPALGN)
        dfb $20,$1C,$05     ; JSR $051C     (ADD)
        dfb $50,$DC         ; BVC $0547     (-36 → NORM) — ADDEND ($0569)
        dfb $70,$E4         ; BVS $0551     (-28 → RTLOG)

*--------------------------------------------------------------
* $056D: OVFL (1B)
*--------------------------------------------------------------
        dfb $60             ; RTS

*--------------------------------------------------------------
* $056E: FCOMPL (14B) — negate M1 (3 bytes), then → ADDEND
*--------------------------------------------------------------
        dfb $38             ; SEC           — FCOMPL ($056E)
        dfb $A2,$03         ; LDX #$03
        dfb $A9,$00         ; LDA #$00     — COMPL1 ($0571)
        dfb $F5,$C5         ; SBC $C5,X     (X1,X)
        dfb $95,$C5         ; STA $C5,X
        dfb $CA             ; DEX
        dfb $D0,$F7         ; BNE $0571     (-9 → COMPL1)
        dfb $F0,$ED         ; BEQ $0569     (-19 → ADDEND)

*--------------------------------------------------------------
* $057C: MD1/ABSWAP/ABSWAP1 (18B)
*   MD1: ASL SIGN, JSR ABSWAP
*   ABSWAP follows JSR — trick: SWAP RTS returns here twice
*   (1st pass: ABS(M1)+swap, 2nd pass: ABS(M2)+swap back)
*--------------------------------------------------------------
        dfb $06,$C0         ; ASL $C0       — MD1 ($057C)
        dfb $20,$81,$05     ; JSR $0581     (ABSWAP = next instr after JSR)
        dfb $24,$C6         ; BIT $C6       (M1) — ABSWAP ($0581)
        dfb $10,$05         ; BPL $058A     (+5 → ABSWAP1)
        dfb $20,$6E,$05     ; JSR $056E     (FCOMPL)
        dfb $E6,$C0         ; INC $C0       (SIGN)
        dfb $38             ; SEC           — ABSWAP1 ($058A)
        dfb $4C,$29,$05     ; JMP $0529     (SWAP → RTS returns to ABSWAP)

*--------------------------------------------------------------
* $058E: FMUL (20B) — FP multiplication entry
*--------------------------------------------------------------
        dfb $20,$7C,$05     ; JSR $057C     (MD1) — FMUL ($058E)
        dfb $65,$C5         ; ADC $C5       (X1: add exponents)
        dfb $20,$A9,$05     ; JSR $05A9     (MD2)
        dfb $18             ; CLC
        dfb $20,$55,$05     ; JSR $0555     (RTLOG1) — MUL1 ($0597)
        dfb $90,$03         ; BCC $059F     (+3 → MUL2)
        dfb $20,$1C,$05     ; JSR $051C     (ADD)
        dfb $88             ; DEY           — MUL2 ($059F)
        dfb $10,$F5         ; BPL $0597     (-11 → MUL1)

*--- fall through to MDEND ---

*--------------------------------------------------------------
* $05A2: MDEND/NORMX (7B) — test sign, normalize or complement
*--------------------------------------------------------------
        dfb $46,$C0         ; LSR $C0       (SIGN) — MDEND ($05A2)
        dfb $90,$A1         ; BCC $0547     (-95 → NORM) — NORMX
        dfb $4C,$6E,$05     ; JMP $056E     (FCOMPL → ADDEND → NORM)

*--------------------------------------------------------------
* $05A9: MD2/MD3/OVCHK (26B) — setup exponent, clear M1
*--------------------------------------------------------------
        dfb $86,$C8         ; STX $C8       (M1+2) — MD2 ($05A9)
        dfb $86,$C7         ; STX $C7       (M1+1)
        dfb $86,$C6         ; STX $C6       (M1)
        dfb $B0,$0D         ; BCS $05BE     (+13 → OVCHK)
        dfb $30,$04         ; BMI $05B7     (+4 → MD3)
        dfb $68             ; PLA
        dfb $68             ; PLA
        dfb $90,$ED         ; BCC $05A4     (-19 → NORMX)
        dfb $49,$80         ; EOR #$80      — MD3 ($05B7)
        dfb $85,$C5         ; STA $C5       (X1)
        dfb $A0,$17         ; LDY #$17      (23 iterations for MUL)
        dfb $60             ; RTS
        dfb $10,$F7         ; BPL $05B7     (-9 → MD3) — OVCHK ($05BE)
        dfb $4C,$6D,$05     ; JMP $056D     (OVFL)

*--------------------------------------------------------------
* $05C3: DATA (8B) — embedded FP operands (patched by Apple II)
*--------------------------------------------------------------
_FP2U   dfb $00,$00,$00,$00 ; FP2: X2, M2, M2+1, M2+2
_FP1U   dfb $00,$00,$00,$00 ; FP1: X1, M1, M1+1, M1+2

*==============================================================
*  EXECUTE block
*==============================================================
_ExePB
        dfb 3
        dfb 1               ; unit (patched)
        dw  _ExeCNTL
        dfb Run

_ExeCNTL
        dfb $06,$00
        dfb $00             ; A
        dfb $00             ; X
        dfb $00             ; Y
        dfb $00             ; P
_Exe_PCLO dfb $05
_Exe_PCHI dfb $05
