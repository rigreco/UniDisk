*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*
*  rwchannel.s — Constants shared by the 512B-channel (RW) modules
*
*  USE this file in any RW module that uses WRITE/READ channel.
*  These constants define the layout of the host-side buffers.
*
*  Note: the classic RW modules (UADD, UADD2, UNADDN, UFPMATH, UCPE)
*  define these constants locally. The new modules use this file.
*

*  Block number for the WRITE/READ test (BASIC: POKE 246,blk)
TEST_BLK    equ $F6         ; ZP $F6 — disk block number for I/O

*  Host-side buffers (in Apple II RAM, above the module at $8000)
WR_BUF      equ $8400       ; 512B — data to write (BASIC POKE $8400+)
RD_BUF      equ $8600       ; 512B — data read (BASIC PEEK $8600+)
RES         equ $8800       ; results/error flag (BASIC PEEK $8800+)

*  SmartPort Character commands (Mac disk access — TN#4)
CharReadCmd  equ $08        ; Character READ — 524B Mac block (512+12 tag)
CharWriteCmd equ $09        ; Character WRITE — 524B Mac block
