#!/bin/bash
# The loader (src/loader/loader.asm) run on a Pocket written from Analogue's documents
# (sim/loader): the bitstream it starts for every serial core_top.sv knows, the files it
# loads and in what order, and what it does when the card lets it down.
#   bash tools/loader-test.sh [game ...]     (roms/* by default)
# What it sends is then played into the core itself by tools/top-test.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
bash tools/loader.sh --check
shopt -s nullglob
games=("$@"); [ $# -gt 0 ] || games=(roms/*.md)
python3 -I sim/loader/test.py ${games[@]+"${games[@]}"}
