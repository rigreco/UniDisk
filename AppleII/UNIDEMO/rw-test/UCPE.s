*
*  UCPE.s — Copy Protection Engineering demo
*
*  Proof-of-concept CPE techniques for UniDisk 3.5:
*    Technique A: Write-Block Hook (silent write protection)
*    Technique B: Mark Table Modification (custom data marks)
*    Technique C: Format CPE + Verify (signature sector)
*
*  Host module at $8000, called from BASIC:
*    POKE 250,mode : CALL 32768
*
*  Modes:
*    0 = Download payload + activate write protection (hook $0078)
*    1 = Deactivate write protection (restore $0078)
*    2 = Activate custom data marks (modify $008E-$0090)
*    3 = Restore default data marks
*    4 = Read write-protection status -> RES[0]
*    5 = Read mark-table status -> RES[0]
*    6 = SmartPort WRITE WR_BUF -> TEST_BLK
*    7 = SmartPort READ TEST_BLK -> RD_BUF
*    8 = FORMAT CPE: PatchMarks + WRITE signature + RestoreMarks
*    9 = VERIFY CPE: PatchMarks + READ signature + RestoreMarks
*        -> RES[0]=$01 if signature valid, $00 if invalid
*        -> RES[3]=$01 if read error (sector unreadable = no CPE)
*
*  Signature block: N1_HI ($FB / POKE 251) = block number for CPE
*  Signature pattern: $CP $E1 $19 $85 ("CPE 1985" — UniDisk year)
*
*  Results (BASIC PEEK):
*    PEEK(9216) = RES[0] = status / signature valid flag
*    PEEK(9217) = RES[1] = error code (modes 6,7)
*    PEEK(9218) = RES[2] = error flag (1=error)
*    PEEK(9219) = RES[3] = read error flag (mode 9)
*
*  Payload: 105 bytes at $0505-$056D in UniDisk RAM
*    $0505: Peek         11B  (STX/STY $C0/$C1, LDA ($C0),Y)
*    $0510: PatchWP      30B  (save $0078-$007A, hook -> WriteBlock)
*    $052E: RestoreWP    13B  (restore $0078-$007A from $D0-$D2)
*    $053B: WriteBlock    1B  (RTS — silent no-write)
*    $053C: PatchMarks   29B  (save $008E-$0090, install custom marks)
*    $0559: RestoreMarks 15B  (restore $008E-$0090 from $D3-$D5)
*    $0568: ReadWPStat    3B  (LDA $C0 / RTS)
*    $056B: ReadMrkStat   3B  (LDA $C1 / RTS)
*
*  CPE theory (from Apple Firmware Reference):
*    Write-Block: hook WriteData ($0078) to RTS. Firmware at $E945
*    does CLC/RTS unconditionally, so SmartPort WRITE "succeeds"
*    but nothing is written to disk. Disk is silently read-only.
*
*    Mark Table: data marks at $008E control how ReadData/WriteData
*    find sectors. With custom marks, sectors written with default
*    marks become unreadable, and vice versa. A disk formatted with
*    custom marks can only be read by a loader that knows the marks.
*
*    Format CPE: writes a signature sector using custom marks.
*    Standard copiers cannot read this sector (wrong marks).
*    The application verifies the signature at startup to detect copies.
*
*  Build:  merlin32 UCPE.s
*
*  Copyright (C) 2014,2025,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api
        PUT ../smartport
        PUT ../input

TEST_BLK    equ $F6
WR_BUF      equ $8400
RD_BUF      equ $8600
RES         equ $8800

*--- CPE Signature pattern: $CE $E1 $19 $85
SIG_0       equ $CE         ; "C" + high bit
SIG_1       equ $E1         ; "P" + high bit... actually just a magic
SIG_2       equ $19         ; 19
SIG_3       equ $85         ; 85 -> "1985"

        org $8000

*--- Save ZP
        lda $0A
        sta _ZPsv
        lda $0B
        sta _ZPsv+1

*--- Patch unit into all parameter blocks
        lda SP_UNIT
        sta _SetAddrPB+1
        sta _DownPB+1
        sta _ExePB+1
        sta _WritePB+1
        sta _ReadPB+1

