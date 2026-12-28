#!/bin/bash
# core_top.sv on its own in Verilator (sim/top): a fake Pocket on one side, the console's
# stand-in on the other, its checks and a hash of every port, clock by clock.
#   bash tools/top-test.sh [--main] ...  the bitstream without the SVP, every game's but Virtua Racing (any use below);
#                                        the one with it otherwise. Both, after a change
#   bash tools/top-test.sh [rev]         this tree's core_top.sv (or a revision's), with that revision's interact.json,
#                                        then games started as the loader starts them (src/loader/loader.asm)
#   bash tools/top-test.sh --loader      the loader's starts alone, over one game left running
#   bash tools/top-test.sh --against rev this tree's and rev's, the same to the clock or it fails
#   bash tools/top-test.sh --console [--against rev] [--loader] ROM [--frames N] [--every K] [--press F] [--rows N] [--composite N]
#        [--anz V,V,... [--anz-at F]] [--card DIR [--memory]]
#        (--loader: started as the loader does it;
#         --rows: Region's value as the game starts, and 4 for PAL 60 Hz; --composite: Composite Blend's;
#         --card: MD+'s test, which tools/mdplus-test.sh console runs;
#         --anz: the Analogizer in each video mode in turn from frame F, then python3 -I sim/top/anz.py)
#                                        the real console behind it: a game whole, its frames off the video pins,
#                                        in build/top-sim/console-NAME (bash tools/sim.sh first: its VHDL translation);
#                                        with --against, that revision's core_top.sv and system.sv, and every port
#                                        clock by clock as well as every frame
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=build/top-sim
CORE=src/fpga/core
# the Analogizer: this tree's module and RndMnkIII's (an older core_top.sv leaves them unused)
A=src/fpga/analogizer
mkdir -p "$OUT/anz"
CHIP=(-DSVP_CHIP) NOSVP=() KIND=svp
if [ "${1:-}" = --main ]; then CHIP=() NOSVP=(--no-svp) KIND=main; shift; fi
echo "The $KIND bitstream"
# Two of its files as Verilator needs them, as the other cores' benches have them:
# scandoubler.v's colour-depth branch for a remainder it never has here selects zero
# bits, which Quartus passes over and Verilator refuses, so the width is held at one;
# serlatch_gc.v reads a seventeenth bit from NES and SNES pads into bit 16 of a 16-bit
# register, a write that does nothing in Quartus and that Verilator wraps onto bit 0,
# the pads' first button
sed 's/ -:n\]/ -:(n>0?n:1)]/g' "$A/scandoubler.v" > "$OUT/anz/scandoubler_sim.v"
sed 's/^\( *\)\(p[12]b_r\[((counter>>1)-1)\] <= i_dat[12];\)/\1if (((counter>>1)-1) < 6'"'"'d16) \2/' \
  "$A/serlatch_gc.v" > "$OUT/anz/serlatch_gc_sim.v"
cmp -s "$A/serlatch_gc.v" "$OUT/anz/serlatch_gc_sim.v" && { echo "serlatch_gc.v: the bench's change no longer applies" >&2; exit 1; }
ANZ=($CORE/pocket_analogizer.sv $A/openFPGA_Pocket_Analogizer.v $A/openFPGA_Pocket_Analogizer_SNAC.sv
     $A/vga_out_sw.v $A/clock_divider_fract.v $A/pcengine_gc.v $A/pcengine_game_controller_multitap.v $A/yc_out.sv
     "$OUT/anz/scandoubler_sim.v" "$OUT/anz/serlatch_gc_sim.v")

