#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Riccardo Greco — UniDisk 3.5 Mac Disk Writer
# See LICENSE for full GPL v3 text.
"""
mac-image-writer.py — Write Mac 400K/800K disk image to real floppy
via Apple IIc serial + UMACDK CharWRITE + BINLOADER

Usage:
  # Analyze image only
  python3 mac-image-writer.py IMAGE.dsk

  # Write to UniDisk via serial
  python3 mac-image-writer.py IMAGE.dsk --write --port /dev/cu.usbserial-XXXX

  # Dump block N (hex)
  python3 mac-image-writer.py IMAGE.dsk --dump N

Supported formats:
  .dsk / .img   Raw (409600 or 819200 bytes)
  .image / .dc42  DiskCopy 4.2 (84-byte header + data + tags)

Serial protocol (BINLOADER + UMACDK):
  For each block 0..N-1:
    1. Apple IIc sends READY ($15)
    2. Host sends: [0x00 0x84 0x0C 0x02] + 524 bytes (12 tag + 512 data)
    3. Apple IIc (BINLOADER) receives 524B into WR_BUF=$8400
    4. Apple IIc (UMACDK CMD 4) writes block via CharWRITE
    5. Apple IIc sends ACK ($06) or NAK ($15)
    6. Host retries on NAK (up to MAX_RETRY times)

Requires on Apple IIc: MACWRITE.BAS running (from the UNIDEMO disk)
"""

import sys
import struct
import os
import time
import glob
import select
import termios
import subprocess
from pathlib import Path

# ──────────────────────────────────────────────────────────────────────────
# Protocol constants
# ──────────────────────────────────────────────────────────────────────────
# BINLOADER header: loads 524B into WR_BUF=$8400
# Format: [addr_lo, addr_hi, size_lo, size_hi]
BINLOADER_HDR      = bytes([0x00, 0x84, 0x0C, 0x02])
ACK                = 0x06
NAK                = 0x15
READY              = 0x15
MAX_RETRY          = 3
READY_TIMEOUT_SEC  = 3.0
RESP_TIMEOUT_SEC   = 8.0
READY_GUARD_SEC    = 0.006   # brief guard after READY, before sending packet
IMAGE_SUFFIXES     = ('.dsk', '.img', '.image', '.dc42')
SCRIPT_DIR         = Path(__file__).resolve().parent

MIN_PYTHON         = (3, 8)


# ──────────────────────────────────────────────────────────────────────────
# Dependency check
# ──────────────────────────────────────────────────────────────────────────
def check_python_version():
    """Abort with a clear message if Python is too old."""
    if sys.version_info < MIN_PYTHON:
        print(f"ERROR: Python {MIN_PYTHON[0]}.{MIN_PYTHON[1]}+ required "
              f"(you have {sys.version_info.major}.{sys.version_info.minor}).")
        print()
        print("Install a recent Python 3 from https://www.python.org/downloads/")
        print("or via Homebrew:  brew install python3")
        sys.exit(1)


def check_and_install_pyserial():
    """
    Check if pyserial is available.
    If not, offer to install it automatically, or continue with the built-in
    termios fallback (works on macOS/Linux without any extra packages).
    """
    try:
        import serial  # noqa: F401
        return  # already installed
    except ImportError:
        pass

    print("──────────────────────────────────────────────────────────")
    print("  pyserial not found")
    print()
    print("  pyserial provides the most reliable serial communication.")
    print("  The built-in fallback (termios) will be used if you skip")
    print("  installation, but pyserial is recommended.")
    print()
    print("  To install now, run:")
    print("    pip3 install pyserial")
    print()
    try:
        ans = input("  Install pyserial now? [Y/n]: ").strip().lower()
    except (EOFError, KeyboardInterrupt):
        ans = "n"

    if ans in ("", "y", "yes"):
        print()
        print("  Installing pyserial...")
        result = subprocess.run(
            [sys.executable, "-m", "pip", "install", "pyserial"],
            capture_output=False
        )
        if result.returncode == 0:
            print("  pyserial installed successfully.")
        else:
            print()
            print("  Installation failed. Continuing with built-in fallback.")
            print("  If the transfer is unreliable, install manually:")
            print("    pip3 install pyserial")
    else:
        print()
        print("  Skipped. Using built-in serial fallback (termios).")
    print("──────────────────────────────────────────────────────────")
    print()