*--- Clear results
        ldx #4
        lda #0
:clr    sta RES,x
        dex
        bpl :clr

*--- All payload routines at $05xx
        lda #$05
        sta _Exe_PCHI

*--- Dispatch on mode (N1_LO = $FA)
        lda N1_LO
        beq _mode0
        cmp #1
        beq _mode1
        cmp #2
        beq _mode2
        cmp #3
        beq _mode3
        cmp #4
        beq _mode4
        cmp #5
        beq _mode5
        cmp #6
        beq _jm6
        cmp #7
        beq _jm7
        cmp #8
        beq _jm8
        cmp #9
        beq _jm9
        jmp _done

_jm6    jmp _mode6
_jm7    jmp _mode7
_jm8    jmp _mode8
_jm9    jmp _mode9

*==============================================================
* Mode 0: Download payload + activate write protection
*==============================================================
_mode0
*--- SetAddr $0505
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _SetAddrPB

*--- Download 105 bytes
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DownPB

*--- Execute PatchWP ($0510)
        lda #$10
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Verify: read WP status
        jsr _readWP
        jmp _done

*==============================================================
* Mode 1: Deactivate write protection
*==============================================================
_mode1
        lda #$2E
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        jsr _readWP
        jmp _done

*==============================================================
* Mode 2: Activate custom data marks
*==============================================================
_mode2
        lda #$3C
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        jsr _readMrk
        jmp _done

*==============================================================
* Mode 3: Restore default data marks
*==============================================================
_mode3
        lda #$59
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        jsr _readMrk
        jmp _done

*==============================================================
* Mode 4: Read write-protection status
*==============================================================
_mode4
        jsr _readWP
        jmp _done

*==============================================================
* Mode 5: Read mark-table status
*==============================================================
_mode5
        jsr _readMrk
        jmp _done

*==============================================================
* Mode 6: SmartPort WRITE WR_BUF to TEST_BLK
*==============================================================
_mode6
        lda TEST_BLK
        sta _WriteBlk
        jsr SP_DISPATCH
        dfb WriteCmd
        dw  _WritePB
        bcc :wOk
        sta RES+1
        lda #1
        sta RES+2
:wOk    jmp _done

*==============================================================
* Mode 7: SmartPort READ TEST_BLK to RD_BUF
*==============================================================
_mode7
        lda TEST_BLK
        sta _ReadBlk
        jsr SP_DISPATCH
        dfb ReadCmd
        dw  _ReadPB
        bcc :rOk
        sta RES+1
        lda #1
        sta RES+2
:rOk    jmp _done

*==============================================================
* Mode 8: FORMAT CPE — write signature with custom marks
*   1. PatchMarks (custom marks active)
*   2. Fill WR_BUF with signature pattern
*   3. SmartPort WRITE to SIG block (written with custom marks!)
*   4. RestoreMarks (back to normal)
*
*   After this, the SIG block on disk has custom data marks
*   ($D7,$AB,$BE) — unreadable by standard firmware.
*
*   SIG block number from N1_HI ($FB / POKE 251)
*==============================================================
_mode8
*--- PatchMarks
        lda #$3C
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Fill WR_BUF: signature in first 4 bytes, rest $00
        ldy #0
        tya
:clrW   sta WR_BUF,y
        sta WR_BUF+$100,y
        iny
        bne :clrW
        lda #SIG_0
        sta WR_BUF
        lda #SIG_1
        sta WR_BUF+1
        lda #SIG_2
        sta WR_BUF+2
        lda #SIG_3
        sta WR_BUF+3

*--- WRITE to SIG block (custom marks active!)
        lda N1_HI          ; SIG block number
        sta _WriteBlk
        jsr SP_DISPATCH
        dfb WriteCmd
        dw  _WritePB
        bcc :fOk
        sta RES+1
        lda #1
        sta RES+2
:fOk
*--- RestoreMarks
        lda #$59
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Report success via mark status (should be 0 = restored)
        jsr _readMrk
        jmp _done

