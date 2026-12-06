*
*  UCALC1.s — UniDisk 1-byte Integer Addition
*
*  Pure module: no I/O. BASIC handles input/output.
*  Reads operands from ZP, writes the result to ZP.
*
*  Interfaccia ZP (via BASIC POKE/PEEK):
*    POKE 250, N1    (N1_LO = $FA)
*    POKE 252, N2    (N2_LO = $FC)
*    CALL 32768
*    R  = PEEK(25088)  (RESULT_LO = $6200)
*    CF = PEEK(25090)  (CARRY_FLG = $6202, 1 = overflow)
*
*  Requires: SPKERN loaded at $6000 (by STARTUP)
*
*  Build:   Merlin32 UCALC1.s  (run from the directory holding the sources)
*  BASIC:   BLOAD /UNIDEMO/INT/UCALC1,A$8000 : CALL 32768
*
*  Copyright (C) 2014,2025  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api       ; SP_INIT, SP_DISPATCH, SP_READREG, SP_ACC ...
        PUT ../smartport        ; ControlCmd, StatusCmd, Run, DWLoad ...
        PUT ../input            ; N1_LO, N2_LO, RESULT_LO, CARRY_FLG ...

        org $8000

*--- Patch the unit byte in all local param blocks from SP_UNIT
        lda SP_UNIT
        sta _DownloadPB+1
        sta _ExePB+1

*--- Eject + set addr $0505 on the UniDisk (uses SP_UNIT)
        jsr SP_INITDEV

*--- Download payload 1-byte ADD a $0505
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DownloadPB

*--- Set operands: X=N1, Y=N2 in the EXE block
        lda N1_LO
        sta _X_REG
        lda N2_LO
        sta _Y_REG

*--- Run the payload on the UniDisk
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read the result from the UniDisk registers
        jsr SP_READREG

*--- Write the result to ZP
        lda SP_ACC
        sta RESULT_LO
        lda #0
        sta RESULT_HI

*--- Extract the carry flag from the UniDisk P register (bit 0)
        lda SP_PRES
        and #$01
        sta CARRY_FLG

        rts

*==============================================================
*  DOWNLOAD block — parameters + inline 1-byte payload
*==============================================================
_DownloadPB
        dfb 3
        dfb 1
        dw  _DloadCNTL
        dfb DWLoad

_DloadCNTL
        dfb $0A,$00             ; payload length = 10 bytes
        PUT payload_1byte       ; ← 65C02 code for the UniDisk

*==============================================================
*  EXECUTE block — initial registers + PC=$0505
*==============================================================
_ExePB
        dfb 3
        dfb 1
        dw  _ExeCNTL
        dfb Run

_ExeCNTL
        dfb $06,$00             ; list length = 6 bytes
_ACC    dfb $00                 ; initial A (unused)
_X_REG  dfb $00                 ; ← N1_LO written here before EXE
_Y_REG  dfb $00                 ; ← N2_LO written here before EXE
_P      dfb $00                 ; initial P
_PCLO   dfb $05                 ; PC = $0505
_PCHI   dfb $05
