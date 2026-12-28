#!/bin/bash
# The mapper of the largest cartridges in the whole console's simulation, on a test ROM
# made for it (tools/bankrom.py): 32 MB, every one of its 64 banks in every window, then a
# save state through the Pocket's side with banks above 31 in the windows. No game needed.
#   bash tools/bank-test.sh     (after any change to the mapper or to the ROM's size)
# SIM_MAIN=1: the main bitstream's console, without Virtua Racing's chip.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$PWD/build/bank_test
mkdir -p "$OUT"
if [ -z "${NO_BUILD:-}" ]; then bash tools/sim.sh --frames 1 > /dev/null; fi
python3 -I tools/bankrom.py "$OUT/rom.bin"
echo "1 of 2: every bank in every window"
(cd src/fpga/core/rtl/FX68K && "$OLDPWD/build/sim/obj${SIM_MAIN:+-main}/Vsystem" "$OUT/rom.bin" --out "$OUT" --frames 4 --every 4 > "$OUT/run.txt")
python3 -I - "$OUT/f_00004.png" <<'PY'
import struct, sys, zlib
d, i, z = open(sys.argv[1], 'rb').read(), 8, b''
while i < len(d):
    n = struct.unpack('>I', d[i:i + 4])[0]
    if d[i + 4:i + 8] == b'IDAT':
        z += d[i + 8:i + 8 + n]
    i += 12 + n
r, g, b = zlib.decompress(z)[1:4]      # the first row's filter byte, then its first dot
what = 'green' if g > 128 and r < 64 else 'red' if r > 128 and g < 64 else f'{r},{g},{b}'
print({'green': 'good   all 64 banks in all 7 windows', 'red': 'FAILED a bank is wrong'}.get(what, f'FAILED the ROM is not read ({what})'))
sys.exit(what != 'green')
PY
echo "2 of 2: a save state with banks above 31 in"
NO_BUILD=1 bash tools/state-test.sh "$OUT/rom.bin" --at 4 --frames 6 --pocket --name bank_test | tee "$OUT/state.txt"
grep -q "bank_test: ok" "$OUT/state.txt"
