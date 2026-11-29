// Lint stand-in for altera_pll (not for synthesis)
module altera_pll #(
	parameter string fractional_vco_multiplier = "", reference_clock_frequency = "", operation_mode = "",
	parameter int number_of_clocks = 1,
	parameter string output_clock_frequency0 = "", phase_shift0 = "", output_clock_frequency1 = "", phase_shift1 = "",
	parameter string output_clock_frequency2 = "", phase_shift2 = "", output_clock_frequency3 = "", phase_shift3 = "",
	parameter string output_clock_frequency4 = "", phase_shift4 = "", output_clock_frequency5 = "", phase_shift5 = "",
	parameter string output_clock_frequency6 = "", phase_shift6 = "", output_clock_frequency7 = "", phase_shift7 = "",
	parameter string output_clock_frequency8 = "", phase_shift8 = "", output_clock_frequency9 = "", phase_shift9 = "",
	parameter string output_clock_frequency10 = "", phase_shift10 = "", output_clock_frequency11 = "", phase_shift11 = "",
	parameter string output_clock_frequency12 = "", phase_shift12 = "", output_clock_frequency13 = "", phase_shift13 = "",
	parameter string output_clock_frequency14 = "", phase_shift14 = "", output_clock_frequency15 = "", phase_shift15 = "",
	parameter string output_clock_frequency16 = "", phase_shift16 = "", output_clock_frequency17 = "", phase_shift17 = "",
	parameter int duty_cycle0 = 50, duty_cycle1 = 50, duty_cycle2 = 50, duty_cycle3 = 50, duty_cycle4 = 50,
	parameter int duty_cycle5 = 50, duty_cycle6 = 50, duty_cycle7 = 50, duty_cycle8 = 50, duty_cycle9 = 50,
	parameter int duty_cycle10 = 50, duty_cycle11 = 50, duty_cycle12 = 50, duty_cycle13 = 50, duty_cycle14 = 50,
	parameter int duty_cycle15 = 50, duty_cycle16 = 50, duty_cycle17 = 50,
	parameter string pll_type = "", pll_subtype = ""
) (
	input  wire rst,
	output wire [number_of_clocks-1:0] outclk,
	output wire locked,
	output wire fboutclk,
	input  wire fbclk,
	input  wire refclk
);
	assign outclk   = '0;
	assign locked   = 1'b1;
	assign fboutclk = 1'b0;
endmodule
