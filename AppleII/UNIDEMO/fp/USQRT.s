*
*  USQRT.s — UniDisk FP Square Root (host, classic, with SPKERN)
*
*  Computes sqrt(n) in Wozniak floating point using the UniDisk 3.5
*  as a co-processor (classic method: disk ejected, bus only).
*
*  Unary operand (like UCALCN): reads n from $FA-$FD (written by Conv5p
*  ENTRY1), writes sqrt(n) to RSLT ($7000-$7003) via 2 Executes + SP_READREG.
*
*  Embedded Newton-Raphson payload (282 bytes, from the USQRTP.s build):
*    START  $0505  Execute #1 -> A=X1, X=M1, Y=M1+1
*    SECOND $0551  Execute #2 -> A=M1+2
*    _NDATA $061B  operand n (patched here before the download)
*
*  BASIC usage:
*    BLOAD /UNIDEMO/FP/CONV5P,A$8000
*    BLOAD /UNIDEMO/FP/USQRT,A$9000
*    CALL 32768,N : CALL 36864 : CALL 32848,R   (R = sqrt(N))
*
*  Floating Point Routines: Copyright 1977 Apple Computer Inc. / S.Wozniak
*  Driver + host: Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api
        PUT ../smartport

FP1_A2  equ $FA                 ; n (Wozniak, 4 bytes) written by Conv5p
RSLT    equ $7000               ; result read by Conv5p ENTRY2

        org $9000

*--- Patch the unit byte in the param blocks
        lda SP_UNIT
        sta _DownloadPB+1
        sta _ExePB+1

*--- Patch operand n ($FA-$FD) into the payload's _NDATA
        lda FP1_A2
        sta _NDATA
        lda FP1_A2+1
        sta _NDATA+1
        lda FP1_A2+2
        sta _NDATA+2
        lda FP1_A2+3
        sta _NDATA+3

*--- Eject + set addr $0505
        jsr SP_INITDEV

*--- Download payload (282 bytes)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DownloadPB

*--- 1° Execute: START ($0505) -> A=X1, X=M1, Y=M1+1
        lda #$05
        sta _Exe_PCLO
        lda #$05
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read result of the 1st Execute
        jsr SP_READREG
        lda SP_ACC
        sta RSLT
        lda SP_XRES
        sta RSLT+1
        lda SP_YRES
        sta RSLT+2

*--- 2° Execute: SECOND ($0551) -> A=M1+2
        lda #$51
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read result of the 2nd Execute
        jsr SP_READREG
        lda SP_ACC
        sta RSLT+3

        rts

*==============================================================
*  DOWNLOAD block — Newton sqrt payload (282 bytes)
*==============================================================
_DownloadPB
        dfb 3
        dfb 1                   ; unit (patched)
        dw  _DloadCNTL
        dfb DWLoad

_DloadCNTL
        dfb $1A,$01             ; payload length = 282 bytes

*--- USQRTP payload @ $0505 (code, bytes from the USQRTP build) ---
        dfb $A2,$03,$BD,$1B,$06,$95,$D0,$95                      ; $0505
        dfb $C5,$CA,$10,$F6,$A5,$C6,$30,$3F                      ; $050D
        dfb $F0,$3D,$A5,$C5,$18,$69,$80,$6A                      ; $0515
        dfb $85,$C5,$A9,$05,$85,$CF,$A2,$03                      ; $051D
        dfb $B5,$C5,$95,$D4,$CA,$10,$F9,$A2                      ; $0525
        dfb $03,$B5,$D0,$95,$C1,$CA,$10,$F9                      ; $052D
        dfb $20,$D3,$05,$A2,$03,$B5,$D4,$95                      ; $0535
        dfb $C1,$CA,$10,$F9,$20,$A3,$05,$C6                      ; $053D
        dfb $C5,$C6,$CF,$D0,$D9,$A5,$C5,$A6                      ; $0545
        dfb $C6,$A4,$C7,$60,$A5,$C8,$60,$A9                      ; $054D
        dfb $00,$85,$C5,$85,$C6,$85,$C7,$85                      ; $0555
        dfb $C8,$AA,$A8,$60,$18,$A2,$02,$B5                      ; $055D
        dfb $C6,$75,$C2,$95,$C6,$CA,$10,$F7                      ; $0565
        dfb $60,$06,$C0,$20,$73,$05,$24,$C6                      ; $056D
        dfb $10,$05,$20,$C5,$05,$E6,$C0,$38                      ; $0575
        dfb $A2,$04,$94,$C8,$B5,$C4,$B4,$C0                      ; $057D
        dfb $94,$C4,$95,$C0,$CA,$D0,$F3,$60                      ; $0585
        dfb $A5,$C6,$C9,$C0,$30,$0C,$C6,$C5                      ; $058D
        dfb $06,$C8,$26,$C7,$26,$C6,$A5,$C5                      ; $0595
        dfb $D0,$EE,$60,$20,$B0,$05,$A5,$C1                      ; $059D
        dfb $C5,$C5,$D0,$F7,$20,$61,$05,$50                      ; $05A5
        dfb $ED,$70,$05,$90,$CB,$A5,$C6,$0A                      ; $05AD
        dfb $E6,$C5,$F0,$61,$A2,$FA,$76,$CC                      ; $05B5
        dfb $E8,$D0,$FB,$60,$46,$C0,$90,$D6                      ; $05BD
        dfb $38,$A2,$03,$A9,$00,$F5,$C5,$95                      ; $05C5
        dfb $C5,$CA,$D0,$F7,$F0,$D9,$20,$6E                      ; $05CD
        dfb $05,$E5,$C5,$20,$03,$06,$38,$A2                      ; $05D5
        dfb $02,$B5,$C2,$F5,$C9,$48,$CA,$10                      ; $05DD
        dfb $F8,$A2,$FD,$68,$90,$02,$95,$C5                      ; $05E5
        dfb $E8,$D0,$F8,$26,$C8,$26,$C7,$26                      ; $05ED
        dfb $C6,$06,$C4,$26,$C3,$26,$C2,$B0                      ; $05F5
        dfb $1C,$88,$D0,$DA,$F0,$BE,$86,$C8                      ; $05FD
        dfb $86,$C7,$86,$C6,$B0,$0D,$30,$04                      ; $0605
        dfb $68,$68,$90,$B2,$49,$80,$85,$C5                      ; $060D
        dfb $A0,$17,$60,$10,$F7,$60                              ; $0615

*--- Operand n (patched by the host) @ $061B ---
_NDATA
        dfb $00,$00,$00,$00     ; X1 exp, M1, M1+1, M1+2

*==============================================================
*  EXECUTE block
*==============================================================
_ExePB
        dfb 3
        dfb 1                   ; unit (patched)
        dw  _ExeCNTL
        dfb Run

_ExeCNTL
        dfb $06,$00
        dfb $00                 ; A
        dfb $00                 ; X
        dfb $00                 ; Y
        dfb $00                 ; P
_Exe_PCLO dfb $05
_Exe_PCHI dfb $05
