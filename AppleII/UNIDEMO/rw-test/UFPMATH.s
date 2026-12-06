*
*  UFPMATH.s — FP Calculator via the bidirectional 512B channel
*
*  All the Wozniak operations in a single payload (608 bytes).
*  CMD: 0=ADD, 1=SUB, 2=MUL, 3=DIV, 4=FIX, 5=FLOAT, 7=PARABOLA_BATCH
*  The 4 result bytes come back in a single READ.
*
*  BUF2/BUF3 FIX: firmware nibblizer ($EF9E) and ReadData ($E203)
*  corrupt $0640-$07EF (BUF2/BUF3). The FP routines at $0640+
*  are restored from a backup embedded in the WRITE sector.
*  ReadHook does NOT call ReadData — it uses RestoreFP + data from $020C.
*
*  WR_BUF layout (BASIC POKE $8400+):
*    [0]   = CMD
*    [1-4] = FP2 (X2, M2, M2+1, M2+2)
*    [5-8] = FP1 (X1, M1, M1+1, M1+2)
*    [9-191] = BUF2 backup ($0640-$06F6, 183B — host fills)
*    [192-227] = BUF3 backup ($0741-$0764, 36B — host fills)
*
*  RD_BUF layout (BASIC PEEK $8600+):
*    [0-3] = Result (X1, M1, M1+1, M1+2)
*
*  Marker/flag relocated to $CA/$CB (avoids the Wozniak $C0-$C9 conflict)
*
*  Payload map ($0505-$0764, 608 bytes):
*    $0505: Peek          11B    $054E: ReadHook     112B
*    $0510: Patch         39B    $05BE: ADD           13B
*    $0537: Restore       11B    $05CB: SWAP          16B
*    $0542: WriteHook     12B    $05DB: NORM          19B
*    $05EE: ALGNSWP+      17B    $05FF: FADD          16B
*    $060F: FCOMPL        14B    $061D: FSUB           6B
*    $0623: MD1/ABSWAP    18B    $0635: FMUL          20B
*    $0649: MDEND          7B    $0650: OVFL           1B
*    $0651: FDIV          48B    $0681: MD2           26B
*    $069B: FLOAT          7B    $06A2: FIX           33B
*    $06C3: ReadMarker     3B    $06C6: ExtDispatch   15B
*    $06D5: do_fix        16B    $06E5: do_float      18B
*    $06F7: RestoreFP     27B   (2-phase: 183B→$0640, 36B→$0741)
*    $0712: do_parab      83B   (batch Y=X*X, in safe+BUF3 zone)
*
*  Build:  merlin32 UFPMATH.s
*
*  Copyright (C) 2014,2025  Riccardo Greco <rigreco.grc@gmail.com>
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
*=== SETUP: SetAddr $0505 + Download 581 bytes ===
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

*=== Fill WR_BUF: FP backup (BUF2+BUF3) + clear rest ===
* Phase 1: 183 bytes of $0640-$06F6 → WR_BUF[9..191] (→ $0215 on UniDisk)
        ldy #0
:cpFP   lda _FPbackup,y
        sta WR_BUF+9,y
        iny
        cpy #183
        bne :cpFP
* Phase 2: 36 bytes of $0741-$0764 → WR_BUF[192..227] (→ $02CC on UniDisk)
        ldy #0
:cpB3   lda _BUF3backup,y
        sta WR_BUF+192,y
        iny
        cpy #36
        bne :cpB3
* Clear WR_BUF[228..255]
        lda #0
        ldy #228
:clrB   sta WR_BUF,y
        iny
        bne :clrB
* Clear WR_BUF page 2 ($8500)
        ldy #0
:clrB2  sta WR_BUF+$100,y
        iny
        bne :clrB2

*=== WRITE block (sends CMD + operands) ===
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

*=== ReadMarker via $06C3 ===
        lda #$C3
        sta _Exe_PCLO
        lda #$06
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
        lda #$05
        sta _Exe_PCHI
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

