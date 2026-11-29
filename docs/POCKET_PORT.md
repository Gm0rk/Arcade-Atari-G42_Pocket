# Atari G42 for the Analogue Pocket: port notes

Status: **Build 2. Not compiled through in Quartus (Build 1 stopped in Analysis & Synthesis on a
struct member in a constant expression, which Quartus 18.1 rejects; fixed), not run on a Pocket.** What has been checked is listed
under "Verification"; everything else is a plan. The design follows the T-Unit Pocket port
(Arcade-Midway-T-Unit_Pocket): its layout, tools, loader, save slot and status screens, and the
lessons of its compiles and Pocket runs.

## Scope

One source tree, three bitstreams, one Pocket core per game:

| Quartus revision | Pocket core | Platform | Sets |
|---|---|---|---|
| `RoadRiot4WD` | `Gm0rk.RoadRiot4WD` | `g42_roadriot` | roadriot, roadriota, roadriotb |
| `GuardiansOfTheHood` | `Gm0rk.GuardiansOfTheHood` | `g42_guardian` | guardian |
| `DangerExpress` | `Gm0rk.DangerExpress` | `g42_dangerex` | dangerex |

Each revision defines one macro (`G42_GAME_ROADRIOT`, `G42_GAME_GUARDIAN`, `G42_GAME_DANGEREX`);
`src/fpga/core/core_top.v` turns it into the game's eight configuration bytes (the MRAs'
`<rom index="1">`) and the size of the object size table, and passes them to the core as
constants (`g42_core` `CFG_CONST`). Hardware a game does not have is then removed by synthesis:
the ASIC65's TMS32010 and its program RAM outside Road Riot, the ADC0809 outside Road Riot, the
SLOOP on Danger Express. Opening the project without a revision's macro stops the compile with a
module named `G42_no_game_selected__open_the_..._revision`.

Left out, because the Pocket's FPGA (5CEBA4F23C8: 18,480 ALMs, 308 M10K, 66 DSP) is smaller
than the DE10-Nano's: CRT Adjust (and Auto-Width), the scandoubler and video filters, the OSD's
Debug page and overlay, and MiSTer's framework (the Pocket has its own).

## What it is made of

```
src/fpga/core/core_top.v       Pocket top: PLL, host commands, save slot, the board, video and audio out
src/fpga/core/mf_pll_g42.v     clk_sys 57.272727, clk_ram 114.545454, clk_vid 7.159091 MHz (and 90 deg)
src/fpga/core/core_constraints.sdc
rtl/pocket/g42_pocket.sv       the board: g42_core, SDRAM/PSRAM/SRAM, loader, controls, reset, idle frames
rtl/pocket/pocket_dl.sv        bridge (clk_74a) -> FIFO -> the core's ioctl bus; ROM file header
rtl/pocket/pocket_nvram.sv     save slot readback, its data slot table entry, Core Settings
rtl/pocket/g42_psram.sv        PSRAM: the 68000 program, zero wait states
rtl/pocket/g42_sram.sv         SRAM: work RAM $FF8000-$FFFFFF and the RAM at $E80000
rtl/pocket/pocket_video.sv     VS, HS, DE, RGB to APF's video output
rtl/pocket/pocket_audio.sv     box filter, 48 kHz I2S
rtl/mem/sdram.sv               the MiSTer controller, made for the Pocket's SDRAM (see below)
rtl/ ...                       everything else is the MiSTer core's RTL (Build 8), with the Pocket options
```

### MiSTer to Pocket

| MiSTer | Pocket |
|---|---|
| hps_io: the MRA's ROM image, configuration and NVRAM as an ioctl byte stream | `pocket_dl`: data slot 0 (the `.rom` file) and slot 1 (the save) as the same byte stream; the configuration is fixed by the bitstream and only checked |
| 68000 program ROM in SDRAM behind a 16 KB cache (22 M10K) | PSRAM (`g42_top` `EXT_PROG`), no cache, no wait states |
| work RAM $FF0000-$FFFFFF in block RAM (64 KB) | $FF0000-$FF7FFF in block RAM (everything the video reads), $FF8000-$FFFFFF and $E80000 in SRAM (`EXT_WRAM`) |
| SDRAM self-test sweep of 4 K words | 1 K words (`TRUTH_AW` 10) |
| object size table of 5120 entries | the game's size: 1024 (Road Riot), 5120 (Guardians), 4096 (Danger Express) |
| palette RAM inferred (two simple dual-port copies) | two true dual-port RAMs (`g42_tdpram`), half the blocks |
| OSD: Service Menu, wheel sensitivity | Core Settings: Service Mode, Wheel Sensitivity (Road Riot); L2 held is also the test switch |
| `.nvm` file | the save slot, the same bytes |

