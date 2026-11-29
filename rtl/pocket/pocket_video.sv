//============================================================================
//  Atari G42 for Analogue Pocket
//  pocket_video.sv -- the picture to APF's video output
//
//  The board's dots (rtl/pocket/g42_pocket.sv) change once per dot, on the
//  clk_sys clock after ce_pix; clk_vid runs at the dot rate from the same
//  PLL, so each of its edges takes exactly one dot (a timed, related-clock
//  path). APF takes one clock of VS at the frame start and of HS at each
//  line start, never in the same clock, and HS at least 3 clocks after VS:
//  VS goes out at the vertical sync's leading edge (which is a horizontal
//  sync's leading edge, rtl/video/g42_video_timing.sv) and HS 4 dots after
//  each horizontal sync's leading edge, in the blanking (54 dots of back
//  porch follow the 34-dot sync, so HS is well before DE). RGB is 0 outside
//  DE (scaler slot 0, video.json).
//
//  Clock domain: clk_vid (inputs from clk_sys, related).
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//============================================================================

`default_nettype none

module pocket_video (
	input  wire         clk_vid,
	input  wire  [7:0]  vid_r,
	input  wire  [7:0]  vid_g,
	input  wire  [7:0]  vid_b,
	input  wire         vid_hs,
	input  wire         vid_vs,
	input  wire         vid_hb,
	input  wire         vid_vb,

	output logic [23:0] video_rgb = 24'd0,
	output logic        video_de  = 1'b0,
	output logic        video_hs  = 1'b0,
	output logic        video_vs  = 1'b0
);

	logic       hs_d = 1'b0, vs_d = 1'b0;
	logic [3:0] hs_dly = 4'd0;

	always_ff @(posedge clk_vid) begin
		hs_d   <= vid_hs;
		vs_d   <= vid_vs;
		hs_dly <= {hs_dly[2:0], vid_hs & ~hs_d};

		video_vs  <= vid_vs & ~vs_d;
		video_hs  <= hs_dly[3];
		video_de  <= ~(vid_hb | vid_vb);
		video_rgb <= (vid_hb | vid_vb) ? 24'h000000 : {vid_r, vid_g, vid_b};
	end

endmodule

`default_nettype wire
