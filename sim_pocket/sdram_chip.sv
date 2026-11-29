//============================================================================
//  Atari G42 for Analogue Pocket -- simulation
//  sdram_chip.sv -- model of the Pocket's SDRAM (AS4C32M16MSA-6) as
//  rtl/mem/sdram.sv drives it: CAS latency 3, burst length 1, auto precharge
//
//  Timed in nanoseconds on the chip's own clock (clk_ram inverted, as
//  core_top's DDIO makes it): a READ at a chip edge puts its word on DQ from
//  tAC (5.5 ns) after the third edge after it until tOH (2.5 ns) after the
//  fourth, and 16'hDEAD outside that window while the chip would be turning
//  the bus, so a sample taken at the wrong time reads a wrong word (the
//  SDRAM self-test must find a capture setting inside the window).
//
//  Checked, and counted in errors: the power-up wait (200 us of clock with
//  CKE before the first command), the mode register (CL 3, burst 1, single
//  writes), ACTIVE to READ/WRITE (tRCD 18 ns), ACTIVE to ACTIVE in a bank
//  (tRC 60 ns), the auto refresh interval (8192 in 64 ms: 7.8 us, flagged
//  past 15.6 us) and the time after a refresh (tRFC 80 ns).
//
//  The array covers banks 0 and 1 (32 MB), the part rtl/mem/sdram.sv uses.
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//============================================================================

`timescale 1ns/1ps

module sdram_chip (
	input  wire        clk,            // the chip's clock (dram_clk)
	input  wire        cke,
	input  wire [12:0] a,
	input  wire [1:0]  ba,
	input  wire        ras_n,
	input  wire        cas_n,
	input  wire        we_n,
	input  wire [1:0]  dqm,
	inout  wire [15:0] dq
);

	localparam realtime T_AC = 5.5, T_OH = 2.5, T_RCD = 18.0, T_RC = 60.0, T_RFC = 80.0;

	logic [15:0] mem [0:(1 << 24) - 1] /* verilator public */;
	logic [12:0] row  [0:3];
	logic        open_ [0:3];
	realtime     t_act [0:3];
	realtime     t_ref = 0, t_last_ref = -1, max_ref_gap = 0;
	int          errors = 0, reads = 0, writes = 0, refreshes = 0;
	logic        moded = 1'b0;

	logic [15:0] q = 16'h0000;
	logic        q_oe = 1'b0;
	assign dq = q_oe ? q : 16'hZZZZ;

	wire [2:0] cmd = {ras_n, cas_n, we_n};

	initial begin
		for (int i = 0; i < 4; i++) begin open_[i] = 1'b0; t_act[i] = -1000; end
	end

	always @(posedge clk) if (cke) begin
		case (cmd)
		3'b000: begin                                              // LOAD MODE
			if ($realtime < 200000.0) begin
				$display("sdram_chip: ERROR LOAD MODE at %0t, before 200 us", $realtime); errors++;
			end
			if (ba == 2'b00) begin
				if (a[2:0] != 3'b000 || a[6:4] != 3'b011 || a[9] != 1'b1) begin
					$display("sdram_chip: ERROR mode register %h (want CL 3, burst 1, single writes)", a); errors++;
				end
				moded = 1'b1;
			end
		end
		3'b011: begin                                              // ACTIVE
			if (!moded) begin $display("sdram_chip: ERROR ACTIVE before the mode register"); errors++; end
			if ($realtime - t_act[ba] < T_RC - 0.01) begin
				$display("sdram_chip: ERROR tRC: ACTIVE %0.2f ns after the last in bank %0d", $realtime - t_act[ba], ba); errors++;
			end
			if ($realtime - t_ref < T_RFC - 0.01) begin
				$display("sdram_chip: ERROR tRFC: ACTIVE %0.2f ns after a refresh", $realtime - t_ref); errors++;
			end
			row[ba]   <= a;
			open_[ba] <= 1'b1;
			t_act[ba] = $realtime;
		end
		3'b101: begin                                              // READ (A10: auto precharge)
			automatic logic [23:0] ad = {ba[0], row[ba], a[9:0]};
			if (!open_[ba] || $realtime - t_act[ba] < T_RCD - 0.01) begin
				$display("sdram_chip: ERROR READ without tRCD (bank %0d)", ba); errors++;
			end
			if (!a[10]) begin $display("sdram_chip: ERROR READ without auto precharge"); errors++; end
			open_[ba] <= 1'b0;
			reads++;
			fork
				begin
					@(posedge clk); @(posedge clk); @(posedge clk);
					#(T_OH) begin q <= 16'hDEAD; q_oe <= 1'b1; end      // turning: not yet the word
					#(T_AC - T_OH) q <= mem[ad];
					@(posedge clk);
					#(T_OH) begin q <= 16'hDEAD; end
					#(T_AC - T_OH) q_oe <= 1'b0;                       // high-Z by tHZ
				end
			join_none
		end
		3'b100: begin                                              // WRITE (A10: auto precharge)
			automatic logic [23:0] ad = {ba[0], row[ba], a[9:0]};
			if (!open_[ba] || $realtime - t_act[ba] < T_RCD - 0.01) begin
				$display("sdram_chip: ERROR WRITE without tRCD (bank %0d)", ba); errors++;
			end
			if (!dqm[0]) mem[ad][7:0]  <= dq[7:0];
			if (!dqm[1]) mem[ad][15:8] <= dq[15:8];
			open_[ba] <= 1'b0;
			writes++;
		end
		3'b001: begin                                              // AUTO REFRESH
			if (t_last_ref >= 0 && $realtime - t_last_ref > max_ref_gap) max_ref_gap = $realtime - t_last_ref;
			t_last_ref = $realtime;
			t_ref      = $realtime;
			refreshes++;
		end
		default: ;
		endcase
	end

	// The first command after power-up: 200 us of stable clock with the part held
	logic first_seen = 1'b0;
	always @(posedge clk) if (!first_seen && cmd != 3'b111) begin
		first_seen <= 1'b1;
		$display("sdram_chip: first command at %0.1f us", $realtime / 1000.0);
		if ($realtime < 200000.0) begin
			$display("sdram_chip: ERROR the first command came before 200 us"); errors++;
		end
	end

	task automatic report();
		$display("sdram_chip: %0d reads, %0d writes, %0d refreshes, longest gap between refreshes %0.2f us, %0d errors",
		         reads, writes, refreshes, max_ref_gap / 1000.0, errors);
		if (max_ref_gap > 15600.0) $display("sdram_chip: ERROR a refresh gap over 15.6 us");
	endtask

endmodule
