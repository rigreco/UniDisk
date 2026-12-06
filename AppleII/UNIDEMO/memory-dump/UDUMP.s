*
*  UDUMP.s — UniDisk 3.5 Memory Dump v2
*
*  Dumps UniDisk memory to the screen (hex+ASCII, 8 bytes/row, 40 columns)
*  and stores the bytes in Apple II RAM from $2000 (for BSAVE).
*
*  Output format:
*    XXYY:HH HH HH HH HH HH HH HH  AAAAAAAA
*    (page:offset : 8 hex bytes : 8 printable ASCII chars)
*
*  Configuration (POKE AFTER BLOAD, before CALL $8000):
*    POKE 240, startPage   ($F0)
*    POKE 241, endPage     ($F1)
*    IMPORTANT: BLOAD first, then POKE, then CALL.
*    (the ProDOS MLI overwrites $F0/$F1 during BLOAD)
*    NOTE: $F1 is also SPEED in Applesoft — do SPEED=255 after the CALL.
*
*  Dual output:
*    1. Screen: formatted hex+ASCII dump
*    2. Apple II RAM from $2000: use BSAVE after the dump
*
*  Requires: SPKERN loaded at $6000 (by STARTUP)
*
*  ZP used:
*    $F0/$F1: read ONLY ONCE on entry (start/end pages)
*             then saved in _StartHI/_EndHI inside the binary.
*             SAVED and RESTORED so as not to corrupt Applesoft.
*    $0A/$0B: DESTLO/DESTHI — Apple II RAM pointer for the indirect store.
*             Same area as LowMain/HiMain of the original Uniprox.s
*             (safe across SmartPort calls on real hardware).
*             SAVED and RESTORED.
*    CUR_HI/CUR_LO: inside the binary (absolute), not in ZP —
*             avoids corruption by the SmartPort firmware.
*
*  Build:   Merlin32 UDUMP.s  (run from the directory holding the sources)
*  Copyright (C) 2014,2025  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api       ; SP_DISPATCH, SP_INITDEV, SP_READREG, SP_ACC
        PUT ../smartport        ; ControlCmd, StatusCmd, DWLoad, StatusDIB ...
        PUT ../display          ; COut, CROut, PRbyte, PRBL2, KEYIN

*--- ZP for the indirect store (same area as the original Uniprox — safe)
DESTLO      equ $0A     ; Apple II RAM pointer (lo) — ZP required for (zp),y
DESTHI      equ $0B     ; Apple II RAM pointer (hi)

*--- Applesoft ZP saved/restored (not used as loop state)
ZP_F0       equ $F0     ; used only to read the start page on entry
ZP_F1       equ $F1     ; used only to read the end page on entry

*==============================================================
        org $8000
*==============================================================

*--- Save the ZP in use: $F0-$F5 (Applesoft) + $0A/$0B (DESTLO/DESTHI)
        lda $F0
        sta _ZPsave+0
        lda $F1
        sta _ZPsave+1
        lda $F2
        sta _ZPsave+2
        lda $F3
        sta _ZPsave+3
        lda $F4
        sta _ZPsave+4
        lda $F5
        sta _ZPsave+5
        lda $0A
        sta _ZPsave+6
        lda $0B
        sta _ZPsave+7

*--- Read the start/end page from $F0/$F1 (POKEd by BASIC after BLOAD)
*    Saved in the binary — we no longer use ZP $F0-$F5 as loop state.
        lda ZP_F0
        sta _StartHI
        lda ZP_F1
        sta _EndHI

*--- Patch the unit byte in all local param blocks from SP_UNIT
        lda SP_UNIT
        sta _DParmsDIB+1
        sta _Download+1
        sta _Exe+1

*--- Banner
        ldx #0
:titloop
        lda _Title,x
        beq :titend
        jsr COut
        inx
        bne :titloop
:titend jsr CROut

*--- Show device info (local DIB call)
        jsr SP_DISPATCH
        dfb StatusCmd
        dw  _DParmsDIB
        bcc :dibok
        jmp ErrNoPC
:dibok

        ldx #0
:nmloop lda _DIBName,x
        ora #$80
        jsr COut
        inx
        cpx _DIBNameLen
        bne :nmloop
        ldx #2
        jsr PRBL2
        lda _DIBType
        jsr PRbyte
        ldx #2
        jsr PRBL2
        lda _DIBVersion
        jsr PRbyte
        lda _DIBVersion+1
        jsr PRbyte
        jsr CROut
        jsr CROut

*--- Wait for a key before starting
        ldx #0
:cfgloop
        lda _CfgMsg,x
        beq :cfgend
        jsr COut
        inx
        bne :cfgloop
:cfgend jsr KEYIN

*--- Eject + SetAddr $0505 (via SPKERN)
        jsr SP_INITDEV

*--- Download the payload (reads one byte from (Y:X) on the UniDisk)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _Download

*--- Initialize the Apple II RAM pointer ($2000) in a safe ZP ($0A/$0B)
        lda #$00
        sta DESTLO
        lda #$20
        sta DESTHI

*==============================================================
*  Main dump loop
*  _StartHI and _EndHI are in the binary (read from $F0/$F1 on entry)
*  _CurHI and _CurLO are in the binary (not in ZP — safe from SmartPort)
*==============================================================
        lda _StartHI
        sta _CurHI

PageLoop
        lda _CurHI
        cmp _EndHI
        beq :dopage
        bcc :dopage
        jmp DumpDone
:dopage
        lda #$00
        sta _CurLO

