*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*
*  input.s — interface for BASIC <-> assembly data exchange
*
*  BASIC POKEs operands before CALL $8000, reads result after.
*  N1/N2 operands: upper ZP ($FA-$FD) — safe, written by BASIC before CALL.
*  RESULT/CARRY:  in SPKERN area ($6200+) — ZP $F8/$FF is used by Applesoft
*                 as JTEMP (internal JSR vector), clobbered after CALL.
*
*  1-byte usage (BASIC):
*    POKE 250,N1 : POKE 252,N2
*    CALL 32768
*    R = PEEK(25088) : C = PEEK(25090)
*
*  2-byte usage (BASIC):
*    POKE 250,N1LO : POKE 251,N1HI
*    POKE 252,N2LO : POKE 253,N2HI
*    CALL 32768
*    R = PEEK(25088) + PEEK(25089)*256
*
*  Results (read by BASIC after CALL — outside ZP to avoid Applesoft JTEMP clobbering)
RESULT_LO   equ $6200   ; result lo byte  (PEEK 25088)
RESULT_HI   equ $6201   ; result hi byte  (PEEK 25089)
CARRY_FLG   equ $6202   ; carry/overflow  (PEEK 25090)
OP_CODE     equ $6203   ; execution flag  (PEEK 25091) — was $FE, moved
*  Operands (written by BASIC before CALL — ZP is ok, not read afterwards)
N1_LO       equ $FA     ; operand 1 lo    (POKE 250)
N1_HI       equ $FB     ; operand 1 hi    (POKE 251)
N2_LO       equ $FC     ; operand 2 lo    (POKE 252)
N2_HI       equ $FD     ; operand 2 hi    (POKE 253)
