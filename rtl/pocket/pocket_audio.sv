//============================================================================
//  Atari G42 for Analogue Pocket
//  pocket_audio.sv -- the JSA III's mono output to the Pocket's I2S DAC
//
//  The sample is averaged over 1024 clocks of clk_sys (17.9 us, a box
//  filter whose first null is at 55.9 kHz, above the 48 kHz output rate) and
//  the average crosses to clk_74a with a toggle (the T-Unit port's v0.1.10
//  change: one sample taken every 48 kHz period aliases the YM2151's and
//  the OKI's steps).
//
//  APF takes 48 kHz I2S: MCLK 12.288 MHz, SCLK 3.072 MHz, 32 SCLK a channel
//  with the 16-bit sample MSB first in the first 16 and zeros after, one
//  SCLK after LRCK changes. MCLK comes from the fractional accumulator of
//  Analogue's core template; SCLK's edges are detected on clk_74a instead of
//  clocking flip-flops from the divided signals (as agg23's sound_i2s).
//  Both channels carry the same sample.
//
//  Clock domains: clk_74a (I2S), clk (clk_sys, sample).
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//============================================================================

`default_nettype none

module pocket_audio (
	input  wire               clk_74a,
	input  wire               clk,
	input  wire signed [15:0] sample,    // clk domain

	output logic              audio_mclk = 1'b0,
	output logic              audio_lrck = 1'b0,
	output logic              audio_dac  = 1'b0
);

	//========================================================================
	//  Box filter (clk)
	//========================================================================
	logic        [9:0]  a_cnt  = 10'd0;
	logic signed [25:0] a_sum  = 26'sd0;
	logic        [15:0] a_hold = 16'd0;
	logic               a_tgl  = 1'b0;

	always_ff @(posedge clk) begin
		if (a_cnt == 10'd1023) begin
			a_hold <= a_sum[25:10] + {15'd0, a_sum[9]};   // sum / 1024, rounded
			a_sum  <= 26'(sample);
			a_tgl  <= !a_tgl;
		end
		else a_sum <= a_sum + 26'(sample);
		a_cnt <= a_cnt + 10'd1;
	end

	//========================================================================
	//  I2S generator (clk_74a)
	//========================================================================
	// MCLK = 12.288 MHz: 74.25 MHz x 245760 / 742500 per half period
	localparam [21:0] CYCLE_48KHZ = 22'd122880 * 2;

	logic [21:0] accum    = '0;
	logic [1:0]  mclk_div = '0;
	logic        mclk_d   = 1'b0, sclk_d = 1'b0;
	wire         sclk     = mclk_div[1];
	logic [4:0]  bit_cnt  = '0;
	logic [15:0] sh       = '0;
	logic [2:0]  tgl_s    = '0;
	logic [15:0] cap      = '0;

	always_ff @(posedge clk_74a) begin
		accum <= accum + CYCLE_48KHZ;
		if (accum >= 22'd742500) begin
			audio_mclk <= !audio_mclk;
			accum      <= accum - 22'd742500 + CYCLE_48KHZ;
		end

		mclk_d <= audio_mclk;
		if (audio_mclk && !mclk_d) mclk_div <= mclk_div + 1'b1;

		// the average: stable for 17.9 us after its toggle changes
		tgl_s <= {tgl_s[1:0], a_tgl};
		if (tgl_s[2] ^ tgl_s[1]) cap <= a_hold;

		sclk_d <= sclk;
		if (sclk_d && !sclk) begin
			// SCLK falling edge: the next bit
			audio_dac <= (bit_cnt < 5'd16) ? sh[15] : 1'b0;
			if (bit_cnt < 5'd16) sh <= {sh[14:0], 1'b0};
			bit_cnt <= bit_cnt + 1'b1;
			if (bit_cnt == 5'd31) begin
				audio_lrck <= !audio_lrck;
				sh         <= cap;
			end
		end
	end

endmodule

`default_nettype wire
