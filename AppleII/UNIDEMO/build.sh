#!/bin/bash
# build.sh - assemble the UNIDEMO sources and build the ProDOS disk image.
#
# Needs: merlin32, cadius, and ProDOS 2.4.x (PRODOS + BASIC.SYSTEM files).
# Also bastoken (https://github.com/KrisKennaway/bastoken) to tokenize the Applesoft
# sources in bas/: set BASTOKEN to the command, e.g. "python3 bastoken/bastoken.py".
#
# Usage:  ./build.sh            -> build/UNIDEMO1.po
# Env:    MERLIN, CADIUS, PRODOS_DIR (default ../../PRODOS.2.4.3), BASTOKEN, OUT
set -euo pipefail
cd "$(dirname "$0")"

MERLIN=${MERLIN:-merlin32}
CADIUS=${CADIUS:-cadius}
PRODOS_DIR=${PRODOS_DIR:-../../PRODOS.2.4.3}
OUT=${OUT:-build}
VOL=UNIDEMO
DISK="$OUT/UNIDEMO1.po"   # release file name; the ProDOS volume stays /UNIDEMO/
STAGE="$OUT/stage"

# source dir | program | load address | folder on the disk ("" = volume root)
PROGRAMS='
.|SPKERN|6000|
utils|BINLOADER|0300|
memory-dump|UDUMP|8000|DUMP
integer|UCALC1|8000|INT
integer|UCALC2|8000|INT
integer|UCALCN|8000|INT
rw-test|UDUMPRW|8000|RW
rw-test|UNIIO|8000|RW
rw-test|UADD|8000|RW
rw-test|UADD2|8000|RW
rw-test|UFPMATH|8000|RW
rw-test|UNADDN|8000|RW
rw-test|UCPE|8000|RW
rw-test|UDIB|8000|TEST
rw-test|UWPCHK|8000|TEST
fp-converter|Conv3p|8000|FP
fp-converter|Conv4p|8000|FP
fp-converter|Conv5p|8000|FP
fp|UCALCFP|9000|FP
fp|UCALCFM|9000|FP
fp|UCALCFM2|9000|FP
fp|UCALCFP2|9000|FP
fp|USQRT|9000|FP
lissajous|ULISSAH|8000|LISSA
lissajous|ULISSA|0505|LISSA
mac|UMACDK|8000|MAC
'

# Applesoft sources | name on the disk | folder
BASIC='
STARTUP|STARTUP|
RWMENU|RWMENU|RW
UCPE|UCPE.BAS|RW
UMACDK|UMACDK.BAS|MAC
MACWRITE|MACWRITE|MAC
MACCHECK|MACCHECK|MAC
'

rm -rf "$OUT"; mkdir -p "$STAGE" "$OUT/src"
# assemble in a copy, so the source tree never gets Merlin32 output files
tar --exclude="./$OUT" --exclude=./build.sh -cf - . | tar -xf - -C "$OUT/src"

echo "== Assembling"
while IFS='|' read -r dir prog addr folder; do
  [ -z "$prog" ] && continue
  (cd "$OUT/src/$dir" && "$MERLIN" -V "$prog.s" >/dev/null)
  # Merlin32 writes the binary next to the source, named like the source
  cp "$OUT/src/$dir/$prog" "$STAGE/$(echo "$prog" | tr a-z A-Z)#06$addr"
  echo "   $prog -> \$$addr"
done <<< "$PROGRAMS"

echo "== Creating $DISK"
# Files are staged one directory per disk folder, with the ProDOS type and
# address in a _FileInformation.txt next to them. Unlike the NAME#06ADDR file
# name form, this works with every Cadius version (the one installed by the
# CI action is older than the one used locally).
stage_file() {   # stage_file <folder> <name> <type> <aux> <source file>
  local d="$STAGE/${1:-root}"
  mkdir -p "$d"
  cp "$5" "$d/$2"
  echo "$2=Type($3),AuxType($4),VersionCreate(00),MinVersion(00),Access(E3)" >> "$d/_FileInformation.txt"
}

while IFS='|' read -r dir prog addr folder; do
  [ -z "$prog" ] && continue
  name=$(echo "$prog" | tr a-z A-Z)
  stage_file "$folder" "$name" 06 "$addr" "$STAGE/$name#06$addr"
  echo "${folder:-}|$name" >> "$OUT/expected.txt"
done <<< "$PROGRAMS"

if [ -n "${BASTOKEN:-}" ]; then
  echo "== Tokenizing Applesoft"
  while IFS='|' read -r src name folder; do
    [ -z "$src" ] && continue
    $BASTOKEN "bas/$src.bas" "$STAGE/$name#FC0801"
    stage_file "$folder" "$name" FC 0801 "$STAGE/$name#FC0801"
    echo "${folder:-}|$name" >> "$OUT/expected.txt"
  done <<< "$BASIC"
else
  echo "== BASTOKEN not set: Applesoft programs NOT added"
fi

"$CADIUS" createvolume "$DISK" "$VOL" 140KB >/dev/null
"$CADIUS" addfile "$DISK" "/$VOL/" "$PRODOS_DIR/PRODOS" >/dev/null
"$CADIUS" addfile "$DISK" "/$VOL/" "$PRODOS_DIR/BASIC.SYSTEM" >/dev/null
for f in DUMP INT RW FP LISSA MAC TEST; do
  "$CADIUS" createfolder "$DISK" "/$VOL/$f" >/dev/null
done
while IFS='|' read -r folder name; do
  "$CADIUS" addfile "$DISK" "/$VOL/${folder:+$folder/}" \
    "$STAGE/${folder:-root}/$name" >/dev/null
done < "$OUT/expected.txt"

echo "== Catalog"
CATALOG=$("$CADIUS" catalog "$DISK")
echo "$CATALOG"

# Fail the build if any expected file is missing from the disk (Cadius can
# skip a file without returning an error). The catalog is a tree: "/VOL/" for
# the root, "  /FOLDER/" for each folder, then one file per line (name first).
echo "== Checking the catalog"
echo "$CATALOG" | awk '
  /^\/[A-Za-z0-9.]+\/ *$/ { folder=""; next }
  /^  \/[A-Za-z0-9.]+\/ *$/ { f=$1; gsub("/","",f); folder=f; next }
  /^  +[A-Z][A-Z0-9.]* +[A-Z]+ +\$/ { print folder "|" $1 }
' | sort > "$OUT/found.txt"
{ cat "$OUT/expected.txt"; echo "|PRODOS"; echo "|BASIC.SYSTEM"; } | sort > "$OUT/expected.sorted"
if ! diff "$OUT/expected.sorted" "$OUT/found.txt"; then
  echo "ERROR: the files on $DISK differ from the expected list (< expected, > found)" >&2
  exit 1
fi
echo "   all $(wc -l < "$OUT/expected.sorted") files present"
