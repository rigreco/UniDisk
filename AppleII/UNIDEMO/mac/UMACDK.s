*
*  UMACDK.s — Mac Disk Tool for UniDisk 3.5
*
*  Accesses 400K/800K Macintosh disks from the Apple IIc using
*  SmartPort Character READ/WRITE commands and firmware patches
*  as documented in Apple TN#4.
*
*  No payload is downloaded into the UniDisk — only SmartPort commands.
*
*  BASIC usage:
*    BLOAD /UNIDEMO/SPKERN,A$6000
*    CALL 24576 : CALL 24588           (SP_INIT + SP_SCAN)
*    BLOAD /UNIDEMO/MAC/UMACDK,A$8000
*    POKE 250, CMD : CALL 32768
*
*  Commands (POKE 250,CMD):
*    0 = MACMODE    Patch interleave 2:1 + single-sided (400K Mac)
*    1 = MACMODE800 Patch interleave 2:1 + double-sided (800K Mac)
*    2 = UNIMODE   Restore interleave 4:1 + double-sided (UniDisk)
*    3 = CHARREAD  Read Mac block → RD_BUF (524 bytes)
*                  POKE 251,blkLO : POKE 252,blkMID
*    4 = CHARWRITE Write Mac block from WR_BUF (524 bytes)
*                  POKE 251,blkLO : POKE 252,blkMID
*    5 = FORMAT    Format disk in current mode (Mac or UniDisk)
*    6 = INFO      Read MDB (block 2) → RD_BUF, parse volume info
*    7 = CHKREAD   CharREAD + accumulate a 16-bit checksum in $8830/$8831
*                  Clear $8830/$8831 before the loop, read at the end
*
*  Buffer layout:
*    WR_BUF ($8400) = data to write (524B for CharWrite)
*    RD_BUF ($8600) = data read (524B for CharRead -> $8600..$880B)
*    URES   ($880C) = results (NOT $8800: it would fall on data byte 500
*                     of RD_BUF and be overwritten by every CharRead):
*      +0 = status (0=ok, 1=error)
*      +1 = SmartPort error code
*      +2 = volume name length (after INFO)
*      +3..+29 = volume name (after INFO, 27 chars max)
*
*  Build:  merlin32 UMACDK.s
*
*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api
        PUT ../smartport
        USE ../display
        USE ../includes/rwchannel

CMD     equ $FA                 ; POKE 250 = command
BLKLO   equ $FB                 ; POKE 251 = block number lo
BLKMID  equ $FC                 ; POKE 252 = block number mid

*  READ-SAFE results area: beyond the 524B of RD_BUF ($8600..$880B).
*  RES from rwchannel.s ($8800) falls on data byte 500 of RD_BUF -> every
*  CharRead overwrites it. URES sits after the buffer, before CHK ($8830).
URES    equ $880C               ; BASIC: PEEK 34828 = status, 34829 = err SP

        org $8000

*=== Entry: dispatch on CMD ===
        lda SP_UNIT
        sta _MacUnit            ; save the current unit for all the PBs

*--- Clear results
        lda #0
        sta URES
        sta URES+1

*--- Dispatch via jump table
        lda CMD
        asl                     ; ×2 for the word index
        tax
        cpx #_JTEnd-_JumpTbl
        bcs :badCmd
        lda _JumpTbl+1,x
        pha
        lda _JumpTbl,x
        pha
        rts                     ; jump via the RTS trick

:badCmd
        lda #$FF
        sta URES
        rts

*--- Jump table (address-1 for the RTS trick)
_JumpTbl
        dw _DoMacMode-1         ; CMD 0
        dw _DoMac800-1          ; CMD 1
        dw _DoUniMode-1         ; CMD 2
        dw _DoCharRead-1        ; CMD 3
        dw _DoCharWrite-1       ; CMD 4
        dw _DoFormat-1           ; CMD 5
        dw _DoInfo-1             ; CMD 6
        dw _DoChkRead-1         ; CMD 7
_JTEnd

*==============================================================
*  CMD 0: MACMODE — Patch for a 400K Mac disk (single-sided)
*  Interleave = $02, DoubleSided = $00
*==============================================================
_DoMacMode
        lda #$02                ; Mac interleave
        sta _InterleaveByte
        lda #$00                ; single-sided
        sta _DSidedByte
        jmp _PatchFirmware

*==============================================================
*  CMD 1: MACMODE800 — Patch for an 800K Mac disk (double-sided)
*  Interleave = $02, DoubleSided = $80
*==============================================================
_DoMac800
        lda #$02
        sta _InterleaveByte
        lda #$80                ; double-sided
        sta _DSidedByte
        jmp _PatchFirmware

*==============================================================
*  CMD 2: UNIMODE — Restore the default UniDisk settings
*  Interleave = $04, DoubleSided = $80
*==============================================================
_DoUniMode
        lda #$04                ; UniDisk interleave
        sta _InterleaveByte
        lda #$80                ; double-sided (default UniDisk)
        sta _DSidedByte
        jmp _PatchFirmware

