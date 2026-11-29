// Lint stand-in for T65 (not for synthesis)
module T65 (
	input  wire [1:0]  Mode,
	input  wire        BCD_en,
	input  wire        Res_n,
	input  wire        Enable,
	input  wire        Clk,
	input  wire        Rdy,
	input  wire        Abort_n,
	input  wire        IRQ_n,
	input  wire        NMI_n,
	input  wire        SO_n,
	output wire        R_W_n,
	output wire        Sync,
	output wire        EF,
	output wire        MF,
	output wire        XF,
	output wire        ML_n,
	output wire        VP_n,
	output wire        VDA,
	output wire        VPA,
	output wire [23:0] A,
	input  wire [7:0]  DI,
	output wire [7:0]  DO,
	output wire [63:0] Regs,
	output wire [7:0]  DEBUG,
	output wire        NMI_ack
);
	assign {R_W_n, Sync, EF, MF, XF, ML_n, VP_n, VDA, VPA, NMI_ack} = '1;
	assign A = '0; assign DO = '0; assign Regs = '0; assign DEBUG = '0;
endmodule
