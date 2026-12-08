#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2015,2026 Riccardo Greco — UniDisk 3.5 co-processor demos (UNIDEMO2)
# See the LICENSE file in the repository for the full GPL v3 text.
#
# build.sh - assemble the UNIDEMO2 sources and build the ProDOS disk image.
#
# Needs: merlin32, cadius, python3, ProDOS 2.4.x (PRODOS + BASIC.SYSTEM files)
# and the UNIDEMO kernel sources in ../UNIDEMO (SPKERN.s, smartport.s,
# spkern_api.s, ...), shared with UNIDEMO.
# Also bastoken (https://github.com/KrisKennaway/bastoken) to tokenize the
# Applesoft sources in bas/: set BASTOKEN to the command, e.g.
# "python3 bastoken/bastoken.py". Unlike UNIDEMO, the menu is Applesoft only,
# so BASTOKEN is required.
#
# Usage:  ./build.sh            -> build/UNIDEMO2.po (volume /UNIDEMO2/)
# Env:    MERLIN, CADIUS, PYTHON, PRODOS_DIR (default ../../PRODOS.2.4.3),
#         BASTOKEN, OUT
set -euo pipefail
cd "$(dirname "$0")"

MERLIN=${MERLIN:-merlin32}
CADIUS=${CADIUS:-cadius}
PYTHON=${PYTHON:-python3}
PRODOS_DIR=${PRODOS_DIR:-../../PRODOS.2.4.3}
OUT=${OUT:-build}
VOL=UNIDEMO2
DISK="$OUT/UNIDEMO2.po"
STAGE="$OUT/stage"
WORK="$OUT/src/UNIDEMO2"       # copy of this folder
KERNEL="$OUT/src/UNIDEMO"      # copy of the shared kernel sources

if [ -z "${BASTOKEN:-}" ]; then
  echo "ERROR: set BASTOKEN to the bastoken command (the menu is Applesoft)" >&2
  exit 1
fi

# Each demo: source dir | payload (drive code at $0505, or "") |
#            generator that embeds the payload ("" = none) |
#            $8000 module | demo program | its load address ("" = none)
DEMOS='
stage1|UCMDPL|inline|UCMD||
async|AHEARTPL|inline|AHEARTC||
knot|AKNOTPL|gen_aknotc.py|AKNOTC|AKPROG|8A00
cube8|AKCUBPL|gen_akcubc.py|AKCUBC|AKPROGC|8D00
cube16|AKCUB2PL|gen_akcub2c.py|AKCUB2C|AKPROG2C|8A00
faces|AKFACEPL|gen_akfacec.py|AKFACEC|AKPROGF|8A00
torus|AKTORPL|gen_aktorc.py|AKTORC|AKPROGT|8A00
mandelbrot|MANDPL|gen_umandc.py|UMANDC|UMANDH|8A00
'

# Applesoft programs (bas/<name>.bas -> <name> on the disk)
BASIC='STARTUP STAGE1 AKDEMO AKDEMOC AKDEMO2 AKDEMOF AKDEMOT AKDEMOM AHEART'

PAY_MAX=763      # free drive RAM for a payload at $0505
HIMEM=0x9600     # ProDOS buffers start here: programs must end below

rm -rf "$OUT"; mkdir -p "$STAGE" "$WORK" "$KERNEL"
# assemble in a copy, so the source tree never gets Merlin32 or generator
# output files; the kernel goes next to it, as ../UNIDEMO
tar --exclude="./$OUT" --exclude=./build.sh -cf - . | tar -xf - -C "$WORK"
cp ../UNIDEMO/*.s "$KERNEL/"

asm() {   # asm <dir> <name>: assemble <dir>/<name>.s, print its size
  (cd "$1" && "$MERLIN" -V "$2.s" >/dev/null) || {
    echo "ERROR: assembling $1/$2.s failed" >&2; exit 1; }
  test -s "$1/$2" || { echo "ERROR: $1/$2 not produced" >&2; exit 1; }
  wc -c < "$1/$2" | tr -d ' '
}

stage() {   # stage <file> <name> <type> <aux>
  cp "$1" "$STAGE/$2"
  echo "$2=Type($3),AuxType($4),VersionCreate(00),MinVersion(00),Access(E3)" \
    >> "$STAGE/_FileInformation.txt"
  echo "$2" >> "$OUT/expected.txt"
}

echo "== Assembling"
n=$(asm "$KERNEL" SPKERN)
stage "$KERNEL/SPKERN" SPKERN 06 6000
echo "   SPKERN   \$6000  $n bytes"

while IFS='|' read -r dir pay gen mod prog addr; do
  [ -z "$dir" ] && continue
  d="$WORK/$dir"
  n=$(asm "$d" "$pay")
  if [ "$n" -gt "$PAY_MAX" ]; then
    echo "ERROR: payload $pay is $n bytes (max $PAY_MAX)" >&2; exit 1
  fi
  echo "   $pay  \$0505  $n bytes (payload)"
  if [ "$gen" = inline ]; then
    "$PYTHON" "$WORK/tools/gen_inline.py" "$d/$pay" >/dev/null
  else
    "$PYTHON" "$d/$gen" >/dev/null
  fi
  n=$(asm "$d" "$mod")
  stage "$d/$mod" "$mod" 06 8000
  echo "   $mod  \$8000  $n bytes"
  if [ -n "$prog" ]; then
    n=$(asm "$d" "$prog")
    if [ $((0x$addr + n)) -gt $((HIMEM)) ]; then
      echo "ERROR: $prog ends past \$9600 (ProDOS buffers)" >&2; exit 1
    fi
    stage "$d/$prog" "$prog" 06 "$addr"
    echo "   $prog \$$addr  $n bytes"
  fi
done <<< "$DEMOS"

echo "== Tokenizing Applesoft"
for b in $BASIC; do
  $BASTOKEN "bas/$b.bas" "$OUT/$b.tok" >/dev/null
  stage "$OUT/$b.tok" "$b" FC 0801
done

echo "== Creating $DISK"
"$CADIUS" createvolume "$DISK" "$VOL" 140KB >/dev/null
"$CADIUS" addfile "$DISK" "/$VOL/" "$PRODOS_DIR/PRODOS" >/dev/null
"$CADIUS" addfile "$DISK" "/$VOL/" "$PRODOS_DIR/BASIC.SYSTEM" >/dev/null
while read -r name; do
  "$CADIUS" addfile "$DISK" "/$VOL/" "$STAGE/$name" >/dev/null
done < "$OUT/expected.txt"

echo "== Catalog"
CATALOG=$("$CADIUS" catalog "$DISK")
echo "$CATALOG"

# Fail the build if any expected file is missing from the disk (Cadius can
# skip a file without returning an error).
echo "== Checking the catalog"
echo "$CATALOG" | awk '/^  +[A-Z][A-Z0-9.]* +[A-Z]+ +\$/ { print $1 }' \
  | sort > "$OUT/found.txt"
{ cat "$OUT/expected.txt"; echo PRODOS; echo BASIC.SYSTEM; } | sort > "$OUT/expected.sorted"
if ! diff "$OUT/expected.sorted" "$OUT/found.txt"; then
  echo "ERROR: the files on $DISK differ from the expected list (< expected, > found)" >&2
  exit 1
fi
echo "   all $(wc -l < "$OUT/expected.sorted" | tr -d ' ') files present"
