*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*
*  UADD2.s — 2-byte (16-bit) sum via the bidirectional 512B channel
*
*  BASIC POKE A_LO,A_HI,B_LO,B_HI a WR_BUF ($2000-$2003)
*  UniDisk 65C02 computes A+B (16-bit with carry)
*  The Apple II reads the result via READ: RD_BUF $2200=SUM_LO, $2201=SUM_HI, $2202=CARRY
*
*  Payload layout:
*    $0505: Peek          11 bytes  $0505-$050F
*    $0510: Patch         39 bytes  $0510-$0536
*    $0537: Restore       11 bytes  $0537-$0541
*    $0542: WriteHook     12 bytes  $0542-$054D
*    $054E: ReadHook      66 bytes  $054E-$058F
*    $0590: ReadMarker     3 bytes  $0590-$0592
*    TOTAL = 142 bytes
*
        XC
        PUT ../spkern_api
        PUT ../smartport
        PUT ../input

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

*--- Check if payload already downloaded for this unit
        lda SP_UNIT
        cmp _InitUnit
        bne :needDL
        lda _InitFlag
        bne :skipDL
:needDL
*=== SETUP: SetAddr $0505 + Download 142 bytes ===
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _SetAddrPB

        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DownPB

        lda SP_UNIT
        sta _InitUnit
        lda #1
        sta _InitFlag
:skipDL
*=== Patch both hooks ($0510) ===
        lda #$10
        sta _Exe_PCLO
        lda #$05
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*=== Clear WR_BUF except bytes 0-3 (set by BASIC via POKE) ===
        ldy #4
        lda #0
:clrB   sta WR_BUF,y
        iny
        bne :clrB
        ldy #0
:clrB2  sta WR_BUF+$100,y
        iny
        bne :clrB2

*=== WRITE block (sends operands) ===
        lda TEST_BLK
        sta _WriteBlk
        sta _ReadBlk
        jsr SP_DISPATCH
        dfb WriteCmd
        dw  _WritePB
        bcc :wOk
        sta RES+1
        lda #1
        sta RES+2
:wOk

*=== READ same block (gets result) ===
        jsr SP_DISPATCH
        dfb ReadCmd
        dw  _ReadPB
        bcc :rOk
        sta RES+3
        lda #1
        sta RES+4
:rOk

*=== ReadMarker via $0590 ===
        lda #$90
        sta _Exe_PCLO
        lda #$05
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        jsr SP_READREG
        lda SP_ACC
        sta RES+0

*=== Restore ($0537) ===
        lda #$37
        sta _Exe_PCLO
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

        lda #$FF
        sta OP_CODE
        lda _ZPsv
        sta $0A
        lda _ZPsv+1
        sta $0B
        rts

*==============================================================
_ZPsv   ds 2,0
_InitFlag dfb 0            ; 0=needs download, 1=already done
_InitUnit dfb 0            ; unit for which payload was downloaded

*=== SetAddr $0505 ===
_SetAddrPB
        dfb 3,1
        dw  _SetAddrD
        dfb SetDWLoad
_SetAddrD
        dfb $02,$00,$05,$05

*=== Download 142 bytes ===
_DownPB
        dfb 3,1
        dw  _DloadD
        dfb DWLoad
_DloadD
        dfb 142,0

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
* $054E: ReadHook (66 bytes) $054E-$058F
*   16-bit addition: ($020C/$020D) + ($020E/$020F)
*   sum → $020C/$020D, carry → $020E
*--------------------------------------------------------------
        dfb $A5,$C1         ; LDA $C1
        dfb $C9,$01         ; CMP #$01
        dfb $D0,$39         ; BNE normal ($058D)
* --- Process mode ---
        dfb $20,$03,$E2     ; JSR $E203      ReadData
        dfb $B0,$33         ; BCS done ($058C)
        dfb $20,$CF,$F0     ; JSR $F0CF      de-nibblize → $0200
* --- 16-bit ADD ---
        dfb $18             ; CLC
        dfb $AD,$0C,$02     ; LDA $020C      A_LO
        dfb $6D,$0E,$02     ; ADC $020E      + B_LO
        dfb $8D,$0C,$02     ; STA $020C      = SUM_LO
        dfb $AD,$0D,$02     ; LDA $020D      A_HI
        dfb $6D,$0F,$02     ; ADC $020F      + B_HI (carry-in)
        dfb $8D,$0D,$02     ; STA $020D      = SUM_HI
        dfb $A9,$00         ; LDA #$00
        dfb $69,$00         ; ADC #$00       carry
        dfb $8D,$0E,$02     ; STA $020E      = CARRY
* --- Setup vars ---
        dfb $A9,$0C         ; LDA #$0C
        dfb $85,$25         ; STA $25
        dfb $A9,$02         ; LDA #$02
        dfb $85,$26         ; STA $26
        dfb $85,$40         ; STA $40
        dfb $64,$3F         ; STZ $3F
        dfb $64,$C1         ; STZ $C1        clear flag
* --- Return stack hack → $E932 ---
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
* $0590: ReadMarker (3 bytes) $0590-$0592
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
