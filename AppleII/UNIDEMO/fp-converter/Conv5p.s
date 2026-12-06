*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
* @com.wudsn.ide.asm.hardware=APPLE2
************************************
* 	BASIC TO FAC TO FP1        *
*       X=NUMBER                   *
*       CALL 32768,X               *
************************************
*
*  Conv5p — Deterministic W->A low-byte policy
*
*  Base: Conv4p
*  Goal:
*    Keep ENTRY1 behavior, but make ENTRY2 deterministic when result
*    comes from 4-byte Wozniak payload (RSLT[0..3]) without relying
*    on stale E from previous conversion.
*
*  Policy in ENTRY2:
*    FAC+4 reconstructed from carry chain with A=0 (deterministic),
*    not from E.
*
		org $8000

CHKCOM		equ $DEBE
FRMNUM		equ $DD67
PTRGET		equ $DFE3
MOVMF		equ $EB2B
MOVFM		equ $EAF9

** Woz FP Accumulator 4 Byte + 1 Byte Extra + 1 Byte SIGN**
FP1		equ $FA	;Translate F8 --> FA
E		equ $FE ;Translate FC --> FE
SIGN		equ $EB

FP2		equ $EC

** Applesoft FP Accumulator 5 Byte + 1 Byte Sign **
FAC		equ $9D

RSLT		equ $7000

		***************************

ENTRY1		jsr CHKCOM
		jsr FRMNUM	;VARIABLE X ->FAC (6 Byte Unpacked)

** FAC to FP1 conversion **

		lda FAC
		dec A		; dec the EXP
		sta FP1
		sta FP2

		lda FAC+5	; save sign byte ($00=pos, $FF=neg)
		sta SIGN

* Shift mantissa right by 1 bit (always as positive)
* This converts hidden bit (bit7=1) to Woz positive (bit7=0)
		clc
		lda FAC+1	; mantissa byte 1 (bit7=1 normalized)
		ror		; shift right, bit7=0 (positive)
		sta FP1+1
		sta FP2+1

		lda FAC+2
		ror
		sta FP1+2
		sta FP2+2

		lda FAC+3
		ror
		sta FP1+3
		sta FP2+3

		lda FAC+4
		ror
		sta E

* If negative, negate 4-byte mantissa (two's complement)
* FIX: include E in the negate for full precision
		bit SIGN
		bpl :done

		sec
		lda #0
		sbc E		; FIX: negate E too
		sta E
		lda #0
		sbc FP1+3
		sta FP1+3
		sta FP2+3
		lda #0
		sbc FP1+2
		sta FP1+2
		sta FP2+2
		lda #0
		sbc FP1+1
		sta FP1+1
		sta FP2+1

:done		rts

************************************
* 	FP1 TO FAC TO BASIC        *
*       CALL 32848,Y               *
*	PRINT Y                    *
************************************

*
** FP1 to FAC conversion **
*
ENTRY2		lda RSLT	; X1 1 Byte --> 9D FAC
		inc A		; 2^(FP1+1) inc EXP
		sta FAC

		lda RSLT+1
		bmi NEG2

* --- Positive: Woz bit7=0 ---
POS2		clc		; clean carry for ROL chain
		lda RSLT+1	; M1 Hi
		rol		; shift left, bit7 was 0 -> carry=0
		ora #$80	; restore hidden bit (bit7=1)
		sta FAC+1

		lda RSLT+2
		rol
		sta FAC+2

		lda RSLT+3
		rol
		sta FAC+3

* Deterministic low byte: do not use stale E
		lda #$00
		rol
		sta FAC+4

		lda #$00	; FIX: sign = positive
		sta FAC+5
		jmp DONE2

* --- Negative: Woz bit7=1, mantissa in 2's complement ---
NEG2
* First: negate 3-byte mantissa back to positive.
* Deterministic policy: assume low extension byte = 0.
		sec
		lda #0
		sbc RSLT+3
		sta RSLT+3
		lda #0
		sbc RSLT+2
		sta RSLT+2
		lda #0
		sbc RSLT+1
		sta RSLT+1

* Now mantissa is positive, do clean ROL chain
		clc
		lda RSLT+1
		rol		; shift left
		ora #$80	; hidden bit
		sta FAC+1

		lda RSLT+2
		rol
		sta FAC+2

		lda RSLT+3
		rol
		sta FAC+3

* Deterministic low byte: do not use stale E
		lda #$00
		rol
		sta FAC+4

		lda #$FF	; FIX: sign = negative
		sta FAC+5

DONE2
		***************************
*
		jsr CHKCOM
		jsr PTRGET	; Return the Y and A pointing to the specific variable
		tax
		jsr MOVMF	;FAC->VARIABLE Y (5 Bytes Packed)

		rts
