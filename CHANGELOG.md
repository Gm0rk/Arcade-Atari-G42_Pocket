# Changelog

What changed in the Atari G42 Pocket port, newest build first. Each build's changes are grouped by type: **Added**, **Fixed**, **Changed**, **Removed**, **Docs & tools**. The commit message for each build is in [COMMIT.md](COMMIT.md).

Build numbers count the port's development builds in order; `core.json`'s version is 0.1.(build - 1).

## Build 2 (2026-11-28)

**Fixed**
- Quartus 18.1 stopped Analysis & Synthesis at `g42_pocket.sv` line 127 ("constant expression cannot contain a hierarchical identifier"): the game id was read as a member of the configuration struct in a `localparam`. It is now the configuration's top byte, and the configuration reaches `g42_core` as a plain 64-bit parameter (`rtl/pocket/g42_pocket.sv`, `rtl/g42_core.sv`).

## Build 1 (2026-11-28)

**Added**
- First build of the Pocket port of the Arcade-Atari-G42 MiSTer core (Build 8): one Pocket core per game (Road Riot 4WD, Guardians of the 'Hood, Danger Express), each with its own bitstream, platform, button names and Core Settings.
- Quartus project `src/fpga/AtariG42.qpf` with one revision per game (`RoadRiot4WD`, `GuardiansOfTheHood`, `DangerExpress`); each fixes the game's configuration, so hardware it does not have is removed (`src/fpga/core/core_top.v`).
- The board on the Pocket (`rtl/pocket/g42_pocket.sv`): the 68000 program in PSRAM and half the work RAM plus the RAM at $E80000 in SRAM, both with no wait states (`g42_psram.sv`, `g42_sram.sv`); the ROM file and the save through the bridge (`pocket_dl.sv`, `pocket_nvram.sv`); idle frames whose colour says why the game is held, and a green block for the first 10 s of a game.
- Core Settings: Service Mode, Wheel Sensitivity (Road Riot 4WD). L2 held is the test switch.
- The EEPROM saved per game, the same bytes as the MiSTer core's `.nvm`.

**Changed**
- `rtl/mem/sdram.sv`: the MiSTer controller made for the Pocket's SDRAM: 286 us power-up wait, NOP at power-up, `init_done` (Setup waits for it).
- `rtl/board/g42_eeprom.sv`: a 32-bit read port on the bridge's clock for the save slot.
- `rtl/video/g42_palette.sv`: two true dual-port RAMs (4 M10K fewer).
- `rtl/g42_core.sv`: `run_gate` releases the game on an idle frame's start, so the picture switches without a broken frame.

**Removed**
- CRT Adjust, the scandoubler, the OSD's Debug page and overlay, MiSTer's framework.

**Docs & tools**
- `tools/pocket_rom_pack.py` (MRA + MAME zip -> `.rom`), `tools/make_release.py` (each game's core on the SD card; `--profile` writes `pocket_release.json`), `tools/g42_rom_format.py` (the release packager's ROM plug-in), `tools/rbf_reverse.py`, `tools/make_images.py`.
- `sim_pocket/`: lint of each bitstream and a simulation of the board on SDRAM, PSRAM and SRAM models, loaded through the bridge, running a 68000 test program.
- README and `docs/POCKET_PORT.md`.
