// Lint stand-in for mf_datatable (not for synthesis)
module mf_datatable (
	input  wire [7:0]  address_a,
	input  wire [7:0]  address_b,
	input  wire        clock_a,
	input  wire        clock_b,
	input  wire [31:0] data_a,
	input  wire [31:0] data_b,
	input  wire        wren_a,
	input  wire        wren_b,
	output logic [31:0] q_a,
	output logic [31:0] q_b
);
	logic [31:0] mem [256];
	always_ff @(posedge clock_a) begin if (wren_a) mem[address_a] <= data_a; q_a <= mem[address_a]; end
	always_ff @(posedge clock_b) begin if (wren_b) mem[address_b] <= data_b; q_b <= mem[address_b]; end
endmodule
