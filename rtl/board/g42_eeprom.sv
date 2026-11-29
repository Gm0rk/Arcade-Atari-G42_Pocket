//============================================================================
//  Atari G42 for MiSTer
//  g42_eeprom.sv -- 2816 parallel EEPROM (2 K x 8) with unlock protection
//
//  68000 $FA0000-$FA0FFF, low byte only (MAME umask16 $00FF). Holds the
//  operator settings, statistics and, for Road Riot, the control
//  calibration. MAME: EEPROM_2816 with lock_after_write(true): a write is
//  ignored unless the 68000 has written to $E00060 since the last accepted
//  one, which guards the settings against a runaway program.
//
//  Contents come from three places, in the order MiSTer sends them:
//    1. the factory image in the ROM set (*-eeprom.5c), snooped from the ROM
//       download (def_*), as MAME loads it when there is no .nv file;
//    2. the saved NVRAM file, if there is one (nv_*, ioctl index 2);
//    3. the game, at run time.
//  All loads happen with the game held in reset. The array starts as $FF,
//  like a blank part, in case a set has no factory image.
//
//  Storage: one explicit block RAM (g42_sdpram) per read port, all three
//  written together by the one write port: u_cpu for the 68000, u_nv for
//  the MiSTer NVRAM save (unused on the Pocket, so Quartus removes it) and
//  u_bridge for the Pocket save slot, which reads four bytes at a time on
//  the bridge's clock (2048 x 8 write, 512 x 32 read). The copies hold the
//  bytes inverted, so their power-up zeros read as the blank part's $FF.
//  An inferred array with these read ports was built from registers by
//  Quartus 18.1 (16,000 of them, on the Pocket).
//  Modified for Arcade-Atari-G42_Pocket (2026): the explicit copies and the
//  b_* port (unused on MiSTer).
//
//  Clock domain: clk_sys; b_* on bclk.
//============================================================================

`default_nettype none

module g42_eeprom (
	input  wire         clk,
	input  wire         rst_n,

	// ---- 68000 side ----------------------------------------------------------
	input  wire [10:0]  cpu_addr,     // byte address 0..2047 (68000 A11:A1)
	input  wire [7:0]   cpu_din,      // D[7:0]
	input  wire         cpu_wr,       // one clock per write cycle with /LDS
	input  wire         cpu_unlock,   // one clock per write to $E00060
	output logic [7:0]  cpu_dout,     // one clock after cpu_addr

	// ---- Factory image, from the ROM download ----------------------------------
	input  wire         def_we,
	input  wire [10:0]  def_addr,
	input  wire [7:0]   def_din,

	// ---- MiSTer NVRAM save / load (hps_io ioctl, index 2) ------------------------
	input  wire         nv_wr,        // load: one clock per byte
	input  wire [10:0]  nv_addr,
	input  wire [7:0]   nv_din,
	output logic [7:0]  nv_dout,      // save: one clock after nv_addr

	// ---- Pocket save slot: four bytes a read, byte b_addr*4 in 7:0 -----------
	input  wire         bclk,
	input  wire [8:0]   b_addr,
	output logic [31:0] b_q,          // one bclk after b_addr

	output logic        nv_dirty      // one clock per accepted 68000 write
);

	//------------------------------------------------------------------------
	// Unlock: set by a write to $E00060, cleared by the next accepted write
	//------------------------------------------------------------------------
	logic unlocked;
	wire  write_accepted = cpu_wr && unlocked;

	always_ff @(posedge clk) begin
		nv_dirty <= 1'b0;
		if (!rst_n) begin
			unlocked <= 1'b0;
		end else begin
			if (cpu_unlock)     unlocked <= 1'b1;
			if (write_accepted) begin
				unlocked <= 1'b0;
				nv_dirty <= 1'b1;
			end
		end
	end

	//------------------------------------------------------------------------
	// One write port for all three writers; they never overlap in time.
	//------------------------------------------------------------------------
	logic [10:0] wa;
	logic [7:0]  wd;
	logic        we;

	always_comb begin
		if (nv_wr) begin
			wa = nv_addr;  wd = nv_din;  we = 1'b1;
		end else if (def_we) begin
			wa = def_addr; wd = def_din; we = 1'b1;
		end else begin
			wa = cpu_addr; wd = cpu_din; we = write_accepted;
		end
	end

	//------------------------------------------------------------------------
	// The copies, one per read port (bytes stored inverted: zero = $FF)
	//------------------------------------------------------------------------
	logic [7:0]  cpu_q, nv_q;
	logic [31:0] b_qn;

	g42_sdpram #(.DW_W(8), .AW_W(11)) u_cpu (
		.clk_w (clk),
		.we    (we),
		.waddr (wa),
		.wdata (~wd),
		.clk_r (clk),
		.raddr (cpu_addr),
		.rdata (cpu_q)
	);

	g42_sdpram #(.DW_W(8), .AW_W(11)) u_nv (
		.clk_w (clk),
		.we    (we),
		.waddr (wa),
		.wdata (~wd),
		.clk_r (clk),
		.raddr (nv_addr),
		.rdata (nv_q)
	);

	g42_sdpram #(.DW_W(8), .AW_W(11), .DW_R(32), .AW_R(9), .DUAL_CLOCK(1'b1)) u_bridge (
		.clk_w (clk),
		.we    (we),
		.waddr (wa),
		.wdata (~wd),
		.clk_r (bclk),
		.raddr (b_addr),
		.rdata (b_qn)
	);

	assign cpu_dout = ~cpu_q;
	assign nv_dout  = ~nv_q;
	assign b_q      = ~b_qn;

endmodule

`default_nettype wire
