*
*  SPKERN.s — SmartPort Kernel for UniDisk 3.5
*
*  Loaded ONCE at $6000 by STARTUP, before any module.
*  Exposes 7 entry points through a fixed jump table at $6000.
*
*  Entry points:
*    $6000  SP_INIT    — finds the Protocol Converter (scans slots 7..1)
*    $6003  SP_DISPATCH— SmartPort trampoline: JSR + inline cmd + dw params
*    $6006  SP_INITDEV — eject + set download addr $0505 (current unit)
*    $6009  SP_READREG — STATUS StatusUNI → current unit buffer
*    $600C  SP_SCAN    — enumerates units 1..7; fills SP_DEVCOUNT and SP_UNIT
*    $600F  SP_DIB     — STATUS DIB → buffer $6150 (25B: name, type, blocks)
*    $6012  SP_WPCHK   — Write-protect check (READ+WRITE test, TN#2)
*
*  Device info (after SP_SCAN):
*    $610A  SP_DEVCOUNT — number of devices found (0 = none)
*    $610B  SP_UNIT     — selected unit (default = first found)
*                         POKE 24843, N from BASIC to change unit
*
*  Result buffer for unit N (after SP_READREG):
*    BUF_BASE + (N-1)*9 + 3  →  ACC     BUF_BASE = $6110
*    BUF_BASE + (N-1)*9 + 4  →  X       SP_ACC u.1 = $6113
*    BUF_BASE + (N-1)*9 + 5  →  Y       SP_ACC u.2 = $611C
*    BUF_BASE + (N-1)*9 + 6  →  P flags  ...
*
*  DIB buffer (after SP_DIB):
*    $6150+0     Status byte
*    $6150+1..+3 Device size (3 bytes, lo first)
*    $6150+4     ID string length
*    $6150+5..+20 ID string (16 chars max)
*    $6150+21    Device type ($01=disk)
*    $6150+22    Device subtype ($00=UniDisk 3.5, $C0=Apple 3.5)
*    $6150+23..+24 Firmware version (lo, hi)
*    BASIC: PEEK(24912+N) to read field N
*
*  Write-protect result (after SP_WPCHK):
*    $6169  SP_WPRES   0=writable, 1=protected, $FF=error
*    $616A  SP_WPERR   SmartPort error code (if error)
*    $616B  SP_WPBLK   Block number for the test (POKE 24939,blk from BASIC)
*
*  Build:   merlin32 SPKERN.s   (run from the directory holding the sources)
*  Deploy:  cp SPKERN SPKERN#066000
*           cadius ADDFILE UNIDEMO.po /UNIDEMO/ SPKERN#066000
*  BASIC:   BLOAD /UNIDEMO/SPKERN,A$6000 : CALL 24576 : CALL 24588
*
*  Copyright (C) 2014,2026  Riccardo Greco <rigreco.grc@gmail.com>
*  GPL v3 — https://www.gnu.org/licenses/gpl.html
*

        XC                      ; enable 65C02 opcodes
        PUT smartport           ; SmartPort/UniDisk constants

ZPTempL     equ $06             ; SmartPort entry lo (after FindPC)
ZPTempH     equ $07             ; SmartPort entry hi (= $Cn)

*--- internal dispatch address (used by _ScanDevs, _InitDev, _ReadReg)
DISP_ENTRY  equ $6003

*--- Fixed addresses: entry cache + device info ($6108)
SP_ENT_LO   equ $6108           ; SmartPort entry lo (saved by _FindPC)
SP_ENT_HI   equ $6109           ; SmartPort entry hi (= $Cn)
SP_DEVCOUNT equ $610A           ; number of devices found by SP_SCAN
SP_UNIT     equ $610B           ; current unit (default=1; POKE from BASIC)

*--- Last result (copied by _ReadReg after STATUS UNI)
SP_LACC     equ $610C           ; last ACC (any unit)
SP_LX       equ $610D           ; last X
SP_LY       equ $610E           ; last Y
SP_LP       equ $610F           ; last P (bit0=carry)

*--- Result buffers base ($6110): 7 units × 9 bytes = 63 bytes
BUF_BASE    equ $6110

*--- DIB buffer ($6150): 25 bytes (after SP_DIB)
DIB_BUF     equ $6150

*--- Write-protect check results ($6169)
SP_WPRES    equ $6169           ; 0=writable, 1=protected, $FF=error
SP_WPERR    equ $616A           ; SmartPort error code
SP_WPBLK    equ $616B           ; block number for the test (POKE from BASIC)

*--- WP check temporary buffer (512B, high in RAM — not in the SPKERN area)
WP_RDBUF    equ $9600           ; temporary buffer for the READ/WRITE test

*==============================================================
*  JUMP TABLE — fixed entry points ($6000-$6014)
*==============================================================
        org $6000

        jmp _FindPC             ; $6000 = SP_INIT
        jmp _Dispatch           ; $6003 = SP_DISPATCH
        jmp _InitDev            ; $6006 = SP_INITDEV
        jmp _ReadReg            ; $6009 = SP_READREG
        jmp _ScanDevs           ; $600C = SP_SCAN
        jmp _GetDIB             ; $600F = SP_DIB
        jmp _WPCheck            ; $6012 = SP_WPCHK

*==============================================================
*  _FindPC — scans slots 7..1 looking for the SmartPort signature
*  Output: ZPTempL/H + SP_ENT_LO/HI = entry SmartPort
*          carry clear = found, carry set = not found
*==============================================================
_FindPC
        ldx #7
        lda #$C7
        sta ZPTempH
        lda #$00
        sta ZPTempL

:nextslot
        ldy #7
:again
        lda (ZPTempL),y
        cmp _SigTab,y
        beq :maybe
        dec ZPTempH
        dex
        bne :nextslot
        sec                     ; not found
        rts

:maybe
        dey
        dey
        bpl :again

*  Found: SmartPort entry = byte@($CnFF) + 3
        lda #$FF
        sta ZPTempL
        ldy #0
        lda (ZPTempL),y         ; reads $CnFF = ProDOS entry offset
        clc
        adc #3                  ; SmartPort = ProDOS + 3
        sta ZPTempL
        sta SP_ENT_LO           ; save a stable copy (immune to ProDOS clobbering)
        lda ZPTempH
        sta SP_ENT_HI
        clc
        rts

_SigTab
        dfb $FF,$20,$FF,$00
        dfb $FF,$03,$FF,$00

*==============================================================
*  _Dispatch — reloads ZP from the stable cache, then jumps to SmartPort
*  Compatible with the inline-parameter convention:
*    stack → return addr - 1 → points to the cmd byte
*    SmartPort reads cmd + dw param from the caller's inline code
*==============================================================
_Dispatch
        lda SP_ENT_LO           ; reload entry (protected from clobbering)
        sta ZPTempL
        lda SP_ENT_HI
        sta ZPTempH
        jmp (ZPTempL)           ; jump to SmartPort

*==============================================================
*  _ScanDevs — enumerates SmartPort devices (units 1..7)
*  STATUS DIB for each unit; stops at the first error.
*  (SmartPort numbers units sequentially from 1: first error = end)
*  Output: SP_DEVCOUNT = number found
*          SP_UNIT     = first found (default; POKE to change)
*  Note:   uses BUF_BASE as DIB scratch (ok: init phase)
*==============================================================
_ScanDevs
        lda #0
        sta SP_DEVCOUNT
        sta SP_UNIT             ; 0 = no device yet
        lda #1
        sta _ScanUnit           ; start scanning from unit 1

:loop
        lda _ScanUnit
        cmp #8                  ; max unit 7
        bcs :done
        sta _ScanDIBPB+1        ; patch unit byte in the scan param block
        jsr DISP_ENTRY
        dfb StatusCmd
        dw  _ScanDIBPB
        bcs :done               ; SmartPort error = end of chain
        inc SP_DEVCOUNT
        lda SP_UNIT
        bne :next               ; already have a default
        lda _ScanUnit
        sta SP_UNIT             ; first found = selected default
:next
        inc _ScanUnit
        jmp :loop
:done
        rts

*==============================================================
*  _InitDev — eject + set download addr $0505
*  Patches the unit byte from SP_UNIT before dispatch
*==============================================================
_InitDev
        lda SP_UNIT
        sta _EjectPB+1          ; patch Eject unit byte
        sta _SetAddrPB+1        ; patch SetAddr unit byte
        jsr DISP_ENTRY          ; Eject
        dfb ControlCmd
        dw  _EjectPB
        jsr DISP_ENTRY          ; SetAddr $0505
        dfb ControlCmd
        dw  _SetAddrPB
        rts

*==============================================================
*  _ReadReg — reads UniDisk registers → current unit buffer
*  Buffer addr = BUF_BASE + (SP_UNIT - 1) * 9
*  Patches the unit byte and buffer ptr in _DParmsRR before dispatch
*==============================================================
_ReadReg
        lda SP_UNIT
        sta _DParmsRR+1         ; patch unit byte
*  Compute buffer addr: (SP_UNIT-1)*9 + BUF_BASE
*  uses ZPTempL as temp (safe: _Dispatch reloads it from SP_ENT_LO)
        sec
        sbc #1                  ; A = SP_UNIT - 1 (0-based)
        sta ZPTempL             ; save for ×9
        asl                     ; ×2
        asl                     ; ×4
        asl                     ; ×8
        adc ZPTempL             ; ×8 + ×1 = ×9  (max: 6*9=54, no carry)
        adc #<BUF_BASE          ; + base lo ($10)
        sta _DParmsRR+2         ; buffer lo
        lda #>BUF_BASE          ; base hi ($61)
        adc #0                  ; propagate any carry
        sta _DParmsRR+3         ; buffer hi
        jsr DISP_ENTRY
        dfb StatusCmd
        dw  _DParmsRR

*  Copy ACC/X/Y/P from the unit-specific buffer to the "last result" area
*  (carry preserved: LDA/STA/INY do not touch C)
        lda _DParmsRR+2
        sta ZPTempL
        lda _DParmsRR+3
        sta ZPTempH
        ldy #3
        lda (ZPTempL),y
        sta SP_LACC
        iny
        lda (ZPTempL),y
        sta SP_LX
        iny
        lda (ZPTempL),y
        sta SP_LY
        iny
        lda (ZPTempL),y
        sta SP_LP
        rts

*==============================================================
*  Data section — non-fixed addresses (referenced by label only)
*==============================================================

*--- STATUS UNI param block (unit+buffer patched by _ReadReg)
_DParmsRR
        dfb 3
        dfb 1                   ; unit (patched by _ReadReg)
        dw  BUF_BASE            ; buffer (patched by _ReadReg)
        dfb StatusUNI

*--- STATUS DIB scan param block (_ScanUnit patched by _ScanDevs)
_ScanDIBPB
        dfb 3
_ScanUnit
        dfb 1                   ; unit byte (patched by _ScanDevs)
        dw  BUF_BASE            ; scratch: uses the buffer area (ok in init)
        dfb StatusDIB

*--- Eject control list
_EjectCNTL
        dw  $0000

*--- Eject param block (unit patched by _InitDev)
_EjectPB
        dfb 3
        dfb 1                   ; unit (patched by _InitDev)
        dw  _EjectCNTL
        dfb Eject

*==============================================================
*  Data section at fixed addresses
*==============================================================
        DS  $6108-*,0           ; zero-fill up to $6108

*--- SmartPort entry cache + device info ($6108, 4 bytes)
_SPEntryLO
        dfb 0                   ; $6108 = SP_ENT_LO
_SPEntryHI
        dfb 0                   ; $6109 = SP_ENT_HI
_SPDevCount
        dfb 0                   ; $610A = SP_DEVCOUNT
_SPUnit
        dfb 1                   ; $610B = SP_UNIT (default=1)
_SPLastACC
        dfb 0                   ; $610C = SP_LACC (last ACC)
_SPLastX
        dfb 0                   ; $610D = SP_LX
_SPLastY
        dfb 0                   ; $610E = SP_LY
_SPLastP
        dfb 0                   ; $610F = SP_LP

        DS  $6110-*,0           ; zero-fill up to $6110

*--- Result buffers: 7 units × 9 bytes ($6110-$614E)
*    Format for each unit:
*      +0 status  +1 err  +2 retry
*      +3 ACC     +4 X    +5 Y    +6 P (bit0=carry)
*      +7 ext_hi  +8 ext
*    SP_ACC unit N = $6110 + (N-1)*9 + 3
_BufBase
        ds  63,0

        DS  $6150-*,0           ; zero-fill up to $6150

*--- DIB buffer: 25 bytess ($6150-$6168)
*    +0     Status byte
*    +1..+3 Device size (3 bytes, lo first)
*    +4     ID string length (0-16)
*    +5..+20 ID string (ASCII, 16 chars max)
*    +21    Device type ($01=disk)
*    +22    Device subtype ($00=UniDisk 3.5, $C0=Apple 3.5)
*    +23..+24 Firmware version (lo, hi)
_DIBBuf
        ds  25,0

*--- Write-protect check results ($6169-$616B)
_WPRes  dfb 0                   ; $6169 = 0:writable, 1:protected, $FF:error
_WPErr  dfb 0                   ; $616A = SmartPort error code
_WPBlk  dfb 8                   ; $616B = block for the test (default=8)

*==============================================================
*  Extended code — routines added after the fixed data
*  (the JMPs in the jump table point here)
*==============================================================

*==============================================================
*  _GetDIB — STATUS DIB for the current unit (TN#1)
*  Output: DIB_BUF ($6150, 25 bytes) with device info
*          carry clear = ok, carry set = error (A = code)
*==============================================================
_GetDIB
        lda SP_UNIT
        sta _DIBPB+1            ; patch unit byte
        jsr DISP_ENTRY
        dfb StatusCmd
        dw  _DIBPB
        rts                     ; carry preserved by SmartPort

*==============================================================
*  _WPCheck — Write-protect check (TN#2 workaround)
*  Input:  SP_UNIT = unit, SP_WPBLK ($616B) = block for the test
*  Output: SP_WPRES ($6169) = 0 writable, 1 protected, $FF error
*          SP_WPERR ($616A) = error code SmartPort
*  Method: READ block → WRITE same data → check error $2B
*==============================================================
_WPCheck
        lda #0
        sta SP_WPRES
        sta SP_WPERR

*--- Patch unit and block in both param blocks
        lda SP_UNIT
        sta _WPReadPB+1
        sta _WPWritePB+1
        lda SP_WPBLK
        sta _WPRBlk
        sta _WPWBlk

*--- Step 1: READ block
        jsr DISP_ENTRY
        dfb ReadCmd
        dw  _WPReadPB
        bcc :wpReadOk
*--- READ failed
        sta SP_WPERR
        lda #$FF
        sta SP_WPRES
        rts

:wpReadOk
*--- Step 2: WRITE same data (shared buffer WP_RDBUF)
        jsr DISP_ENTRY
        dfb WriteCmd
        dw  _WPWritePB
        bcc :wpWritable

*--- WRITE failed — check error
        sta SP_WPERR
        cmp #$2B                ; $2B = write-protected
        bne :wpOther
        lda #1
        sta SP_WPRES            ; 1 = write-protected
        rts

:wpOther
        lda #$FF
        sta SP_WPRES            ; $FF = other error
        rts

:wpWritable
        lda #0
        sta SP_WPRES            ; 0 = writable
        rts

*==============================================================
*  Param blocks for the extended routines
*==============================================================

*--- STATUS DIB param block (unit patched by _GetDIB)
_DIBPB
        dfb 3
        dfb 1                   ; unit (patched by _GetDIB)
        dw  DIB_BUF             ; buffer = $6150
        dfb StatusDIB

*--- WP READ param block
_WPReadPB
        dfb 3
        dfb 1                   ; unit (patched)
        dw  WP_RDBUF            ; buffer $9600
_WPRBlk dfb $08,$01,$00         ; block (lo, mid, hi)

*--- WP WRITE param block (same data, same block)
_WPWritePB
        dfb 3
        dfb 1                   ; unit (patched)
        dw  WP_RDBUF            ; buffer $9600 (data just read)
_WPWBlk dfb $08,$01,$00         ; block (lo, mid, hi)

*--- SetAddr control list ($0505) — moved here to save space
_SetAddrCNTL
        dfb $02,$00             ; list length = 2 bytes
        dfb $05,$05             ; target address = $0505

*--- SetAddr param block (unit patched by _InitDev)
_SetAddrPB
        dfb 3
        dfb 1                   ; unit (patched by _InitDev)
        dw  _SetAddrCNTL
        dfb SetDWLoad