*==============================================================
* Mode 9: VERIFY CPE — read signature with custom marks
*   1. PatchMarks (custom marks active)
*   2. SmartPort READ SIG block
*   3. RestoreMarks
*   4. Compare first 4 bytes with expected signature
*
*   Results:
*     RES[0] = $01 if signature matches (original disk)
*     RES[0] = $00 if signature wrong (copy or not formatted)
*     RES[3] = $01 if read error (sector has default marks = not CPE)
*
*   SIG block number from N1_HI ($FB / POKE 251)
*==============================================================
_mode9
*--- PatchMarks
        lda #$3C
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- READ SIG block (custom marks active!)
        lda N1_HI          ; SIG block number
        sta _ReadBlk
        jsr SP_DISPATCH
        dfb ReadCmd
        dw  _ReadPB
        bcc :vRead
*--- Read error: sector has default marks, not CPE
        lda #1
        sta RES+3           ; read error flag
        jmp :vRestore

:vRead
*--- Compare signature
        lda RD_BUF
        cmp #SIG_0
        bne :vFail
        lda RD_BUF+1
        cmp #SIG_1
        bne :vFail
        lda RD_BUF+2
        cmp #SIG_2
        bne :vFail
        lda RD_BUF+3
        cmp #SIG_3
        bne :vFail
*--- Signature valid!
        lda #1
        sta RES             ; RES[0] = $01 = valid
        jmp :vRestore

:vFail
*--- Signature mismatch
        lda #0
        sta RES             ; RES[0] = $00 = invalid

:vRestore
*--- RestoreMarks
        lda #$59
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        jmp _done

*==============================================================
* Helper: Execute ReadWPStat + SP_READREG -> RES[0]
*==============================================================
_readWP
        lda #$68
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        jsr SP_READREG
        lda SP_ACC
        sta RES
        rts

*==============================================================
* Helper: Execute ReadMrkStat + SP_READREG -> RES[0]
*==============================================================
_readMrk
        lda #$6B
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        jsr SP_READREG
        lda SP_ACC
        sta RES
        rts

*==============================================================
* Exit
*==============================================================
_done
        lda #$FF
        sta OP_CODE
        lda _ZPsv
        sta $0A
        lda _ZPsv+1
        sta $0B
        rts

*==============================================================
_ZPsv   ds 2,0

*=== SetAddr $0505 ===
_SetAddrPB
        dfb 3,1
        dw  _SetAddrD
        dfb SetDWLoad
_SetAddrD
        dfb $02,$00,$05,$05

*=== Download 105 bytes ===
_DownPB
        dfb 3,1
        dw  _DloadD
        dfb DWLoad
_DloadD
        dfb 105,0

*--------------------------------------------------------------
* PAYLOAD: 105 bytes ($0505-$056D) downloaded to UniDisk RAM
*--------------------------------------------------------------

*--------------------------------------------------------------
* $0505: Peek (11 bytes) $0505-$050F
*--------------------------------------------------------------
        dfb $86,$C0         ; STX $C0
        dfb $84,$C1         ; STY $C1
        dfb $A0,$00         ; LDY #0
        dfb $B1,$C0         ; LDA ($C0),Y
        dfb $A4,$C1         ; LDY $C1
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0510: PatchWP (30 bytes) $0510-$052D
*   Saves $0078-$007A to $D0-$D2
*   Patches $0078 -> JMP $053B (WriteBlock)
*   Sets marker $C0 = $01 (write protection active)
*--------------------------------------------------------------
        dfb $A2,$02         ; LDX #$02
        dfb $BD,$78,$00     ; :sv LDA $0078,X
        dfb $95,$D0         ; STA $D0,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL :sv (-8 -> $0512)
        dfb $A9,$4C         ; LDA #$4C  (JMP opcode)
        dfb $8D,$78,$00     ; STA $0078
        dfb $A9,$3B         ; LDA #$3B  (WriteBlock lo)
        dfb $8D,$79,$00     ; STA $0079
        dfb $A9,$05         ; LDA #$05  (WriteBlock hi)
        dfb $8D,$7A,$00     ; STA $007A
        dfb $A9,$01         ; LDA #$01
        dfb $85,$C0         ; STA $C0
        dfb $60             ; RTS