*==============================================================
*  CMD 3: CHARREAD — Character READ of a Mac block (524 bytes)
*==============================================================
_DoCharRead
        lda BLKLO
        sta _CRBlk
        lda BLKMID
        sta _CRBlk+1
        lda _MacUnit
        sta _CRPB+1

        jsr SP_DISPATCH
        dfb CharReadCmd
        dw  _CRPB
        bcc :crok
        sta URES+1
        lda #1
        sta URES
:crok   rts

*==============================================================
*  CMD 7: CHKREAD — CharREAD + 16-bit checksum accumulation
*  Accumulates 512 data bytes (skips 12 tag bytes) in CHK_LO/CHK_HI ($8830/$8831)
*  BASIC: POKE 34864,0 : POKE 34865,0 before the loop
*         CS = PEEK(34864) + 256*PEEK(34865) at the end
*==============================================================
CHK_LO  equ $8830               ; checksum accumulator lo byte
CHK_HI  equ $8831               ; checksum accumulator hi byte

_DoChkRead
*--- CharREAD (identical to CMD 3)
        lda BLKLO
        sta _CRBlk
        lda BLKMID
        sta _CRBlk+1
        lda _MacUnit
        sta _CRPB+1

        jsr SP_DISPATCH
        dfb CharReadCmd
        dw  _CRPB
        bcc :ckOk
        sta URES+1
        lda #1
        sta URES
        rts

:ckOk
*--- Loop 1: 256 bytes $860C..$870B (RD_BUF+12, Y=0..255)
        ldy #0
:lp1    clc
        lda RD_BUF+12,y
        adc CHK_LO
        sta CHK_LO
        bcc :nc1
        inc CHK_HI
:nc1    iny
        bne :lp1

*--- Loop 2: 256 bytes $870C..$880B (RD_BUF+12+$100, Y=0..255)
        ldy #0
:lp2    clc
        lda RD_BUF+12+$100,y
        adc CHK_LO
        sta CHK_LO
        bcc :nc2
        inc CHK_HI
:nc2    iny
        bne :lp2

        rts

*==============================================================
*  CMD 4: CHARWRITE — Character WRITE of a Mac block (524 bytes)
*==============================================================
_DoCharWrite
        lda BLKLO
        sta _CWBlk
        lda BLKMID
        sta _CWBlk+1
        lda _MacUnit
        sta _CWPB+1

        jsr SP_DISPATCH
        dfb CharWriteCmd
        dw  _CWPB
        bcc :cwok
        sta URES+1
        lda #1
        sta URES
:cwok   rts

*==============================================================
*  CMD 5: FORMAT — formats the disk in the current mode
*==============================================================
_DoFormat
        lda _MacUnit
        sta _FmtPB+1

        jsr SP_DISPATCH
        dfb $03                 ; FORMAT command
        dw  _FmtPB
        bcc :fok
        sta URES+1
        lda #1
        sta URES
:fok    rts

*==============================================================
*  CMD 6: INFO — Reads the MDB (block 2) and parses the volume info
*  MDB layout (offset in the 524B block):
*    +$00-$01  drSigWord ($D2D7 = MFS)
*    +$02-$05  drCrDate (creation date)
*    +$06-$09  drLsMod (last modified)
*    +$0A-$0B  drAtrb (attributes)
*    +$0C-$0D  drNmFls (number of files)
*    +$24      drClpSiz (4 bytes, allocation clump size)
*    +$28-$29  drNmAlBlks (num alloc blocks)
*    +$2A-$2D  drAlBlkSiz (alloc block size, 4 bytes)
*    +$37      drVNm (volume name — Pascal string: len + chars)
*==============================================================
_DoInfo
*--- Read block 2 (MDB)
        lda #2
        sta _CRBlk
        lda #0
        sta _CRBlk+1
        lda _MacUnit
        sta _CRPB+1

        jsr SP_DISPATCH
        dfb CharReadCmd
        dw  _CRPB
        bcc :iOk
        sta URES+1
        lda #1
        sta URES
        rts

:iOk
*--- Check MFS signature at offset $00 (after 12 tag bytes)
*  The Character READ returns 524 bytes: 12 tag + 512 data
*  So the MDB data starts at RD_BUF+12
        lda RD_BUF+12           ; drSigWord hi
        cmp #$D2
        bne :notMFS
        lda RD_BUF+13           ; drSigWord lo
        cmp #$D7
        bne :notMFS
        jmp :parseMDB

:notMFS
*--- Check the HFS signature ($4244)
        lda RD_BUF+12
        cmp #$42
        bne :unknFS
        lda RD_BUF+13
        cmp #$44
        bne :unknFS

*--- HFS volume
        ldy #0
:hL     lda _MsgHFS,y
        beq :hD
        ora #$80
        jsr COut
        iny
        bne :hL
