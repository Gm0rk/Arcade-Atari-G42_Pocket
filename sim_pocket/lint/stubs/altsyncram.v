// Stand-in for Intel's altsyncram, DUAL_PORT mode only (one write port A,
// one read port B, B's address registered on clock0 or clock1, output
// unregistered), for checking g42_sdpram's explicit instance in Verilator:
// build with +define+USE_ALTSYNCRAM and this file. Mixed widths are stored
// little-endian, as the M10K does (write word 4k in bits 7:0 of read word k
// for a 4:1 ratio). Contents start at zero (power_up_uninitialized FALSE).
// Not Intel's model: only what g42_sdpram uses.
// Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
`default_nettype none
module altsyncram #(
	parameter operation_mode = "DUAL_PORT",
	parameter width_a = 8, parameter widthad_a = 8, parameter numwords_a = 256,
	parameter width_b = 8, parameter widthad_b = 8, parameter numwords_b = 256,
	parameter width_byteena_a = 1, parameter width_byteena_b = 1,
	parameter address_reg_b = "CLOCK0", parameter outdata_reg_b = "UNREGISTERED",
	parameter address_aclr_b = "NONE", parameter outdata_aclr_b = "NONE",
	parameter clock_enable_input_a = "BYPASS", parameter clock_enable_input_b = "BYPASS",
	parameter clock_enable_output_b = "BYPASS",
	parameter read_during_write_mode_mixed_ports = "DONT_CARE",
	parameter power_up_uninitialized = "FALSE", parameter ram_block_type = "AUTO",
	parameter intended_device_family = "Cyclone V", parameter lpm_type = "altsyncram"
) (
	input  wire                    clock0, clock1,
	input  wire [widthad_a-1:0]    address_a,
	input  wire [width_a-1:0]      data_a,
	input  wire                    wren_a,
	input  wire [widthad_b-1:0]    address_b,
	output logic [width_b-1:0]     q_b,
	input  wire                    aclr0, aclr1, addressstall_a, addressstall_b,
	input  wire [width_byteena_a-1:0] byteena_a,
	input  wire [width_byteena_b-1:0] byteena_b,
	input  wire                    clocken0, clocken1, clocken2, clocken3,
	input  wire [width_b-1:0]      data_b,
	output logic [7:0]             eccstatus,
	output logic [width_a-1:0]     q_a,
	input  wire                    rden_a, rden_b, wren_b
);
	localparam int RATIO = width_b / width_a;
	logic [width_a-1:0] mem [0:numwords_a-1];
	initial for (int i = 0; i < numwords_a; i++) mem[i] = '0;
	initial if (operation_mode != "DUAL_PORT" || outdata_reg_b != "UNREGISTERED")
		$fatal(1, "altsyncram stand-in: only DUAL_PORT with an unregistered B output");
	assign eccstatus = '0;
	assign q_a = '0;

	always_ff @(posedge clock0) if (wren_a) mem[address_a] <= data_a;

	// B: the word at address_b, read at the address clock's edge (the M10K's
	// address register; the read sees the contents before that edge's write,
	// OLD_DATA)
	function automatic [width_b-1:0] word_at(input [widthad_b-1:0] a);
		for (int k = 0; k < RATIO; k++) word_at[k*width_a +: width_a] = mem[int'(a) * RATIO + k];
	endfunction
	generate if (address_reg_b == "CLOCK1") begin : g_c1
		always_ff @(posedge clock1) q_b <= word_at(address_b);
	end else begin : g_c0
		always_ff @(posedge clock0) q_b <= word_at(address_b);
	end endgenerate
endmodule
`default_nettype wire
