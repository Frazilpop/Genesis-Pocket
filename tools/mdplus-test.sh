#!/bin/bash
# MD+'s player in Verilator (sim/mdplus): a Pocket with a .cue and .wav files on one side,
# a 68000 writing the commands on the other, and what is heard held against the files.
#   bash tools/mdplus-test.sh            every part, two at a time
#   bash tools/mdplus-test.sh PART ...   some of them: games commands files "one on another" lost long slow memory "memory again" another
#   bash tools/mdplus-test.sh longest    the long one with the ring at its real size, some minutes
#   bash tools/mdplus-test.sh console    a patched game (tools/mdplusrom.py) on the whole console, behind core_top.sv
#                                        and a save state made in it and loaded into a fresh start
#                                        (SIM_MAIN=1 bash tools/sim.sh first, for its VHDL translation)
# after any change to mdplus_player.sv, mdplus_audio.sv, md_plus.sv, sound_i2s.sv or the
# target commands in core_bridge_cmd.v
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=build/mdplus CORE=src/fpga/core RING=15 OBJ=obj
[ $# -gt 0 ] || set -- commands files "one on another" lost long another slow memory "memory again" games
[ "$1" != longest ] || RING=18 OBJ=obj-18
mkdir -p "$OUT/card"
python3 -I tools/mdplus-sinc.py --check
[ -e "$OUT/card/made" -a "$OUT/card/made" -nt sim/mdplus/mdplus.py ] || { python3 -I sim/mdplus/mdplus.py make "$OUT/card"; touch "$OUT/card/made"; }
if [ "$1" = console ]; then
  python3 -I tools/mdplusrom.py "$OUT/mdplus.md"
  bash tools/top-test.sh --main --console "$OUT/mdplus.md" --card "$PWD/$OUT/card" --memory
  python3 -I sim/mdplus/mdplus.py check "$OUT/card" build/top-sim/console-new/music.txt console
  python3 -I sim/mdplus/mdplus.py check "$OUT/card" build/top-sim/console-new/music-loaded.txt loaded
  exit 0
fi
verilator --binary --timing -j 0 -O3 --x-assign unique --x-initial unique --noassert -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN \
  -Wno-COMBDLY -Wno-LATCH -Wno-INITIALDLY -Wno-TIMESCALEMOD -CFLAGS "-O3 -march=native" -GRING=$RING --top-module tb -Mdir "$OUT/$OBJ" -Isim/mdplus \
  sim/mdplus/tb.sv sim/mdplus/psram_chip.sv $CORE/mdplus_player.sv $CORE/mdplus_audio.sv $CORE/psram.sv $CORE/rtl/md_plus.sv \
  $CORE/core_bridge_cmd.v $CORE/sound_i2s.sv $CORE/sync_fifo.sv sim/top/models.sv sim/save/dcfifo.sv sim/genesis/synch_3.v \
  > "$OUT/verilator.log" 2>&1 || { grep -E '%Error' "$OUT/verilator.log" | head -30; exit 1; }
export OUT OBJ
one() {
  f="$OUT/heard-${1// /-}"
  { "$OUT/$OBJ/Vtb" "+card=$PWD/$OUT/card" "+out=$PWD/$f.txt" "+part=$1" +verilator+rand+reset+0 | grep -v '^- ' &&
    python3 -I sim/mdplus/mdplus.py check "$OUT/card" "$f.txt" "$1"; } > "$f.log" 2>&1 && r=0 || r=1
  if [ $r = 0 ]; then grep -E ' checks, ' "$f.log"; else echo "FAILED: $1"; tail -60 "$f.log"; fi
  return $r
}
export -f one
printf '%s\0' "$@" | xargs -0 -n 1 -P 2 bash -c 'one "$0"' || { echo "mdplus-test: failed"; exit 1; }
echo "mdplus-test: all of it passes"
