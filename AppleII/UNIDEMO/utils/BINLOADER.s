*=================================================
*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
* BINLOADER - Binary file receiver via serial
* For Apple IIc with 6551 ACIA (port 2, modem)
*
* Usage: BRUN BINLOADER
* Then send from Mac: [ADDR_LO][ADDR_HI][SIZE_LO][SIZE_HI][DATA...]
*
* The loader reads the 4-byte header, then receives
* exactly SIZE bytes and stores them at ADDR.
* Returns to BASIC/Monitor when complete.
*=================================================

         ORG $300

*-------------------------------------------------
* Zero page variables
*-------------------------------------------------
DEST     EQU $06        ; Destination pointer (2 bytes)
SIZE     EQU $08        ; Bytes remaining counter (2 bytes)

*-------------------------------------------------
* Apple IIc 6551 ACIA - Port 2 (Modem)
*-------------------------------------------------
ACIA_DATA EQU $C0A8     ; Data register (read/write)
ACIA_STAT EQU $C0A9     ; Status register (read)
* Bit 3 of status = RDRF (Receive Data Register Full)

*=================================================
* Main program
*=================================================
START
* Read destination address (2 bytes: low, high)
         JSR GETBYTE
         STA DEST       ; Address low byte
         JSR GETBYTE
         STA DEST+1     ; Address high byte

* Read file size (2 bytes: low, high)
         JSR GETBYTE
         STA SIZE       ; Size low byte
         JSR GETBYTE
         STA SIZE+1     ; Size high byte

*-------------------------------------------------
* Main receive loop
*-------------------------------------------------
LOOP     LDA SIZE       ; Check if SIZE = 0
         ORA SIZE+1
         BEQ DONE       ; If zero, we're done

         JSR GETBYTE    ; Read one byte from serial
         LDY #$00
         STA (DEST),Y   ; Store at destination

* Increment destination pointer
         INC DEST
         BNE DECSIZE
         INC DEST+1

* Decrement size counter (16-bit)
DECSIZE  LDA SIZE
         BNE :SKIP
         DEC SIZE+1
:SKIP    DEC SIZE

         JMP LOOP       ; Continue receiving

*-------------------------------------------------
* Transfer complete - return to caller
*-------------------------------------------------
DONE     RTS

*=================================================
* GETBYTE - Read one byte from serial port
* Waits for RX data available, then reads it
* Returns: byte in A register
*=================================================
GETBYTE  LDA ACIA_STAT  ; Read status register
         AND #$08       ; Bit 3 = RDRF (data ready)
         BEQ GETBYTE    ; Loop until data ready
         LDA ACIA_DATA  ; Read the data byte
         RTS
