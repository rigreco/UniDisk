*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*==============================================
* ULISSAH.s — Lissajous Host Module
* Apple IIc host (65C02 @ 1MHz)
*
* Phase 0: the Apple II computes and plots (benchmark)
* Phase 1: 1 UniDisk computes, the Apple II plots
* Phase 2: 2 UniDisks compute, the Apple II plots
* Phase N: N UniDisks...
*
* A keypress advances the phase. ESC exits.
*
* Uses SPKERN ($6000) for SmartPort.
* ULISSA payload embedded at the end of the file.
*==============================================

            XC                      ; 65C02 opcodes
            ORG $8000

*----------------------------------------------
* Constants
*----------------------------------------------
CX          EQU 140                 ; Center X (0-279)
CY          EQU 96                  ; Center Y (0-191)
RADIUS      EQU 80                  ; Amplitude
FREQ_A      EQU 3                   ; X frequency
FREQ_B      EQU 2                   ; Y frequency
DELTA_T     EQU 1                   ; Angle increment

*--- SPKERN entry points
SP_DISPATCH EQU $6003
SP_INITDEV  EQU $6006
SP_READREG  EQU $6009
SP_DEVCOUNT EQU $610A
SP_UNIT     EQU $610B
SP_LACC     EQU $610C
SP_LX       EQU $610D

*--- SmartPort commands
StatusCmd   EQU 0
ControlCmd  EQU 4
Run         EQU 5
SetDWLoad   EQU 6
DWLoad      EQU 7
Eject       EQU 4
StatusUNI   EQU 5

*--- ROM routines
HGR2        EQU $F3D8               ; Init HGR page 2
SETHCOL     EQU $F6F0               ; Set HCOLOR (X=colore)
HPLOT0      EQU $F457               ; Plot point
HPOSN       EQU $F411               ; Position HGR cursor
COUT        EQU $FDED               ; Print char
CROUT       EQU $FD8E               ; Carriage return
PRBYTE      EQU $FDDA               ; Print hex byte
HOME        EQU $FC58               ; Clear text screen
VTAB        EQU $FC22               ; Set VTAB (CV in $25)
KBD         EQU $C000               ; Keyboard
KBDSTRB     EQU $C010               ; Keyboard strobe

*--- Zero page
ANGLE_T     EQU $C0                 ; Current angle
TEMP1       EQU $C1
TEMP2       EQU $C2
SIGN_ZP     EQU $C3
RESULT_X    EQU $C4
RESULT_Y    EQU $C5
PHASE       EQU $C6                 ; Current phase (0,1,2...)
COUNT_LO    EQU $C7                 ; Point counter
COUNT_HI    EQU $C8

*--- HGR zero page (used by the ROM)
HGR_X       EQU $E0                 ; X coord (2 bytes)
HGR_Y       EQU $E2                 ; Y coord

*==============================================
* Entry — CALL 32768 from BASIC
*==============================================
Main
            TSX
            STX _SaveSP             ; Save the stack pointer for a safe Exit
            JSR SaveHostZP          ; Preserve the BASIC ZP ($C0-$C8)
            LDA #0
            STA ANGLE_T
            STA PHASE
            STA COUNT_LO
            STA COUNT_HI

            JSR HGR2                ; HGR page 2, full screen, clear
            LDX #3                  ; HCOLOR=3 (white)
            JSR SETHCOL

*==============================================
* Main Loop — handles all the phases
*==============================================
MainLoop
            LDA PHASE
            BEQ DoPhase0            ; Phase 0 = Apple II only
            JMP DoPhaseN            ; Phase 1+ = UniDisk

*----------------------------------------------
* Phase 0: the Apple II computes + plots
*----------------------------------------------
DoPhase0
            ; Compute X = CX + sin(FREQ_A * t) * R
            LDA ANGLE_T
            LDX #FREQ_A
            JSR MultByte            ; A = (FREQ_A * t) mod 256
            JSR GetSin              ; A = sin, signed
            JSR ScaleR              ; A = sin * R / 128
            CLC
            ADC #CX
            STA RESULT_X

            ; Compute Y = CY + cos(FREQ_B * t) * R
            LDA ANGLE_T
            LDX #FREQ_B
            JSR MultByte
            JSR GetCos
            JSR ScaleR
            CLC
            ADC #CY
            STA RESULT_Y

            ; Increment the angle
            INC ANGLE_T

            ; Plot the point
            JSR PlotPoint

            ; Increment the counter
            JSR IncCount

            ; Check the keyboard
            JSR CheckKey
            BCC :goMain0            ; No key → continue
            CMP #$9B                ; ESC?
            BNE :notEsc
            JMP Exit