build() {  # name, revision or "", --no-svp to leave the SVP's serials out
  local name=$1 rev=$2
  local d="$OUT/$name"
  mkdir -p "$d"
  if [ -n "$rev" ]; then
    git show "$rev:$CORE/core_top.sv" > "$d/core_top.sv"
    git show "$rev:dist/Cores/frazilpop.Genesis/interact.json" > "$d/interact.json"
  else
    cp "$CORE/core_top.sv" "$d/core_top.sv"
    cp dist/Cores/frazilpop.Genesis/interact.json "$d/interact.json"
  fi
  python3 -I tools/top-settings.py "$d/core_top.sv" "$d/interact.json" "$d" ${3:+"$3"}
  local D=""; grep -q pocket_analogizer "$d/core_top.sv" && D=-DANZ
  [ "$KIND" = svp ] || ! grep -q mdplus_player "$d/core_top.sv" || D="$D -DMDPLUS"
  local F="-Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-COMBDLY -Wno-LATCH -Wno-UNOPTFLAT -Wno-INITIALDLY -Wno-PROCASSWIRE -Wno-TIMESCALEMOD -Wno-SYMRSVDWORD"
  echo "Building $name"
  verilator --binary --timing -j 0 -O3 --x-assign 0 --x-initial 0 $F $D ${CHIP[@]+"${CHIP[@]}"} -CFLAGS -O1 --top-module tb -Mdir "$d/obj" \
    -I"$d" -Isim/top -Isrc/fpga/core \
    sim/top/tb.sv sim/top/models.sv sim/mdplus/psram_chip.sv sim/top/system_stub.sv "$d/core_top.sv" \
    $CORE/core_bridge_cmd.v $CORE/data_loader.sv $CORE/data_unloader.sv $CORE/sound_i2s.sv $CORE/sync_fifo.sv \
    $CORE/save_layout.sv $CORE/state_bridge.sv $CORE/video_hold.sv $CORE/pal_clock.sv $CORE/psram.sv $CORE/mdplus_player.sv $CORE/mdplus_audio.sv \
    $CORE/rtl/sdram.sv $CORE/rtl/cofi.sv $CORE/rtl/lightgun.sv "${ANZ[@]}" \
    sim/save/dcfifo.sv sim/genesis/synch_3.v > "$d/verilator.log" 2>&1 \
    || { grep -E '%Error' "$d/verilator.log" | head -30; tail -5 "$d/verilator.log"; exit 1; }
}

run() {  # name, then plusargs
  local name=$1; shift
  echo "Running $name"
  "$OUT/$name/obj/Vtb" "+log=$PWD/$OUT/$name/hash.log" "$@" | grep -v '^- '
}

# ---- the real console behind core_top.sv ----
build_console() {  # name, revision or ""
  local name=$1 rev=$2
  local d="$OUT/console-$name" RTL=$CORE/rtl B=build/sim
  mkdir -p "$d"
  if [ -n "$rev" ]; then
    git show "$rev:$CORE/core_top.sv" > "$d/core_top.sv"
    git show "$rev:$RTL/system.sv" > "$d/system.sv"
    git show "$rev:dist/Cores/frazilpop.Genesis/interact.json" > "$d/interact.json"
  else
    cp "$CORE/core_top.sv" "$d/core_top.sv"
    cp "$RTL/system.sv" "$d/system.sv"
    cp dist/Cores/frazilpop.Genesis/interact.json "$d/interact.json"
  fi
  python3 -I tools/top-settings.py "$d/core_top.sv" "$d/interact.json" "$d" > /dev/null
  local D=""; [ "$KIND" = svp ] || ! grep -q mdplus_player "$d/core_top.sv" || D=-DMDPLUS
  echo "Building the console around $name (some minutes)"
  verilator --binary --timing -j 0 -O3 --x-assign fast --x-initial fast --noassert -DCONSOLE $D ${CHIP[@]+"${CHIP[@]}"} \
    -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-COMBDLY -Wno-LATCH -Wno-UNOPTFLAT -Wno-INITIALDLY -Wno-PROCASSWIRE -Wno-TIMESCALEMOD -Wno-SYMRSVDWORD \
    -CFLAGS -O1 --top-module tb -Mdir "$d/obj" -I"$d" -Isim/top -Isrc/fpga/core \
    -y $RTL/jt12 -y $RTL/jt12/mixer -y $RTL/jt12/adpcm \
    sim/top/tb.sv sim/top/models.sv sim/mdplus/psram_chip.sv "$d/core_top.sv" \
    $CORE/core_bridge_cmd.v $CORE/data_loader.sv $CORE/data_unloader.sv $CORE/sound_i2s.sv $CORE/sync_fifo.sv \
    $CORE/save_layout.sv $CORE/state_bridge.sv $CORE/video_hold.sv $CORE/pal_clock.sv $CORE/psram.sv $CORE/mdplus_player.sv $CORE/mdplus_audio.sv \
    $RTL/sdram.sv $RTL/cofi.sv $RTL/lightgun.sv "${ANZ[@]}" sim/save/dcfifo.sv sim/genesis/synch_3.v \
    "$d/system.sv" $RTL/gen_io.sv $RTL/multitap.sv $RTL/teamplayer.sv $RTL/fourway.v \
    $RTL/EEPROM_STM95.sv $RTL/EEPROM_24CXX.sv $RTL/md_plus.sv $RTL/cheatcodes.sv $RTL/genesis_lpf.v $RTL/audio_iir_filter.v \
    $B/fx68k.sv $RTL/FX68K/fx68kAlu.sv $RTL/FX68K/uaddrPla.sv \
    $RTL/jt89/jt89.v $RTL/jt89/jt89_mixer.v $RTL/jt89/jt89_noise.v $RTL/jt89/jt89_tone.v $RTL/jt89/jt89_vol.v \
    sim/genesis/bram.sv $B/gen/vdp.sv $B/gen/t80s.sv $B/gen/svp.sv > "$d/verilator.log" 2>&1 \
    || { grep -E '%Error' "$d/verilator.log" | head -30; tail -5 "$d/verilator.log"; exit 1; }
}