# ──────────────────────────────────────────────────────────────────────────
# Serial back-ends
# ──────────────────────────────────────────────────────────────────────────
class PosixSerialFallback:
    """Minimal serial via termios for macOS/Linux (no pyserial needed)."""

    BAUD_TO_TERM = {
        300:    getattr(termios, "B300",    None),
        1200:   getattr(termios, "B1200",   None),
        2400:   getattr(termios, "B2400",   None),
        4800:   getattr(termios, "B4800",   None),
        9600:   getattr(termios, "B9600",   None),
        19200:  getattr(termios, "B19200",  None),
        38400:  getattr(termios, "B38400",  None),
        57600:  getattr(termios, "B57600",  None),
        115200: getattr(termios, "B115200", None),
    }

    def __init__(self, port, baud, timeout=0):
        speed = self.BAUD_TO_TERM.get(baud)
        if speed is None:
            supported = [str(k) for k, v in sorted(self.BAUD_TO_TERM.items()) if v is not None]
            raise ValueError(
                f"Baud rate {baud} not supported by fallback. "
                f"Supported: {', '.join(supported)}"
            )

        self.fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
        self.timeout = float(timeout)

        attrs = termios.tcgetattr(self.fd)
        attrs[0] = 0                                                  # iflag
        attrs[1] = 0                                                  # oflag
        attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL      # cflag
        attrs[3] = 0                                                  # lflag
        attrs[6][termios.VMIN]  = 0
        attrs[6][termios.VTIME] = 0

        if hasattr(termios, "cfsetispeed"):
            termios.cfsetispeed(attrs, speed)
            termios.cfsetospeed(attrs, speed)
        else:
            attrs[4] = speed
            attrs[5] = speed

        termios.tcsetattr(self.fd, termios.TCSANOW, attrs)
        termios.tcflush(self.fd, termios.TCIOFLUSH)

    def reset_input_buffer(self):
        self._drain_input(0.01)

    def _drain_input(self, timeout):
        end = time.time() + timeout
        while time.time() < end:
            r, _, _ = select.select([self.fd], [], [], 0)
            if not r:
                time.sleep(0.001)
                continue
            try:
                if not os.read(self.fd, 4096):
                    break
            except BlockingIOError:
                break

    def read(self, n=1):
        if n <= 0:
            return b""
        t = max(self.timeout, 0.0)
        r, _, _ = select.select([self.fd], [], [], t)
        if not r:
            return b""
        try:
            return os.read(self.fd, n)
        except BlockingIOError:
            return b""

    def write(self, data):
        total = 0
        ln = len(data)
        while total < ln:
            _, w, _ = select.select([], [self.fd], [], 1.0)
            if not w:
                continue
            n = os.write(self.fd, data[total:])
            total += n
        return total

    def close(self):
        if self.fd is not None:
            os.close(self.fd)
            self.fd = None


def open_serial_port(port, baud, timeout=0):
    """Open serial port: pyserial if available, otherwise termios fallback."""
    try:
        import serial as _serial
        return _serial.Serial(port, baud, timeout=timeout), "pyserial"
    except ImportError:
        return PosixSerialFallback(port, baud, timeout=timeout), "termios"


# ──────────────────────────────────────────────────────────────────────────
# Port helpers
# ──────────────────────────────────────────────────────────────────────────
def normalize_port(port):
    """On macOS prefer /dev/cu.* over /dev/tty.* for outbound serial."""
    if port.startswith('/dev/tty.'):
        cu = '/dev/cu.' + port[len('/dev/tty.'):]
        if os.path.exists(cu):
            print(f"Note: using {cu} instead of {port} (macOS cu.* preferred)")
            return cu
    return port


def list_serial_ports():
    """Return likely serial ports on macOS, sorted."""
    pats = (
        "/dev/cu.usbserial*",
        "/dev/cu.usbmodem*",
        "/dev/cu.SLAB_USBtoUART*",
        "/dev/cu.wchusbserial*",
    )
    out = []
    for p in pats:
        out.extend(glob.glob(p))
    return sorted(set(out))


def pick_default_port():
    ports = list_serial_ports()
    if ports:
        return ports[0]
    return "/dev/cu.usbserial"


