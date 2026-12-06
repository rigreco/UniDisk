*
*  UCALCN.s — UniDisk N-Integer Sum (sum of the first N integers)
*
*  SPKERN module: computes 1+2+3+...+N on the UniDisk.
*  BASIC sets N, the payload runs the loop on the UniDisk.
*
*  Interfaccia ZP (via BASIC POKE/PEEK):
*    POKE 25, N_LO    ($19)    N byte basso
*    POKE 26, N_HI    ($1A)    N byte alto
*    CALL 32768
*    R = PEEK(29) + PEEK(30)*256   (RSLT = $1D/$1E)
*
*  UniDisk payload (72 bytes of code + 2 bytes of data = 74 bytes @ $0505):
*    Algoritmo: RSLTU=N, loop { N--; RSLTU+=N } fino a N=0
*    Result in X (lo), Y (hi) via RTS
*
*  After SP_READREG:
*    SP_XRES ($610D) = result lo
*    SP_YRES ($610E) = result hi
*
*  Based on unidrive3.s (2015), adapted for SPKERN.
*
*  Build:   merlin32 UCALCN.s  (run from the directory holding the sources)
*  BASIC:   BLOAD /UNIDEMO/INT/UCALCN,A$8000 : POKE 25,N : CALL 32768
*
*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC
        PUT ../spkern_api       ; SP_UNIT, SP_DISPATCH, SP_READREG, etc.
        PUT ../smartport        ; ControlCmd, StatusCmd, Run, DWLoad, etc.

** Zero page storage **
N1      equ $19                 ; N input (25/26)
RSLT    equ $1D                 ; Result output (29/30)

        org $8000

*--- Patch the unit in the param blocks
        lda SP_UNIT
        sta _DownloadPB+1
        sta _ExePB+1

*--- Patch N into the payload (at $054D-$054E on the UniDisk)
        lda N1
        sta _N1U_LO
        lda N1+1
        sta _N1U_HI

*--- Eject + set addr $0505
        jsr SP_INITDEV

*--- Download payload
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _DownloadPB

*--- Run the payload on the UniDisk
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB

*--- Read the result
        jsr SP_READREG

*--- Write the result to ZP
        lda SP_XRES
        sta RSLT
        lda SP_YRES
        sta RSLT+1

        rts

*==============================================================
*  DOWNLOAD block — N-integer sum payload
*  Length: 74 bytes ($4A)
*==============================================================
_DownloadPB
        dfb 3
        dfb 1                   ; unit (patched by SP_INITDEV)
        dw  _DloadCNTL
        dfb DWLoad

_DloadCNTL
        dfb $4A,$00             ; payload length = 74 bytes

*  --- 65C02 payload for the UniDisk, executed at $0505 ---
*  ZP used on the controller: $C0/$C1=RSLTU, $C2/$C3=NDEC, $C4/$C5=N

*  Save N number
        dfb $AD,$4D,$05         ; $0505: lda $054D  (N1U lo)
        dfb $85,$C4             ; $0508: sta $C4    (N)
        dfb $AD,$4E,$05         ; $050A: lda $054E  (N1U hi)
        dfb $85,$C5             ; $050D: sta $C5    (N+1)

*  Set RSLTU=N
        dfb $A5,$C4             ; $050F: lda $C4
        dfb $85,$C0             ; $0511: sta $C0    (RSLTU lo)
        dfb $A5,$C5             ; $0513: lda $C5
        dfb $85,$C1             ; $0515: sta $C1    (RSLTU hi)

*  LOOP: check N lo
        dfb $A5,$C4             ; $0517: lda $C4    (N lo) — LOOP
        dfb $F0,$0A             ; $0519: beq HI     (+10 → $0525)

*  Set NDEC=N-1 lo
        dfb $3A                 ; $051B: dec A
        dfb $85,$C2             ; $051C: sta $C2    (NDEC lo)
*  Set NDEC Hi = N Hi
        dfb $A5,$C5             ; $051E: lda $C5
        dfb $85,$C3             ; $0520: sta $C3    (NDEC hi)
        dfb $4C,$30,$05         ; $0522: jmp ENTRY  ($0530)

*  HI: check N hi
        dfb $A5,$C5             ; $0525: lda $C5    (N hi) — HI
        dfb $F0,$1F             ; $0527: beq DONE   (+31 → $0548)

*  Set NDEC=N-1 Hi
        dfb $3A                 ; $0529: dec A
        dfb $85,$C3             ; $052A: sta $C3    (NDEC hi)
        dfb $A9,$FF             ; $052C: lda #$FF
        dfb $85,$C2             ; $052E: sta $C2    (NDEC lo = $FF)

*  ENTRY: RSLTU += NDEC
        dfb $18                 ; $0530: clc        — ENTRY
        dfb $A5,$C0             ; $0531: lda $C0    (RSLTU lo)
        dfb $65,$C2             ; $0533: adc $C2    (NDEC lo)
        dfb $85,$C0             ; $0535: sta $C0
        dfb $A5,$C1             ; $0537: lda $C1    (RSLTU hi)
        dfb $65,$C3             ; $0539: adc $C3    (NDEC hi)
        dfb $85,$C1             ; $053B: sta $C1

*  Update N=NDEC
        dfb $A5,$C2             ; $053D: lda $C2
        dfb $85,$C4             ; $053F: sta $C4
        dfb $A5,$C3             ; $0541: lda $C3
        dfb $85,$C5             ; $0543: sta $C5
        dfb $4C,$17,$05         ; $0545: jmp LOOP   ($0517)

*  DONE: output X=lo, Y=hi
        dfb $A6,$C0             ; $0548: ldx $C0    — DONE
        dfb $A4,$C1             ; $054A: ldy $C1
        dfb $60                 ; $054C: rts

*  Input data (patched dall'Apple II)
_N1U_LO dfb $00                 ; $054D
_N1U_HI dfb $00                 ; $054E

*==============================================================
*  EXECUTE block
*==============================================================
_ExePB
        dfb 3
        dfb 1                   ; unit (patched by SP_INITDEV)
        dw  _ExeCNTL
        dfb Run

_ExeCNTL
        dfb $06,$00
        dfb $00                 ; A
        dfb $00                 ; X
        dfb $00                 ; Y
        dfb $00                 ; P
        dfb $05                 ; PC lo
        dfb $05                 ; PC hi