*=== Download 608 bytes ===
_DownPB
        dfb 3,1
        dw  _DloadD
        dfb DWLoad
_DloadD
        dfb $60,$02         ; 608 = $0260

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
* $0510: Patch (39 bytes) $0510-$0536 — $CA/$CB for marker/flag
*--------------------------------------------------------------
        dfb $A2,$05         ; LDX #$05
        dfb $BD,$75,$00     ; LDA $0075,X
        dfb $95,$D0         ; STA $D0,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL :sv
        dfb $A9,$4C         ; LDA #$4C      (JMP opcode)
        dfb $8D,$75,$00     ; STA $0075
        dfb $8D,$78,$00     ; STA $0078
        dfb $A9,$05         ; LDA #$05
        dfb $8D,$77,$00     ; STA $0077
        dfb $8D,$7A,$00     ; STA $007A
        dfb $A9,$4E         ; LDA #$4E      (ReadHook lo = $054E)
        dfb $8D,$76,$00     ; STA $0076
        dfb $A9,$42         ; LDA #$42      (WriteHook lo = $0542)
        dfb $8D,$79,$00     ; STA $0079
        dfb $64,$CB         ; STZ $CB       (flag — was $C1)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0537: Restore (11 bytes) $0537-$0541
*--------------------------------------------------------------
        dfb $A2,$05         ; LDX #$05
        dfb $B5,$D0         ; LDA $D0,X
        dfb $9D,$75,$00     ; STA $0075,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL :rs
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0542: WriteHook (12 bytes) $0542-$054D — uses $CB/$CA
*--------------------------------------------------------------
        dfb $20,$03,$EF     ; JSR $EF03     write to disk
        dfb $A9,$01         ; LDA #$01
        dfb $85,$CB         ; STA $CB       flag (was $C1)
        dfb $A9,$FF         ; LDA #$FF
        dfb $85,$CA         ; STA $CA       marker (was $C0)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $054E: ReadHook (112 bytes) $054E-$05BD — FP dispatch
*--------------------------------------------------------------
* --- Check flag ---
        dfb $A5,$CB         ; LDA $CB
        dfb $C9,$01         ; CMP #$01
        dfb $D0,$67         ; BNE $05BB     (+103 → normal)
* --- Restore FP code from WR_BUF backup ---
        dfb $20,$F7,$06     ; JSR $06F7     RestoreFP (copy $0215→$0640, 183B)
        dfb $64,$57         ; STZ $57       clear error flag
        dfb $EA,$EA,$EA     ; NOP NOP NOP   (padding, 8B total)
* --- Copy CMD ---
        dfb $AD,$0C,$02     ; LDA $020C     CMD
        dfb $85,$CC         ; STA $CC       save CMD in $CC
* --- Copy 8B operands $020D-$0214 → ZP $C1-$C8 ---
        dfb $A2,$07         ; LDX #$07
        dfb $BD,$0D,$02     ; LDA $020D,X   :copy
        dfb $95,$C1         ; STA $C1,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL $0563     (-8)
* --- Dispatch on CMD ($CC) ---
        dfb $A5,$CC         ; LDA $CC
        dfb $F0,$0F         ; BEQ $057E     (+15 → do_add)
        dfb $C9,$01         ; CMP #$01
        dfb $F0,$11         ; BEQ $0584     (+17 → do_sub)
        dfb $C9,$02         ; CMP #$02
        dfb $F0,$13         ; BEQ $058A     (+19 → do_mul)
        dfb $C9,$03         ; CMP #$03
        dfb $F0,$15         ; BEQ $0590     (+21 → do_div)
        dfb $4C,$C6,$06     ; JMP $06C6     (→ ext_dispatch)
* --- do_add: JSR FADD ($0602) ---
        dfb $20,$02,$06     ; JSR $0602
        dfb $4C,$96,$05     ; JMP $0596