# ──────────────────────────────────────────────────────────────────────────
# Image helpers
# ──────────────────────────────────────────────────────────────────────────
def list_images(folder: Path):
    imgs = []
    for p in folder.iterdir():
        if p.is_file() and p.suffix.lower() in IMAGE_SUFFIXES:
            imgs.append(p)
    return sorted(imgs, key=lambda p: p.name.lower())


def resolve_image(image_arg):
    """Find image to use: explicit argument or auto-detect from script dir."""
    if image_arg:
        p = Path(image_arg).expanduser()
        cands = [p]
        if not p.is_absolute():
            cands.append(Path.cwd() / p)
            cands.append(SCRIPT_DIR / p)
        for c in cands:
            if c.exists() and c.is_file():
                return c.resolve()
        raise FileNotFoundError(f"Image not found: {image_arg}")

    local = list_images(SCRIPT_DIR)
    if len(local) == 1:
        print(f"Auto-detected image: {local[0].name}")
        return local[0]
    if len(local) > 1:
        print("Multiple images found next to the script:")
        for p in local:
            print(f"  - {p.name}")
        print("Specify the file as the first argument or use --image FILE")
        sys.exit(2)

    cwd = list_images(Path.cwd())
    if len(cwd) == 1:
        print(f"Auto-detected image in current directory: {cwd[0].name}")
        return cwd[0]

    raise FileNotFoundError(
        "No disk image found (.dsk/.img/.image/.dc42). "
        "Place the image in the same folder as this script, or pass it as an argument."
    )


# ──────────────────────────────────────────────────────────────────────────
# Usage
# ──────────────────────────────────────────────────────────────────────────
def print_usage():
    sn = Path(sys.argv[0]).name
    print(f"Usage: python3 {sn} [image] [options]")
    print()
    print("Options:")
    print("  --image FILE     Specify disk image (alternative to positional argument)")
    print("  --write          Write to UniDisk via serial")
    print("  --port DEV       Serial port (default: auto-detect /dev/cu.usbserial*)")
    print("  --baud N         Baud rate (default: 115200)")
    print("  --dc42           Force DiskCopy 4.2 parsing")
    print("  --analyze        Analyze image only, no output")
    print("  --dump N         Hex-dump block N (524 bytes: 12 tag + 512 data)")
    print("  --send-block N   Send one block to BINLOADER/MACCHECK")
    print("  --raw-out FILE   Write all blocks (524B each) to file")
    print("  --list-ports     List compatible serial ports")
    print("  --list-images    List disk images found near the script")
    print()
    print("Examples:")
    print(f"  python3 {sn} 6.0_System_Tools.dsk")
    print(f"  python3 {sn} 6.0_System_Tools.dsk --write --port /dev/cu.usbserial-XXXX")
    print(f"  python3 {sn} --list-ports")


# ──────────────────────────────────────────────────────────────────────────
# Image parsers
# ──────────────────────────────────────────────────────────────────────────
def parse_dc42(data):
    """Parse DiskCopy 4.2 format, return (raw_data, tags, num_blocks)."""
    if len(data) < 84:
        raise ValueError("File too small for DC42 header")

    magic = struct.unpack('>H', data[0x52:0x54])[0]
    if magic != 0x0100:
        raise ValueError(f"DC42 magic mismatch: ${magic:04X} (expected $0100)")

    data_size = struct.unpack('>I', data[0x40:0x44])[0]
    tag_size  = struct.unpack('>I', data[0x44:0x48])[0]
    encoding  = data[0x50]

    name_len = data[0]
    name = data[1:1+name_len].decode('mac_roman', errors='replace')

    enc_str = {0: '400K', 1: '800K'}.get(encoding, f'?({encoding})')
    print(f"DC42: '{name}'  data={data_size}  tags={tag_size}  encoding={enc_str}")

    raw_data = data[84 : 84+data_size]
    tags     = data[84+data_size : 84+data_size+tag_size]
    num_blocks = data_size // 512

    return raw_data, tags, num_blocks


def parse_raw(data):
    """Parse raw image, return (raw_data, tags, num_blocks)."""
    if len(data) == 409600:
        print("Raw 400K (409600 bytes, 800 blocks)")
        num_blocks = 800
    elif len(data) == 819200:
        print("Raw 800K (819200 bytes, 1600 blocks)")
        num_blocks = 1600
    else:
        raise ValueError(
            f"Unrecognized size: {len(data)} bytes "
            f"(expected 409600 for 400K or 819200 for 800K)"
        )

    tags = b'\x00' * (num_blocks * 12)
    return data, tags, num_blocks


