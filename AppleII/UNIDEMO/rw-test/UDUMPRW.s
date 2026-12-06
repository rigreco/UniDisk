*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*
*  UDUMPRW.s — UniDisk 3.5 Memory Dump via 512B RW Channel
*
*  256 bytes per READ cycle (vs 1 byte per Execute+ReadReg in the classic method).
*  Config: POKE 8192,startPage : POKE 8193,endPage
*
*  Payload layout:
*    $0505: Peek          11 bytes  $0505-$050F
*    $0510: Patch         39 bytes  $0510-$0536
*    $0537: Restore       11 bytes  $0537-$0541
*    $0542: WriteHook     12 bytes  $0542-$054D
*    $054E: ReadHook      57 bytes  $054E-$0586
*    $0587: ReadMarker     3 bytes  $0587-$0589
*    TOTAL = 133 bytes
*
*  ReadHook: reads a page from $020C, copies 256 bytes to $0200,
*            sets ($25,$26)=$0200 so the transfer starts from there.
*
        XC
        PUT ../spkern_api
        PUT ../smartport
        PUT ../input
        PUT ../display

TEST_BLK    equ $F6
WR_BUF      equ $8400
RD_BUF      equ $8600
RES         equ $8800

        org $8000

*--- Save ZP
        lda $0A
        sta _ZPsv
        lda $0B
        sta _ZPsv+1