* --- do_sub: JSR FSUB ($061D) ---
        dfb $20,$1D,$06     ; JSR $061D
        dfb $4C,$96,$05     ; JMP $0596
* --- do_mul: JSR FMUL ($0635) ---
        dfb $20,$35,$06     ; JSR $0635
        dfb $4C,$96,$05     ; JMP $0596
* --- do_div: JSR FDIV ($0651) ---
        dfb $20,$51,$06     ; JSR $0651
        dfb $4C,$96,$05     ; JMP $0596
* --- store_result: $C5-$C8 → $020C-$020F ---
        dfb $A2,$03         ; LDX #$03
        dfb $B5,$C5         ; LDA $C5,X     :store
        dfb $9D,$0C,$02     ; STA $020C,X
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL $0598     (-8)
* --- Setup vars for nibblize ---
        dfb $A9,$0C         ; LDA #$0C
        dfb $85,$25         ; STA $25
        dfb $A9,$02         ; LDA #$02
        dfb $85,$26         ; STA $26
        dfb $85,$40         ; STA $40
        dfb $64,$3F         ; STZ $3F
        dfb $64,$CB         ; STZ $CB       clear flag
        dfb $A9,$FF         ; LDA #$FF
        dfb $85,$CA         ; STA $CA       restore marker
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
* $05BE: ADD (13 bytes) — 3-byte mantissa addition
*--------------------------------------------------------------
        dfb $18             ; CLC
        dfb $A2,$02         ; LDX #$02
        dfb $B5,$C6         ; LDA $C6,X     M1,X    (ADD1)
        dfb $75,$C2         ; ADC $C2,X     M2,X
        dfb $95,$C6         ; STA $C6,X
        dfb $CA             ; DEX
        dfb $10,$F7         ; BPL $05C1     (-9)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $05CB: SWAP (16 bytes) — 4-byte swap X1/M1 ↔ X2/M2
*--------------------------------------------------------------
        dfb $A2,$04         ; LDX #$04
        dfb $94,$C8         ; STY $C8,X     E-1,X   (SWAP1)
        dfb $B5,$C4         ; LDA $C4,X     X1-1,X
        dfb $B4,$C0         ; LDY $C0,X     X2-1,X
        dfb $94,$C4         ; STY $C4,X
        dfb $95,$C0         ; STA $C0,X
        dfb $CA             ; DEX
        dfb $D0,$F3         ; BNE $05CD     (-13)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $05DB: NORM1/NORM/RTS1 (19 bytes)
*--------------------------------------------------------------
        dfb $A5,$C6         ; LDA $C6       M1      (NORM1)
        dfb $C9,$C0         ; CMP #$C0
        dfb $30,$0C         ; BMI $05ED     (+12 → RTS1)
        dfb $C6,$C5         ; DEC $C5       X1
        dfb $06,$C8         ; ASL $C8       M1+2
        dfb $26,$C7         ; ROL $C7       M1+1
        dfb $26,$C6         ; ROL $C6       M1
        dfb $A5,$C5         ; LDA $C5       (NORM $05E9)
        dfb $D0,$EE         ; BNE $05DB     (-18 → NORM1)
        dfb $60             ; RTS           (RTS1)

*--------------------------------------------------------------
* $05EE: ALGNSWP/RTAR/RTLOG/RTLOG1/ROR1 (17 bytes)
*--------------------------------------------------------------
        dfb $90,$DB         ; BCC $05CB     (-37 → SWAP)  ALGNSWP
        dfb $A5,$C6         ; LDA $C6       M1           RTAR ($05F0)
        dfb $0A             ; ASL A
        dfb $E6,$C5         ; INC $C5       RTLOG ($05F3)
        dfb $F0,$59         ; BEQ $0650     (+89 → OVFL)
        dfb $A2,$FA         ; LDX #$FA     RTLOG1 ($05F7)
        dfb $76,$CC         ; ROR $CC,X    ROR1 ($05F9)
        dfb $E8             ; INX
        dfb $D0,$FB         ; BNE $05F9     (-5)
        dfb $60             ; RTS