def analyze_image(raw_data):
    """Show MDB info from the disk image."""
    mdb = raw_data[1024:1536]   # block 2
    sig = struct.unpack('>H', mdb[0:2])[0]

    if sig == 0xD2D7:
        fs = "MFS"
    elif sig == 0x4244:
        fs = "HFS"
    else:
        print(f"Warning: unknown filesystem signature ${sig:04X}")
        return

    nmfls  = struct.unpack('>H', mdb[12:14])[0]
    nmalb  = struct.unpack('>H', mdb[18:20])[0]
    freebk = struct.unpack('>H', mdb[34:36])[0]
    vn_len = mdb[36]
    vn     = mdb[37:37+vn_len].decode('mac_roman', errors='replace')

    print(f"Volume: '{vn}' ({fs})")
    print(f"Files: {nmfls}  Alloc blocks: {nmalb}  Free: {freebk}")


def make_block_data(raw_data, tags, block_num):
    """Assemble 524B = 12 tag + 512 data for CharWRITE."""
    tag    = tags[block_num*12 : block_num*12+12]
    sector = raw_data[block_num*512 : block_num*512+512]

    if len(tag) < 12:
        tag = tag + b'\x00' * (12 - len(tag))
    if len(sector) < 512:
        sector = sector + b'\x00' * (512 - len(sector))

    return tag + sector


def sum16(data):
    """16-bit additive checksum modulo 65536."""
    s = 0
    for b in data:
        s = (s + b) & 0xFFFF
    return s


def print_block_summary(block_num, block_524):
    """Print checksum and byte samples for a single 524B block."""
    s = sum16(block_524)
    print(f"Block {block_num}")
    print(f"  SUM16: ${s:04X}")
    print("  TAG[0..11]: " + ' '.join(f'{b:02X}' for b in block_524[:12]))
    print("  DATA[0..15]: " + ' '.join(f'{b:02X}' for b in block_524[12:28]))
    print("  LAST[516..523]: " + ' '.join(f'{b:02X}' for b in block_524[516:524]))


def send_single_block(block_524, block_num, port, baud=115200):
    """Send one 524B block to BINLOADER without invoking disk write."""
    print_block_summary(block_num, block_524)
    print()
    print(f"Port: {port}  Baud: {baud}")
    print("Waiting for READY from MACCHECK/BINLOADER...")

    try:
        ser, backend = open_serial_port(port, baud, timeout=0)
    except Exception as exc:
        print(f"Error opening serial port: {exc}")
        sys.exit(1)

    try:
        ser.reset_input_buffer()
    except Exception:
        pass
    time.sleep(0.5)

    t_ready = time.time() + READY_TIMEOUT_SEC
    got_ready = False
    while time.time() < t_ready:
        b = ser.read(1)
        if not b:
            time.sleep(0.001)
            continue
        if b[0] == READY:
            got_ready = True
            break

    if not got_ready:
        ser.close()
        print("Timeout waiting for READY.")
        sys.exit(1)

    if READY_GUARD_SEC > 0:
        time.sleep(READY_GUARD_SEC)
    packet = BINLOADER_HDR + block_524
    ser.write(packet)
    try:
        ser.flush()
    except Exception:
        pass
    ser.close()
    print("Block sent. Compare SUM16 and sample bytes on Apple II.")