:hD     jsr CROut
*--- Copy the volume name (HFS: offset $24 + 12 tag = $30 from RD_BUF)
        jmp :copyVN

:unknFS
*--- Unknown filesystem
        ldy #0
:uL     lda _MsgUnkFS,y
        beq :uD
        ora #$80
        jsr COut
        iny
        bne :uL
:uD     jsr CROut
        lda RD_BUF+12
        jsr PRbyte
        lda RD_BUF+13
        jsr PRbyte
        jsr CROut
        rts

*--- Parse MDB (MFS)
:parseMDB
        ldy #0
:mL     lda _MsgMFS,y
        beq :mD
        ora #$80
        jsr COut
        iny
        bne :mL
:mD     jsr CROut

*--- Print the number of files (offset $0C + 12 = $18)
        ldy #0
:fL     lda _MsgFiles,y
        beq :fD
        ora #$80
        jsr COut
        iny
        bne :fL
:fD     lda RD_BUF+12+$0C      ; drNmFls hi
        jsr PRbyte
        lda RD_BUF+12+$0D      ; drNmFls lo
        jsr PRbyte
        jsr CROut

*--- Copy the volume name (offset $24 + 12 tag from RD_BUF)
:copyVN
        lda RD_BUF+12+$24      ; length byte (drVN)
        sta URES+2               ; save the length in the result
        beq :noVN
        tax
        ldy #0
:vnL    lda RD_BUF+12+$25,y    ; volume name chars
        sta URES+3,y             ; copy to the results area
        ora #$80
        jsr COut
        iny
        dex
        bne :vnL
:noVN   jsr CROut
        rts

*==============================================================
*  _PatchFirmware — patches interleave + DoubleSided via SmartPort
*  Follows the TN#4 procedure exactly
*==============================================================
_PatchFirmware
*--- Patch the unit in all the param blocks
        lda _MacUnit
        sta _SAIntPB+1
        sta _DLIntPB+1
        sta _SADsPB+1
        sta _DLDsPB+1

*--- Step 1: SetAddr $0062 (interleave)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _SAIntPB
        bcs :pErr

*--- Step 2: Download 1 byte (interleave value)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DLIntPB
        bcs :pErr

*--- Step 3: SetAddr $0063 (DoubleSided)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _SADsPB
        bcs :pErr

*--- Step 4: Download 1 byte (DoubleSided value)
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DLDsPB
        bcs :pErr

        rts                     ; success

:pErr
        sta URES+1
        lda #1
        sta URES
        rts

*==============================================================
*  Current data
*==============================================================
_MacUnit    dfb 1               ; unit (patched on entry)

*==============================================================
*  Param blocks — Patch firmware (TN#4)
*==============================================================

*--- SetAddr $0062 (interleave)
_SAIntPB
        dfb 3,1
        dw  _SAIntD
        dfb SetDWLoad
_SAIntD
        dfb $02,$00             ; 2 bytes for address
        dfb $62,$00             ; $0062

*--- Download interleave byte
_DLIntPB
        dfb 3,1
        dw  _DLIntD
        dfb DWLoad
_DLIntD
        dfb $01,$00             ; 1 byte
_InterleaveByte
        dfb $02                 ; default Mac = $02

*--- SetAddr $0063 (DoubleSided)
_SADsPB
        dfb 3,1
        dw  _SADsD
        dfb SetDWLoad
_SADsD
        dfb $02,$00
        dfb $63,$00             ; $0063

*--- Download DoubleSided byte
_DLDsPB
        dfb 3,1
        dw  _DLDsD
        dfb DWLoad
_DLDsD
        dfb $01,$00
_DSidedByte
        dfb $00                 ; default single-sided

*==============================================================
*  Param blocks — Character READ/WRITE
*==============================================================

*--- Character READ (524 bytes)
_CRPB
        dfb 4                   ; 4 parameters
        dfb 1                   ; unit (patched)
        dw  RD_BUF              ; buffer address
        dw  524                 ; byte count = $020C
_CRBlk
        dfb 0,0,0               ; block (lo, mid, hi)

*--- Character WRITE (524 bytes)
_CWPB
        dfb 4                   ; 4 parameters
        dfb 1                   ; unit (patched)
        dw  WR_BUF              ; buffer address
        dw  524                 ; byte count = $020C
_CWBlk
        dfb 0,0,0               ; block (lo, mid, hi)

*--- FORMAT
_FmtPB
        dfb 1                   ; 1 parameter
        dfb 1                   ; unit (patched)

*==============================================================
*  Strings
*==============================================================
_MsgMFS
        asc "MFS VOLUME"
        dfb 0
_MsgHFS
        asc "HFS VOLUME"
        dfb 0
_MsgUnkFS
        asc "UNKNOWN FS: $"
        dfb 0
_MsgFiles
        asc "FILES: $"
        dfb 0