*--------------------------------------------------------------
* $05FF: SWPALGN/FADD/ADDEND (16 bytes) — FADD entry at $0602
*--------------------------------------------------------------
        dfb $20,$EE,$05     ; JSR $05EE     ALGNSWP    SWPALGN
        dfb $A5,$C1         ; LDA $C1       X2         FADD ($0602)
        dfb $C5,$C5         ; CMP $C5       X1
        dfb $D0,$F7         ; BNE $05FF     (-9 → SWPALGN)
        dfb $20,$BE,$05     ; JSR $05BE     ADD
        dfb $50,$DC         ; BVC $05E9     (-36 → NORM) ADDEND ($060B)
        dfb $70,$E4         ; BVS $05F3     (-28 → RTLOG)

*--------------------------------------------------------------
* $060F: FCOMPL (14 bytes) — negate M1, → ADDEND
*--------------------------------------------------------------
        dfb $38             ; SEC
        dfb $A2,$03         ; LDX #$03
        dfb $A9,$00         ; LDA #$00     COMPL1 ($0612)
        dfb $F5,$C5         ; SBC $C5,X
        dfb $95,$C5         ; STA $C5,X
        dfb $CA             ; DEX
        dfb $D0,$F7         ; BNE $0612     (-9)
        dfb $F0,$EE         ; BEQ $060B     (-18 → ADDEND)

*--------------------------------------------------------------
* $061D: FSUB (6 bytes) — negate then add
*--------------------------------------------------------------
        dfb $20,$0F,$06     ; JSR $060F     FCOMPL
        dfb $4C,$FF,$05     ; JMP $05FF     SWPALGN → FADD

*--------------------------------------------------------------
* $0623: MD1/ABSWAP (18 bytes) — ABS both operands
*   Trick: SWAP RTS returns to ABSWAP twice (2 JSR levels)
*--------------------------------------------------------------
        dfb $06,$C0         ; ASL $C0       SIGN    MD1 ($0623)
        dfb $20,$28,$06     ; JSR $0628     ABSWAP
        dfb $24,$C6         ; BIT $C6       M1      ABSWAP ($0628)
        dfb $10,$05         ; BPL $0631     (+5 → ABSWAP1)
        dfb $20,$0F,$06     ; JSR $060F     FCOMPL
        dfb $E6,$C0         ; INC $C0       SIGN
        dfb $38             ; SEC           ABSWAP1 ($0631)
        dfb $4C,$CB,$05     ; JMP $05CB     SWAP

*--------------------------------------------------------------
* $0635: FMUL (20 bytes) — FP multiplication
*--------------------------------------------------------------
        dfb $20,$23,$06     ; JSR $0623     MD1     FMUL ($0635)
        dfb $65,$C5         ; ADC $C5       add exponents
        dfb $20,$81,$06     ; JSR $0681     MD2
        dfb $18             ; CLC
        dfb $20,$F7         ; JSR $05F7     RTLOG1  MUL1 ($063E)
_FPbackup                    ; === $0640: BUF2 zone starts here ===
        dfb $05              ; (hi byte of JSR $05F7)
        dfb $90,$03         ; BCC $0646     (+3 → MUL2)
        dfb $20,$BE,$05     ; JSR $05BE     ADD
        dfb $88             ; DEY           MUL2 ($0646)
        dfb $10,$F5         ; BPL $063E     (-11 → MUL1)
*--- fall through to MDEND ---

*--------------------------------------------------------------
* $0649: MDEND/NORMX (7 bytes)
*--------------------------------------------------------------
        dfb $46,$C0         ; LSR $C0       SIGN    MDEND ($0649)
        dfb $90,$9C         ; BCC $05E9     (-100 → NORM) NORMX
        dfb $4C,$0F,$06     ; JMP $060F     FCOMPL

*--------------------------------------------------------------
* $0650: OVFL (1 byte) — simplified overflow handler
*--------------------------------------------------------------
        dfb $60             ; RTS

