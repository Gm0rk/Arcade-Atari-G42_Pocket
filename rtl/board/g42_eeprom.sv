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
//  Pocket: the array is 512 words of four bytes (byte n of the part is lane
//  n[1:0] of word n[10:2]) so that a second read port, b_*, gives the save
//  slot four bytes at a time on the bridge's clock: the Pocket takes the
//  word it latched at a read strobe (rtl/pocket/pocket_nvram.sv), and
//  there is no time for four byte reads on another clock. Each read port is
//  a copy of the array (2 M10K each), as the two byte read ports were.
//  Modified for Arcade-Atari-G42_Pocket (2026): the four-byte array and the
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

	logic [3:0][7:0] mem [512];

	initial begin
		for (int i = 0; i < 512; i++) mem[i] = 32'hFFFFFFFF;
	end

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

	// Byte-enabled writes in the form Quartus's RAM templates use (a constant
	// lane index per enable), so the array is inferred as block RAM.
	wire [3:0] lane_we = we ? (4'b0001 << wa[1:0]) : 4'b0000;

	always_ff @(posedge clk) begin
		if (lane_we[0]) mem[wa[10:2]][0] <= wd;
		if (lane_we[1]) mem[wa[10:2]][1] <= wd;
		if (lane_we[2]) mem[wa[10:2]][2] <= wd;
		if (lane_we[3]) mem[wa[10:2]][3] <= wd;
	end

	// Each read port takes its word and the lane to pick, the lane select
	// being one register like the word.
	logic [31:0] cpu_word, nv_word;
	logic [1:0]  cpu_lane, nv_lane;

	always_ff @(posedge clk) begin
		cpu_word <= mem[cpu_addr[10:2]];
		cpu_lane <= cpu_addr[1:0];
		nv_word  <= mem[nv_addr[10:2]];
		nv_lane  <= nv_addr[1:0];
	end

	assign cpu_dout = cpu_word[8*cpu_lane +: 8];
	assign nv_dout  = nv_word[8*nv_lane +: 8];

	always_ff @(posedge bclk) b_q <= mem[b_addr];

endmodule

`default_nettype wire
