//============================================================================
//  Atari G42 for Analogue Pocket
//  g42_sram.sv -- controller for the Pocket's 256 KB asynchronous SRAM
//
//  AS6C2016-55 (128K x 16, 55 ns, chip always enabled on the Pocket). Holds
//  the 68000's work RAM $FF8000-$FFFFFF and the 4 KB RAM at $E80000 (see
//  EXT_WRAM in g42_top), so the 68000 is its only user while a game runs.
//  Every access has the same length, so a read's word is back a fixed time
//  after the request, inside the 68000's zero-wait window.
//
//  Timing at clk = clk_sys, 57.272727 MHz (17.46 ns), P1 = the first clock
//  after the request:
//    read    P1-P4 address and OE# low; data captured at the end of P4,
//            70 ns after the address (tAA 55 ns); q from P5
//    write   P1 address, data and byte lanes; WE# low P2-P4 (52 ns: tWP 45;
//            70 ns after the address: tAW 50; data 70 ns before WE# rises:
//            tDW 25); P5 address and data held (tWR, tDH)
//  An access is accepted in any clock in which busy is low (from P6). The
//  68000 starts at most one access per bus cycle (16 clocks or more), so
//  it never finds the controller busy; that is checked in simulation.
//
//  Clear: a pulse on clear writes zero to words 0 .. CLEAR_WORDS-1, one
//  word per access (18,432 words in about 1.9 ms), so a game starts with
//  the RAM cleared, as block RAM is after configuration. It is pulsed when
//  a ROM download starts, while the 68000 is held in reset.
//
//  Clock domain: clk.
//============================================================================

`default_nettype none

module g42_sram #(
	parameter int CLEAR_WORDS = 18432    // $4800: work RAM upper half + RAM at $E80000
)(
	input  wire         clk,
	input  wire         rst_n,

	// ---- Request port ------------------------------------------------------
	input  wire         rd,              // one clock
	input  wire         wr,              // one clock
	input  wire  [16:0] addr,            // word address
	input  wire  [15:0] din,
	input  wire  [1:0]  be,              // {D15:8, D7:0}, writes
	output logic [15:0] q,               // last read's word, held
	output logic        busy,

	input  wire         clear,           // pulse: zero the first CLEAR_WORDS words
	output logic        clearing,

	// ---- SRAM pins ----------------------------------------------------------
	output logic [16:0] sram_a,
	inout  wire  [15:0] sram_dq,
	output logic        sram_oe_n,
	output logic        sram_we_n,
	output logic        sram_ub_n,
	output logic        sram_lb_n
);

	logic [15:0] dq_out;
	logic        dq_oe;
	assign sram_dq = dq_oe ? dq_out : 16'hZZZZ;

	logic [2:0]  step;                   // 0 idle, 1..5 = P1..P5
	logic        is_wr;
	logic [16:0] clr_addr;

	assign busy = (step != 3'd0);

	// The clear engine issues its own writes whenever the controller is idle.
	wire         clr_go   = clearing && (step == 3'd0);
	wire         go_rd    = rd && !clearing;
	wire         go_wr    = wr || clr_go;
	wire [16:0]  go_addr  = clr_go ? clr_addr : addr;
	wire [15:0]  go_din   = clr_go ? 16'h0000 : din;
	wire [1:0]   go_be    = clr_go ? 2'b11    : be;

	always_ff @(posedge clk) begin
		if (!rst_n) begin
			step      <= 3'd0;
			dq_oe     <= 1'b0;
			sram_oe_n <= 1'b1;
			sram_we_n <= 1'b1;
			sram_ub_n <= 1'b1;
			sram_lb_n <= 1'b1;
			sram_a    <= '0;
			clearing  <= 1'b0;
			clr_addr  <= '0;
		end
		else begin
			if (clear) begin
				clearing <= 1'b1;
				clr_addr <= '0;
			end
			else if (clr_go) begin
				clr_addr <= clr_addr + 1'b1;
				if (clr_addr == 17'(CLEAR_WORDS - 1)) clearing <= 1'b0;
			end

			case (step)
			3'd0: begin
				if (go_rd || go_wr) begin
					// -> P1
					step      <= 3'd1;
					is_wr     <= go_wr;
					sram_a    <= go_addr;
					dq_out    <= go_din;
					dq_oe     <= go_wr;
					sram_oe_n <= go_wr;
					sram_ub_n <= go_wr ? !go_be[1] : 1'b0;
					sram_lb_n <= go_wr ? !go_be[0] : 1'b0;
				end
			end
			3'd1: begin
				// -> P2: a write strobes WE#
				step <= 3'd2;
				if (is_wr) sram_we_n <= 1'b0;
			end
			3'd2: step <= 3'd3;
			3'd3: step <= 3'd4;
			3'd4: begin
				// End of P4: capture the read, end the write
				step      <= 3'd5;
				sram_we_n <= 1'b1;
				if (!is_wr) begin
					q         <= sram_dq;
					sram_oe_n <= 1'b1;
				end
			end
			default: begin
				// End of P5: release the bus
				step      <= 3'd0;
				dq_oe     <= 1'b0;
				sram_ub_n <= 1'b1;
				sram_lb_n <= 1'b1;
			end
			endcase
		end
	end

`ifdef SIMULATION
	// synthesis translate_off
	always_ff @(posedge clk)
		if (rst_n && (rd || wr) && (busy || clearing))
			$fatal(1, "g42_sram: 68000 access while %s", clearing ? "clearing" : "busy");
	// synthesis translate_on
`endif

endmodule

`default_nettype wire