run_console() {  # name, rom, then the plusargs
  local name=$1 rom=$2
  shift 2
  local top="$PWD/$OUT/console-$name"
  rm -f "$top"/f_*.hex "$top"/frames.txt "$top"/anz_v*
  # (the 68000's microcode is read from where it runs)
  ( cd $CORE/rtl/FX68K && "$top/obj/Vtb" "+rom=$rom" "+out=$top" "+log=$top/hash.log" "$@" | grep -v '^- ' )
}

if [ "${1:-}" = "--console" ]; then
  shift
  against=""
  if [ "${1:-}" = "--against" ]; then against=$2; shift 2; fi
  loader=""
  if [ "${1:-}" = "--loader" ]; then loader=1; shift; fi
  ROM=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); shift
  args=()
  if [ -n "$loader" ]; then
    python3 -I sim/loader/chip32.py --dist dist/Cores/frazilpop.Genesis --slot "0=$ROM" --out "$OUT/loader-console.txt"
    args+=("+loader=$PWD/$OUT/loader-console.txt")
  fi
  while [ $# -gt 0 ]; do
    case "$1" in
      --frames) args+=("+frames=$2"); shift 2 ;;
      --every)  args+=("+every=$2"); shift 2 ;;
      --press)  args+=("+press=$2"); shift 2 ;;
      --rows)   args+=("+rows=$2"); shift 2 ;;
      --composite) args+=("+composite=$2"); shift 2 ;;
      --memory) args+=("+memory"); shift ;;
      --card)   args+=("+card=$2"); shift 2 ;;
      --anz)    args+=("+anz=$2"); shift 2 ;;
      --anz-at) args+=("+anz_at=$2"); shift 2 ;;
      *) echo "top-test.sh: unknown $1" >&2; exit 2 ;;
    esac
  done
  build_console new ""
  run_console new "$ROM" "${args[@]}"
  if [ -n "$against" ]; then
    build_console old "$against"
    run_console old "$ROM" "${args[@]}"
    cmp "$OUT/console-old/frames.txt" "$OUT/console-new/frames.txt" \
      && echo "core_top.sv against $against: every frame the same, $(wc -l < "$OUT/console-new/frames.txt" | tr -d ' ') frames"
    # (the ports the console's own stand-in would note are inside it here: the SDRAM's, the picture's, the sound's, the bridge's and the pins)
    cmp <(sort "$OUT/console-old/hash.log") <(sort "$OUT/console-new/hash.log") \
      && echo "and every port the same to the clock, $(wc -l < "$OUT/console-new/hash.log" | tr -d ' ') hashes"
  fi
  exit 0