:notEsc     JMP AdvancePhase        ; Any other key → next phase
:goMain0    JMP MainLoop

*----------------------------------------------
* Phase N: the UniDisk computes, the Apple II plots
*----------------------------------------------
DoPhaseN
            ; Loop over every active UniDisk (units 1..PHASE)
            LDX #1                  ; Start from unit 1
:unitLoop   CPX PHASE
            BEQ :doUnit             ; X == PHASE → process
            BCS :checkKey           ; X > PHASE → done
:doUnit     STX :saveX+1            ; save X

            ; Select the unit for Execute and ReadReg
            STX SP_UNIT
            STX ExePB+1             ; Patch the unit in the Execute param

            ; Execute — the UniDisk computes the next point
            JSR SP_DISPATCH
            DFB ControlCmd
            DW ExePB

            ; ReadReg — read the result
            JSR SP_READREG

            ; Plot the point
            LDA SP_LACC             ; X screen
            STA RESULT_X
            LDA SP_LX               ; Y screen
            STA RESULT_Y
            JSR PlotPoint
            JSR IncCount

:saveX      LDX #0                  ; restore X (self-modifying)
            INX
            BNE :unitLoop           ; next unit (max 255, ok)

:checkKey   JSR CheckKey
            BCC :goMain             ; No key → continue
            CMP #$9B                ; ESC?
            BNE :notEsc2
            JMP Exit
:notEsc2    JMP AdvancePhase
:goMain     JMP MainLoop

*----------------------------------------------
* AdvancePhase — downloads the payload to the next UniDisk
*----------------------------------------------
AdvancePhase
            INC PHASE
            LDA PHASE
            CMP SP_DEVCOUNT         ; Do we have enough units?
            BEQ :ok
            BCS :maxReached         ; Exceeded → go back to 0
:ok
            ; Download the payload to the new unit
            STA SP_UNIT
            JSR InitUniDisk
            BCS :error              ; Download error

            ; Reset the screen and the counter
            JSR HGR2
            LDX #3
            JSR SETHCOL
            LDA #0
            STA COUNT_LO
            STA COUNT_HI
            STA ANGLE_T
            JMP MainLoop

:maxReached LDA #0
            STA PHASE               ; Back to phase 0
            JSR HGR2
            LDX #3
            JSR SETHCOL
            LDA #0
            STA COUNT_LO
            STA COUNT_HI
            STA ANGLE_T
            JMP MainLoop

:error      ; Initialization error
            LDA #25
            STA $25
            JSR VTAB
            LDX #0
:errMsg     LDA ErrTxt,x
            BEQ :errDone
            JSR COUT
            INX
            BNE :errMsg
:errDone    JMP MainLoop

*----------------------------------------------
Exit
            STA $C054               ; Page 1
            STA $C051               ; TEXT mode
            STA $C052               ; Full screen (no mixed)
            STA $C056               ; LoRes (reset HiRes)
            JSR HOME                ; HOME first (stack still intact)
            JSR RestoreHostZP       ; Restore the BASIC ZP before returning
            LDX _SaveSP             ; Then restore the BASIC stack
            TXS
            RTS

_SaveSP     DFB 0
_SaveZP     DS 9,0

*==============================================
* SaveHostZP / RestoreHostZP
* Preserves the ZP bytes used by the module ($C0-$C8)
*==============================================
SaveHostZP
            LDX #0
:szp        LDA ANGLE_T,X           ; $C0 + X
            STA _SaveZP,X
            INX
            CPX #9
            BNE :szp
            RTS

RestoreHostZP
            LDX #0
:rzp        LDA _SaveZP,X
            STA ANGLE_T,X           ; $C0 + X
            INX
            CPX #9
            BNE :rzp
            RTS

