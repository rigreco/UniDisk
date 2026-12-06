*
*  UDIB.s — Device Information Block display
*
*  Shows name, type and capacity of every SmartPort device.
*  Uses STATUS statcode=3 (DIB) as per TN#1.
*
*  Does not modify SPKERN — calls SP_DISPATCH directly.
*
*  BASIC usage:
*    BLOAD /UNIDEMO/SPKERN,A$6000
*    CALL 24576 : CALL 24588        (SP_INIT + SP_SCAN)
*    BLOAD /UNIDEMO/RW/UDIB,A$8000
*    CALL 32768                      (shows the DIB of all units)
*
*  DIB response layout (25 bytes):
*    +0     Status byte (bit 7-4: general status)
*    +1,+2  Block size (lo, hi) — $0200 for 512B
*    +3..+5 Number of blocks (3 bytes, lo first)
*    +6     ID string length (0-16)
*    +7..+22 ID string (up to 16 ASCII chars)
*    +23    Device type ($01=disk)
*    +24    Device subtype ($C0=UniDisk 3.5)
*
*  Build:  merlin32 UDIB.s
*
*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api
        PUT ../smartport
        USE ../display

        org $8000

*=== Entry point ===
        jsr _PrintHdr
        lda SP_DEVCOUNT
        beq _NoDev
        lda #1
        sta _CurUnit

*--- Loop through all units
:loop
        lda _CurUnit
        cmp SP_DEVCOUNT
        beq :doIt
        bcs :done
:doIt
        jsr _ShowDIB
        inc _CurUnit
        jmp :loop
:done
        jsr CROut
        rts

*--- No devices found
_NoDev
        ldy #0
:nd     lda _MsgNoDev,y
        beq :ndEnd
        ora #$80
        jsr COut
        iny
        bne :nd
:ndEnd  jsr CROut
        rts

*==============================================================
*  _ShowDIB — STATUS DIB for unit _CurUnit, prints the result
*==============================================================
_ShowDIB
*--- Patch the unit in the param block
        lda _CurUnit
        sta _DIBPB+1

*--- Call STATUS statcode=3
        jsr SP_DISPATCH
        dfb StatusCmd
        dw  _DIBPB
        bcc :ok
*--- Error: print "ERR" and the code
        pha
        lda _CurUnit
        jsr _PrintUnit
        ldy #0
:eL     lda _MsgErr,y
        beq :eD
        ora #$80
        jsr COut
        iny
        bne :eL
:eD     pla
        jsr PRbyte
        jsr CROut
        rts

:ok
*--- Print the unit number
        lda _CurUnit
        jsr _PrintUnit

*--- Print the device name (DIB +6 = length, +7 = string)
        lda _DIBBuf+6           ; string length
        beq :noName
        tax                     ; X = counter
        ldy #0
:name   lda _DIBBuf+7,y
        ora #$80                ; force the high bit for normal output
        jsr COut
        iny
        dex
        bne :name
:noName

*--- Padding spaces up to column 20
        lda _DIBBuf+6
        clc
        adc #5                  ; "U.N: " = 5 chars
        tax
:pad    cpx #22
        bcs :noPad
        lda #$A0                ; space
        jsr COut
        inx
        bra :pad
:noPad

*--- Print the device type
        lda _DIBBuf+23          ; device type
        cmp #$01
        beq :disk
        ldy #0                  ; unknown type
        jsr _PrintStr
        jmp :blocks
:disk
*--- Print the subtype
        lda _DIBBuf+24          ; device subtype
        cmp #$C0
        beq :uni35
        cmp #$00
        beq :disk525
        pha
        ldy #0
:dtL    lda _MsgDisk,y
        beq :dtD
        ora #$80
        jsr COut
        iny
        bne :dtL
:dtD    pla
        jsr PRbyte
        jmp :blocks
:uni35
        ldy #0
:uL     lda _MsgUni35,y
        beq :uD
        ora #$80
        jsr COut
        iny
        bne :uL
:uD     jmp :blocks
:disk525
        ldy #0
:d5L    lda _MsgDisk525,y
        beq :d5D
        ora #$80
        jsr COut
        iny
        bne :d5L
:d5D

*--- Print the number of blocks
:blocks
        lda #$A0
        jsr COut
        lda _DIBBuf+4           ; blocks mid
        jsr PRbyte
        lda _DIBBuf+3           ; blocks lo
        jsr PRbyte
        ldy #0
:bL     lda _MsgBlks,y
        beq :bD
        ora #$80
        jsr COut
        iny
        bne :bL
:bD
*--- Print the status byte (bit 7-4)
        lda _DIBBuf             ; status byte
        bit #$40                ; bit 6 = write-protected?
        beq :noWP
        ldy #0
:wL     lda _MsgWP,y
        beq :wD
        ora #$80
        jsr COut
        iny
        bne :wL
:wD
:noWP
        jsr CROut
        rts

*==============================================================
*  _PrintUnit — prints "U.N: " where N = A
*==============================================================
_PrintUnit
        pha
        lda #$D5                ; 'U' high bit
        jsr COut
        lda #$AE                ; '.'
        jsr COut
        pla
        ora #$B0                ; convert 1-7 to ASCII '1'-'7'
        jsr COut
        lda #$BA                ; ':'
        jsr COut
        lda #$A0                ; space
        jsr COut
        rts

*==============================================================
*  _PrintHdr — prints the header
*==============================================================
_PrintHdr
        jsr CROut
        ldy #0
:hL     lda _MsgHdr,y
        beq :hD
        ora #$80
        jsr COut
        iny
        bne :hL
:hD     jsr CROut
        ldy #0
:sL     lda _MsgSep,y
        beq :sD
        ora #$80
        jsr COut
        iny
        bne :sL
:sD     jsr CROut
        rts

*==============================================================
*  _PrintStr — prints a generic string (Y-indexed, 0-terminated)
*==============================================================
_PrintStr
        ldy #0
:pL     lda _MsgUnk,y
        beq :pD
        ora #$80
        jsr COut
        iny
        bne :pL
:pD     rts

*==============================================================
*  Data
*==============================================================
_CurUnit    dfb 1

*--- STATUS DIB param block
_DIBPB
        dfb 3
        dfb 1                   ; unit (patched)
        dw  _DIBBuf
        dfb StatusDIB

*--- DIB response buffer (25 bytes)
_DIBBuf
        ds 25,0

*--- Strings (low ASCII, converted to high bit in the routine)
_MsgHdr
        asc "SMARTPORT DEVICE INFO"
        dfb 0
_MsgSep
        asc "====================="
        dfb 0
_MsgNoDev
        asc "NO SMARTPORT DEVICES FOUND"
        dfb 0
_MsgErr
        asc "ERR $"
        dfb 0
_MsgUni35
        asc "UNIDISK 3.5"
        dfb 0
_MsgDisk525
        asc "DISK II 5.25"
        dfb 0
_MsgDisk
        asc "DISK $"
        dfb 0
_MsgUnk
        asc "UNKNOWN"
        dfb 0
_MsgBlks
        asc " BLKS"
        dfb 0
_MsgWP
        asc " [WP]"
        dfb 0
