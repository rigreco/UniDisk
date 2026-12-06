*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*==============================================
* ULISSA.s — Lissajous point generator
* UniDisk 3.5 payload (65C02 @ 2MHz)
*
* Computes one point of the Lissajous curve:
*   X = CX + sin(A * t) * R
*   Y = CY + cos(B * t) * R
*
* On every Execute:
*   - computes X,Y for the current angle
*   - increments t
*   - returns X in ACC, Y in the X reg
*
* A,B = frequency ratio (defines the shape)
* R = radius (amplitude)
* CX,CY = screen center
*==============================================

            ORG $0505       ; Standard UniDisk entry point

*----------------------------------------------
* Constants
*----------------------------------------------
CX          EQU 140         ; HGR screen center X (0-279)
CY          EQU 96          ; HGR screen center Y (0-191)
RADIUS      EQU 80          ; Amplitude
FREQ_A      EQU 3           ; X frequency
FREQ_B      EQU 2           ; Y frequency
DELTA_T     EQU 1           ; Angle increment per frame

*----------------------------------------------
* Zero page workspace ($C0-$CF free)
*----------------------------------------------
ANGLE_T     EQU $C0         ; Current angle (0-255)
TEMP1       EQU $C1         ; Temporary for multiplication
TEMP2       EQU $C2
SIGN        EQU $C3         ; Temporary sign
RESULT_X    EQU $C4         ; Computed screen X
RESULT_Y    EQU $C5         ; Computed screen Y

*==============================================
* Entry point — called by Execute
*==============================================
Entry
            ; Compute angA = FREQ_A * ANGLE_T
            LDA ANGLE_T
            LDX #FREQ_A
            JSR MultByte    ; A = (FREQ_A * t) mod 256
            JSR GetSin      ; A = sin(angA), signed -127..+127
            JSR ScaleR      ; A = sin(angA) * R / 128
            CLC
            ADC #CX         ; A = CX + sin(A*t)*R
            STA RESULT_X

            ; Compute angB = FREQ_B * ANGLE_T
            LDA ANGLE_T
            LDX #FREQ_B
            JSR MultByte    ; A = (FREQ_B * t) mod 256
            JSR GetCos      ; A = cos(angB), signed -127..+127
            JSR ScaleR      ; A = cos(angB) * R / 128
            CLC
            ADC #CY         ; A = CY + cos(B*t)*R
            STA RESULT_Y

            ; Increment angle
            LDA ANGLE_T
            CLC
            ADC #DELTA_T
            STA ANGLE_T

            ; Return the result for STATUS
            LDA RESULT_X    ; ACC = X
            LDX RESULT_Y    ; X reg = Y
            RTS

*==============================================
* MultByte — A = (A * X) mod 256
* 8×8 multiplication → low 8 bits
*==============================================
MultByte
            STX TEMP1       ; multiplier
            STA TEMP2       ; multiplicand
            LDA #0
            LDX #8          ; 8 bit
:loop       LSR TEMP1
            BCC :skip
            CLC
            ADC TEMP2
:skip       ASL TEMP2
            DEX
            BNE :loop
            RTS

*==============================================
* GetSin — A = sin(angle in A)
* Input: A = angle 0-255 (0=0°, 64=90°, 128=180°, 192=270°)
* Output: A = signed value -127..+127
*==============================================
GetSin
            PHA
            AND #$7F        ; angle mod 128 (half turn)
            CMP #$40        ; >= 64? (second quadrant of the half turn)
            BCC :direct
            ; Mirror: index = 127 - index
            EOR #$7F
:direct     TAX
            LDA SinTable,X  ; lookup 0-127
            STA TEMP1       ; save the absolute value
            PLA             ; retrieve the original angle
            AND #$80        ; bit 7 = negative half turn?
            BEQ :positive
            ; Negate the value
            LDA #0
            SEC
            SBC TEMP1
            RTS
:positive   LDA TEMP1
            RTS

*==============================================
* GetCos — A = cos(angle in A)
* cos(x) = sin(x + 64)
*==============================================
GetCos
            CLC
            ADC #64
            JMP GetSin

*==============================================
* ScaleR — A = A * RADIUS / 128
* Input: A = signed value -127..+127
* Output: A = scaled signed value
*==============================================
ScaleR
            ; Handle the sign
            STA SIGN
            BPL :pos
            EOR #$FF
            CLC
            ADC #1          ; A = |A|
:pos        ; Multiply A * RADIUS
            LDX #RADIUS
            JSR MultUns     ; 16-bit result in TEMP1(hi):A(lo)
            ; Divide by 128: shift left 1, take the high byte
            ASL             ; shift lo left, bit7 → carry
            ROL TEMP1       ; shift hi left, carry in
            LDA TEMP1       ; high byte = result / 128
            ; Reapply the sign
            BIT SIGN
            BPL :done
            EOR #$FF
            CLC
            ADC #1
:done       RTS

*==============================================
* MultUns — unsigned A * X → TEMP1(hi):A(lo)
* 8×8 multiplication → 16 bits
*==============================================
MultUns
            STX TEMP2       ; multiplier
            LDX #0          ; result hi byte
            STX TEMP1
            LDX #8
:loop       LSR A
            BCC :skip
            PHA
            LDA TEMP1
            CLC
            ADC TEMP2
            STA TEMP1
            PLA
:skip       ROR TEMP1
            ROR A
            DEX
            BNE :loop
            RTS

*==============================================
* SinTable — quarter turn (0-63)
* sin(i * 90 / 64) * 127, rounded
* i=0: sin(0°)=0  ...  i=63: sin(88.6°)≈127
*==============================================
SinTable
            HEX 00,03,06,09,0C,10,13,16  ; i=0-7   (0°-9.8°)
            HEX 19,1C,1F,22,25,28,2B,2E  ; i=8-15  (11.2°-21.1°)
            HEX 31,33,36,39,3C,3F,41,44  ; i=16-23 (22.5°-32.3°)
            HEX 47,49,4C,4E,51,53,55,58  ; i=24-31 (33.7°-43.6°)
            HEX 5A,5C,5E,60,62,64,66,68  ; i=32-39 (45°-54.8°)
            HEX 6A,6B,6D,6F,70,71,73,74  ; i=40-47 (56.2°-66.1°)
            HEX 75,76,78,79,7A,7A,7B,7C  ; i=48-55 (67.5°-77.3°)
            HEX 7D,7D,7E,7E,7E,7F,7F,7F  ; i=56-63 (78.7°-88.6°)