*--------------------------------------------------------------
* $0651: FDIV (48 bytes) — FP division
*--------------------------------------------------------------
        dfb $20,$23,$06     ; JSR $0623     MD1     FDIV ($0651)
        dfb $E5,$C5         ; SBC $C5       sub exponents
        dfb $20,$81,$06     ; JSR $0681     MD2
        dfb $38             ; SEC           DIV1 ($0659)
        dfb $A2,$02         ; LDX #$02
        dfb $B5,$C2         ; LDA $C2,X     M2,X    DIV2 ($065C)
        dfb $F5,$C9         ; SBC $C9,X     E,X
        dfb $48             ; PHA
        dfb $CA             ; DEX
        dfb $10,$F8         ; BPL $065C     (-8)
        dfb $A2,$FD         ; LDX #$FD
        dfb $68             ; PLA           DIV3 ($0666)
        dfb $90,$02         ; BCC $066B     (+2 → DIV4)
        dfb $95,$C5         ; STA $C5,X     M2+3,X
        dfb $E8             ; INX           DIV4 ($066B)
        dfb $D0,$F8         ; BNE $0666     (-8 → DIV3)
        dfb $26,$C8         ; ROL $C8       M1+2
        dfb $26,$C7         ; ROL $C7       M1+1
        dfb $26,$C6         ; ROL $C6       M1
        dfb $06,$C4         ; ASL $C4       M2+2
        dfb $26,$C3         ; ROL $C3       M2+1
        dfb $26,$C2         ; ROL $C2       M2
        dfb $B0,$D4         ; BCS $0650     (-44 → OVFL)
        dfb $88             ; DEY
        dfb $D0,$DA         ; BNE $0659     (-38 → DIV1)
        dfb $F0,$C8         ; BEQ $0649     (-56 → MDEND)

*--------------------------------------------------------------
* $0681: MD2/MD3/OVCHK (26 bytes)
*--------------------------------------------------------------
        dfb $86,$C8         ; STX $C8       M1+2    MD2 ($0681)
        dfb $86,$C7         ; STX $C7
        dfb $86,$C6         ; STX $C6
        dfb $B0,$0D         ; BCS $0696     (+13 → OVCHK)
        dfb $30,$04         ; BMI $068F     (+4 → MD3)
        dfb $68             ; PLA
        dfb $68             ; PLA
        dfb $90,$BC         ; BCC $064B     (-68 → NORMX)
        dfb $49,$80         ; EOR #$80      MD3 ($068F)
        dfb $85,$C5         ; STA $C5       X1
        dfb $A0,$17         ; LDY #$17      23 iterations
        dfb $60             ; RTS
        dfb $10,$F7         ; BPL $068F     (-9 → MD3) OVCHK ($0696)
        dfb $4C,$50,$06     ; JMP $0650     OVFL

*--------------------------------------------------------------
* $069B: FLOAT (7 bytes) — integer → FP
*--------------------------------------------------------------
        dfb $A9,$8E         ; LDA #$8E
        dfb $85,$C5         ; STA $C5       X1
        dfb $4C,$DB,$05     ; JMP $05DB     NORM1

*--------------------------------------------------------------
* $06A2: FIX (33 bytes) — FP → integer
*--------------------------------------------------------------
        dfb $20,$F0,$05     ; JSR $05F0     RTAR    FIX1 ($06A2)
        dfb $A5,$C5         ; LDA $C5       X1      FIX ($06A5)
        dfb $10,$13         ; BPL $06BC     (+19 → UNDFL)
        dfb $C9,$8E         ; CMP #$8E
        dfb $D0,$F5         ; BNE $06A2     (-11 → FIX1)
        dfb $24,$C6         ; BIT $C6       M1
        dfb $10,$0A         ; BPL $06BB     (+10 → FIXRTS)
        dfb $A5,$C8         ; LDA $C8       M1+2
        dfb $F0,$06         ; BEQ $06BB     (+6 → FIXRTS)
        dfb $E6,$C7         ; INC $C7       M1+1
        dfb $D0,$02         ; BNE $06BB     (+2 → FIXRTS)
        dfb $E6,$C6         ; INC $C6       M1
        dfb $60             ; RTS           FIXRTS ($06BB)
        dfb $A9,$00         ; LDA #$00      UNDFL ($06BC)
        dfb $85,$C6         ; STA $C6
        dfb $85,$C7         ; STA $C7
        dfb $60             ; RTS

