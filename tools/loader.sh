#!/bin/bash
# The loader (src/loader/loader.asm) assembled into dist/Cores/frazilpop.Genesis/loader.bin.
#   bash tools/loader.sh           assemble it, when it differs
#   bash tools/loader.sh --check   is dist's the source's? (nothing written)
# The assembler is bass, as Analogue gives it for Chip32: ARM9's bass (its devel branch) and
# open-fpga/bass-chip32's table of the instructions, each at the commit below, built into
# build/tools/bass the first time.
set -euo pipefail
cd "$(dirname "$0")/.."
BASS=828ad2c11bddac45c7daeba9293a5265f2994bd5
TABLE=9e4a919d1ff39b217b75e090e996148654d3f9d7
DIR=$PWD/build/tools/bass
OUT=dist/Cores/frazilpop.Genesis/loader.bin

if [ "$(cat "$DIR/VERSION" 2>/dev/null)" != "$BASS $TABLE" ]; then
  echo "Building bass, the assembler"
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT
  fetch() {  # repo, commit, folder
    git init -q "$TMP/$3"
    git -C "$TMP/$3" fetch -q --depth 1 "https://github.com/$1" "$2"
    git -C "$TMP/$3" checkout -q FETCH_HEAD
  }
  fetch ARM9/bass "$BASS" bass
  fetch open-fpga/bass-chip32 "$TABLE" table
  make -C "$TMP/bass/bass" > "$TMP/make.log" 2>&1 || { tail -5 "$TMP/make.log"; exit 1; }
  rm -rf "$DIR"; mkdir -p "$DIR/architectures"
  cp "$TMP/bass/bass/out/bass" "$DIR/"
  cp "$TMP/table/architectures/chip32.vm.arch" "$DIR/architectures/"
  echo "$BASS $TABLE" > "$DIR/VERSION"
fi

NEW=$(mktemp)
trap 'rm -rf "$NEW" "${TMP:-}"' EXIT
"$DIR/bass" src/loader/loader.asm -o "$NEW"
[ -s "$NEW" ] || { echo "loader.sh: nothing assembled" >&2; exit 1; }
if cmp -s "$NEW" "$OUT"; then echo "loader.bin is the source's, $(wc -c < "$OUT" | tr -d ' ') bytes"; exit 0; fi
[ "${1:-}" != --check ] || { echo "loader.sh: $OUT isn't what src/loader/loader.asm assembles to" >&2; exit 1; }
cat "$NEW" > "$OUT"
echo "Written: $OUT, $(wc -c < "$OUT" | tr -d ' ') bytes"
