*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*
*  UNIIO.s v14 — Dual hook: WRITE input + READ output
*
*  APPROACH: the firmware handles ALL the disk I/O (timing, seek, etc.)
*    - Hook $0078 (WriteData): JSR $EF03 as usual (v9 proven) + set flag
*    - Hook $0075 (ReadData): after de-nibblize, processes $0200 in place
*      then a return-stack hack to skip the firmware code already executed
*
*  WRITE sends 512B of input → the firmware writes to disk at its own pace
*  READ reads from disk → hook XOR $FF → the Apple II receives processed data
*
*  Payload layout (VERIFIED):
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

*=== SETUP: SetAddr $0505 + Download 142 bytes ===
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

*=== Fill WR_BUF: $C0+offset ===
        ldy #0
:fB     tya
        clc
        adc #$C0
        sta WR_BUF,y
        sta WR_BUF+$100,y
        iny
        bne :fB

*=== WRITE block (firmware writes, hook sets flag) ===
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

*=== READ same block (hook processes data) ===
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
*   Saves $0075-$007A to $D0-$D5
*   Patches $0075 → JMP $054E (ReadHook)
*   Patches $0078 → JMP $0542 (WriteHook)
*   Clears flag $C1
*--------------------------------------------------------------
        dfb $A2,$05         ; LDX #$05
        dfb $BD,$75,$00     ; :sv LDA $0075,X
        dfb $95,$D0         ; STA $D0,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL :sv
        dfb $A9,$4C         ; LDA #$4C
        dfb $8D,$75,$00     ; STA $0075
        dfb $8D,$78,$00     ; STA $0078
        dfb $A9,$05         ; LDA #$05       (hi byte, both hooks in page $05)
        dfb $8D,$77,$00     ; STA $0077
        dfb $8D,$7A,$00     ; STA $007A
        dfb $A9,$4E         ; LDA #$4E       (ReadHook lo = $054E)
        dfb $8D,$76,$00     ; STA $0076
        dfb $A9,$42         ; LDA #$42       (WriteHook lo = $0542)
        dfb $8D,$79,$00     ; STA $0079
        dfb $64,$C1         ; STZ $C1        (clear flag)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0537: Restore (11 bytes) $0537-$0541
*   Restores $0075-$007A from $D0-$D5
*--------------------------------------------------------------
        dfb $A2,$05         ; LDX #$05
        dfb $B5,$D0         ; :rs LDA $D0,X
        dfb $9D,$75,$00     ; STA $0075,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL :rs
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0542: WriteHook (12 bytes) $0542-$054D
*   Called via JMP $0078 during firmware WRITE
*   Lets firmware write normally (JSR $EF03, proven v9)
*   Sets flag $C1=1 for next READ to process
*--------------------------------------------------------------
        dfb $20,$03,$EF     ; JSR $EF03      write to disk normally
        dfb $A9,$01         ; LDA #$01
        dfb $85,$C1         ; STA $C1        set "process next READ" flag
        dfb $A9,$FF         ; LDA #$FF
        dfb $85,$C0         ; STA $C0        marker for ReadMarker
        dfb $60             ; RTS

*--------------------------------------------------------------
* $054E: ReadHook (66 bytes) $054E-$058F
*   Called via JMP $0075 during firmware READ
*   If $C1==1: read from disk, de-nibblize, XOR $FF, return
*   If $C1!=1: normal ReadData
*
*   Return stack hack: JSR $E200 at $E91C pushed $E91E.
*   Normal return → $E91F → firmware does JSR $F0CF + setup.
*   We do $F0CF + setup ourselves, then PLA/PLA/push $E931
*   to skip firmware's code and return to $E932 → CLC/RTS.
*--------------------------------------------------------------
        dfb $A5,$C1         ; LDA $C1
        dfb $C9,$01         ; CMP #$01
        dfb $D0,$39         ; BNE normal ($058D)
* --- Process mode ---
        dfb $20,$03,$E2     ; JSR $E203      real ReadData → BUF1/2/3
        dfb $B0,$33         ; BCS done ($058C) error → return to firmware
        dfb $20,$CF,$F0     ; JSR $F0CF      de-nibblize → raw data at $0200
* --- XOR $FF page 1: $020C-$030B ---
        dfb $A2,$00         ; LDX #$00
        dfb $BD,$0C,$02     ; :p1 LDA $020C,X
        dfb $49,$FF         ; EOR #$FF
        dfb $9D,$0C,$02     ; STA $020C,X
        dfb $E8             ; INX
        dfb $D0,$F5         ; BNE :p1
* --- XOR $FF page 2: $030C-$040B ---
        dfb $A2,$00         ; LDX #$00
        dfb $BD,$0C,$03     ; :p2 LDA $030C,X
        dfb $49,$FF         ; EOR #$FF
        dfb $9D,$0C,$03     ; STA $030C,X
        dfb $E8             ; INX
        dfb $D0,$F5         ; BNE :p2
* --- Setup vars (firmware $E924-$E930) ---
        dfb $A9,$0C         ; LDA #$0C
        dfb $85,$25         ; STA $25        data ptr lo = $0C
        dfb $A9,$02         ; LDA #$02
        dfb $85,$26         ; STA $26        data ptr hi = $02 → $020C
        dfb $85,$40         ; STA $40        2 pages = 512 bytes
        dfb $64,$3F         ; STZ $3F
        dfb $64,$C1         ; STZ $C1        clear flag (one-shot)
* --- Return stack hack: skip to $E932 ---
        dfb $68             ; PLA            remove original return lo ($1E)
        dfb $68             ; PLA            remove original return hi ($E9)
        dfb $A9,$E9         ; LDA #$E9
        dfb $48             ; PHA            push new return hi
        dfb $A9,$31         ; LDA #$31       $E931+1 = $E932
        dfb $48             ; PHA            push new return lo
* done:
        dfb $60             ; RTS            → $E932 → ... → CLC/RTS
* normal:
        dfb $4C,$03,$E2     ; JMP $E203      normal ReadData (no processing)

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