*--- Read start/end page from WR_BUF (POKE'd by BASIC)
        lda WR_BUF
        sta _StartPg
        lda WR_BUF+1
        sta _EndPg

*--- Init RAM buffer pointer ($0A=0, $0B=$20 → Apple II $2000)
        lda #$00
        sta $0A
        lda #$20
        sta $0B

*--- Patch unit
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

*=== SETUP: SetAddr $0505 + Download 133 bytes ===
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _SetAddrPB

        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DownPB

*=== Patch both hooks ($0510) ===
        lda #$10
        sta _Exe_PCLO
        lda #$05
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*=== Banner ===
        jsr HOME
        ldx #0
:tloop  lda _Title,x
        beq :tend
        jsr COut
        inx
        bne :tloop
:tend   jsr CROut
        jsr CROut

*--- Set block number once (TEST_BLK stable through SP calls)
        lda TEST_BLK
        sta _WriteBlk
        sta _ReadBlk

*=== Page loop ===
        lda _StartPg
        sta _CurPg

PageLoop
        lda _CurPg
        cmp _EndPg
        beq :dopage
        bcc :dopage
        jmp DumpDone
:dopage

*--- Clear WR_BUF, set page number at [0]
        lda _CurPg
        sta WR_BUF
        ldy #1
        lda #0
:clrW   sta WR_BUF,y
        iny
        bne :clrW
        ldy #0
:clrW2  sta WR_BUF+$100,y
        iny
        bne :clrW2

*--- WRITE block
        jsr SP_DISPATCH
        dfb WriteCmd
        dw  _WritePB
        bcc :wOk
        jmp IoErr
:wOk

*--- READ block
        jsr SP_DISPATCH
        dfb ReadCmd
        dw  _ReadPB
        bcc :rOk
        jmp IoErr
:rOk

*--- Copy RD_BUF → Apple II RAM ($0A/$0B, points to $2000+)
        ldy #0
:cpyloop
        lda RD_BUF,y
        sta ($0A),y
        iny
        bne :cpyloop
        inc $0B

*--- Display 256 bytes from RD_BUF as hex+ASCII (8 bytes/row)
        lda #0
        sta _CurOff

ByteLoop
*--- Address at start of each 8-byte row
        lda _CurOff
        and #$07
        bne :noadr
        lda _CurPg
        jsr PRbyte
        lda _CurOff
        jsr PRbyte
        lda #':'
        ora #$80
        jsr COut
        lda #' '
        ora #$80
        jsr COut
:noadr

*--- Print hex byte + space
        ldy _CurOff
        lda RD_BUF,y
        pha             ; save for ASCII
        jsr PRbyte
        lda #' '
        ora #$80
        jsr COut

*--- Cache byte for ASCII display
        lda _CurOff
        and #$07
        tax
        pla
        sta _LineBuf,x

*--- After 8th byte: print ASCII + CR
        lda _CurOff
        and #$07
        cmp #$07
        bne :noascii
        lda #' '
        ora #$80
        jsr COut
        ldx #0
:ascloop
        lda _LineBuf,x
        and #$7F
        cmp #$20
        bcc :dot
        cmp #$7F
        bcs :dot
        ora #$80
        jsr COut
        bra :ascdone
:dot    lda #'.'
        ora #$80
        jsr COut
:ascdone
        inx
        cpx #8
        bne :ascloop
        jsr CROut
:noascii

*--- Next byte
        inc _CurOff
        bne ByteLoop

*--- Page complete: wait for a key if not the last one
        lda _CurPg
        cmp _EndPg
        beq :nopause
        ldx #0
:pmloop lda _PauseMsg,x
        beq :pmend
        jsr COut
        inx
        bne :pmloop
:pmend  jsr KEYIN
        jsr HOME
:nopause

*--- Next page
        inc _CurPg
        beq DumpDone
        jmp PageLoop

*==============================================================
DumpDone
*--- Restore hooks ($0537)
        lda #$37
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- ReadMarker ($0587)
        lda #$87
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        jsr SP_READREG
        lda SP_ACC
        sta RES+0

*--- Done
        jsr CROut
        ldx #0
:dl     lda _DoneMsg,x
        beq :de
        jsr COut
        inx
        bne :dl
:de     jsr CROut
        bra _ZPrestore

IoErr
*--- Restore hooks before returning on error
        lda #$37
        sta _Exe_PCLO
        lda #$05
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

        ldx #0
:rl     lda _ErrMsg,x
        beq :re
        jsr COut
        inx
        bne :rl
:re     jsr CROut

_ZPrestore
        lda _ZPsv
        sta $0A
        lda _ZPsv+1
        sta $0B
        rts

*==============================================================
*  Data
*==============================================================
_ZPsv       ds 2,0
_StartPg    ds 1,0
_EndPg      ds 1,0
_CurPg      ds 1,0
_CurOff     ds 1,0
_LineBuf    ds 8,0

_Title
        asc 'UNIDISK MEM DUMP RW V1.0'
        dfb $8D
        asc '256 BYTES/CYCLE VIA 512B CHANNEL'
        dfb 0
_PauseMsg
        dfb $8D
        asc 'PRESS ANY KEY...'
        dfb 0
_DoneMsg
        asc 'DUMP COMPLETE.'
        dfb 0
_ErrMsg
        asc 'I/O ERROR - STOP.'
        dfb 0

*=== SetAddr $0505 ===
_SetAddrPB
        dfb 3,1
        dw  _SetAddrD
        dfb SetDWLoad
_SetAddrD
        dfb $02,$00,$05,$05

*=== Download 133 bytes ===
_DownPB
        dfb 3,1
        dw  _DloadD
        dfb DWLoad
_DloadD
        dfb 133,0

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
* $0510: Patch (39 bytes) $0510-$0536
*--------------------------------------------------------------
        dfb $A2,$05         ; LDX #$05
        dfb $BD,$75,$00     ; :sv LDA $0075,X
        dfb $95,$D0         ; STA $D0,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL :sv
        dfb $A9,$4C         ; LDA #$4C
        dfb $8D,$75,$00     ; STA $0075
        dfb $8D,$78,$00     ; STA $0078
        dfb $A9,$05         ; LDA #$05
        dfb $8D,$77,$00     ; STA $0077
        dfb $8D,$7A,$00     ; STA $007A
        dfb $A9,$4E         ; LDA #$4E       (ReadHook lo = $054E)
        dfb $8D,$76,$00     ; STA $0076
        dfb $A9,$42         ; LDA #$42       (WriteHook lo = $0542)
        dfb $8D,$79,$00     ; STA $0079
        dfb $64,$C1         ; STZ $C1
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0537: Restore (11 bytes) $0537-$0541
*--------------------------------------------------------------
        dfb $A2,$05         ; LDX #$05
        dfb $B5,$D0         ; :rs LDA $D0,X
        dfb $9D,$75,$00     ; STA $0075,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL :rs
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0542: WriteHook (12 bytes) $0542-$054D
*--------------------------------------------------------------
        dfb $20,$03,$EF     ; JSR $EF03      write to disk
        dfb $A9,$01         ; LDA #$01
        dfb $85,$C1         ; STA $C1        flag for READ
        dfb $A9,$FF         ; LDA #$FF
        dfb $85,$C0         ; STA $C0        marker
        dfb $60             ; RTS

*--------------------------------------------------------------
* $054E: ReadHook (57 bytes) $054E-$0586
*   Copy 256 bytes from the page ($020C) to $0200
*   Set ($25,$26)=$0200 so the transfer starts from the beginning
*--------------------------------------------------------------
        dfb $A5,$C1         ; LDA $C1
        dfb $C9,$01         ; CMP #$01
        dfb $D0,$30         ; BNE normal ($0584)
* --- Process mode ---
        dfb $20,$03,$E2     ; JSR $E203      ReadData
        dfb $B0,$2A         ; BCS done ($0583)
        dfb $20,$CF,$F0     ; JSR $F0CF      de-nibblize -> $0200
* --- Get page from $020C, copy 256 bytes to $0200 ---
        dfb $AD,$0C,$02     ; LDA $020C      page number
        dfb $85,$C3         ; STA $C3        source hi
        dfb $A9,$00         ; LDA #$00
        dfb $85,$C2         ; STA $C2        source lo = 0
        dfb $A0,$00         ; LDY #$00
        dfb $B1,$C2         ; :loop LDA ($C2),Y
        dfb $99,$00,$02     ; STA $0200,Y
        dfb $C8             ; INY
        dfb $D0,$F8         ; BNE :loop
* --- Setup vars: ($25,$26)=$0200 ---
        dfb $64,$25         ; STZ $25        $25 = $00
        dfb $A9,$02         ; LDA #$02
        dfb $85,$26         ; STA $26        $26 = $02
        dfb $85,$40         ; STA $40        $40 = $02
        dfb $64,$3F         ; STZ $3F        $3F = $00
        dfb $64,$C1         ; STZ $C1        clear flag
* --- Return stack hack -> $E932 ---
        dfb $68             ; PLA
        dfb $68             ; PLA
        dfb $A9,$E9         ; LDA #$E9
        dfb $48             ; PHA
        dfb $A9,$31         ; LDA #$31
        dfb $48             ; PHA
* done:
        dfb $60             ; RTS
* normal:
        dfb $4C,$03,$E2     ; JMP $E203

*--------------------------------------------------------------
* $0587: ReadMarker (3 bytes) $0587-$0589
*--------------------------------------------------------------
        dfb $A5,$C0         ; LDA $C0
        dfb $60             ; RTS

*=== WRITE ===
_WritePB
        dfb 3,1
        dw  WR_BUF
_WriteBlk
        dfb $08,$01,$00

*=== READ ===
_ReadPB
        dfb 3,1
        dw  RD_BUF
_ReadBlk
        dfb $08,$01,$00

*=== Execute ===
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
