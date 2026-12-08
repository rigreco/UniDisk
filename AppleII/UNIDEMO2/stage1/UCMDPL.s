*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*  UCMDPL.s — "command-level hook" payload for the UniDisk 3.5
*  org $0505 — downloaded into the drive's RAM with Control/Download.
*
*  Idea: patch $0088/$0089 (the target of the JMP at $0087) to intercept
*  at COMMAND level. Slots $06/$07 (Open/Close) are unused by the
*  firmware -> free for custom commands that do NOT touch the disk.
*    $06 = bring-up signature -> returns $CE,$E1,$19,$85  (4 bytes)
*    $07 = batch parabola     -> N bytes computed by finite differences
*  The result comes back in the REPLY packet of the command itself
*  (ptr $0200, length in $3F/$40): one round trip, no floppy.
*
*  Control flow checked against the disassembly:
*    $E7B4 JSR DispatchJmp -> $E822 JMP $0087 -> JMP MyHook
*    MyHook RTS -> $E7B7 JSR LEB08 (sends the reply)
*  MyHook repeats only the setup LEB08 needs: $13 (drive index)
*  and $5E (status). It skips LE9D0 (motor setup, useless without a disk).
*
*  --- v2 ----------------------------------------------------------
*  * STABLE ENTRY VECTOR at $0505/$0508/$050B (Install/Restore/
*    SetParams): the host no longer depends on internal offsets when
*    the payload grows (Lissajous/cube).
*  * PARAMETRIC PARABOLA: the y0/d0/dd coefficients arrive through
*    Execute in registers A/X/Y (the same PROVEN path as Install).
*    SetParams stores them in the payload's persistent variables.
*  * $50 PROBE: doPara echoes the command packet's $50 byte at the
*    end -> the test on the real Apple IIc tells whether 1-round-trip
*    input (command packet) works as well as input through Execute.

        XC
        org $0505

PARA_N  equ 200             ; parabola points ($3F is enough, <256)

*=== Entry vector — STABLE addresses for the host =================
*    (Execute jumps here; the JMP is transparent, the impl. does RTS)
        jmp InstallImpl     ; $0505  Install
        jmp RestoreImpl     ; $0508  Restore
        jmp SetParamsImpl   ; $050B  SetParams (A=y0 X=d0 Y=dd)

*=== Install: save and patch $0088/$0089 -> MyHook ================
*    IDEMPOTENT (fixed in UNIDEMO6). If the hook is already ours it
*    returns without touching anything. Before, a second Install
*    (STAGE1 [S] and then [M] on the same unit) saved its OWN MyHook
*    in $D8/$D9 as the "original" vector: Restore put it back and the
*    hook stayed for good, until the Apple IIc was switched off
*    (found while testing in an emulator, Dec 2026).
InstallImpl
        lda $0089
        cmp #>MyHook
        bne :save
        lda $0088
        cmp #<MyHook
        beq :done           ; already installed: nothing to do
:save   lda $0088
        sta $D8             ; save orig ($25 = lo of $E825)
        lda $0089
        sta $D9             ; save orig ($E8 = hi)
        lda #<MyHook
        sta $0088
        lda #>MyHook
        sta $0089
:done   rts

*=== Restore: put $0088/$0089 back ================================
RestoreImpl
        lda $D8
        sta $0088
        lda $D9
        sta $0089
        rts

*=== SetParams: parabola coefficients from registers (via Execute) =
*    Execute loads A/X/Y from the control list ($0200/$0201/$0202)
*    before the JMP -> here they go to the PERSISTENT payload vars.
SetParamsImpl
        sta Coef_y0         ; A = y0  (constant term)
        stx Coef_d0         ; X = d0  (initial first difference)
        sty Coef_dd         ; Y = dd  (second difference, constant)
        rts

*=== MyHook: intercepts at command level ==========================
MyHook
        lda $4C             ; command code (in ZP after receive)
        cmp #$06
        beq doSig
        cmp #$07
        beq doPara
        jmp $E825           ; not ours -> normal CmdDispatch

*--- common setup: drive index $13 + status $5E -------------------
setCommon
        ldx #$00
        lda $55             ; dest ID received in the packet
        cmp $0B             ; = address of drive 0 of this unit?
        beq :sc
        inx                 ; no -> drive 1
:sc     stx $13
        lda #$80
        sta $5E             ; status OK
        rts

*--- $06: bring-up signature --------------------------------------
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
        sta $26             ; reply ptr = $0200
        lda #$04
        sta $3F
        lda #$00
        sta $40             ; reply length = 4
        rts

*--- $07: parabola by finite differences --------------------------
*    y[i] -> $0200+i ;  y += d ;  d += dd     (additions only)
*    tail: command packet byte $50 echoed at $0200+PARA_N
*    (1-round-trip input probe).
doPara
        jsr setCommon
        lda Coef_y0
        sta _y
        lda Coef_d0
        sta _d
        ldx #$00
:loop   lda _y
        sta $0200,x
        clc
        lda _y
        adc _d
        sta _y
        clc
        lda _d
        adc Coef_dd
        sta _d
        inx
        cpx #PARA_N
        bne :loop
        lda $50             ; probe: sub-code of the host->drive command packet
        sta $0200+PARA_N    ; -> $02C8 (the host reads PARA_BUF+PARA_N)
        lda #$00
        sta $25
        lda #$02
        sta $26             ; ptr = $0200
        lda #PARA_N+1
        sta $3F             ; length = PARA_N + 1 (data + $50 echo)
        lda #$00
        sta $40
        rts

*--- work variables + coefficients (v1 defaults) ------------------
_y      dfb 0
_d      dfb 0
Coef_y0 dfb $20             ; y0  (default: 32)
Coef_d0 dfb $03             ; d0  (default: 3)
Coef_dd dfb $01             ; dd  (default: 1)
