#!/bin/bash
# Lint the whole Pocket top level (core_top) of one game's bitstream with Verilator.
# The Intel primitives Quartus provides (altera_pll, altddio_out), the framework's
# mf_datatable and the T65 (VHDL) get stand-ins from stubs/ so the design elaborates;
# g42_tdpram uses its behavioural model (SIMULATION), g42_sdpram its altsyncram instance
# (USE_ALTSYNCRAM, on stubs/altsyncram.v), so the ports and widths Quartus sees are checked.
# Run from anywhere:
#   sim_pocket/lint/lint_top.sh            Road Riot 4WD (RoadRiot4WD revision)
#   sim_pocket/lint/lint_top.sh guardian   Guardians of the 'Hood
#   sim_pocket/lint/lint_top.sh dangerex   Danger Express
#   sim_pocket/lint/lint_top.sh system     the system bitstream (Guardians and Danger Express)
# 0 "%Error" lines = clean.
cd "$(dirname "$0")/../.."
S=sim_pocket/lint/stubs
case "$1" in
	guardian) DEF="+define+G42_GAME_GUARDIAN=1" ;;
	dangerex) DEF="+define+G42_GAME_DANGEREX=1" ;;
	system)   DEF="+define+G42_SYSTEM=1" ;;
	*)        DEF="+define+G42_GAME_ROADRIOT=1" ;;
esac
R=rtl
verilator --lint-only $DEF +define+SIMULATION=1 +define+USE_ALTSYNCRAM=1 -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  -Wno-PINCONNECTEMPTY -Wno-CASEINCOMPLETE -Wno-UNOPTFLAT -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN -Wno-BLKANDNBLK \
  -Wno-SYNCASYNCNET -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNDRIVEN -Wno-GENUNNAMED -Wno-VARHIDDEN \
  -Wno-INITIALDLY -Wno-LATCH -Wno-COMBDLY -Wno-ASCRANGE -Wno-SELRANGE -Wno-WIDTHCONCAT \
  -I$R/fx68k --top-module core_top \
  $S/altera_pll.v $S/altddio_out.v $S/altsyncram.v $S/mf_datatable.v $S/T65.sv \
  $R/g42_pkg.sv $R/video/mob/g42_rle_pkg.sv \
  $R/fx68k/fx68k.sv $R/fx68k/fx68kAlu.sv $R/fx68k/uaddrPla.sv \
  $(ls $R/cpu/*.sv $R/board/*.sv $R/asic65/*.sv $R/video/*.sv) \
  $(ls $R/video/mob/*.sv | grep -v rle_pkg) \
  $R/jsa3/g42_jsa3.sv $R/jsa3/g42_sound_comm.sv \
  $R/mem/g42_dpram.sv $R/mem/g42_dpram_d2k.sv $R/mem/g42_tdpram.sv $R/mem/g42_sdpram.sv $R/mem/g42_rom_loader.sv \
  $R/mem/g42_sdram_arb.sv $R/mem/g42_sdram_selftest.sv $R/mem/sdram.sv \
  $R/debug/g42_dbg_text.sv $R/g42_core.sv \
  $(ls $R/jt51/hdl/*.v $R/jt6295/hdl/*.v) \
  $R/pocket/*.sv \
  src/fpga/core/core_top.v src/fpga/core/core_bridge_cmd.v src/fpga/core/mf_pll_g42.v src/fpga/core/pin_ddio_clk.v \
  src/fpga/apf/common.v 2>&1
