*
*  UWPCHK.s — Write-Protect check for UniDisk 3.5
*
*  TN#2 documents a firmware bug: STATUS statcode=0 does not return
*  the write-protect bit correctly. Workaround: attempt a WRITE
*  and check for error $2B (write-protected).
*
*  Safety: first READ the block, then WRITE the same content back.
*  If the disk is NOT protected, the data stays unchanged.
*  If it is protected, WRITE fails with $2B — no harm done.
*
*  BASIC usage:
*    BLOAD /UNIDEMO/SPKERN,A$6000
*    CALL 24576 : CALL 24588          (SP_INIT + SP_SCAN)
*    POKE 246,8                        (block number for the test)
*    BLOAD /UNIDEMO/RW/UWPCHK,A$8000
*    CALL 32768
*    IF PEEK(34816) = 1 THEN PRINT "WRITE-PROTECTED"
*    IF PEEK(34816) = 0 THEN PRINT "WRITABLE"
*    IF PEEK(34816) = 255 THEN PRINT "ERROR"
*
*  Results:
*    RES+0 ($8800) = 0: writable, 1: write-protected, $FF: other error
*    RES+1 ($8801) = SmartPort error code (if any)
*
*  Build:  merlin32 UWPCHK.s
*
*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api
        PUT ../smartport
        USE ../display
        USE ../includes/rwchannel

        org $8000

*--- Patch unit
        lda SP_UNIT
        sta _ReadPB+1
        sta _WritePB+1

*--- Clear results
        lda #0
        sta RES
        sta RES+1

*--- Get block number from ZP
        lda TEST_BLK
        sta _ReadBlk
        sta _WriteBlk

*=== Step 1: READ block to buffer ===
        jsr SP_DISPATCH
        dfb ReadCmd
        dw  _ReadPB
        bcc :readOk

*--- READ failed — can't test
        sta RES+1               ; error code
        lda #$FF
        sta RES                 ; $FF = error
        jmp :report

:readOk

*=== Step 2: WRITE same data back ===
*  If protected, it fails with $2B. If not protected, the data is unchanged.
        jsr SP_DISPATCH
        dfb WriteCmd
        dw  _WritePB
        bcc :writable

*--- WRITE failed — check error code
        sta RES+1               ; save error code
        cmp #$2B                ; $2B = write-protected
        beq :protected
*--- Other error
        lda #$FF
        sta RES
        jmp :report

:protected
        lda #1
        sta RES                 ; 1 = write-protected
        jmp :report

:writable
        lda #0
        sta RES                 ; 0 = writable

*=== Report to screen ===
:report
        jsr CROut
        lda #$D5                ; 'U'
        jsr COut
        lda #$AE                ; '.'
        jsr COut
        lda SP_UNIT
        ora #$B0
        jsr COut
        lda #$BA                ; ':'
        jsr COut
        lda #$A0
        jsr COut

        lda RES
        cmp #1
        beq :pWP
        cmp #$FF
        beq :pErr

*--- Writable
        ldy #0
:wL     lda _MsgOK,y
        beq :wD
        ora #$80
        jsr COut
        iny
        bne :wL
:wD     jsr CROut
        rts

*--- Write-protected
:pWP    ldy #0
:wpL    lda _MsgWP,y
        beq :wpD
        ora #$80
        jsr COut
        iny
        bne :wpL
:wpD    jsr CROut
        rts

*--- Error
:pErr   ldy #0
:eL     lda _MsgERR,y
        beq :eD
        ora #$80
        jsr COut
        iny
        bne :eL
:eD     lda RES+1
        jsr PRbyte
        jsr CROut
        rts

*==============================================================
*  Param blocks
*==============================================================

*--- READ param block
_ReadPB
        dfb 3
        dfb 1                   ; unit (patched)
        dw  WR_BUF              ; read INTO WR_BUF (so WRITE sends it back)
_ReadBlk
        dfb $08,$01,$00         ; block (lo, mid, hi)

*--- WRITE param block (same buffer, same block)
_WritePB
        dfb 3
        dfb 1                   ; unit (patched)
        dw  WR_BUF              ; write FROM WR_BUF (data just read)
_WriteBlk
        dfb $08,$01,$00         ; block (lo, mid, hi)

*--- Strings
_MsgOK
        asc "WRITABLE"
        dfb 0
_MsgWP
        asc "WRITE-PROTECTED"
        dfb 0
_MsgERR
        asc "ERROR $"
        dfb 0
