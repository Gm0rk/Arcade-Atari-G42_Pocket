//============================================================================
//  Atari G42 for Analogue Pocket
//  g42_pocket.sv -- the board on the Pocket: g42_core with its memories,
//  loader, controls, reset and the picture while it is held
//
//  g42_core (rtl/) is the MiSTer core's game system; this module gives it
//  what MiSTer's framework did:
//
//    loader   pocket_dl: the data slots -> the core's ioctl bus (ROM image
//             to SDRAM, the 68000 program also to PSRAM; the saved EEPROM)
//    SDRAM    sdram (rtl/mem), the MiSTer controller for the Pocket's part
//    PSRAM    g42_psram: the 68000 program, read with no wait states
//    SRAM     g42_sram: work RAM $FF8000-$FFFFFF and the RAM at $E80000
//    controls the Pocket's buttons -> MiSTer joystick bits, for this game
//    reset    the host's reset, and the ROM file not (yet) loaded or not
//             this bitstream's game
//    picture  the core's, or frames of the same timing while it is held
//
//  GAME_CFG is the configuration bytes (the MRA's <rom index="1">), fixed by
//  the Quartus revision (core_top.v) in the bits CFG_MASK selects; hardware
//  a fixed configuration rules out is removed by synthesis. A game's own
//  bitstream fixes all of them. The system bitstream (Guardians of the 'Hood
//  and Danger Express, NO_RR) fixes the bits the two games share and takes
//  the others, and with them the game and its controls, from the ROM file's
//  header (pocket_dl hdr_cfg).
//
//  Block RAM: the Pocket's FPGA has 308 M10K against the DE10-Nano's 553.
//  The motion-object framebuffers (200) and the rest of the video stay on
//  chip; the 68000's program ROM (and the 22-block cache it needed on
//  MiSTer) is in PSRAM and half the work RAM plus the RAM at $E80000 (36
//  blocks) in SRAM, both at zero wait states (g42_top EXT_PROG, EXT_WRAM).
//  The SDRAM self-test sweeps 1 K words (TRUTH_AW 10, 2 blocks) and the
//  object size table has the game's size (PRESCAN).
//
//  Bring-up status (DEBUG_STATUS, as the T-Unit port): while the game is
//  held, the frames are one colour that says why: magenta the loader's FIFO
//  overflowed, yellow the ROM file is not loaded (not complete, or no
//  header), red the ROM file is another game's, blue the host has not
//  released reset, grey anything else (the SDRAM's power-up, the SDRAM
//  self-test and the object prescan, about half a second). For the first
//  10 s of a running game a green block (16 x 8 pixels) sits at the top
//  left of the picture. With DEBUG_STATUS 0 the frames are black and there
//  is no block.
//
//  Clock domains: clk_74a (bridge, controller and setting inputs), clk
//  (clk_sys, 57.272727 MHz), clk_ram (114.545454 MHz, the SDRAM controller,
//  2 x clk_sys from the same PLL).
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//============================================================================

