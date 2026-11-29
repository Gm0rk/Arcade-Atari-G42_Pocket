//============================================================================
//  Atari G42 for Analogue Pocket
//  g42_sdpram.sv -- simple dual-port block RAM, explicit (altsyncram)
//
//  One write port, one read port whose word is mem[raddr] one read clock
//  after the address, as g42_dpram's coding template. For synthesis it is
//  an explicit altsyncram in DUAL_PORT mode, so Quartus always builds it
//  from M10K: an inferred RAM can be built from registers instead, by its
//  resource-aware RAM inference when block RAM looks nearly full (most
//  likely why the Pocket's first compile built the object snapshot, the sort
//  lists and the checksum table that way, 24,000 registers), or when the
//  coding is not one it recognises (the EEPROM's read port on another
//  clock).
//
//  Options:
//    DUAL_CLOCK   the read port on clk_r; else both ports on clk_w.
//    DW_R, AW_R   a read port wider than the write port (mixed width: DW_R
//                 = DW_W x 2^(AW_W - AW_R)). The M10K stores mixed widths
//                 little-endian: write words 4k..4k+3 are read as one word
//                 with 4k in its low bits (as Intel describes the M9K/M10K), as
//                 the model below does.
//  Read-during-write on one clock (same address on both ports): the old
//  word, as the inferred template gives. With DUAL_CLOCK it is undefined.
//  Contents at power-up: zero.
//
//  For simulation (SIMULATION defined, USE_ALTSYNCRAM not) a behavioural
//  model of the same.
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//============================================================================

`default_nettype none

module g42_sdpram #(
	parameter int DW_W       = 8,          // write data width
	parameter int AW_W       = 8,          // write address width
	parameter int DW_R       = DW_W,       // read data width
	parameter int AW_R       = AW_W,       // read address width
	parameter bit DUAL_CLOCK = 1'b0
)(
	input  wire              clk_w,
	input  wire              we,
	input  wire [AW_W-1:0]   waddr,
	input  wire [DW_W-1:0]   wdata,

	input  wire              clk_r,        // used only with DUAL_CLOCK
	input  wire [AW_R-1:0]   raddr,
	output logic [DW_R-1:0]  rdata         // mem[raddr], one read clock later
);

	localparam int RATIO = DW_R / DW_W;      // 1, 2, 4, ...

`ifdef SIMULATION
`ifndef USE_ALTSYNCRAM
`define G42_SDPRAM_MODEL
`endif
`endif

`ifdef G42_SDPRAM_MODEL

	//------------------------------------------------------------------------
	//  Behavioural model
	//------------------------------------------------------------------------
	logic [DW_W-1:0] mem [0:(1 << AW_W) - 1];
	initial for (int i = 0; i < (1 << AW_W); i++) mem[i] = '0;

	always_ff @(posedge clk_w)
		if (we) mem[waddr] <= wdata;

	function automatic [DW_R-1:0] word_at(input [AW_R-1:0] a);
		for (int k = 0; k < RATIO; k++)
			word_at[k*DW_W +: DW_W] = mem[int'(a) * RATIO + k];
	endfunction

	generate if (DUAL_CLOCK) begin : g_dc
		always_ff @(posedge clk_r) rdata <= word_at(raddr);
	end else begin : g_sc
		always_ff @(posedge clk_w) rdata <= word_at(raddr);   // old word on a same-clock collision
	end endgenerate

`undef G42_SDPRAM_MODEL
`else

	//------------------------------------------------------------------------
	//  Quartus: altsyncram, DUAL_PORT (the form the IP wizard writes). Two
	//  branches rather than string-valued ?: in the parameters, whose
	//  results of unequal length would be padded with NULs.
	//------------------------------------------------------------------------
	/* verilator lint_off PINCONNECTEMPTY */
	generate if (DUAL_CLOCK) begin : g_dc
		altsyncram #(
			.operation_mode                     ("DUAL_PORT"),
			.width_a                            (DW_W),
			.widthad_a                          (AW_W),
			.numwords_a                         (1 << AW_W),
			.width_b                            (DW_R),
			.widthad_b                          (AW_R),
			.numwords_b                         (1 << AW_R),
			.width_byteena_a                    (1),
			.address_reg_b                      ("CLOCK1"),
			.outdata_reg_b                      ("UNREGISTERED"),
			.address_aclr_b                     ("NONE"),
			.outdata_aclr_b                     ("NONE"),
			.clock_enable_input_a               ("BYPASS"),
			.clock_enable_input_b               ("BYPASS"),
			.clock_enable_output_b              ("BYPASS"),
			.read_during_write_mode_mixed_ports ("DONT_CARE"),
			.power_up_uninitialized             ("FALSE"),
			.ram_block_type                     ("M10K"),
			.intended_device_family             ("Cyclone V"),
			.lpm_type                           ("altsyncram")
		) ram (
			.clock0         (clk_w),
			.clock1         (clk_r),
			.address_a      (waddr),
			.data_a         (wdata),
			.wren_a         (we),
			.address_b      (raddr),
			.q_b            (rdata),

			.aclr0          (1'b0),
			.aclr1          (1'b0),
			.addressstall_a (1'b0),
			.addressstall_b (1'b0),
			.byteena_a      (1'b1),
			.byteena_b      (1'b1),
			.clocken0       (1'b1),
			.clocken1       (1'b1),
			.clocken2       (1'b1),
			.clocken3       (1'b1),
			.data_b         ({DW_R{1'b1}}),
			.eccstatus      (),
			.q_a            (),
			.rden_a         (1'b1),
			.rden_b         (1'b1),
			.wren_b         (1'b0)
		);
	end else begin : g_sc
		altsyncram #(
			.operation_mode                     ("DUAL_PORT"),
			.width_a                            (DW_W),
			.widthad_a                          (AW_W),
			.numwords_a                         (1 << AW_W),
			.width_b                            (DW_R),
			.widthad_b                          (AW_R),
			.numwords_b                         (1 << AW_R),
			.width_byteena_a                    (1),
			.address_reg_b                      ("CLOCK0"),
			.outdata_reg_b                      ("UNREGISTERED"),
			.address_aclr_b                     ("NONE"),
			.outdata_aclr_b                     ("NONE"),
			.clock_enable_input_a               ("BYPASS"),
			.clock_enable_input_b               ("BYPASS"),
			.clock_enable_output_b              ("BYPASS"),
			.read_during_write_mode_mixed_ports ("OLD_DATA"),
			.power_up_uninitialized             ("FALSE"),
			.ram_block_type                     ("M10K"),
			.intended_device_family             ("Cyclone V"),
			.lpm_type                           ("altsyncram")
		) ram (
			.clock0         (clk_w),
			.clock1         (1'b1),
			.address_a      (waddr),
			.data_a         (wdata),
			.wren_a         (we),
			.address_b      (raddr),
			.q_b            (rdata),

			.aclr0          (1'b0),
			.aclr1          (1'b0),
			.addressstall_a (1'b0),
			.addressstall_b (1'b0),
			.byteena_a      (1'b1),
			.byteena_b      (1'b1),
			.clocken0       (1'b1),
			.clocken1       (1'b1),
			.clocken2       (1'b1),
			.clocken3       (1'b1),
			.data_b         ({DW_R{1'b1}}),
			.eccstatus      (),
			.q_a            (),
			.rden_a         (1'b1),
			.rden_b         (1'b1),
			.wren_b         (1'b0)
		);
	end endgenerate
	/* verilator lint_on PINCONNECTEMPTY */

`endif

endmodule

`default_nettype wire