Every Pocket change in `rtl/` outside `rtl/pocket/` is marked "Modified for Arcade-Atari-G42_Pocket
(2026)" in its file: `g42_core.sv`, `board/g42_top.sv`, `board/g42_mainram.sv`,
`board/g42_eeprom.sv`, `mem/g42_sdram_selftest.sv`, `mem/sdram.sv`, `video/g42_palette.sv`,
`video/mob/g42_rle.sv`, `video/mob/g42_rle_prescan.sv`. With the MiSTer core's parameters (and
`run_gate` tied high) the options are off; the palette's and the EEPROM's RAMs are built
differently but behave the same, but for the palette's read-during-write noted in its file.

## The Pocket's memories

| | Part | Use | How |
|---|---|---|---|
| SDRAM | AS4C32M16MSA-6, 64 MB, 1.8 V | the ROM image (as on MiSTer, the MRAs' `<romstruct>` layout), up to 32 MB | `rtl/mem/sdram.sv` at 114.545 MHz, CL 3, one word per access |
| PSRAM | AS1C8M16PL-70, die 0 | the 68000 program (512 KB), a copy the loader writes | `g42_psram`: asynchronous, address/data multiplexed, every access 6 clocks |
| SRAM | AS6C2016-55, 256 KB | work RAM $FF8000-$FFFFFF (32 KB), RAM $E80000 (4 KB) | `g42_sram`: every access 5 clocks; cleared when a ROM file starts |

The 68000 runs from the PSRAM and the SRAM with no wait states: on its bus a read's data is needed
9 clk_sys after the strobe (measured on fx68k), and both controllers answer within 7 (`g42_top`
checks it in simulation).

SDRAM controller changes for the Pocket's part (`rtl/mem/sdram.sv`): the extended mode register,
13-clock refresh slots (tRFC 80 ns), 286 us of clock before the first command (the part asks for
200; the MiSTer controller waited 143), the command register powers up as NOP, and `init_done`:
`core_top` reports Setup to the Pocket only once the power-up is over, as the Pocket starts
sending the data slots at Setup (the T-Unit port's finding). The chip clock is clk_ram inverted
through a DDIO output; the read capture point is still chosen at run time by the SDRAM self-test
(eight settings 4.4 ns apart), as on MiSTer.

## Bridge map and the ROM file

| Address | |
|---|---|
| `0x10000000` | data slot 0, the ROM file (`data.json` "Game ROM", required) |
| `0x20000000` | data slot 1, the EEPROM (2 KB, nonvolatile, `.sav`) |
| `0x40000000` | Core Settings > Service Mode (write only) |
| `0x40000004` | Core Settings > Wheel Sensitivity: 0 Medium, 1 High, 2 Low (write only, persists) |
| `0xF8000000` | the host command block (`core_bridge_cmd`) |

The ROM file (`tools/pocket_rom_pack.py`, or the packager with `tools/g42_rom_format.py`):

```
0x0000  header, 4 KB: "G42P" (0x47343250), the eight configuration bytes (byte 0 in bits 31:24
        of the second word), the image length; 32-bit big-endian words
0x1000  the image: MRA <rom index="0">, padded to 4 bytes
```

Byte 0 of the configuration is the game id (0 Road Riot 4WD, 1 Danger Express, 2 Guardians of the
'Hood); `dist/games.json` sends each `.rom` to its game's core. The bitstream compares all eight
bytes with its own and holds the game (a red screen) if they differ.

The loader: Analogue's bridge peripheral (`apf/io_bridge_peripheral.v`) moves one word in 8 SPI
bytes, at most every 88 clk_74a clocks (1.18 us, its comment). The core takes a word in about
0.58 us (four bytes and two SDRAM writes, measured in simulation), so the FIFO (32 words, MLAB)
only has to ride out SDRAM refresh slots. `fifo_overflow` latches if it ever overflows (a magenta
screen).

The save slot: the Pocket writes the save into the core when it starts (through the loader, as
MiSTer's NVRAM download: the EEPROM's factory image from the ROM is then not used) and reads it
back when the core is quit. The EEPROM has a second read port on the bridge's clock, four bytes
wide, because the Pocket's reads are buffered: the word it takes is the one latched at the
previous read strobe, with no time for four byte reads in another clock domain. The data slot
table entry is kept at 2 KB so a save is written even when none was loaded (both as the T-Unit
port's `pocket_nvram`).

## Picture and status screens

The core's picture is 336 x 240 of a 456 x 262 raster at 59.923 Hz, one dot per clk_vid
(7.159 MHz); `video.json` scales it at 4:3. APF's rules: one clock of VS at the frame start, one of
HS per line, never together, HS at least 3 clocks after VS, RGB 0 outside DE. VS goes out at the
vertical sync's leading edge and HS 4 dots after each horizontal sync's leading edge.

While the game is held, `g42_pocket` sends frames of the same timing from a second copy of the
timing generator, which never stops after the PLL locks. The game is released on the clock that
generator starts a frame (`g42_core` `run_gate`), so the game's raster then runs in step with it
and the picture switches from one to the other (and back, on a reset) without a broken frame.
Those frames are one colour that says why the game is held:

| Colour | Why |
|---|---|
| magenta | the loader's FIFO overflowed |
| red | the ROM file is another game's (its configuration is not this bitstream's) |
| yellow | the ROM file is not loaded: not complete, no header, or shorter than its header says |
| blue | the host has not released reset |
| grey | anything else: the SDRAM's power-up, the SDRAM self-test, the object prescan (0.2-0.6 s) |

For the first 10 s of a running game a green block (16 x 8 pixels) sits at the top left.
`DEBUG_STATUS` in `core_top.v` set to 0 makes the frames black and drops the block.

## Sound

The JSA III's mono output is averaged over 1024 clk_sys (17.9 us, a box filter with its first null
at 55.9 kHz), crosses to clk_74a with a toggle and goes out as 48 kHz I2S, 16 bits in 32-bit slots,
the same sample on both channels.

## Clocks and constraints

One PLL from clk_74a: clk_sys 57.272727 MHz (4 x the board's 14.318181 MHz), clk_ram twice
that, clk_vid the dot rate, clk_vid_90. They are timed against each other; clk_74a is
asynchronous to them, and every crossing goes through the loader's FIFO, a dual-clock RAM (the
EEPROM's save port), two-flop synchronisers or a toggle. `core_constraints.sdc`: the clock groups,
the SDRAM clock (`sdram_clk`, clk_ram inverted), SDRAM output and input delays from the chip's
data sheet (only the falling-edge capture path is timed; the rising-edge alternatives are chosen
by the self-test only if they read correctly), PSRAM and SRAM pins as false paths (fixed-length
state machines with I/O-cell registers), the MiSTer core's multicycle paths for the 68000 (2) and
the 6502 (8). `post_flow.tcl` runs `timing_paths.tcl` after each compile:
`output_files/<revision>.paths.txt`.

## Fit estimate

No Quartus compile yet. Block RAM, counted from a Yosys elaboration of each game's board with
Quartus's M10K shapes (true dual-port where `g42_tdpram` is used, one copy per read port elsewhere,
memories under 1 Kbit as logic or MLAB):

| | Road Riot 4WD | Danger Express | Guardians |
|---|---:|---:|---:|
| motion object framebuffers | 200 | 200 | 200 |
| work RAM $FF0000-$FF7FFF | 32 | 32 | 32 |
| object size table | 2 | 8 | 10 |
| everything else | 44 | 39 | 39 |
| **M10K (of 308)** | **about 278** | **about 279** | **about 281** |

Quartus may place some small tables (the YM2151's) in logic and use fewer, or, as the MiSTer
core's notes say of a nearly full device, build small memories from registers.

Logic, from Yosys's Cyclone V synthesis of Guardians' board (the largest; `synth_intel_alm`):
about 10,600 LUTs, 3,400 adder cells and 10,300 flip-flops, roughly 10,000 to 11,000 ALMs of
18,480 counting the small memories it puts in MLABs. Yosys does not pack like Quartus, so this
says the design is not near the ALM limit, not what Quartus will report. (Yosys cannot map the
EEPROM's byte-enabled RAM to M10K and builds it from registers; the estimate uses a four-lane
copy of `g42_eeprom` that it can map. Quartus infers the real file's form, Intel's byte-enable
template.)

## Verification

- Verilator lint of `core_top` for each game (`sim_pocket/lint/lint_top.sh`, `guardian`,
  `dangerex`): no errors.
- `sim_pocket/run.sh`: the board (`g42_pocket`) on models of the SDRAM (CL 3, the data window
  checked, tRCD, tRC, tRFC, the power-up wait, the mode register, the refresh interval), the PSRAM
  and the SRAM (16'hDEAD on the bus until a read's word is due; tWP, tAW, tDW on writes), loaded
  through the bridge at Analogue's fastest rate, with a 68000 test program from the PSRAM
  (`sim_pocket/prog/make_test_rom.py`, Danger Express's configuration). Result:
  - the SDRAM's first command at 287 us, Setup at 288 us; the ROM file and the save in 21 ms with
    the FIFO never above 1 word; the header accepted; the self-test passed (capture setting 5);
    the prescan ran; the game left reset on an idle frame's start;
  - the program's checks all passed: SRAM work RAM (and the stack), block RAM work RAM, SRAM
    byte writes, the RAM at $E80000, the palette, an EEPROM write after its unlock;
  - the save slot read back with the Pocket's buffered reads: the save as loaded, with the
    program's byte; the data slot table entry: slot 1, 0x800 bytes;
  - video: no rule broken, every line 336 dots, the game's raster the idle frames' in every clock
    after the release, the status colours yellow, grey, then the green block;
  - no timing error from the three chip models.
- `+burst=31`: 31 words back to back fit the FIFO and drain at 0.58 us a word. `+burst=40`: the
  FIFO overflows and the screen turns magenta (the run then fails, as it should).
- `+nosave`: no save file; the EEPROM reads back blank ($FF) but for the program's byte.
  `+wronggame`: a ROM file with Road Riot's configuration; the screen turns red and the game stays
  held (the run times out, as it should).
- `tools/pocket_rom_pack.py` on Road Riot's MRA with stand-in ROM files: every part at its
  `<romstruct>` offset, the program and object ROMs interleaved high byte first, the image
  0x4C0000 bytes; `tools/g42_rom_format.py` builds the same file.
- `tools/make_release.py` on stand-in bitstreams: the three cores, their platforms and Assets
  folders, each core's `input.json` and `interact.json`.

Not checked: anything in Quartus (fit, timing, the PLL's fractional settings), anything on a
Pocket (the bridge's real rate, the PSRAM's power-up mode, the SDRAM at the pins, video and audio
output), any real game in simulation (no ROMs here).

## Packaging

Each game's core on the SD card (what `make_release.py` and the packager write):

```
Cores/Gm0rk.<shortname>/
    bitstream.rbf_r     src/fpga/output_files/<revision>.rbf with each byte's bits reversed
    core.json           the root core.json with the game's shortname, description, platform
    input.json          the game's button names (dist/games.json "buttons", then Start, Coin)
    interact.json       the root interact.json with only the game's settings ("interact")
    data.json video.json audio.json variants.json info.txt     as they are
    icon.bin            dist/icon.bin
Platforms/<platform>.json            category, name, year, manufacturer
Platforms/_images/<platform>.bin     dist/platforms/_images/<platform>.bin (else atari_g42.bin)
Assets/<platform>/common/<set>.rom   tools/pocket_rom_pack.py --release
```

| shortname | revision | platform | game id |
|---|---|---|---|
| RoadRiot4WD | RoadRiot4WD | g42_roadriot | 0 |
| GuardiansOfTheHood | GuardiansOfTheHood | g42_guardian | 2 |
| DangerExpress | DangerExpress | g42_dangerex | 1 |

With the Pocket release packager: open `pocket_release.json` (its ROM plug-in is
`tools/g42_rom_format.py`). After changing `dist/games.json`, run
`python tools/make_release.py --profile` to write the profile again.
`tools/make_images.py` makes text placeholders for the platform images; replace them with real
pictures (521 x 165, the Pocket's format) under the same names.

## Known gaps, in the order they matter

1. A Quartus compile of each revision: fit (block RAM is the tight resource), timing, the PLL.
2. A Pocket run: the PSRAM's power-up mode (the controller assumes the data sheet's asynchronous
   default), the SDRAM capture settings the self-test finds, the bridge rate.
3. Options the MiSTer core has and this one does not: CRT Adjust, the debug page.
