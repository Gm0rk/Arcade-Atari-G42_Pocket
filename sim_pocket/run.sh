#!/bin/sh
# The Pocket board (rtl/pocket/g42_pocket.sv) on SDRAM, PSRAM and SRAM models, loaded
# through the bridge, running a 68000 test program (Verilator 5). See tb_pocket.sv.
#   sim_pocket/run.sh                 build and run (a bridge word every 88 clk_74a clocks)
#   sim_pocket/run.sh +gap=6          a faster host
#   sim_pocket/run.sh +burst=31       31 image words back to back: the FIFO holds them, the drain is measured
#   sim_pocket/run.sh +burst=40       40: the FIFO overflows (a magenta screen, FAIL)
#   SYSTEM=1 sim_pocket/run.sh ...    the system bitstream's board (Guardians and Danger Express);
#                                     +guardian loads a Guardians header, +wronggame Road Riot's (refused)
cd "$(dirname "$0")"
R=../rtl
OBJ=obj_tb; DEFS=""
[ -n "$SYSTEM" ] && { OBJ=obj_tb_sys; DEFS="-DTB_SYSTEM=1"; }
python3 prog/make_test_rom.py >/dev/null || exit 1
if [ ! -x $OBJ/tb_pocket ] || [ -n "$(find $R tb_pocket.sv sdram_chip.sv async_chips.sv -newer $OBJ/tb_pocket 2>/dev/null)" ]; then
  rm -rf $OBJ
  verilator --binary --timing -j 4 -O2 --timescale 1ns/1ps -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-CASEINCOMPLETE \
    -Wno-UNOPTFLAT -Wno-MULTIDRIVEN -Wno-BLKANDNBLK -Wno-SYNCASYNCNET -Wno-INITIALDLY -Wno-LATCH -Wno-COMBDLY \
    -DSIMULATION=1 $DEFS -I$R/fx68k --top-module tb_pocket --Mdir $OBJ -o tb_pocket \
    lint/stubs/T65.sv \
    $R/g42_pkg.sv $R/video/mob/g42_rle_pkg.sv \
    $R/fx68k/fx68k.sv $R/fx68k/fx68kAlu.sv $R/fx68k/uaddrPla.sv \
    $(ls $R/cpu/*.sv $R/board/*.sv $R/asic65/*.sv $R/video/*.sv) \
    $(ls $R/video/mob/*.sv | grep -v rle_pkg) \
    $R/jsa3/g42_jsa3.sv $R/jsa3/g42_sound_comm.sv \
    $R/mem/g42_dpram.sv $R/mem/g42_dpram_d2k.sv $R/mem/g42_tdpram.sv $R/mem/g42_sdpram.sv $R/mem/g42_rom_loader.sv \
    $R/mem/g42_sdram_arb.sv $R/mem/g42_sdram_selftest.sv $R/mem/sdram.sv \
    $R/debug/g42_dbg_text.sv $R/g42_core.sv \
    $(ls $R/jt51/hdl/*.v $R/jt6295/hdl/*.v) \
    $R/pocket/pocket_dl.sv $R/pocket/pocket_nvram.sv $R/pocket/pocket_video.sv $R/pocket/g42_psram.sv \
    $R/pocket/g42_sram.sv $R/pocket/g42_pocket.sv \
    sdram_chip.sv async_chips.sv tb_pocket.sv > $OBJ.log 2>&1 || { grep -m 30 "%Error" $OBJ.log; tail -5 $OBJ.log; exit 1; }
fi
ln -sf ../rtl/fx68k/microrom.mem microrom.mem
ln -sf ../rtl/fx68k/nanorom.mem nanorom.mem
./$OBJ/tb_pocket "$@"
