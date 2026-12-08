*  Copyright (C) 2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*  UCMD.s — host for the command-level hook ($0087)
*  org $8000 — BRUN from BASIC, driven by POKE 250,mode : CALL 32768
*
*  Downloads the UCMDPL payload ($0505), installs the hook, and issues
*  the CUSTOM SmartPort commands $06/$07 (unused Open/Close slots). The
*  command's own reply carries the data back (one round trip, no
*  floppy) — the advantage over Execute or the 512-byte channel.
*
*  MODE (POKE 250,mode):
*    0 = SETUP   : SetAddr $0505 + Download payload + Install hook
*    1 = SIG     : command $06 -> signature $CE,$E1,$19,$85 in RES[0..3]
*    2 = PARA    : command $07 -> 200 parabola bytes in PARA_BUF
*                  (+ echo of byte $50 in RES+7 — 1-RT input probe)
*    3 = RESTORE : uninstalls the hook ($0088/$0089 restored)
*    4 = SETPAR  : Execute SetParams with A=y0($FB) X=d0($FC) Y=dd($FD)
*
*  RES ($8800):  +0 marker/1st sig byte · +4 err code · +5 done · +6 err
*                flag (1=err) · +7 echo of byte $50 (input probe)
*  The payload persists in RAM: SETUP once, then SIG/PARA at will.
*  Changing unit: run SETUP again (POKE 24843,N).

        XC
        PUT ../../UNIDEMO/spkern_api
        PUT ../../UNIDEMO/smartport
        PUT UCMDPLN             ; PAY_LEN (generated)

MODE    equ $FA             ; POKE 250,mode (safe for POKE->CALL)
PARA_N  equ 200             ; parabola points (must match the payload)
PARA_BUF equ $8600          ; $07 reply (200 bytes + $50 echo)
SIG_BUF equ $8700           ; $06 reply (4 bytes)
RES     equ $8800           ; result area for BASIC
SETPARAMS equ $050B         ; SetParams entry in the payload vector

        org $8000

*--- patch the current unit into every param block ---
        lda SP_UNIT
        sta _SetAddrPB+1
        sta _DownPB+1
        sta _ExePB+1
        sta _SigPB+1
        sta _ParaPB+1

*--- clear result flag ---
        lda #$00
        sta RES+6

*--- dispatch on MODE ---
        lda MODE
        bne :n0
        jmp _setup
:n0     cmp #$01
        bne :n1
        jmp _doSig
:n1     cmp #$02
        bne :n2
        jmp _doPara
:n2     cmp #$03
        bne :n3
        jmp _restore
:n3     jmp _setParams

*==============================================================
* MODE 0 — Download payload + Install hook
*==============================================================
_setup
        jsr SP_DISPATCH         ; SetAddr $0505
        dfb ControlCmd
        dw  _SetAddrPB
        jsr SP_DISPATCH         ; Download 165 bytes
        dfb ControlCmd
        dw  _DownPB
        lda #$05                ; Execute Install ($0505)
        sta _Exe_PCLO
        lda #$05
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        lda #$FF
        sta RES                 ; marker setup ok
        rts

*==============================================================
* MODE 1 — custom command $06 (bring-up signature)
*==============================================================
_doSig
*       Clears the signature BEFORE the command (UNIDEMO6). Before, if
*       the drive had no hook (or the command did not fill the reply),
*       SIG_BUF kept the previous call's signature -> false "HOOK WORKS".
        stz SIG_BUF
        stz SIG_BUF+1
        stz SIG_BUF+2
        stz SIG_BUF+3
        jsr SP_DISPATCH
        dfb $06
        dw  _SigPB
        bcs _err
        ldx #$03                ; copy 4 signature bytes -> RES
:cp     lda SIG_BUF,x
        sta RES,x
        dex
        bpl :cp
        rts

*==============================================================
* MODE 2 — custom command $07 (batch parabola, 200 bytes)
*==============================================================
_doPara
        jsr SP_DISPATCH
        dfb $07
        dw  _ParaPB
        bcs _err
        lda PARA_BUF            ; first byte as marker
        sta RES
        lda PARA_BUF+PARA_N     ; echo of byte $50 (1-RT input probe)
        sta RES+7
        lda #$FF
        sta RES+5               ; "done"
        rts

*==============================================================
* MODE 3 — Restore (uninstall hook)
*==============================================================
_restore
        lda #$08                ; Execute Restore ($0508 in the vector)
        sta _Exe_PCLO
        lda #$05
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        lda #$FF
        sta RES
        rts

*==============================================================
* MODE 4 — SetParams: coefficients via Execute (A=y0 X=d0 Y=dd)
*==============================================================
_setParams
        lda $FB                 ; y0  -> A in the control list
        sta _Exe_A
        lda $FC                 ; d0  -> X
        sta _Exe_X
        lda $FD                 ; dd  -> Y
        sta _Exe_Y
        lda #<SETPARAMS         ; PC = $050B (SetParams entry)
        sta _Exe_PCLO
        lda #>SETPARAMS
        sta _Exe_PCHI
        jsr SP_DISPATCH
        dfb ControlCmd
        dw  _ExePB
        lda #$FF
        sta RES
        rts

*--- SmartPort error ---
_err
        sta RES+4               ; error code
        lda #$01
        sta RES+6               ; error flag
        rts

*==============================================================
* Param blocks
*==============================================================
*=== SetAddr $0505 ===
_SetAddrPB
        dfb 3,1
        dw  _SetAddrD
        dfb SetDWLoad
_SetAddrD
        dfb $02,$00,$05,$05

*=== Download payload (PAY_LEN byte inline) ===
_DownPB
        dfb 3,1
        dw  _DloadD
        dfb DWLoad
_DloadD
        dfb PAY_LEN,$00
* --- UCMDPL payload: bytes generated by gen_inline.py ---
        PUT UCMDPLI

*=== Execute (Run) ===
_ExePB
        dfb 3,1
        dw  _ExeD
        dfb Run
_ExeD
        dfb $06,$00             ; control list = 6 bytes
_Exe_A  dfb $00                 ; A  (= y0 in SetParams)
_Exe_X  dfb $00                 ; X  (= d0)
_Exe_Y  dfb $00                 ; Y  (= dd)
        dfb $00                 ; P
_Exe_PCLO dfb $05              ; PC lo (exec addr)
_Exe_PCHI dfb $05              ; PC hi

*=== Command $06 (signature) ===
_SigPB
        dfb 3,1
        dw  SIG_BUF             ; the reply lands here (CMDBuffer)
        dfb $00,$00,$00         ; filler (input not used in v1)

*=== Command $07 (parabola) ===
*    The byte after the buffer pointer is the command packet's
*    "sub-code" slot -> it should land at $50 in the drive. Sentinel
*    $5A: if the drive echoes it (RES+7=$5A=90) 1-round-trip input works.
_ParaPB
        dfb 3,1
        dw  PARA_BUF
        dfb $5A,$00,$00
