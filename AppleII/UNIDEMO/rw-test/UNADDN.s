*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*
*  UNADDN.s — Sum 1+2+...+N via the bidirectional 512B channel
*
*  BASIC POKE N_LO,N_HI a WR_BUF ($2000/$2001)
*  UniDisk 65C02 computes 1+2+...+N (16-bit running sum)
*  The Apple II reads the result via READ: RD_BUF $2200=SUM_LO, $2201=SUM_HI
*
*  UniDisk algorithm: RSLTU=N, loop NDEC=N-1, RSLTU+=NDEC, N=NDEC until N=0
*  Uses ZP $C2-$C7 (avoids $C0/$C1, used as flag/marker)
*
*  Payload layout:
*    $0505: Peek          11 bytes  $0505-$050F
*    $0510: Patch         39 bytes  $0510-$0536
*    $0537: Restore       11 bytes  $0537-$0541
*    $0542: WriteHook     12 bytes  $0542-$054D
*    $054E: ReadHook     111 bytes  $054E-$05BC
*    $05BD: ReadMarker     3 bytes  $05BD-$05BF
*    TOTAL = 187 bytes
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
*=== SETUP: SetAddr $0505 + Download 187 bytes ===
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

*=== Clear WR_BUF except bytes 0-1 (set by BASIC via POKE) ===
        ldy #2
        lda #0
:clrB   sta WR_BUF,y
        iny
        bne :clrB
        ldy #0
:clrB2  sta WR_BUF+$100,y
        iny
        bne :clrB2

*=== WRITE block (sends N) ===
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

*=== ReadMarker via $05BD ===
        lda #$BD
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

*=== Download 187 bytes ===
_DownPB
        dfb 3,1
        dw  _DloadD
        dfb DWLoad
_DloadD
        dfb 187,0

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
* $054E: ReadHook (111 bytes) $054E-$05BC
*   Sum of 1..N: N+(N-1)+...+1 → 16-bit result
*   Uses ZP $C2/$C3=RSLTU, $C4/$C5=NDEC, $C6/$C7=N
*   (avoids $C0/$C1 used as marker/flag)
*--------------------------------------------------------------
        dfb $A5,$C1         ; $054E: LDA $C1
        dfb $C9,$01         ; $0550: CMP #$01
        dfb $D0,$66         ; $0552: BNE normal ($05BA)
* --- Process mode ---
        dfb $20,$03,$E2     ; $0554: JSR $E203      ReadData
        dfb $B0,$60         ; $0557: BCS done ($05B9)
        dfb $20,$CF,$F0     ; $0559: JSR $F0CF      de-nibblize
* --- Copy N to ZP, init RSLTU=N ---
        dfb $AD,$0C,$02     ; $055C: LDA $020C      N_LO
        dfb $85,$C6         ; $055F: STA $C6
        dfb $85,$C2         ; $0561: STA $C2        RSLTU_LO = N
        dfb $AD,$0D,$02     ; $0563: LDA $020D      N_HI
        dfb $85,$C7         ; $0566: STA $C7
        dfb $85,$C3         ; $0568: STA $C3        RSLTU_HI = N
* --- LOOP ($056A) ---
        dfb $A5,$C6         ; $056A: LDA $C6        N_LO
        dfb $F0,$09         ; $056C: BEQ HI ($0577)
        dfb $3A             ; $056E: DEC A           N_LO - 1
        dfb $85,$C4         ; $056F: STA $C4        NDEC_LO
        dfb $A5,$C7         ; $0571: LDA $C7
        dfb $85,$C5         ; $0573: STA $C5        NDEC_HI (no borrow)
        dfb $80,$0B         ; $0575: BRA ENTRY ($0582)
* --- HI ($0577): N_LO=0, check N_HI ---
        dfb $A5,$C7         ; $0577: LDA $C7        N_HI
        dfb $F0,$1E         ; $0579: BEQ DONE ($0599)
        dfb $3A             ; $057B: DEC A           N_HI - 1
        dfb $85,$C5         ; $057C: STA $C5        NDEC_HI
        dfb $A9,$FF         ; $057E: LDA #$FF
        dfb $85,$C4         ; $0580: STA $C4        NDEC_LO = $FF
* --- ENTRY ($0582): RSLTU += NDEC, N = NDEC ---
        dfb $18             ; $0582: CLC
        dfb $A5,$C2         ; $0583: LDA $C2        RSLTU_LO
        dfb $65,$C4         ; $0585: ADC $C4        + NDEC_LO
        dfb $85,$C2         ; $0587: STA $C2
        dfb $A5,$C3         ; $0589: LDA $C3        RSLTU_HI
        dfb $65,$C5         ; $058B: ADC $C5        + NDEC_HI
        dfb $85,$C3         ; $058D: STA $C3
        dfb $A5,$C4         ; $058F: LDA $C4        N = NDEC
        dfb $85,$C6         ; $0591: STA $C6
        dfb $A5,$C5         ; $0593: LDA $C5
        dfb $85,$C7         ; $0595: STA $C7
        dfb $80,$D1         ; $0597: BRA LOOP ($056A)
* --- DONE ($0599): store result back ---
        dfb $A5,$C2         ; $0599: LDA $C2        SUM_LO
        dfb $8D,$0C,$02     ; $059B: STA $020C
        dfb $A5,$C3         ; $059E: LDA $C3        SUM_HI
        dfb $8D,$0D,$02     ; $05A0: STA $020D
* --- Setup vars ---
        dfb $A9,$0C         ; $05A3: LDA #$0C
        dfb $85,$25         ; $05A5: STA $25
        dfb $A9,$02         ; $05A7: LDA #$02
        dfb $85,$26         ; $05A9: STA $26
        dfb $85,$40         ; $05AB: STA $40
        dfb $64,$3F         ; $05AD: STZ $3F
        dfb $64,$C1         ; $05AF: STZ $C1        clear flag
* --- Return stack hack → $E932 ---
        dfb $68             ; $05B1: PLA
        dfb $68             ; $05B2: PLA
        dfb $A9,$E9         ; $05B3: LDA #$E9
        dfb $48             ; $05B5: PHA
        dfb $A9,$31         ; $05B6: LDA #$31
        dfb $48             ; $05B8: PHA
* done:
        dfb $60             ; $05B9: RTS
* normal:
        dfb $4C,$03,$E2     ; $05BA: JMP $E203

*--------------------------------------------------------------
* $05BD: ReadMarker (3 bytes) $05BD-$05BF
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
