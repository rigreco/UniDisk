*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*
*  smartport.s — SmartPort / UniDisk 3.5 constants
*  Include this file (PUT smartport) in all UniDisk modules.
*
*  SmartPort command codes
StatusCmd   equ 0       ; STATUS command
ReadCmd     equ 1       ; READ 512-byte block from disk
WriteCmd    equ 2       ; WRITE 512-byte block to disk
ControlCmd  equ 4       ; CONTROL command
*
*  Status codes (parameter 3 of STATUS call)
StatusDIB   equ 3       ; Get Device Info Block
StatusUNI   equ 5       ; Get UniDisk CPU registers
*
*  Control codes (parameter 3 of CONTROL call)
Eject       equ 4       ; Eject disk
Run         equ 5       ; Execute downloaded program
SetDWLoad   equ 6       ; Set download target address
DWLoad      equ 7       ; Download bytes to UniDisk
*
*  SmartPort signature offsets (relative to $Cn00)
*  Slot N: $Cn01=$20, $Cn03=$00, $Cn05=$03, $Cn07=$00
*  Entry SmartPort = $Cn00 + 3 + byte_at($CnFF)
*
*  UniDisk STATUS $05 result buffer layout (9 bytes):
*    +0  status byte (0 = OK)
*    +1  error code
*    +2  retries
*    +3  Accumulator
*    +4  X register
*    +5  Y register
*    +6  P (processor status)
*    +7  hi byte (extended)
