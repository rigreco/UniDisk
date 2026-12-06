*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*
*  payload_1byte.s — UniDisk 65C02: addizione 1-byte (X + Y → A)
*
*  PUT this file inside the DLOAD_CNTL block of the calling module.
*  It is downloaded to $0505 on the UniDisk and executed with X=N1, Y=N2.
*
*  10 bytes — entry $0505:
*    stx $C0       ; save N1 (from register X)
*    sty $C1       ; save N2 (from register Y)
*    clc
*    lda $C0       ; load N1
*    adc $C1       ; A = N1 + N2  (flag C = overflow)
*    rts           ; return: A=result, P=flags
*
        dfb $86,$C0     ; stx $C0
        dfb $84,$C1     ; sty $C1
        dfb $18         ; clc
        dfb $A5,$C0     ; lda $C0
        dfb $65,$C1     ; adc $C1
        dfb $60         ; rts