*--------------------------------------------------------------
* $052E: RestoreWP (13 bytes) $052E-$053A
*   Restores $0078-$007A from $D0-$D2
*   Clears marker $C0
*--------------------------------------------------------------
        dfb $A2,$02         ; LDX #$02
        dfb $B5,$D0         ; :rs LDA $D0,X
        dfb $9D,$78,$00     ; STA $0078,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL :rs (-8 -> $0530)
        dfb $64,$C0         ; STZ $C0
        dfb $60             ; RTS

*--------------------------------------------------------------
* $053B: WriteBlock (1 byte)
*   Silent no-write: just RTS. Called via JMP $0078 when
*   write protection is active. Firmware at $E945 does
*   CLC/RTS unconditionally, so SmartPort reports success.
*--------------------------------------------------------------
        dfb $60             ; RTS

*--------------------------------------------------------------
* $053C: PatchMarks (29 bytes) $053C-$0558
*   Saves default data marks $008E-$0090 to $D3-$D5
*   Installs custom data marks: $BE, $AB, $D7
*   (default: $AD, $AA, $D5 — reversed from disk order)
*   Sets marker $C1 = $01
*
*   With custom marks active, ReadData looks for $D7,$AB,$BE
*   on disk but finds $D5,$AA,$AD -> timeout -> read error.
*   WriteData writes $D7,$AB,$BE as data marks instead of
*   $D5,$AA,$AD -> sector unreadable by standard firmware.
*--------------------------------------------------------------
        dfb $A5,$8E         ; LDA $8E   (default $AD)
        dfb $85,$D3         ; STA $D3
        dfb $A5,$8F         ; LDA $8F   (default $AA)
        dfb $85,$D4         ; STA $D4
        dfb $A5,$90         ; LDA $90   (default $D5)
        dfb $85,$D5         ; STA $D5
        dfb $A9,$BE         ; LDA #$BE  (custom mark 1)
        dfb $85,$8E         ; STA $8E
        dfb $A9,$AB         ; LDA #$AB  (custom mark 2)
        dfb $85,$8F         ; STA $8F
        dfb $A9,$D7         ; LDA #$D7  (custom mark 3)
        dfb $85,$90         ; STA $90
        dfb $A9,$01         ; LDA #$01
        dfb $85,$C1         ; STA $C1
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0559: RestoreMarks (15 bytes) $0559-$0567
*   Restores default data marks from $D3-$D5
*   Clears marker $C1
*--------------------------------------------------------------
        dfb $A5,$D3         ; LDA $D3
        dfb $85,$8E         ; STA $8E
        dfb $A5,$D4         ; LDA $D4
        dfb $85,$8F         ; STA $8F
        dfb $A5,$D5         ; LDA $D5
        dfb $85,$90         ; STA $90
        dfb $64,$C1         ; STZ $C1
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0568: ReadWPStat (3 bytes) $0568-$056A
*   Returns write-protection status in A
*   $01 = write protection active, $00 = off
*--------------------------------------------------------------
        dfb $A5,$C0         ; LDA $C0
        dfb $60             ; RTS

*--------------------------------------------------------------
* $056B: ReadMrkStat (3 bytes) $056B-$056D
*   Returns mark-table status in A
*   $01 = custom marks active, $00 = default
*--------------------------------------------------------------
        dfb $A5,$C1         ; LDA $C1
        dfb $60             ; RTS

*=== WRITE param block ===
_WritePB
        dfb 3,1
        dw  WR_BUF
_WriteBlk
        dfb $08,$01,$00

*=== READ param block ===
_ReadPB
        dfb 3,1
        dw  RD_BUF
_ReadBlk
        dfb $08,$01,$00

*=== Execute param block ===
_ExePB
        dfb 3,1
        dw  _ExeD
        dfb Run
_ExeD
        dfb $06,$00
        dfb $00             ; A
        dfb $00             ; X
        dfb $00             ; Y
        dfb $00             ; P
_Exe_PCLO dfb $05           ; PC lo
_Exe_PCHI dfb $05           ; PC hi
