*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
* @com.wudsn.ide.asm.hardware=APPLE2
************************************
* 	BASIC TO FAC TO FP1        *
*          X=NUMBER		   *
*          CALL 32768,X 768,X      *
************************************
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

** FPC to FP1 conversion **
*  FIX: use FAC+1 (mantissa hi) not FAC+5 (sign byte)
*  For negative: full 3-byte two's complement after shift

		lda FAC
		dec A		; dec the EXP
		sta FP1
		sta FP2 ; Copy

		lda FAC+5	; save sign
		sta SIGN

* Shift mantissa right by 1 bit (always as positive)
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

* If negative, negate 3-byte mantissa (two's complement)
		bit SIGN
		bpl :done

		sec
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
*          CALL 32842,Y            *
*	   PRINT Y		   *
************************************

*
** FP1 to FAC conversion **
*
ENTRY2		lda RSLT		; X1 1 Byte --> 9D FAC
		inc A		; 2^(FP1+1) inc EXP
		sta FAC
		
		lda RSLT+1
		bmi NEG2	; chk the Hi bit of 1 byte Mantissa
		
		
POS2		clc
		lda RSLT+1	; M1 Hi 2 Byte --> 9E FAC
		rol		; Multiply for 2^1
		
		ora #$80	; Set Hi Bit 1 byte Mantissa (change Sign only if is positive)
		sta FAC+1	; To 6^ Byte of FAC Unpacked
		
		;sta FAC+5	; To 1^ Byte Mantissa of FAC UnPacked
		jmp CONT2

NEG2		lda RSLT+1

		sec			
		sbc #01		; One's complement inv -1
		eor #$FF	; Two's complement inv NOT

		rol		; Multiply for 2^1
		
		sta FAC+1	; To 1^ Byte Mantissa of FAC Packed
		sta FAC+5	; To 6^ Byte of FAC Unpacked		
		
		
CONT2		lda RSLT+2	; M1 3 Byte --> 9F FAC
		rol
		sta FAC+2
		
		lda RSLT+3	; M1 Lo 4 Byte --> A0 FAC
		rol
		sta FAC+3
		
		lda E		; Extra 5 Byte --> A1 FAC
		rol
		sta FAC+4
		
		;brk
		***************************
*
		jsr CHKCOM
		jsr PTRGET	; Return the Y and A pointing to the specific variabile
		tax
		jsr MOVMF	;FAC->VARIABLE Y (5 Bytes Packed)
		
		;brk
		rts
		chk