*==============================================
* InitUniDisk — downloads the ULISSA payload to the unit in SP_UNIT
*==============================================
InitUniDisk
            ; Patch the unit byte in the param blocks
            LDA SP_UNIT
            STA SetAddrPB+1
            STA DownloadPB+1
            STA ExePB+1
            STA ReadPB+1

            ; Set download address $0505 (no eject)
            JSR SP_DISPATCH
            DFB ControlCmd
            DW SetAddrPB

            ; Download payload
            JSR SP_DISPATCH
            DFB ControlCmd
            DW DownloadPB

            CLC                     ; Success
            RTS

*==============================================
* PlotPoint — plots (RESULT_X, RESULT_Y) in HGR
* Uses ROM HPOSN + HPLOT0
*==============================================
PlotPoint
            ; Check the Y limits (0-191)
            LDA RESULT_Y
            CMP #192
            BCS :skip

            ; HPLOT0: A=Y, X=Xlo, Y=Xhi (calls HPOSN internally)
            ; (CX=140, R=80, X range: 60-220, Y range: 17-175)
            LDX RESULT_X
            LDY #0                  ; X hi byte = 0
            LDA RESULT_Y
            JSR HPLOT0              ; Position and plot
:skip       RTS

*==============================================
* IncCount — increments the 16-bit point counter
*==============================================
IncCount
            INC COUNT_LO
            BNE :done
            INC COUNT_HI
:done       RTS

*==============================================
* CheckKey — checks the keyboard without blocking
* Output: carry set = key pressed, A = code
*==============================================
CheckKey
            LDA KBD
            BPL :noKey
            STA KBDSTRB             ; Reset the strobe
            SEC
            RTS
:noKey      CLC
            RTS

*==============================================
* ShowPhase — shows the phase info at the bottom (mixed mode)
*==============================================
ShowPhase
            LDA #$20
            STA $C053               ; Mixed mode ON (text bottom 4 lines)
            LDA #21
            STA $25
            JSR VTAB

            LDX #0
:msg        LDA PhaseTxt,x
            BEQ :num
            JSR COUT
            INX
            BNE :msg
:num        LDA PHASE
            CLC
            ADC #$B0                ; → ASCII digit '0'-'9'
            JSR COUT

            ; Show the detail
            LDA PHASE
            BNE :uni
            ; Phase 0
            LDX #0
:a2msg      LDA A2Txt,x
            BEQ :done
            JSR COUT
            INX
            BNE :a2msg
            BEQ :done
:uni        LDX #0
:umsg       LDA UniTxt,x
            BEQ :done
            JSR COUT
            INX
            BNE :umsg
:done
            LDA #23
            STA $25
            JSR VTAB
            LDX #0
:keymsg     LDA KeyTxt,x
            BEQ :ret
            JSR COUT
            INX
            BNE :keymsg
:ret        RTS

*==============================================
* Computation routines (identical to the payload)
*==============================================

*--- MultByte: A = (A * X) mod 256
MultByte
            STX TEMP1
            STA TEMP2
            LDA #0
            LDX #8
:loop       LSR TEMP1
            BCC :skip
            CLC
            ADC TEMP2
:skip       ASL TEMP2
            DEX
            BNE :loop
            RTS

*--- GetSin: A = sin(angle in A), signed -127..+127
GetSin
            PHA
            AND #$7F
            CMP #$40
            BCC :direct
            ; Specchia: index = 127 - val (EOR $7F basta, no +1)
            EOR #$7F
:direct     TAX
            LDA SinTable,X
            STA TEMP1
            PLA
            AND #$80
            BEQ :positive
            LDA #0
            SEC
            SBC TEMP1
            RTS
:positive   LDA TEMP1
            RTS

*--- GetCos: A = cos(angle in A) = sin(angle + 64)
GetCos
            CLC
            ADC #64
            JMP GetSin

*--- ScaleR: A = A * RADIUS / 128, signed
*    16-bit MultUns in TEMP1(hi):A(lo)
*    For /128: shift left 1 and take the high byte
ScaleR
            STA SIGN_ZP
            BPL :pos
            EOR #$FF
            CLC
            ADC #1
:pos        LDX #RADIUS
            JSR MultUns
            ; 16-bit result in TEMP1:A, divide by 128
            ASL                     ; shift lo left, bit7 → carry
            ROL TEMP1               ; shift hi left, carry in
            LDA TEMP1               ; high byte = result / 128
            BIT SIGN_ZP
            BPL :done
            EOR #$FF
            CLC
            ADC #1
:done       RTS

