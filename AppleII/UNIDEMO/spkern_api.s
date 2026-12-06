*  Copyright (C) 2015,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*
*
*  spkern_api.s — SmartPort Kernel API (exported addresses)
*
*  PUT this file in any module that uses SPKERN.
*  SPKERN must be loaded at $6000 before calling any entry.
*

*  *** Entry points (jump table at $6000) ***
SP_INIT     equ $6000   ; finds the Protocol Converter (call once from STARTUP)
SP_DISPATCH equ $6003   ; SmartPort trampoline: JSR + inline cmd + dw params
SP_INITDEV  equ $6006   ; eject + set download address $0505 (current unit)
SP_READREG  equ $6009   ; STATUS StatusUNI → current unit buffer
SP_SCAN     equ $600C   ; scan units 1..7, fills SP_DEVCOUNT and SP_UNIT
SP_DIB      equ $600F   ; STATUS DIB → DIB_BUF (25B: name, type, blocks)
SP_WPCHK    equ $6012   ; Write-protect check (READ+WRITE test, TN#2)

*  *** Device info (set by SP_SCAN) ***
SP_ENT_LO   equ $6108   ; SmartPort entry lo (reloaded by SP_DISPATCH)
SP_ENT_HI   equ $6109   ; SmartPort entry hi (= $Cn, depends on the slot)
SP_DEVCOUNT equ $610A   ; number of devices found (PEEK 24842 from BASIC)
SP_UNIT     equ $610B   ; current unit (POKE 24843,N from BASIC to change)

*  *** Last result (copied by SP_READREG, any unit) ***
SP_ACC      equ $610C   ; last ACC read (after SP_READREG)
SP_XRES     equ $610D   ; last X
SP_YRES     equ $610E   ; last Y
SP_PRES     equ $610F   ; last P (bit0 = carry)

*  *** Per-unit buffers (for future parallel computation) ***
*  Formula: buffer for unit N = BUF_BASE + (N-1)*9
*           ACC = +3, X = +4, Y = +5, P = +6
BUF_BASE    equ $6110   ; buffer base (7 units × 9 bytes = $6110-$614E)
*  Unit 1: $6110  (ACC=$6113)
*  Unit 2: $6119  (ACC=$611C)
*  Unit 3: $6122  (ACC=$6125)
*  ...
*  Unit N: $6110 + (N-1)*9

*  *** DIB buffer (after SP_DIB) ***
DIB_BUF     equ $6150   ; 25 bytes ($6150-$6168)
*  +0     Status byte
*  +1..+3 Device size (3 bytes, lo first)
*  +4     ID string length
*  +5..+20 ID string (16 chars max)
*  +21    Device type ($01=disk)
*  +22    Device subtype ($00=UniDisk 3.5, $C0=Apple 3.5)
*  +23..+24 Firmware version (lo, hi)
*  BASIC: PEEK(24912+N) for field N

*  *** Write-protect check (after SP_WPCHK) ***
SP_WPRES    equ $6169   ; 0=writable, 1=protected, $FF=error (PEEK 24937)
SP_WPERR    equ $616A   ; SmartPort error code (PEEK 24938)
SP_WPBLK    equ $616B   ; block for the test (POKE 24939,blk)
