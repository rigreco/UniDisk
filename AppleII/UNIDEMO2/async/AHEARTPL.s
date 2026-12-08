*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*  AHEARTPL.s — "async heartbeat": proves that the drive can COMPUTE in
*  the background between commands. org $0505 (drive RAM via Download).
*
*  Key finding (handshake study):
*  IWM_HSHK ($0A0E) b7 = the host's bus enable, held HIGH for the WHOLE
*  transaction (a level, not a pulse). So a PEEK of IWM_HSHK in our loop
*  CANNOT miss a command, and we can compute while the bus is IDLE.
*
*  Flow: $06 = gate (signature, as UCMDPL). $07 = enter the async loop:
*  send an ACK and then do NOT return to the firmware — run OUR OWN loop
*  that increments a 24-bit counter (heartbeat) until the host calls.
*  On command: $06 = read counter (3 bytes), $07 = stop (back to the
*  firmware at $E79C). Reuses receive LEA1D ($EA1D), reply LEB08 ($EB08).
*
*  If two "read counter" calls T apart show a huge Delta, prop. to T
*  -> REAL background work -> async unlocked -> basis for multi-drive.

        XC
        org $0505

LEA1D    equ $EA1D           ; firmware: receive a whole packet
LEB08    equ $EB08           ; firmware: send reply
LEBFD    equ $EBFD           ; firmware: IWM receive setup (SelUnit0 #$22 + LE58C #$17)
SelUnit0 equ $E67C           ; firmware: select unit 0 on the bus
LEAF0    equ $EAF0           ; firmware: byte read with timeout (carry=timeout, A=byte)
FwLoop   equ $E79C           ; firmware: main loop (clean return on stop)
SYNC     equ $C3             ; command packet sync byte (cmp in LEA3C)

*=== Stable entry vector ==========================================
        jmp InstallImpl     ; $0505
        jmp RestoreImpl     ; $0508

*=== Install / Restore (patch $0088/$0089 -> MyHook) ==============
*    IDEMPOTENT (fixed in UNIDEMO6), as UCMDPL. A second Install
*    must not save its OWN MyHook as the original vector.
InstallImpl
        lda $0089
        cmp #>MyHook
        bne :save
        lda $0088
        cmp #<MyHook
        beq :done           ; already installed
:save   lda $0088
        sta $D8
        lda $0089
        sta $D9
        lda #<MyHook
        sta $0088
        lda #>MyHook
        sta $0089
:done   rts
RestoreImpl
        lda $D8
        sta $0088
        lda $D9
        sta $0089
        rts

*=== MyHook =======================================================
MyHook
        lda $4C
        cmp #$06
        beq doSig
        cmp #$07
        beq doAsync
        jmp $E825

*--- reply setup: drive index $13 + status $5E --------------------
setCommon
        ldx #$00
        lda $55
        cmp $0B
        beq :sc
        inx
:sc     stx $13
        lda #$80
        sta $5E
        rts

*--- $06 (firmware mode): bring-up signature ----------------------
doSig
        jsr setCommon
        lda #$CE
        sta $0200
        lda #$E1
        sta $0201
        lda #$19
        sta $0202
        lda #$85
        sta $0203
        lda #$00
        sta $25
        lda #$02
        sta $26
        lda #$04
        sta $3F
        lda #$00
        sta $40
        rts

*--- $07 (firmware mode): ENTER the async loop --------------------
doAsync
        jsr setCommon
        lda #$A5            ; ACK "armed"
        sta $0200
        lda #$00
        sta $25
        lda #$02
        sta $26
        lda #$01
        sta $3F
        lda #$00
        sta $40
        jsr LEB08          ; send the ACK OURSELVES (no RTS to the firmware)
        stz _cnt0          ; clear counter
        stz _cnt1
        stz _cnt2
        ldx #$FF           ; take the place of the main loop
        txs
        jsr setupRx        ; IWM receive config (as the start of LEA1D)
*--- heartbeat: count while the bus is idle; NON-blocking peek ----
*    with LEAF0 (v2: uses the firmware primitives -> chain-agnostic;
*     the raw IWM_HSHK peek failed because it needs LE58C's IWM setup)
asyncLoop
        inc _cnt0
        bne :pk
        inc _cnt1
        bne :pk
        inc _cnt2
:pk     jsr LEAF0          ; byte read with timeout (carry=nothing arriving)
        bcs asyncLoop      ; timeout -> bus idle -> keep counting
        cmp #SYNC          ; byte received: is it the $C3 sync of a command?
        bne asyncLoop      ; no -> noise -> keep counting
        jsr LEA1D          ; sync! receive the whole packet
        lda $4C
        cmp #$07
        beq doStop
*       $06 (async mode) = read counter (3 bytes)
        jsr setCommon
        lda _cnt0
        sta $0200
        lda _cnt1
        sta $0201
        lda _cnt2
        sta $0202
        lda #$00
        sta $25
        lda #$02
        sta $26
        lda #$03
        sta $3F
        lda #$00
        sta $40
        jsr LEB08
        jsr setupRx        ; IWM receive re-config after the reply
        jmp asyncLoop
*--- setupRx: get the IWM ready to receive (as the start of LEA1D) -
setupRx
        jsr LEBFD          ; SelUnit0 #$22 + LE58C #$17 (IWM_CTL config)
        lda #$08
        jmp SelUnit0       ; tail call: SelUnit0 does RTS
*--- $07 (async mode) = stop: ACK and back to the firmware ---------
doStop
        jsr setCommon
        lda #$5B           ; ACK "stopped"
        sta $0200
        lda #$00
        sta $25
        lda #$02
        sta $26
        lda #$01
        sta $3F
        lda #$00
        sta $40
        jsr LEB08
        jmp FwLoop         ; clean return into the firmware main loop

*--- heartbeat counter (persistent in payload RAM) ----------------
_cnt0   dfb 0
_cnt1   dfb 0
_cnt2   dfb 0