fi

if [ "${1:-}" = "--against" ]; then
  [ $# -ge 2 ] || { echo "--against wants a revision" >&2; exit 2; }
  build old "$2" ${NOSVP[@]+"${NOSVP[@]}"} & build new "" ${NOSVP[@]+"${NOSVP[@]}"} & wait
  # (an older core_top.sv with no Analogizer: its part of the session left out of both)
  extra=(); grep -q pocket_analogizer "$OUT/old/core_top.sv" || extra=(+no_anz)
  # (nor one from before an emulator's short save was put in place)
  grep -q save_packing "$OUT/old/core_top.sv" || extra+=(+no_emu_save)
  [ "$KIND" = svp ] || extra+=(+no_svp)
  # (nor one from before MD+)
  [ "$KIND" = svp ] || grep -q mdplus_player "$OUT/old/core_top.sv" || extra+=(+no_mdplus)
  # (nor one whose console takes sizes under 32 MB alone)
  grep -q 'game_bytes\[25:1\]' "$OUT/old/core_top.sv" || extra+=(+no_big_game)
  # (the checks are this tree's, so a revision that does otherwise on purpose fails them: the hashes say where)
  echo ${extra[@]+"${extra[@]}"} > "$OUT/new/plusargs"   # (tools/top-mutants.py runs as new did)
  run old ${extra[@]+"${extra[@]}"} || true
  run new ${extra[@]+"${extra[@]}"}
  # (sorted: two domains' lines at the same moment come in the order the model runs them)
  if cmp -s <(sort "$OUT/old/hash.log") <(sort "$OUT/new/hash.log"); then
    echo "core_top.sv against $2: the same on every port, $(wc -l < "$OUT/new/hash.log" | tr -d ' ') hashes"
  else
    python3 -I - "$OUT/old/hash.log" "$OUT/new/hash.log" <<'PY'
import sys
a, b = [sorted(open(p).read().split('\n'), key=lambda l: (int(l.split()[0]) if l.split() and l.split()[0].isdigit() else -1, l)) for p in sys.argv[1:3]]
for x, y in zip(a, b):
    if x != y:
        print('First difference:\n  old', x, '\n  new', y)
        break
PY
    exit 1
  fi
else
  if [ "${1:-}" = "--loader" ]; then CHIP+=(-DLOADER_ONLY); shift; fi
  build one "${1:-}"
  # what the loader sends for a game of each kind the scenario starts (sizes and serial are all it looks at)
  L=$PWD/$OUT/loader; mkdir -p "$L"
  python3 -I - "$L" "$KIND" <<'PY'
import sys
d, kind = sys.argv[1:]
serial = b'MK-1229 ' if kind == 'svp' else b'T-TEST00'
for name, size in (('big', 0x10000), ('small', 0x4000)):
    g = bytearray(size)
    g[0x183:0x18B] = serial
    open(f'{d}/{name}.md', 'wb').write(g)
open(d + '/save.sav', 'wb').write(bytes(131072))
open(d + '/short.sav', 'wb').write(bytes(16382))
open(d + '/analogizer.bin', 'wb').write(bytes(4))
PY
  C="python3 -I sim/loader/chip32.py --dist dist/Cores/frazilpop.Genesis"
  $C --slot "0=$L/big.md" --slot "10=$L/save.sav" --out "$L/save.txt"
  $C --slot "0=$L/small.md" --out "$L/plain.txt"
  $C --slot "0=$L/small.md" --slot "10=$L/short.sav" --out "$L/short.txt"
  $C --slot "0=$L/small.md" --slot "10=$L/save.sav" --slot "330=$L/analogizer.bin" --out "$L/both.txt"
  run one "+loader=$L"
fi
