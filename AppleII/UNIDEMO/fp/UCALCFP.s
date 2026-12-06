*
*  UCALCFP.s — UniDisk FP Addition (classic, with SPKERN)
*
*  Pure module: no I/O. BASIC handles input/output via Conv3p.
*  Reads FP1 from $FA-$FD, FP2 from $EC-$EF (written by Conv3p ENTRY1).
*  Patches 8 bytes in the embedded payload, download+execute on the UniDisk.
*  Result in RSLT ($7000-$7003) via 2 Executes + SP_READREG.
*
*  BASIC flow:
*    BLOAD CONV3P,A$8000 : CALL 32768,X  (Conv3p: X→FP1+FP2)
*    save FP1 in F1-F4
*    CALL 32768,Y  (Conv3p: Y→FP1+FP2, overwrites)
*    move FP1→FP2, restore FP1 from F1-F4
*    BLOAD UCALCFP,A$9000 : CALL 36864   (this module)
*    BLOAD CONV3P,A$8000 : CALL 32831,R  (Conv3p: RSLT→R)
*
*  UniDisk payload (113 bytes @ $0505):
*    $0505-$0518: Main     (20B) — loop copies 8B→ZP, JSR FADD, output regs
*    $0519-$051B: SECOND   (3B)  — LDA M1+2/RTS (2° Execute)
*    $051C-$0528: ADD      (13B) — 3-byte mantissa addition
*    $0529-$0538: SWAP     (16B) — 4-byte FP1↔FP2 swap
*    $0539-$054B: NORM     (19B) — normalize mantissa
*    $054C-$055C: ALGNSWP+ (17B) — align/shift routines
*    $055D-$056C: FADD     (16B) — FP addition entry
*    $056D:       OVFL     (1B)  — overflow (simplified RTS)
*    $056E-$0575: DATA     (8B)  — FP2[0-3], FP1[0-3] embedded
*
*  UniDisk ZP: SIGN=$C0, X2=$C1, M2=$C2-$C4, X1=$C5, M1=$C6-$C8, E=$C9
*
*  Requires: SPKERN loaded at $6000 (by STARTUP)
*
*  Build:   merlin32 UCALCFP.s
*  BASIC:   BLOAD /UNIDEMO/FP/UCALCFP,A$9000 : CALL 36864
*
*  Copyright (C) 2014,2025  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api
        PUT ../smartport

*--- Wozniak FP on Apple II side (Conv3p format) ---
FP1_A2  equ $FA             ; FP1 exponent (written by Conv3p or BASIC POKE)
FP2_A2  equ $EC             ; FP2 exponent
RSLT    equ $7000           ; result 4 bytes (read by Conv3p ENTRY2)

        org $9000

*--- Patch unit byte in param blocks
        lda SP_UNIT
        sta _DownloadPB+1
        sta _ExePB+1

*--- Patch the 8 operand bytes in the embedded payload
*    Embedded data layout: FP2[0-3], FP1[0-3] → copied to $C1-$C8
        lda FP2_A2          ; X2
        sta _FP2U
        lda FP2_A2+1        ; M2 hi
        sta _FP2U+1
        lda FP2_A2+2        ; M2 mid
        sta _FP2U+2
        lda FP2_A2+3        ; M2 lo
        sta _FP2U+3
        lda FP1_A2          ; X1
        sta _FP1U
        lda FP1_A2+1        ; M1 hi
        sta _FP1U+1
        lda FP1_A2+2        ; M1 mid
        sta _FP1U+2
        lda FP1_A2+3        ; M1 lo
        sta _FP1U+3

*--- Eject + set addr $0505
        jsr SP_INITDEV

*--- Download payload (113 bytes)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DownloadPB

*--- 1° Execute: Main ($0505) → FADD, returns A=X1, X=M1, Y=M1+1
        lda #$05
        sta _Exe_PCLO
        lda #$05
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read result 1° Execute
        jsr SP_READREG
        lda SP_ACC          ; X1 (exponent)
        sta RSLT
        lda SP_XRES         ; M1 hi
        sta RSLT+1
        lda SP_YRES         ; M1 mid
        sta RSLT+2

*--- 2° Execute: SECOND ($0519) → returns A=M1+2
        lda #$19
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read result 2° Execute
        jsr SP_READREG
        lda SP_ACC          ; M1 lo
        sta RSLT+3

        rts

*==============================================================
*  DOWNLOAD block — FP ADD payload (113 bytes)
*==============================================================
_DownloadPB
        dfb 3
        dfb 1               ; unit (patched)
        dw  _DloadCNTL
        dfb DWLoad

_DloadCNTL
        dfb 113,0           ; payload length = 113 bytes

