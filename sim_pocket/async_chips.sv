//============================================================================
//  Atari G42 for Analogue Pocket -- simulation
//  async_chips.sv -- models of the Pocket's PSRAM die (AS1C8M16PL-70, in its
//  power-up asynchronous mode, address/data multiplexed) and SRAM
//  (AS6C2016-55, always enabled), as rtl/pocket/g42_psram.sv and
//  g42_sram.sv drive them
//
//  A read drives 16'hDEAD until the word is due (PSRAM: tAA 70 ns after
//  ADV# fell and tOE 20 ns after OE# fell; SRAM: tAA 55 ns after the address
//  changed and tOE 25 ns after OE# fell), so a controller that samples early
//  reads a wrong word. Writes are checked for tWP (45 ns), tAW (PSRAM 70 ns
//  from ADV#, SRAM 50 ns from the address) and tDW (PSRAM 20 ns, SRAM 25 ns),
//  counted in errors.
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//============================================================================

`timescale 1ns/1ps

module psram_chip (
	input  wire [21:16] a,
	inout  wire [15:0]  dq,
	input  wire         adv_n,
	input  wire         ce0_n,
	input  wire         oe_n,
	input  wire         we_n,
	input  wire         ub_n,
	input  wire         lb_n
);
	logic [15:0] mem [0:(1 << 22) - 1] /* verilator public */;
	logic [21:0] addr = '0;
	realtime     t_adv = 0, t_we = 0, t_dq = 0;
	int          errors = 0, reads = 0, writes = 0, seq = 0;
	logic [15:0] q = 16'h0000;
	logic        q_oe = 1'b0;
	assign dq = q_oe ? q : 16'hZZZZ;

	always @(negedge adv_n) if (!ce0_n) t_adv = $realtime;
	always @(posedge adv_n) if (!ce0_n) addr = {a, dq};
	always @(dq) t_dq = $realtime;

	always @(negedge oe_n) if (!ce0_n && we_n) begin
		automatic int      s  = ++seq;
		automatic realtime td = (t_adv + 70.0 > $realtime + 20.0) ? (t_adv + 70.0 - $realtime) : 20.0;
		q_oe = 1'b1; q = 16'hDEAD; reads++;
		fork begin #(td) if (s == seq && !oe_n) q = mem[addr]; end join_none
	end
	always @(posedge oe_n) begin seq++; q_oe = 1'b0; end

	// A write is WE# and CE# both low; it ends (and the word is written) when
	// the first of them rises.
	wire wr_act = !ce0_n && !we_n;
	always @(posedge wr_act) t_we = $realtime;
	always @(negedge wr_act) if ($realtime > 100.0) begin
		if ($realtime - t_we  < 45.0) begin $display("psram_chip: ERROR tWP %0.1f ns", $realtime - t_we); errors++; end
		if ($realtime - t_adv < 70.0) begin $display("psram_chip: ERROR tAW %0.1f ns", $realtime - t_adv); errors++; end
		if ($realtime - t_dq  < 20.0) begin $display("psram_chip: ERROR tDW %0.1f ns", $realtime - t_dq); errors++; end
		if (!lb_n) mem[addr][7:0]  = dq[7:0];
		if (!ub_n) mem[addr][15:8] = dq[15:8];
		writes++;
	end
endmodule

module sram_chip (
	input  wire [16:0] a,
	inout  wire [15:0] dq,
	input  wire        oe_n,
	input  wire        we_n,
	input  wire        ub_n,
	input  wire        lb_n
);
	logic [15:0] mem [0:(1 << 17) - 1] /* verilator public */;
	realtime     t_a = 0, t_oe = 0, t_we = 0, t_dq = 0;
	int          errors = 0, reads = 0, writes = 0, seq = 0;
	logic [15:0] q = 16'h0000;
	logic        q_oe = 1'b0;
	assign dq = q_oe ? q : 16'hZZZZ;

	always @(a)  t_a  = $realtime;
	always @(dq) t_dq = $realtime;
	always @(negedge oe_n) t_oe = $realtime;

	always @(a or oe_n or we_n) begin
		automatic int s = ++seq;
		if (!oe_n && we_n) begin
			automatic realtime due = (t_a + 55.0 > t_oe + 25.0) ? t_a + 55.0 : t_oe + 25.0;
			automatic realtime td  = (due > $realtime) ? due - $realtime : 0.0;
			automatic logic [16:0] ra = a;
			q_oe = 1'b1; q = 16'hDEAD;
			fork begin #(td) if (s == seq) begin q = mem[ra]; reads++; end end join_none
		end
		else q_oe = 1'b0;
	end

	always @(negedge we_n) t_we = $realtime;
	always @(posedge we_n) if ($realtime > 100.0) begin
		if ($realtime - t_we < 45.0) begin $display("sram_chip: ERROR tWP %0.1f ns", $realtime - t_we); errors++; end
		if ($realtime - t_a  < 50.0) begin $display("sram_chip: ERROR tAW %0.1f ns", $realtime - t_a); errors++; end
		if ($realtime - t_dq < 25.0) begin $display("sram_chip: ERROR tDW %0.1f ns", $realtime - t_dq); errors++; end
		if (!lb_n) mem[a][7:0]  = dq[7:0];
		if (!ub_n) mem[a][15:8] = dq[15:8];
		writes++;
	end
endmodule
