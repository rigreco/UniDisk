*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*
*  display.s — Apple II Monitor ROM entry points
*
*  PUT this file for standard display operations.
*  No code here — only EQU constants.
*
COut        equ $FDED   ; output char in A (bit7 set = normal video)
COUT1       equ $FDF0   ; output to screen only
CROut       equ $FD8E   ; carriage return
PRbyte      equ $FDDA   ; print A as 2 hex digits (always 2 chars)
PRBL2       equ $F94A   ; print X spaces
KEYIN       equ $FD1B   ; wait for keypress, return char in A
HOME        equ $FC58   ; clear screen, home cursor