*--------------------------------------------------------------
* $06C3: ReadMarker (3 bytes) — reads $CA marker
*--------------------------------------------------------------
        dfb $A5,$CA         ; LDA $CA
        dfb $60             ; RTS

*--------------------------------------------------------------
* $06C6: Extended dispatch (CMD 4-7)
*   $06C6-$06D4: dispatch (15B)
*   $06D5-$06E4: do_fix (16B)
*   $06E5-$06F6: do_float (18B)
*   $06F7-$0711: RestoreFP 2-phase (27B)
*   $0712-$0764: do_parab relocated (83B)
*--------------------------------------------------------------
        dfb $C9,$04         ; CMP #$04           ($06C6)
        dfb $F0,$0B         ; BEQ $06D5     (+11 → do_fix)
        dfb $C9,$05         ; CMP #$05
        dfb $F0,$17         ; BEQ $06E5     (+23 → do_float)
        dfb $C9,$07         ; CMP #$07
        dfb $F0,$40         ; BEQ $0712     (+64 → do_parab)
        dfb $4C,$96,$05     ; JMP $0596     store_result (FP)
* --- do_fix: JSR FIX, store 2-byte integer result ---   ($06D5)
        dfb $20,$A5,$06     ; JSR $06A5     FIX
        dfb $A5,$C7         ; LDA $C7       int lo
        dfb $8D,$0C,$02     ; STA $020C
        dfb $A5,$C6         ; LDA $C6       int hi
        dfb $8D,$0D,$02     ; STA $020D
        dfb $4C,$A0,$05     ; JMP $05A0     → setup_vars+hack
* --- do_float: load 2-byte integer → FP, store result ---   ($06E5)
        dfb $AD,$0D,$02     ; LDA $020D     int lo
        dfb $85,$C7         ; STA $C7       M1+1
        dfb $AD,$0E,$02     ; LDA $020E     int hi
        dfb $85,$C6         ; STA $C6       M1
        dfb $64,$C8         ; STZ $C8       M1+2=0
        dfb $20,$9B,$06     ; JSR $069B     FLOAT
        dfb $4C,$96,$05     ; JMP $0596     store_result (FP)

*--------------------------------------------------------------
* $06F7: RestoreFP — 2-phase restore from WR_BUF sector backup
*   Phase 1: copy 183B $0215→$0640 (BUF2 zone, FP routines)
*   Phase 2: copy 36B  $02CC→$0741 (BUF3 zone, parabola tail)
*   Called by ReadHook before FP/parabola dispatch.
*   WR_BUF[9..191] = $0640-$06F6, [192..227] = $0741-$0764
*--------------------------------------------------------------
* --- Phase 1: BUF2 ($0640-$06F6, 183 bytes) ---
        dfb $A0,$00         ; LDY #$00                    ($06F7)
        dfb $B9,$15,$02     ; LDA $0215,Y   :rcp1         ($06F9)
        dfb $99,$40,$06     ; STA $0640,Y
        dfb $C8             ; INY
        dfb $C0,$B7         ; CPY #$B7      183 bytes
        dfb $D0,$F5         ; BNE $06F9     (-11 → :rcp1)
* --- Phase 2: BUF3 ($0741-$0764, 36 bytes) ---
        dfb $A0,$00         ; LDY #$00                    ($0704)
        dfb $B9,$CC,$02     ; LDA $02CC,Y   :rcp2         ($0706)
        dfb $99,$41,$07     ; STA $0741,Y
        dfb $C8             ; INY
        dfb $C0,$24         ; CPY #$24      36 bytes
        dfb $D0,$F5         ; BNE $0706     (-11 → :rcp2)
        dfb $60             ; RTS                         ($0711)

