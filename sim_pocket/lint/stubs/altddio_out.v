// Lint stand-in for altddio_out (not for synthesis)
module altddio_out #(
	parameter string extend_oe_disable = "", intended_device_family = "", invert_output = "", lpm_hint = "",
	parameter string lpm_type = "", oe_reg = "", power_up_high = "",
	parameter int width = 1
) (
	input  wire [width-1:0] datain_h,
	input  wire [width-1:0] datain_l,
	input  wire outclock,
	output wire [width-1:0] dataout,
	input  wire aclr, aset, oe, outclocken, sclr, sset,
	output wire [width-1:0] oe_out
);
	assign dataout = outclock ? datain_h : datain_l;
	assign oe_out  = '1;
endmodule