*--- MultUns: unsigned A * X → TEMP1(hi):A(lo)
MultUns
            STX TEMP2
            LDX #0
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
* Sin Table — quarter turn, 64 entries
*==============================================
SinTable
            HEX 00,03,06,09,0C,10,13,16  ; i=0-7
            HEX 19,1C,1F,22,25,28,2B,2E  ; i=8-15
            HEX 31,33,36,39,3C,3F,41,44  ; i=16-23
            HEX 47,49,4C,4E,51,53,55,58  ; i=24-31
            HEX 5A,5C,5E,60,62,64,66,68  ; i=32-39
            HEX 6A,6B,6D,6F,70,71,73,74  ; i=40-47
            HEX 75,76,78,79,7A,7A,7B,7C  ; i=48-55
            HEX 7D,7D,7E,7E,7E,7F,7F,7F  ; i=56-63

*==============================================
* Texts
*==============================================
PhaseTxt    ASC "FASE "
            DFB 0
A2Txt       ASC " - APPLE II SOLO (1MHZ)"
            DFB 0
UniTxt      ASC " - UNIDISK COPROCESSOR (2MHZ)"
            DFB 0
KeyTxt      ASC "TASTO=AVANZA  ESC=ESCI"
            DFB 0
ErrTxt      ASC "ERRORE INIT UNIDISK!"
            DFB 0

*==============================================
* SmartPort Parameter Blocks
*==============================================

*--- Set Address $0505
SetAddrCNTL DFB $02,$00             ; length = 2
            DFB $05,$05             ; addr = $0505
SetAddrPB   DFB 3
            DFB 1                   ; unit (patched)
            DW SetAddrCNTL
            DFB SetDWLoad

*--- Download payload
DownloadCNTL
PayloadLen  DW PayloadEnd-PayloadStart ; length
PayloadStart
* ULISSA payload — 224 bytes (embedded from the ULISSA.s build)
            HEX A5,C0,A2,03,20,35,05,20
            HEX 4A,05,20,6D,05,18,69,8C
            HEX 85,C4,A5,C0,A2,02,20,35
            HEX 05,20,67,05,20,6D,05,18
            HEX 69,60,85,C5,A5,C0,18,69
            HEX 01,85,C0,A5,C4,A6,C5,60
            HEX 86,C1,85,C2,A9,00,A2,08
            HEX 46,C1,90,03,18,65,C2,06
            HEX C2,CA,D0,F4,60,48,29,7F
            HEX C9,40,90,02,49,7F,AA,BD
            HEX A5,05,85,C1,68,29,80,F0
            HEX 06,A9,00,38,E5,C1,60,A5
            HEX C1,60,18,69,40,4C,4A,05
            HEX 85,C3,10,05,49,FF,18,69
            HEX 01,A2,50,20,8A,05,0A,26
            HEX C1,A5,C1,24,C3,10,05,49
            HEX FF,18,69,01,60,86,C2,A2
            HEX 00,86,C1,A2,08,4A,90,09
            HEX 48,A5,C1,18,65,C2,85,C1
            HEX 68,66,C1,6A,CA,D0,EE,60
            HEX 00,03,06,09,0C,10,13,16
            HEX 19,1C,1F,22,25,28,2B,2E
            HEX 31,33,36,39,3C,3F,41,44
            HEX 47,49,4C,4E,51,53,55,58
            HEX 5A,5C,5E,60,62,64,66,68
            HEX 6A,6B,6D,6F,70,71,73,74
            HEX 75,76,78,79,7A,7A,7B,7C
            HEX 7D,7D,7E,7E,7E,7F,7F,7F
PayloadEnd

DownloadPB  DFB 3
            DFB 1                   ; unit (patched)
            DW DownloadCNTL
            DFB DWLoad

*--- Execute
ExeCNTL     DFB $06,$00             ; length = 6
            DFB $00                 ; ACC
            DFB $00                 ; X
            DFB $00                 ; Y
            DFB $00                 ; P
            DFB $05,$05             ; PC = $0505
ExePB       DFB 3
            DFB 1                   ; unit (patched)
            DW ExeCNTL
            DFB Run

*--- Read (STATUS UNI)
ReadPB      DFB 3
            DFB 1                   ; unit (patched)
            DW $6110                ; buffer (BUF_BASE, temp)
            DFB StatusUNI