*--------------------------------------------------------------
* $0505: Main (20 bytes) — loop copies 8B DATA→ZP $C1-$C8, JSR FADD, output
*--------------------------------------------------------------
        dfb $A2,$07         ; LDX #$07
        dfb $BD,$6E,$05     ; LDA $056E,X   (DATA base address)
        dfb $95,$C1         ; STA $C1,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL $0507     (-8)
        dfb $20,$60,$05     ; JSR $0560     (FADD)
        dfb $A5,$C5         ; LDA $C5       (X1 = exponent)
        dfb $A6,$C6         ; LDX $C6       (M1 = mantissa hi)
        dfb $A4,$C7         ; LDY $C7       (M1+1 = mantissa mid)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0519: SECOND (3 bytes) — 2nd Execute for M1+2
*--------------------------------------------------------------
        dfb $A5,$C8         ; LDA $C8       (M1+2 = mantissa lo)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $051C: ADD (13 bytes) — 3-byte mantissa addition
*--------------------------------------------------------------
        dfb $18             ; CLC
        dfb $A2,$02         ; LDX #$02
        dfb $B5,$C6         ; LDA $C6,X     (M1,X)
        dfb $75,$C2         ; ADC $C2,X     (M2,X)
        dfb $95,$C6         ; STA $C6,X     (M1,X)
        dfb $CA             ; DEX
        dfb $10,$F7         ; BPL $051F     (-9, → ADD1)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0529: SWAP (16 bytes) — 4-byte swap X1/M1 ↔ X2/M2, copy to E
*--------------------------------------------------------------
        dfb $A2,$04         ; LDX #$04
        dfb $94,$C8         ; STY $C8,X     (E-1,X → save old M1)
        dfb $B5,$C4         ; LDA $C4,X     (X1-1,X)
        dfb $B4,$C0         ; LDY $C0,X     (X2-1,X)
        dfb $94,$C4         ; STY $C4,X     (X1-1,X ← old X2)
        dfb $95,$C0         ; STA $C0,X     (X2-1,X ← old X1)
        dfb $CA             ; DEX
        dfb $D0,$F3         ; BNE $052B     (-13, → SWAP1)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0539: NORM1/NORM/RTS1 (19 bytes) — normalize mantissa
*--------------------------------------------------------------
        dfb $A5,$C6         ; LDA $C6       (M1) — NORM1
        dfb $C9,$C0         ; CMP #$C0
        dfb $30,$0C         ; BMI $054B     (+12, → RTS1)
        dfb $C6,$C5         ; DEC $C5       (X1)
        dfb $06,$C8         ; ASL $C8       (M1+2)
        dfb $26,$C7         ; ROL $C7       (M1+1)
        dfb $26,$C6         ; ROL $C6       (M1)
        dfb $A5,$C5         ; LDA $C5       (X1) — NORM
        dfb $D0,$EE         ; BNE $0539     (-18, → NORM1)
        dfb $60             ; RTS           — RTS1

*--------------------------------------------------------------
* $054C: ALGNSWP/RTAR/RTLOG/RTLOG1/ROR1 (17 bytes)
*--------------------------------------------------------------
        dfb $90,$DB         ; BCC $0529     (-37, → SWAP) — ALGNSWP
        dfb $A5,$C6         ; LDA $C6       (M1) — RTAR
        dfb $0A             ; ASL A
        dfb $E6,$C5         ; INC $C5       (X1) — RTLOG
        dfb $F0,$18         ; BEQ $056D     (+24, → OVFL)
        dfb $A2,$FA         ; LDX #$FA     — RTLOG1
        dfb $76,$CC         ; ROR $CC,X     (E+3,X) — ROR1
        dfb $E8             ; INX
        dfb $D0,$FB         ; BNE $0557     (-5, → ROR1)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $055D: SWPALGN/FADD/ADDEND (16 bytes) — FP addition entry
*--------------------------------------------------------------
        dfb $20,$4C,$05     ; JSR $054C     (ALGNSWP) — SWPALGN
        dfb $A5,$C1         ; LDA $C1       (X2) — FADD entry
        dfb $C5,$C5         ; CMP $C5       (X1)
        dfb $D0,$F7         ; BNE $055D     (-9, → SWPALGN)
        dfb $20,$1C,$05     ; JSR $051C     (ADD)
        dfb $50,$DC         ; BVC $0547     (-36, → NORM) — ADDEND
        dfb $70,$E4         ; BVS $0551     (-28, → RTLOG)

*--------------------------------------------------------------
* $056D: OVFL (1 byte) — overflow handler (simplified)
*--------------------------------------------------------------
        dfb $60             ; RTS

*--------------------------------------------------------------
* $056E: DATA (8 bytes) — embedded FP operands (patched by Apple II)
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
_Exe_PCLO dfb $05           ; PC lo
_Exe_PCHI dfb $05           ; PC hi