# ──────────────────────────────────────────────────────────────────────────
# Serial transfer
# ──────────────────────────────────────────────────────────────────────────
def write_via_serial(raw_data, tags, num_blocks, port, baud=115200):
    """Send disk image to Apple IIc via serial using BINLOADER+UMACDK protocol."""
    print(f"Port: {port}  Baud: {baud}")
    print(f"Blocks: {num_blocks}  Total data: {num_blocks * 528} bytes")
    at_baud = num_blocks * 528 * 10 / baud
    print(f"Estimated transfer time: {at_baud:.0f}s (~{at_baud/60:.1f} min)")
    print()
    print("Waiting for Apple IIc to be ready (MACWRITE.BAS)...")

    try:
        ser, backend = open_serial_port(port, baud, timeout=0)
    except Exception as exc:
        print(f"Error opening serial port: {exc}")
        print()
        print("Troubleshooting:")
        print("  - Check the USB adapter is connected")
        print("  - List available ports:  python3 mac-image-writer.py --list-ports")
        print("  - Use /dev/cu.* not /dev/tty.* on macOS")
        sys.exit(1)

    if backend == "termios":
        print("Note: using built-in serial fallback (termios). "
              "For best reliability: pip3 install pyserial")

    try:
        ser.reset_input_buffer()
    except Exception:
        pass
    time.sleep(0.5)

    t_start = time.time()
    errors  = 0

    for blk in range(num_blocks):
        block_524 = make_block_data(raw_data, tags, blk)
        packet    = BINLOADER_HDR + block_524

        ok = False
        for attempt in range(MAX_RETRY):
            # Wait for READY from Apple IIc before sending the block.
            t_ready = time.time() + READY_TIMEOUT_SEC
            got_ready = False
            seen = 0
            noise = []
            while time.time() < t_ready:
                b = ser.read(1)
                if not b:
                    time.sleep(0.001)
                    continue
                seen += 1
                if b[0] == READY:
                    got_ready = True
                    break
                if len(noise) < 16:
                    noise.append(b[0])

            if not got_ready:
                # Block 0: READY may have been sent before the port was open.
                # Try sending directly on first attempt.
                if blk == 0 and attempt == 0:
                    print("\n  READY for block 0 not seen — trying direct send "
                          "(READY may have arrived before port was open)")
                else:
                    if seen == 0:
                        print(f"\n  Timeout waiting for READY: block {blk}, "
                              f"attempt {attempt+1} (no bytes received)")
                    else:
                        hx = ' '.join(f'{x:02X}' for x in noise)
                        print(f"\n  Timeout waiting for READY: block {blk}, "
                              f"attempt {attempt+1} "
                              f"(bytes={seen}, first={hx})")
                    errors += 1
                    continue
            else:
                # Brief guard-time after READY: let BINLOADER enter its receive loop.
                if READY_GUARD_SEC > 0:
                    time.sleep(READY_GUARD_SEC)

            ser.write(packet)

            t_resp = time.time() + RESP_TIMEOUT_SEC
            resp = b""
            while time.time() < t_resp:
                resp = ser.read(1)
                if resp:
                    break
                time.sleep(0.001)

            if not resp:
                print(f"\n  Timeout waiting for ACK: block {blk}, attempt {attempt+1}")
                errors += 1
                continue
            if resp[0] == ACK:
                ok = True
                break
            elif resp[0] == NAK:
                print(f"\n  NAK received: block {blk}, attempt {attempt+1} — retrying")
                errors += 1
            else:
                print(f"\n  Unexpected response ${resp[0]:02X} for block {blk}")
                errors += 1

        if not ok:
            ser.close()
            print(f"\nFatal error at block {blk} after {MAX_RETRY} attempts.")
            sys.exit(1)

        if blk % 50 == 0 or blk == num_blocks - 1:
            elapsed = time.time() - t_start
            pct     = (blk + 1) * 100 // num_blocks
            if elapsed > 0 and blk > 0:
                bps = (blk + 1) * 528 / elapsed
                eta = (num_blocks - blk - 1) * 528 / bps
                print(f"\r  Block {blk+1:4d}/{num_blocks}  {pct:3d}%  "
                      f"{bps:.0f} B/s  ETA {eta:.0f}s  err={errors}   ",
                      end='', flush=True)

    ser.close()
    elapsed = time.time() - t_start
    print(f"\n\nTransfer complete in {elapsed:.1f}s "
          f"({num_blocks*512//1024}K written, {num_blocks} blocks)")
    if errors:
        print(f"Warnings: {errors} error(s)/retry during transfer")


