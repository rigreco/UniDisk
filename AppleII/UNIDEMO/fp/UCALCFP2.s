*
*  UCALCFP2.s — UniDisk FP Addition SLIM (data-only download)
*
*  Optimized version: does NOT download the FP code
*  (already in UniDisk RAM since the first call with UCALCFP).
*  Downloads only the 8 operand bytes to $056E (DATA area of the UCALCFP payload).
*  No eject (no SP_INITDEV).
*
*  113B → 8B = 93% SmartPort bandwidth saved.
*
*  Prerequisite: UCALCFP must have been called at least once
*  to download the full payload (113B) into the UniDisk.
*
*  Build:   merlin32 UCALCFP2.s
*  BASIC:   BLOAD /UNIDEMO/FP/UCALCFP2,A$9000 : CALL 36864
*
*  Copyright (C) 2014,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api
        PUT ../smartport

FP1_A2  equ $FA             ; FP1 exponent (Wozniak format, set by Conv3p)
FP2_A2  equ $EC             ; FP2 exponent
RSLT    equ $7000           ; result 4 bytes (read by Conv3p ENTRY2)

        org $9000

*--- Patch unit byte in all param blocks
        lda SP_UNIT
        sta _SetAddrPB+1
        sta _DownloadPB+1
        sta _ExePB+1

*--- Patch the 8 operand bytes (FP2[0-3], FP1[0-3]) in the download data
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

*--- SetAddr $056E (DATA area in the UCALCFP payload)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _SetAddrPB

*--- Download only the 8 operand bytes
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DownloadPB

*--- 1 Execute: Main ($0505) → FADD, returns A=X1, X=M1, Y=M1+1
        lda #$05
        sta _Exe_PCLO
        lda #$05
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read result 1 Execute
        jsr SP_READREG
        lda SP_ACC
        sta RSLT
        lda SP_XRES
        sta RSLT+1
        lda SP_YRES
        sta RSLT+2

*--- 2 Execute: SECOND ($0519) → returns A=M1+2
        lda #$19
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read result 2 Execute
        jsr SP_READREG
        lda SP_ACC
        sta RSLT+3

        rts

*==============================================================
*  SetAddr $056E (DATA area of the UCALCFP payload)
*==============================================================
_SetAddrPB
        dfb 3
        dfb 1               ; unit (patched)
        dw  _SetAddrD
        dfb SetDWLoad

_SetAddrD
        dfb $02,$00         ; count = 2 bytes
        dfb $6E,$05         ; address = $056E

*==============================================================
*  Download 8 bytes (only the FP2+FP1 operands)
*==============================================================
_DownloadPB
        dfb 3
        dfb 1               ; unit (patched)
        dw  _DloadCNTL
        dfb DWLoad

_DloadCNTL
        dfb 8,0             ; length = 8 bytes

*--- FP2[0-3], FP1[0-3] — patched by the Apple II code above
_FP2U   dfb $00,$00,$00,$00 ; FP2: X2, M2, M2+1, M2+2
_FP1U   dfb $00,$00,$00,$00 ; FP1: X1, M1, M1+1, M1+2

*==============================================================
*  Execute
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
_Exe_PCLO dfb $05           ; PC lo (patched: $05=Main, $19=SECOND)
_Exe_PCHI dfb $05           ; PC hi
