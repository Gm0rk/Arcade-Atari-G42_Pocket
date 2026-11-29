# Commit messages

The commit message for each build, newest first.

## Build 2

```
Build 2: fix Quartus 18.1 analysis error in g42_pocket

Quartus 18.1 rejects a struct member in a constant expression
(error 10742 at g42_pocket.sv line 127, localparam GAME =
CFG.game_id). The game id is now GAME_CFG[63:56], and g42_core's
CFG_VALUE is a plain [63:0] parameter instead of g42_cfg_t, so no
struct-typed parameter remains.

Lint (all three revisions) and the sim_pocket board simulation pass.
```

## Build 1

```
Build 1: Atari G42 for the Analogue Pocket

Port of the Arcade-Atari-G42 MiSTer core (Build 8) to the Analogue
Pocket, laid out as the T-Unit Pocket port: one Pocket core per game,
each from its own Quartus revision of src/fpga/AtariG42.qpf
(RoadRiot4WD, GuardiansOfTheHood, DangerExpress).

- rtl/pocket/: the board wrapper, the bridge loader (G42P ROM file
  header, 32-word FIFO), the save slot and Core Settings, PSRAM (68000
  program) and SRAM (work RAM) controllers with no wait states, video
  and I2S output, idle frames with status colours
- rtl/: the MiSTer core's RTL with the Pocket options: fixed game
  configuration, external program ROM and work RAM, smaller self-test
  and size table, the EEPROM's bridge port, true dual-port palette,
  run_gate; sdram.sv made for the Pocket's SDRAM
- tools/: pocket_rom_pack.py, make_release.py (--profile writes
  pocket_release.json), g42_rom_format.py, rbf_reverse.py,
  make_images.py
- sim_pocket/: lint per bitstream; the board on chip models through
  the bridge with a 68000 test program (passes)

Not yet compiled in Quartus or run on a Pocket.
```