*--------------------------------------------------------------
* $0712: do_parab — CMD=7 batch parabola Y=X*X (relocated)
*   Input: $020D=x_start(signed), $020E=x_end(signed)
*   Output: $020C=N, $020D..=Y values (lo byte of x^2)
*   ZP: $CF=N, $CD=x_cur, $CE=x_end, $D7=out_offset ($CC unsafe—SWAP clobbers it)
*--------------------------------------------------------------
* --- Load params ($0712-$0723) ---
        dfb $AD,$0D,$02     ; LDA $020D     x_start       ($0712)
        dfb $85,$CD         ; STA $CD       x_cur
        dfb $AD,$0E,$02     ; LDA $020E     x_end
        dfb $85,$CE         ; STA $CE
        dfb $A9,$00         ; LDA #$00      N=0
        dfb $85,$CF         ; STA $CF       point counter (NOT $CC — SWAP clobbers it!)
        dfb $A9,$0D         ; LDA #$0D      output offset
        dfb $85,$D7         ; STA $D7
* --- :loop = $0724 ---
        dfb $64,$C6         ; STZ $C6       M1 hi = 0     ($0724)
        dfb $64,$C8         ; STZ $C8       M1+2 = 0
        dfb $A5,$CD         ; LDA $CD       x_cur
        dfb $10,$03         ; BPL $072F     (+3 → :pos)
        dfb $49,$FF         ; EOR #$FF      complement
        dfb $1A             ; INA           |x| (65C02)
* --- :pos = $072F ---
        dfb $85,$C7         ; STA $C7       M1+1 = |x|   ($072F)
        dfb $20,$9B,$06     ; JSR $069B     FLOAT → FP1
* --- Copy FP1→FP2 ---
        dfb $A2,$03         ; LDX #$03                    ($0734)
        dfb $B5,$C5         ; LDA $C5,X     :cp           ($0736)
        dfb $95,$C1         ; STA $C1,X
        dfb $CA             ; DEX
        dfb $10,$F9         ; BPL $0736     (-7 → :cp)
* --- JSR FMUL → X*X ---
        dfb $20,$35,$06     ; JSR $0635     FMUL          ($073D)
* --- JSR FIX → integer ---
        dfb $20             ; JSR opcode                  ($0740, safe zone end)
_BUF3backup                  ; === $0741: BUF3 zone starts here ===
        dfb $A5,$06         ; $06A5 (FIX addr)            ($0741-$0742)
* --- Restore $CA after RTLOG ROR corruption ---
        dfb $A9,$FF         ; LDA #$FF                    ($0743)
        dfb $85,$CA         ; STA $CA
* --- Store Y value (lo byte of x^2) ---
        dfb $A4,$D7         ; LDY $D7       output offset ($0747)
        dfb $A5,$C7         ; LDA $C7       y_int_lo
        dfb $99,$00,$02     ; STA $0200,Y
        dfb $C8             ; INY
        dfb $84,$D7         ; STY $D7       update offset
        dfb $E6,$CF         ; INC $CF       N++
* --- Loop control ($0753) ---
        dfb $A5,$CD         ; LDA $CD       x_cur         ($0753)
        dfb $C5,$CE         ; CMP $CE       x_end?
        dfb $F0,$04         ; BEQ $075D     (+4 → :done)
        dfb $E6,$CD         ; INC $CD       x_cur++
        dfb $80,$C7         ; BRA $0724     (-57 → :loop)
* --- :done = $075D ---
        dfb $A5,$CF         ; LDA $CF       N points      ($075D)
        dfb $8D,$0C,$02     ; STA $020C
        dfb $4C,$A0,$05     ; JMP $05A0     → setup_vars+hack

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