# ──────────────────────────────────────────────────────────────────────────
# Main
# ──────────────────────────────────────────────────────────────────────────
def main():
    check_python_version()
    check_and_install_pyserial()

    image_arg  = None
    image_opt  = None
    force_dc42 = False
    analyze_only = False
    do_write   = False
    send_blk   = None
    dump_blk   = None
    raw_out    = None
    port       = None
    baud       = 115200

    args = sys.argv[1:]
    i = 0
    while i < len(args):
        a = args[i]
        if a in ('--help', '-h'):
            print_usage()
            return
        elif a == '--write':
            do_write = True
        elif a == '--dc42':
            force_dc42 = True
        elif a == '--analyze':
            analyze_only = True
        elif a == '--list-ports':
            ports = list_serial_ports()
            if not ports:
                print("No USB serial ports found (/dev/cu.*).")
                print("Check that your USB adapter is connected.")
            else:
                print("Available serial ports:")
                for p in ports:
                    print(f"  {p}")
            return
        elif a == '--list-images':
            imgs = list_images(SCRIPT_DIR)
            if not imgs:
                print("No disk images found next to the script.")
            else:
                print("Disk images found next to the script:")
                for p in imgs:
                    print(f"  {p.name}")
            return
        elif a in ('--port', '--baud', '--dump', '--raw-out', '--image', '--send-block'):
            if i + 1 >= len(args):
                print(f"Missing value for {a}")
                print_usage()
                sys.exit(1)
            v = args[i + 1]
            i += 1
            if a == '--port':
                port = v
            elif a == '--baud':
                baud = int(v)
            elif a == '--dump':
                dump_blk = int(v)
            elif a == '--raw-out':
                raw_out = v
            elif a == '--image':
                image_opt = v
            elif a == '--send-block':
                send_blk = int(v)
        elif a.startswith('-'):
            print(f"Unknown option: {a}")
            print_usage()
            sys.exit(1)
        else:
            if image_arg is None:
                image_arg = a
            else:
                print(f"Unexpected argument: {a}")
                print_usage()
                sys.exit(1)
        i += 1

    if image_arg and image_opt:
        print("Use either a positional image argument or --image, not both.")
        sys.exit(1)

    image_path = resolve_image(image_opt or image_arg)

    if port is None:
        port = pick_default_port()
    port = normalize_port(port)

    with open(image_path, 'rb') as f:
        data = f.read()

    print(f"Image: {image_path.name} ({len(data)} bytes)")

    # Auto-detect format
    is_dc42 = False
    if force_dc42:
        is_dc42 = True
    elif len(data) > 84:
        magic = struct.unpack('>H', data[0x52:0x54])[0]
        if magic == 0x0100:
            ds = struct.unpack('>I', data[0x40:0x44])[0]
            ts = struct.unpack('>I', data[0x44:0x48])[0]
            if 84 + ds + ts == len(data):
                is_dc42 = True

    if is_dc42:
        raw_data, tags, num_blocks = parse_dc42(data)
    else:
        raw_data, tags, num_blocks = parse_raw(data)

    analyze_image(raw_data)

    if dump_blk is not None:
        bd = make_block_data(raw_data, tags, dump_blk)
        print(f"\nBlock {dump_blk} (524 bytes: 12 tag + 512 data):")
        for i in range(0, len(bd), 16):
            h = ' '.join(f'{b:02X}' for b in bd[i:i+16])
            a = ''.join(chr(b) if 32 <= b < 127 else '.' for b in bd[i:i+16])
            print(f"  {i:04X}: {h:<48} {a}")
        return

    if send_blk is not None:
        if send_blk < 0 or send_blk >= num_blocks:
            raise ValueError(f"Block out of range: {send_blk} (0..{num_blocks-1})")
        bd = make_block_data(raw_data, tags, send_blk)
        send_single_block(bd, send_blk, port, baud)
        return

    if analyze_only:
        return

    if raw_out:
        with open(raw_out, 'wb') as f:
            for blk in range(num_blocks):
                f.write(make_block_data(raw_data, tags, blk))
        print(f"\nWrote {num_blocks} blocks × 524B = {num_blocks*524} bytes to {raw_out}")
        return

    if do_write:
        write_via_serial(raw_data, tags, num_blocks, port, baud)
        return

    # Default: show instructions
    sn = Path(sys.argv[0]).name
    print(f"\n=== Ready to write {num_blocks} blocks to UniDisk ===")
    print()
    print("Steps:")
    print("  1. On Apple IIc: boot the UNIDEMO disk")
    print("     → [R] RWMENU → [M] MAC DISK TOOL → [V] RECEIVE VIA SERIAL")
    print("  2. Select unit, format (optional), baud [B]=115200")
    print("  3. Wait for  'AFTER STARTING PRESS A KEY HERE'")
    print("  4. Run here:")
    print(f"       python3 {sn} \"{image_path.name}\" \\")
    print(f"               --write --port /dev/cu.usbserial-XXXX --baud 115200")
    print("  5. Press a key on Apple IIc to start the transfer")
    print()
    print("Tip: run  python3 mac-image-writer.py --list-ports  to find your port.")


if __name__ == '__main__':
    main()
