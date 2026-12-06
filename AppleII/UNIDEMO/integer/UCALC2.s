*
*  UCALC2.s — UniDisk 2-byte Integer Addition
*
*  Pure module: no I/O. BASIC handles input/output.
*  Reads operands from ZP, writes the result to ZP.
*
*  Interfaccia ZP (via BASIC POKE/PEEK):
*    POKE 250, N1_LO   ($FA)    N1 low byte
*    POKE 251, N1_HI   ($FB)    N1 high byte
*    POKE 252, N2_LO   ($FC)    N2 bytes basso
*    POKE 253, N2_HI   ($FD)    N2 bytes alto
*    CALL 32768
*    R  = PEEK(25088) + PEEK(25089)*256   (RESULT_LO/HI = $6200/$6201)
*    CF = PEEK(25090)                     (CARRY_FLG = $6202, 1 = overflow)
*
*  Technique: the 4 input bytes are embedded at the end of the payload
*  (at $051F-$0522 on the UniDisk). The Apple II patches them into the
*  _DloadCNTL block before the download, without using the EXE registers.
*
*  UniDisk payload (26 bytes of code + 4 bytes of data = 30 bytes @ $0505):
*    $0505: clc
*    $0506: lda $051F      ; N1_LO
*    $0509: adc $0521      ; N2_LO
*    $050C: sta $C0        ; result lo
*    $050F: lda $0520      ; N1_HI
*    $0512: adc $0522      ; N2_HI (carry in from the first ADC)
*    $0515: sta $C1        ; result hi
*    $0518: ldx $C0        ; X = result lo
*    $051B: ldy $C1        ; Y = result hi
*    $051E: rts            ; return: X=lo, Y=hi, P=flags (C=overflow)
*    $051F: N1_LO, N1_HI, N2_LO, N2_HI  (4 bytes, patchati dall'A][)
*
*  After SP_READREG:
*    SP_XRES ($610D) = result lo (UniDisk X register)
*    SP_YRES ($610E) = result hi (UniDisk Y register)
*    SP_PRES ($610F) bit0 = carry (overflow if result > 65535)
*
*  Requires: SPKERN loaded at $6000 (by STARTUP)
*
*  Build:   Merlin32 UCALC2.s  (run from the directory holding the sources)
*  BASIC:   BLOAD /UNIDEMO/INT/UCALC2,A$8000 : CALL 32768
*
*  Copyright (C) 2014,2025  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api       ; SP_UNIT, SP_DISPATCH, SP_READREG, SP_LX/LY/LP
        PUT ../smartport        ; ControlCmd, StatusCmd, Run, DWLoad ...
        PUT ../input            ; N1_LO, N1_HI, N2_LO, N2_HI, RESULT_LO/HI, CARRY_FLG

        org $8000

*--- Patch the unit byte in all local param blocks from SP_UNIT
        lda SP_UNIT
        sta _DownloadPB+1
        sta _ExePB+1

*--- Patch the operands into the payload (at $051F-$0522 on the UniDisk)
*    The data is embedded at the end of _DloadCNTL, patched before the download
        lda N1_LO
        sta _N1U_LO
        lda N1_HI
        sta _N1U_HI
        lda N2_LO
        sta _N2U_LO
        lda N2_HI
        sta _N2U_HI

*--- Eject + set addr $0505 on the UniDisk (uses SP_UNIT)
        jsr SP_INITDEV

*--- Download the 2-byte ADD payload at $0505 (includes the operands as trailing data)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DownloadPB

*--- Run the payload on the UniDisk (PC=$0505, registers unused)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read the result from the UniDisk registers
        jsr SP_READREG

*--- Write the result to ZP
        lda SP_XRES             ; result lo byte (X register UniDisk)
        sta RESULT_LO
        lda SP_YRES             ; result hi byte (Y register UniDisk)
        sta RESULT_HI

*--- Extract the carry flag from the UniDisk P register (bit 0)
        lda SP_PRES
        and #$01
        sta CARRY_FLG

        rts

*==============================================================
*  DOWNLOAD block — 2-byte ADD payload with embedded data
*  Total: 2 header bytes + 26 code bytes + 4 data bytes = 32 bytes
*==============================================================
_DownloadPB
        dfb 3
        dfb 1                   ; unit (patched by init)
        dw  _DloadCNTL
        dfb DWLoad

_DloadCNTL
        dfb $1E,$00             ; payload length = 30 bytes (code+data)
*  --- 65C02 code for the UniDisk, executed at $0505 ---
        dfb $18                 ; $0505: clc
        dfb $AD,$1F,$05         ; $0506: lda $051F  (N1_LO)
        dfb $6D,$21,$05         ; $0509: adc $0521  (N2_LO)
        dfb $8D,$C0,$00         ; $050C: sta $C0    (result lo)
        dfb $AD,$20,$05         ; $050F: lda $0520  (N1_HI)
        dfb $6D,$22,$05         ; $0512: adc $0522  (N2_HI, carry-in from lo)
        dfb $8D,$C1,$00         ; $0515: sta $C1    (result hi)
        dfb $AE,$C0,$00         ; $0518: ldx $C0   (X = lo)
        dfb $AC,$C1,$00         ; $051B: ldy $C1   (Y = hi)
        dfb $60                 ; $051E: rts
*  --- data at $051F: patched by the Apple II before the download ---
_N1U_LO dfb $00                 ; $051F ← N1 low byte (patched above)
_N1U_HI dfb $00                 ; $0520 ← N1 high byte
_N2U_LO dfb $00                 ; $0521 ← N2 bytes basso
_N2U_HI dfb $00                 ; $0522 ← N2 bytes alto

*==============================================================
*  EXECUTE block — PC=$0505, registers not significant
*==============================================================
_ExePB
        dfb 3
        dfb 1                   ; unit (patched by init)
        dw  _ExeCNTL
        dfb Run

_ExeCNTL
        dfb $06,$00             ; list length = 6 bytes
        dfb $00                 ; initial A (unused)
        dfb $00                 ; initial X (unused)
        dfb $00                 ; initial Y (unused)
        dfb $00                 ; initial P
        dfb $05                 ; PC lo = $05
        dfb $05                 ; PC hi = $05
