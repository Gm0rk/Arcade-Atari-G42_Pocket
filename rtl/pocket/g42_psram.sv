//============================================================================
//  Atari G42 for Analogue Pocket
//  g42_psram.sv -- asynchronous controller for one die of a Pocket PSRAM
//
//  The Pocket's cellular RAM (AS1C8M16PL-70, 4M x 16 per die) multiplexes
//  the low 16 address bits onto DQ (ADV# latches them), and in its power-up
//  configuration it is a plain asynchronous memory: no clock, no WAIT. This
//  controller uses it that way, one word at a time, with every access the
//  same length, so a read's data comes back a fixed number of clocks after
//  its request. g42_top relies on that to run the 68000 from it without
//  wait states (see EXT_PROG there).
//
//  Timing at clk = clk_sys, 57.272727 MHz (17.46 ns), P1 = the first clock
//  after the request:
//    read    P1 CE# ADV# low, A/DQ = address
//            P2 ADV# high (address latched; DQ held for tAVH)
//            P3 DQ released
//            P4 OE# low
//            P5 data captured at the end of P5: 87 ns after ADV# fell
//               (tAA 70 ns), 52 ns after OE# (tOE 20 ns)
//            valid and q in P6, six clocks after the request
//    write   P1 CE# ADV# WE# low, A/DQ = address, byte lanes
//            P2 ADV# high, P3-P5 DQ = data, WE# rises at the end of P5
//               (WE# low 87 ns: tWP 45, tAW 70; data 52 ns before: tDW 20)
//            P6 WE# CE# high, data held (tDH); DQ released at its end
//  An access is accepted in any clock in which busy is low, and busy is low
//  again from P7 (tRC 70 ns between ADV# falls is met with a clock to spare).
//
//  The die's configuration registers sit behind a read/write sequence to
//  word $3FFFFF (Analogue's note on this part); the 68000 program uses the
//  first 256 K words only, so that address is never touched.
//
//  Clock domain: clk.
//============================================================================

`default_nettype none

module g42_psram (
	input  wire         clk,
	input  wire         rst_n,

	// ---- Request port ------------------------------------------------------
	input  wire         rd,              // one clock, while !busy
	input  wire         wr,              // one clock, while !busy
	input  wire  [21:0] addr,            // word address in the die
	input  wire  [15:0] din,
	input  wire  [1:0]  be,              // {D15:8, D7:0}, writes
	output logic [15:0] q,               // read data, held until the next read
	output logic        valid,           // one clock, six after rd
	output logic        busy,

	// ---- PSRAM pins (one chip; die 0 on CE0#) ---------------------------------
	output logic [21:16] cram_a,
	inout  wire  [15:0]  cram_dq,
	output logic         cram_clk,
	output logic         cram_adv_n,
	output logic         cram_cre,
	output logic         cram_ce0_n,
	output logic         cram_ce1_n,
	output logic         cram_oe_n,
	output logic         cram_we_n,
	output logic         cram_ub_n,
	output logic         cram_lb_n
);

	// Asynchronous mode: the clock and CRE stay low, die 1 stays deselected.
	assign cram_clk   = 1'b0;
	assign cram_cre   = 1'b0;
	assign cram_ce1_n = 1'b1;

	logic [15:0] dq_out;
	logic        dq_oe;
	assign cram_dq = dq_oe ? dq_out : 16'hZZZZ;

	logic [2:0]  step;               // 0 idle, 1..6 = P1..P6
	logic        is_wr;
	logic [15:0] wdata;

	assign busy = (step != 3'd0);

	always_ff @(posedge clk) begin
		valid <= 1'b0;

		if (!rst_n) begin
			step       <= 3'd0;
			dq_oe      <= 1'b0;
			cram_adv_n <= 1'b1;
			cram_ce0_n <= 1'b1;
			cram_oe_n  <= 1'b1;
			cram_we_n  <= 1'b1;
			cram_ub_n  <= 1'b1;
			cram_lb_n  <= 1'b1;
			cram_a     <= '0;
		end
		else begin
			case (step)
			3'd0: begin
				if (rd || wr) begin
					// -> P1: chip enabled, address on A/DQ, ADV# low
					step       <= 3'd1;
					is_wr      <= wr;
					wdata      <= din;
					cram_a     <= addr[21:16];
					dq_out     <= addr[15:0];
					dq_oe      <= 1'b1;
					cram_ce0_n <= 1'b0;
					cram_adv_n <= 1'b0;
					cram_we_n  <= !wr;
					cram_ub_n  <= wr ? !be[1] : 1'b0;
					cram_lb_n  <= wr ? !be[0] : 1'b0;
				end
			end
			3'd1: begin
				// -> P2: latch the address
				step       <= 3'd2;
				cram_adv_n <= 1'b1;
			end
			3'd2: begin
				// -> P3: a read releases DQ, a write puts the data on it
				step <= 3'd3;
				if (is_wr) dq_out <= wdata;
				else       dq_oe  <= 1'b0;
			end
			3'd3: begin
				// -> P4: a read turns the outputs on
				step <= 3'd4;
				if (!is_wr) cram_oe_n <= 1'b0;
			end
			3'd4: begin
				// -> P5
				step <= 3'd5;
			end
			3'd5: begin
				// End of P5: capture the read; end the write (WE# high)
				step       <= 3'd6;
				cram_we_n  <= 1'b1;
				cram_oe_n  <= 1'b1;
				cram_ce0_n <= 1'b1;
				if (!is_wr) begin
					q     <= cram_dq;
					valid <= 1'b1;
				end
			end
			default: begin
				// End of P6: release the bus
				step      <= 3'd0;
				dq_oe     <= 1'b0;
				cram_ub_n <= 1'b1;
				cram_lb_n <= 1'b1;
			end
			endcase
		end
	end

`ifdef SIMULATION
	// synthesis translate_off
	always_ff @(posedge clk)
		if (rst_n && (rd || wr) && busy)
			$fatal(1, "g42_psram: request while busy");
	// synthesis translate_on
`endif

endmodule

`default_nettype wire