ByteLoop
*--- Address at the start of each 8-byte group
        lda _CurLO
        and #$07
        bne :noadr
        lda _CurHI
        jsr PRbyte
        lda _CurLO
        jsr PRbyte
        lda #':'
        ora #$80
        jsr COut
        lda #' '
        ora #$80
        jsr COut
:noadr

*--- Set X=CurLO, Y=CurHI in the EXE block, execute
        lda _CurLO
        sta _X_REG
        lda _CurHI
        sta _Y_REG
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _Exe

*--- Read the result
        jsr SP_READREG
        bcc :rdok
        jmp ReadErr
:rdok

*--- Cache the byte in LINE_BUF for the ASCII display
        lda _CurLO
        and #$07
        tax
        lda SP_ACC
        sta LINE_BUF,x

*--- Store the byte in Apple II RAM (DESTLO/DESTHI in $0A/$0B — safe)
        ldy #0
        sta (DESTLO),y
        inc DESTLO
        bne :nodesthi
        inc DESTHI
:nodesthi

*--- Print hex + space
        lda SP_ACC
        jsr PRbyte
        lda #' '
        ora #$80
        jsr COut

*--- After the 8th byte: print the ASCII section + CR
        lda _CurLO
        and #$07
        cmp #$07
        bne :noascii
        lda #' '
        ora #$80
        jsr COut
        jsr COut
        ldx #0
:ascloop
        lda LINE_BUF,x
        and #$7F
        cmp #$20
        bcc :dot
        cmp #$7F
        bcs :dot
        ora #$80
        jsr COut
        bne :ascdone
:dot    lda #'.'
        ora #$80
        jsr COut
:ascdone
        inx
        cpx #8
        bne :ascloop
        jsr CROut
:noascii

*--- Advance _CurLO; when it wraps to 0 go to the next page
        inc _CurLO
        beq :nextpage
        jmp ByteLoop
:nextpage
        inc _CurHI
        beq DumpDone    ; _CurHI wrapped to 0: page $FF was the last one
        jmp PageLoop

*==============================================================
DumpDone
        jsr CROut
        ldx #0
:dl     lda _DoneMsg,x
        beq :de
        jsr COut
        inx
        bne :dl
:de     jsr CROut
        bra _ZPrestore

ReadErr
        ldx #0
:rl     lda _RdErrMsg,x
        beq :re
        jsr COut
        inx
        bne :rl
:re     jsr CROut
        bra _ZPrestore

ErrNoPC
        ldx #0
:el     lda _NoPCMsg,x
        beq :ee
        jsr COut
        inx
        bne :el
:ee

*--- Restore ZP before returning to BASIC
_ZPrestore
        lda _ZPsave+0
        sta $F0
        lda _ZPsave+1
        sta $F1
        lda _ZPsave+2
        sta $F2
        lda _ZPsave+3
        sta $F3
        lda _ZPsave+4
        sta $F4
        lda _ZPsave+5
        sta $F5
        lda _ZPsave+6
        sta $0A
        lda _ZPsave+7
        sta $0B
        rts

*--- ZP save area (8 bytes: $F0-$F5 + $0A/$0B)
_ZPsave ds  8,0

*--- Loop variables in the binary (not in ZP — safe from SmartPort)
_StartHI ds  1,0    ; start page (from $F0 on entry)
_EndHI   ds  1,0    ; end page   (from $F1 on entry)
_CurHI   ds  1,0    ; current page
_CurLO   ds  1,0    ; current offset

*--- 8-byte ASCII buffer (after all the code and variables)
LINE_BUF ds  8,0

*==============================================================
*  Strings
*==============================================================
_Title
        asc 'UNIDISK MEM DUMP V2'
        dfb $8D,0
_CfgMsg
        asc 'PRESS ANY KEY...'
        dfb $8D,0
_DoneMsg
        asc 'DUMP COMPLETE.'
        dfb 0
_RdErrMsg
        asc 'READ ERROR - STOP.'
        dfb 0
_NoPCMsg
        asc 'PROTOCOL CONVERTER NOT FOUND'
        dfb $8D,0

*==============================================================
*  DIB status param block (local — SPKERN does not expose the DIB)
*==============================================================
_DParmsDIB
        dfb 3
        dfb 1
        dw  _DIB
        dfb StatusDIB

_DIB
_DIBStatByte
        dfb 0
_DIBDevSize
        dfb 0,0,0
_DIBNameLen
        dfb 0
_DIBName
        ds  16,0
_DIBType
        dfb 0
_DIBSubType
        dfb 0
_DIBVersion
        dw  0

*==============================================================
*  DOWNLOAD block — UniDisk memory-read payload (11 bytes)
*==============================================================
_Download
        dfb 3
        dfb 1
        dw  _DloadCNTL
        dfb DWLoad

_DloadCNTL
        dfb $0B,$00             ; length = 11 bytes
*  UniDisk 65C02 at $0505: reads mem[Y:X], returns it in A
        dfb $86,$C0             ; stx $C0  (lo addr)
        dfb $84,$C1             ; sty $C1  (hi addr)
        dfb $A0,$00             ; ldy #0
        dfb $B1,$C0             ; lda ($C0),y
        dfb $A4,$C1             ; ldy $C1  (restore Y)
        dfb $60                 ; rts

*==============================================================
*  EXECUTE block
*==============================================================
_Exe
        dfb 3
        dfb 1
        dw  _ExeCNTL
        dfb Run

_ExeCNTL
        dfb $06,$00
_ACC2   dfb $00
_X_REG  dfb $00                 ; ← _CurLO written here before every call
_Y_REG  dfb $00                 ; ← _CurHI written here before every call
_P2     dfb $00
_PCLO   dfb $05
_PCHI   dfb $05
