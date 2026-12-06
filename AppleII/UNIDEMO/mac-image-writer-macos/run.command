#!/bin/bash
# mac-image-writer launcher for macOS
# Double-click in Finder, or run from Terminal: ./run.command [/dev/cu.usbserial-XXXX]

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

SCRIPT="mac-image-writer.py"
BAUD="${BAUD:-115200}"
PORT="${1:-}"

# ── Check script exists ────────────────────────────────────────────────────
if [[ ! -f "$SCRIPT" ]]; then
  echo "Error: script not found: $SCRIPT"
  exit 1
fi

# ── Check Python 3 ────────────────────────────────────────────────────────
if ! command -v python3 &>/dev/null; then
  echo "Error: python3 not found."
  echo ""
  echo "Install Python 3 from https://www.python.org/downloads/"
  echo "or via Homebrew:  brew install python3"
  echo ""
  echo "If Homebrew is not installed:"
  echo '  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
  exit 1
fi

PY_VER="$(python3 -c 'import sys; print(sys.version_info.major * 10 + sys.version_info.minor)' 2>/dev/null || echo 0)"
if [[ "$PY_VER" -lt 38 ]]; then
  echo "Error: Python 3.8 or later required (found $(python3 --version))."
  echo "Update from https://www.python.org/downloads/"
  exit 1
fi

# ── Check / install pyserial (optional but recommended) ───────────────────
if ! python3 -c "import serial" &>/dev/null; then
  echo "──────────────────────────────────────────────────────────"
  echo "  pyserial is not installed."
  echo ""
  echo "  pyserial provides the most reliable serial communication."
  echo "  The script has a built-in fallback but pyserial is recommended."
  echo ""
  echo "  Install now with:"
  echo "    pip3 install pyserial"
  echo ""
  read -r -p "  Install pyserial now? [Y/n]: " REPLY
  REPLY="${REPLY:-y}"
  if [[ "$REPLY" =~ ^[Yy] ]]; then
    echo "  Installing..."
    if python3 -m pip install pyserial; then
      echo "  pyserial installed successfully."
    else
      echo ""
      echo "  Installation failed. Trying with --user flag..."
      if python3 -m pip install --user pyserial; then
        echo "  pyserial installed (user)."
      else
        echo ""
        echo "  Could not install pyserial. Using built-in fallback."
        echo "  If the transfer is unreliable, try manually:"
        echo "    pip3 install pyserial"
      fi
    fi
  else
    echo "  Skipped. Using built-in serial fallback."
  fi
  echo "──────────────────────────────────────────────────────────"
  echo ""
fi

# ── Auto-detect serial port ────────────────────────────────────────────────
if [[ -z "$PORT" ]]; then
  PORT="$(ls /dev/cu.usbserial* /dev/cu.usbmodem* /dev/cu.SLAB_USBtoUART* /dev/cu.wchusbserial* 2>/dev/null | head -n1 || true)"
fi

if [[ -z "$PORT" ]]; then
  echo "No serial port found automatically."
  echo ""
  echo "  1. Check that your USB-serial adapter is connected."
  echo "  2. List available ports:"
  echo "       python3 mac-image-writer.py --list-ports"
  echo "  3. Re-run with the port as argument:"
  echo "       ./run.command /dev/cu.usbserial-XXXX"
  exit 1
fi

# ── Ask the user for THEIR OWN Mac disk image ──────────────────────────────
# No disk image is bundled (Mac OS images are copyrighted). Supply your own
# 400K or 800K image that you legally own. Drag the file into this window and
# press Enter, or type/paste its path.
echo "──────────────────────────────────────────────────────────"
echo "  This tool writes YOUR OWN Mac 400K/800K disk image."
echo "  No image is included (Mac OS images are copyrighted)."
echo "──────────────────────────────────────────────────────────"
echo ""
IMG=""
while true; do
  read -r -e -p "Drag your .dsk/.img/.image here and press Enter (or 'q' to quit): " IMG
  # Trim surrounding whitespace
  IMG="${IMG#"${IMG%%[![:space:]]*}"}"
  IMG="${IMG%"${IMG##*[![:space:]]}"}"
  [[ "$IMG" == "q" || "$IMG" == "Q" ]] && { echo "Aborted."; exit 0; }
  [[ -z "$IMG" ]] && continue
  # Strip surrounding single/double quotes (Finder may add them)
  IMG="${IMG%\'}"; IMG="${IMG#\'}"
  IMG="${IMG%\"}"; IMG="${IMG#\"}"
  # If not found, try removing backslash escapes that drag-drop adds to spaces
  if [[ ! -f "$IMG" && -f "${IMG//\\/}" ]]; then
    IMG="${IMG//\\/}"
  fi
  if [[ -f "$IMG" ]]; then
    break
  fi
  echo "  Not found: $IMG"
  echo "  Try dragging the file into the window again."
  echo ""
done

# ── Run ───────────────────────────────────────────────────────────────────
echo ""
echo "Port:  $PORT"
echo "Baud:  $BAUD"
echo "Image: $IMG"
echo ""

exec python3 "$SCRIPT" "$IMG" --write --port "$PORT" --baud "$BAUD"