`default_nettype none

module g42_pocket
	import g42_pkg::*;
#(
	parameter [63:0]    GAME_CFG     = 64'd0,      // g42_cfg_t's bits (a plain vector, set from Verilog)
	parameter [63:0]    CFG_MASK     = 64'hFFFF_FFFF_FFFF_FFFF,  // GAME_CFG's fixed bits; the rest the ROM file's
	parameter bit       NO_RR        = 1'b0,       // no Road Riot 4WD (the system bitstream)
	parameter int       PRESCAN      = 5120,
	parameter bit       DEBUG_STATUS = 1'b1
) (
	// ---- APF bridge and inputs (clk_74a) ------------------------------------------
	input  wire         clk_74a,
	input  wire         bridge_wr,
	input  wire  [31:0] bridge_addr,
	input  wire  [31:0] bridge_wr_data,
	input  wire         dataslot_requestwrite,
	input  wire         dataslot_allcomplete,
	input  wire         host_reset,          // the host holds the core in reset
	input  wire         svc_test,            // Core Settings: Service Mode
	input  wire  [1:0]  sensitivity,         // Core Settings: Wheel Sensitivity
	input  wire  [31:0] cont1_key,
	input  wire  [31:0] cont2_key,
	input  wire  [31:0] cont3_key,
	input  wire  [31:0] cont1_joy,

	// the EEPROM's save slot port (pocket_nvram), on clk_74a
	input  wire  [8:0]  nv_baddr,
	output wire  [31:0] nv_bq,

	// ---- clocks --------------------------------------------------------------------
	input  wire         clk,                 // clk_sys
	input  wire         clk_ram,
	input  wire         pll_locked,          // asynchronous

	// ---- SDRAM -----------------------------------------------------------------------
	inout  wire  [15:0] dram_dq,
	output wire  [12:0] dram_a,
	output wire  [1:0]  dram_ba,
	output wire  [1:0]  dram_dqm,
	output wire         dram_ras_n,
	output wire         dram_cas_n,
	output wire         dram_we_n,
	output wire         dram_cke,
	output wire         sdram_init_done,     // clk_ram: the SDRAM's power-up is over

	// ---- PSRAM (cram0) -----------------------------------------------------------------
	output wire  [21:16] cram0_a,
	inout  wire  [15:0]  cram0_dq,
	output wire          cram0_clk,
	output wire          cram0_adv_n,
	output wire          cram0_cre,
	output wire          cram0_ce0_n,
	output wire          cram0_ce1_n,
	output wire          cram0_oe_n,
	output wire          cram0_we_n,
	output wire          cram0_ub_n,
	output wire          cram0_lb_n,

	// ---- SRAM ----------------------------------------------------------------------------
	output wire  [16:0] sram_a,
	inout  wire  [15:0] sram_dq,
	output wire         sram_oe_n,
	output wire         sram_we_n,
	output wire         sram_ub_n,
	output wire         sram_lb_n,

	// ---- picture and sound (clk) -----------------------------------------------------------
	output wire         ce_pix,
	output logic [7:0]  vid_r,
	output logic [7:0]  vid_g,
	output logic [7:0]  vid_b,
	output logic        vid_hs,
	output logic        vid_vs,
	output logic        vid_hb,
	output logic        vid_vb,
	output wire signed [15:0] audio,
	output wire         running
);

	// The game id is g42_cfg_t's first byte. Taken from the bits: Quartus 18.1
	// does not allow a struct member in a constant expression. GAME_ID is
	// the bitstream's, or the ROM file's where CFG_MASK leaves it open.
	wire [63:0] hdr_cfg;
	wire [7:0]  GAME_ID = (GAME_CFG[63:56] & CFG_MASK[63:56]) | (hdr_cfg[63:56] & ~CFG_MASK[63:56]);

	//========================================================================
	//  Clock-domain crossings of slow levels
	//========================================================================
	logic [2:0] lock_s, hrst_s, svc_s;
	logic [1:0] sens0_s, sens1_s;
	always_ff @(posedge clk) begin
		lock_s  <= {lock_s[1:0], pll_locked};
		hrst_s  <= {hrst_s[1:0], host_reset};
		svc_s   <= {svc_s[1:0],  svc_test};
		sens0_s <= {sens0_s[0],  sensitivity[0]};
		sens1_s <= {sens1_s[0],  sensitivity[1]};
	end
	wire locked = lock_s[2];

	logic [2:0] lock_r;
	always_ff @(posedge clk_ram) lock_r <= {lock_r[1:0], pll_locked};

	//========================================================================
	//  Loader
	//========================================================================
	wire        ioctl_download, ioctl_wr, ioctl_wait;
	wire [15:0] ioctl_index;
	wire [26:0] ioctl_addr;
	wire [7:0]  ioctl_dout;
	wire        ld_prog_wr, rom_start, rom_ok, hdr_seen, cfg_ok, fifo_overflow;
	wire [21:0] ld_prog_addr;
	wire [15:0] ld_prog_din;
	wire        psram_busy;

	pocket_dl #(.CFG(GAME_CFG), .CFG_MASK(CFG_MASK)) dl (
		.clk_74a               (clk_74a),
		.bridge_wr             (bridge_wr),
		.bridge_addr           (bridge_addr),
		.bridge_wr_data        (bridge_wr_data),
		.dataslot_requestwrite (dataslot_requestwrite),
		.dataslot_allcomplete  (dataslot_allcomplete),

		.clk                   (clk),
		.rst_n                 (locked),
		.ioctl_download        (ioctl_download),
		.ioctl_index           (ioctl_index),
		.ioctl_wr              (ioctl_wr),
		.ioctl_addr            (ioctl_addr),
		.ioctl_dout            (ioctl_dout),
		.ioctl_wait            (ioctl_wait),

		.prog_wr               (ld_prog_wr),
		.prog_addr             (ld_prog_addr),
		.prog_din              (ld_prog_din),
		.prog_busy             (psram_busy),

		.rom_start             (rom_start),
		.rom_ok                (rom_ok),
		.hdr_seen              (hdr_seen),
		.cfg_ok                (cfg_ok),
		.hdr_cfg               (hdr_cfg),
		.fifo_overflow         (fifo_overflow)
	);

	logic [1:0] ovf_s;
	always_ff @(posedge clk) ovf_s <= {ovf_s[0], fifo_overflow};

	//========================================================================
	//  SDRAM
	//========================================================================
	wire [24:0] sdr_addr;
	wire [15:0] sdr_din, sdr_dout;
	wire        sdr_rd, sdr_we, sdr_ready;
	wire [2:0]  cap_sel;

	/* verilator lint_off PINCONNECTEMPTY */
	sdram sdram (
		.SDRAM_DQ          (dram_dq),
		.SDRAM_A           (dram_a),
		.SDRAM_BA          (dram_ba),
		.SDRAM_DQM         (dram_dqm),
		.SDRAM_nRAS        (dram_ras_n),
		.SDRAM_nCAS        (dram_cas_n),
		.SDRAM_nWE         (dram_we_n),
		.SDRAM_CKE         (dram_cke),
		.init              (!lock_r[2]),
		.rd_phase          (cap_sel[1:0]),
		.rd_half           (cap_sel[2]),
		.dbg_refresh_count (),
		.dbg_dq7           (),
		.dbg_dq8           (),
		.dbg_dq9           (),
		.dbg_dq10          (),
		.clk               (clk_ram),
		.addr              (sdr_addr),
		.din               (sdr_din),
		.dout              (sdr_dout),
		.rd                (sdr_rd),
		.we                (sdr_we),
		.ready             (sdr_ready),
		.init_done         (sdram_init_done)
	);
	/* verilator lint_on PINCONNECTEMPTY */

	//========================================================================
	//  PSRAM (68000 program) and SRAM (work RAM)
	//========================================================================
	wire        xprog_rd, xprog_valid;
	wire [18:1] xprog_addr;
	wire [15:0] xprog_q;

	// The loader writes the program while the 68000 is held in reset; the
	// 68000 reads it afterwards. They never overlap.
	g42_psram psram (
		.clk        (clk),
		.rst_n      (locked),
		.rd         (xprog_rd),
		.wr         (ld_prog_wr),
		.addr       (ld_prog_wr ? ld_prog_addr : {4'd0, xprog_addr}),
		.din        (ld_prog_din),
		.be         (2'b11),
		.q          (xprog_q),
		.valid      (xprog_valid),
		.busy       (psram_busy),
		.cram_a     (cram0_a),
		.cram_dq    (cram0_dq),
		.cram_clk   (cram0_clk),
		.cram_adv_n (cram0_adv_n),
		.cram_cre   (cram0_cre),
		.cram_ce0_n (cram0_ce0_n),
		.cram_ce1_n (cram0_ce1_n),
		.cram_oe_n  (cram0_oe_n),
		.cram_we_n  (cram0_we_n),
		.cram_ub_n  (cram0_ub_n),
		.cram_lb_n  (cram0_lb_n)
	);

	wire        xram_rd, xram_wr;
	wire [14:0] xram_addr;
	wire [15:0] xram_din, xram_q;
	wire [1:0]  xram_be;

	/* verilator lint_off PINCONNECTEMPTY */
	g42_sram sram (
		.clk       (clk),
		.rst_n     (locked),
		.rd        (xram_rd),
		.wr        (xram_wr),
		.addr      ({2'd0, xram_addr}),
		.din       (xram_din),
		.be        (xram_be),
		.q         (xram_q),
		.busy      (),
		.clear     (rom_start),
		.clearing  (),
		.sram_a    (sram_a),
		.sram_dq   (sram_dq),
		.sram_oe_n (sram_oe_n),
		.sram_we_n (sram_we_n),
		.sram_ub_n (sram_ub_n),
		.sram_lb_n (sram_lb_n)
	);
	/* verilator lint_on PINCONNECTEMPTY */

	//========================================================================
	//  Controls
	//========================================================================
	// MiSTer joystick bits, as the MRAs' <buttons> and their defaults:
	//   [0] right [1] left [2] down [3] up, then the game's buttons from bit 4
	//   Road Riot 4WD    A Left Trigger, B Right Trigger, Start, Select Coin,
	//                    R Pedal (a docked analog controller's left stick
	//                    steers, its right stick pushed up is the pedal)
	//   Danger Express   A Fire, B Jump, X Duck, Select Coin, Start
	//   Guardians        Y Punch 1, B Kick 1, R Defend, X Punch 2, A Kick 2,
	//                    Select Coin, Start (three players)
	// Pocket keys: [0] up [1] down [2] left [3] right [4] A [5] B [6] X [7] Y
	// [8] L [9] R [10] L2 [11] R2 [14] select [15] start; [31:28] the
	// controller type. L2 on any controller is the test switch, held.
	function automatic [31:0] pad2joy(input [31:0] k, input [7:0] game);
		logic [31:0] j;
		j    = 32'd0;
		j[0] = k[3];
		j[1] = k[2];
		j[2] = k[1];
		j[3] = k[0];
		case (game)
		GAME_ROADRIOT: begin
			j[4] = k[4];
			j[5] = k[5];
			j[6] = k[15];
			j[7] = k[14];
			j[8] = k[9];
		end
		GAME_DANGEREX: begin
			j[4] = k[4];
			j[5] = k[5];
			j[6] = k[6];
			j[7] = k[14];
			j[8] = k[15];
		end
		default: begin
			j[4]  = k[7];
			j[5]  = k[5];
			j[6]  = k[9];
			j[7]  = k[6];
			j[8]  = k[4];
			j[9]  = k[14];
			j[10] = k[15];
		end
		endcase
		pad2joy = j;
	endfunction

	// Analog sticks as MiSTer gives them ({Y, X}, signed), only from a
	// docked analog controller (type 3); otherwise centred.
	function automatic [15:0] stick(input [31:0] key, input [15:0] axes);
		if (key[31:28] == 4'h3) stick = {axes[15] ^ 1'b1, axes[14:8], axes[7] ^ 1'b1, axes[6:0]};
		else                    stick = 16'h0000;
	endfunction

	logic [31:0] k1_s1, k1_s2, k2_s1, k2_s2, k3_s1, k3_s2, j1_s1, j1_s2;
	always_ff @(posedge clk) begin
		k1_s1 <= cont1_key;  k1_s2 <= k1_s1;
		k2_s1 <= cont2_key;  k2_s2 <= k2_s1;
		k3_s1 <= cont3_key;  k3_s2 <= k3_s1;
		j1_s1 <= cont1_joy;  j1_s2 <= j1_s1;
	end

	wire [31:0] joystick_0 = pad2joy(k1_s2, GAME_ID);
	wire [31:0] joystick_1 = pad2joy(k2_s2, GAME_ID);
	wire [31:0] joystick_2 = pad2joy(k3_s2, GAME_ID);
	wire [15:0] joystick_l_analog_0 = stick(k1_s2, j1_s2[15:0]);
	wire [15:0] joystick_r_analog_0 = stick(k1_s2, j1_s2[31:16]);

	wire service = svc_s[2] | k1_s2[10] | k2_s2[10] | k3_s2[10];

	//========================================================================
	//  Reset
	//========================================================================
	// The game is held while the host holds reset and until a ROM file of
	// this game is loaded. (g42_core also holds it during a download, the
	// SDRAM self-test and the object prescan.)
	logic reset_in;
	always_ff @(posedge clk) reset_in <= hrst_s[2] || !rom_ok;

	//========================================================================
	//  The idle frames' timing: the core's own generator, never reset after
	//  the PLL locks. The game is released on the clock it starts a frame
	//  (g42_core run_gate), so the game's raster then runs in step with it.
	//========================================================================
	wire       idl_hb, idl_vb, idl_hs, idl_vs, idl_frame;

	/* verilator lint_off PINCONNECTEMPTY */
	g42_video_timing idle (
		.clk         (clk),
		.rst_n       (locked),
		.ce_pix      (ce_pix),
		.hcnt        (),
		.vcnt        (),
		.hblank      (idl_hb),
		.vblank      (idl_vb),
		.hsync       (idl_hs),
		.vsync       (idl_vs),
		.de          (),
		.line_start  (),
		.frame_start (idl_frame),
		.vblank_rise (),
		.vblank_fall (),
		.vis_x       (),
		.vis_y       ()
	);
	/* verilator lint_on PINCONNECTEMPTY */

	//========================================================================
	//  The game system
	//========================================================================
	wire [7:0] brd_r, brd_g, brd_b;
	wire       brd_hb, brd_vb, brd_hs, brd_vs;

	/* verilator lint_off PINCONNECTEMPTY */
	g42_core #(
		.ROM_CACHE       (1'b0),
		.CFG_CONST       (1'b1),
		.CFG_VALUE       (GAME_CFG),
		.CFG_MASK        (CFG_MASK),
		.NO_RR           (NO_RR),
		.PRESCAN_ENTRIES (PRESCAN),
		.TRUTH_AW        (10),
		.EXT_PROG        (1'b1),
		.EXT_WRAM        (1'b1)
	) core (
		.clk                 (clk),
		.pll_locked          (locked),
		.reset_in            (reset_in),
		.run_gate            (idl_frame),
		.cfg_hdr             (hdr_cfg),

		.service             (service),
		.cpu_div2            (1'b0),
		.disable_wd          (1'b0),
		.sensitivity         ({sens1_s[1], sens0_s[1]}),
		.layer_off           (3'd0),
		.cap_manual          (3'd0),
		.cap_auto            (1'b1),
		.dbg_page            (2'd0),

		.ioctl_download      (ioctl_download),
		.ioctl_upload        (1'b0),
		.ioctl_index         (ioctl_index),
		.ioctl_wr            (ioctl_wr),
		.ioctl_addr          (ioctl_addr),
		.ioctl_dout          (ioctl_dout),
		.ioctl_din           (),
		.ioctl_wait          (ioctl_wait),
		.nvram_dirty         (),
		.nv_bclk             (clk_74a),
		.nv_baddr            (nv_baddr),
		.nv_bq               (nv_bq),

		.joystick_0          (joystick_0),
		.joystick_1          (joystick_1),
		.joystick_2          (joystick_2),
		.joystick_l_analog_0 (joystick_l_analog_0),
		.joystick_r_analog_0 (joystick_r_analog_0),
		.paddle_0            (8'd0),

		.sdr_addr            (sdr_addr),
		.sdr_din             (sdr_din),
		.sdr_rd              (sdr_rd),
		.sdr_we              (sdr_we),
		.sdr_dout            (sdr_dout),
		.sdr_ready           (sdr_ready),
		.cap_sel             (cap_sel),

		.xprog_rd            (xprog_rd),
		.xprog_addr          (xprog_addr),
		.xprog_q             (xprog_q),
		.xprog_valid         (xprog_valid),
		.xram_rd             (xram_rd),
		.xram_wr             (xram_wr),
		.xram_addr           (xram_addr),
		.xram_din            (xram_din),
		.xram_be             (xram_be),
		.xram_q              (xram_q),

		.ce_pix              (ce_pix),
		.vid_r               (brd_r),
		.vid_g               (brd_g),
		.vid_b               (brd_b),
		.vid_hblank          (brd_hb),
		.vid_vblank          (brd_vb),
		.vid_hsync           (brd_hs),
		.vid_vsync           (brd_vs),

		.audio               (audio),
		.led                 (),
		.st_done             (),
		.st_pass             (),
		.running             (running),
		.game_rr             ()
	);
	/* verilator lint_on PINCONNECTEMPTY */

	//========================================================================
	//  Picture: the core's while it runs, else the idle frames, so the
	//  scaler stays locked. g42_core's video output stage registers the
	//  timing generator's syncs once more, at the next ce_pix, so the idle
	//  ones are too: from the clock the game is released, the two are the same
	//  signals (sim_pocket checks it), and the switch either way is seamless.
	//========================================================================
	logic idl_hb_d = 1'b1, idl_vb_d = 1'b1, idl_hs_d = 1'b0, idl_vs_d = 1'b0;
	always_ff @(posedge clk) if (ce_pix) begin
		idl_hb_d <= idl_hb;
		idl_vb_d <= idl_vb;
		idl_hs_d <= idl_hs;
		idl_vs_d <= idl_vs;
	end

	logic show_brd = 1'b0;
	always_ff @(posedge clk) show_brd <= running;

	// the status colour, registered
	logic [23:0] st_rgb = 24'd0;
	always_ff @(posedge clk)
		st_rgb <= ovf_s[1]            ? 24'hFF00FF :
		          (hdr_seen && !cfg_ok) ? 24'hFF0000 :
		          !rom_ok             ? 24'hFFFF00 :
		          hrst_s[2]           ? 24'h0000FF :
		                                24'h404040;

	// the running marker: the first 600 frames (10 s at 59.92 Hz), 16 x 8
	// pixels at the top left
	logic [9:0] mk_frames = 10'd0;
	logic [4:0] mk_x = 5'd0;
	logic [3:0] mk_y = 4'd0;
	logic       mk_hb_d = 1'b1, mk_vb_d = 1'b1;
	always_ff @(posedge clk) if (ce_pix) begin
		mk_hb_d <= brd_hb;
		mk_vb_d <= brd_vb;
		if (!show_brd)                                     mk_frames <= 10'd0;
		else if (brd_vb && !mk_vb_d && mk_frames != 10'd600) mk_frames <= mk_frames + 10'd1;
		if (brd_hb)                              mk_x <= 5'd0;
		else if (!mk_x[4])                       mk_x <= mk_x + 5'd1;
		if (brd_vb)                              mk_y <= 4'd0;
		else if (brd_hb && !mk_hb_d && !mk_y[3]) mk_y <= mk_y + 4'd1;
	end
	wire marker = DEBUG_STATUS && show_brd && mk_frames != 10'd600 && !mk_x[4] && !mk_y[3] && !brd_hb && !brd_vb;

	wire [23:0] idl_rgb = (DEBUG_STATUS && !idl_hb_d && !idl_vb_d) ? st_rgb : 24'd0;

	always_comb begin
		vid_hs = show_brd ? brd_hs : idl_hs_d;
		vid_vs = show_brd ? brd_vs : idl_vs_d;
		vid_hb = show_brd ? brd_hb : idl_hb_d;
		vid_vb = show_brd ? brd_vb : idl_vb_d;
		{vid_r, vid_g, vid_b} = !show_brd ? idl_rgb : marker ? 24'h00FF00 : {brd_r, brd_g, brd_b};
	end

endmodule

`default_nettype wire
