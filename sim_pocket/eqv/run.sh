#!/bin/sh
# The Pocket's explicit-RAM memories against the MiSTer core's originals (tb_eqv.sv).
#   sim_pocket/eqv/run.sh <MiSTer core repo>          g42_sdpram's behavioural model
#   ALTSYNCRAM=1 sim_pocket/eqv/run.sh <MiSTer repo>  g42_sdpram's altsyncram instance
#                                                     (on lint/stubs/altsyncram.v)
# Ends EQUIVALENT (0 mismatches) when they agree.
M="$1"
[ -f "$M/rtl/video/mob/g42_rle_objram.sv" ] || { echo "usage: $0 <Arcade-Atari-G42_MiSTer checkout>"; exit 1; }
M=$(cd "$M" && pwd)
cd "$(dirname "$0")"
P=../../rtl
rm -rf ref obj; mkdir ref
for f in video/mob/g42_rle_objram video/mob/g42_rle_sort video/mob/g42_rle_checksum video/mob/g42_rle_render board/g42_eeprom; do
  b=$(basename $f); sed -E "s/^module ${b}\b/module ${b}_ref/" "$M/rtl/$f.sv" > ref/${b}_ref.sv
done
EXTRA=""
[ -n "$ALTSYNCRAM" ] && EXTRA="-DUSE_ALTSYNCRAM=1 ../lint/stubs/altsyncram.v"
verilator --binary --timing -j 4 -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN -Wno-CASEINCOMPLETE \
  -DSIMULATION=1 $EXTRA --top-module tb_eqv --Mdir obj -o tb_eqv \
  $P/g42_pkg.sv $P/video/mob/g42_rle_pkg.sv $P/mem/g42_sdpram.sv \
  $P/video/mob/g42_rle_objram.sv $P/video/mob/g42_rle_sort.sv $P/video/mob/g42_rle_checksum.sv $P/video/mob/g42_rle_render.sv $P/board/g42_eeprom.sv \
  ref/*.sv tb_eqv.sv > obj.log 2>&1 || { grep -m 20 "%Error" obj.log; exit 1; }
./obj/tb_eqv
