//============================================================================
//  Atari G42 for Analogue Pocket
//  tb_eqv.sv -- the Pocket's explicit-RAM memories against the MiSTer core's
//
//  g42_rle_objram, g42_rle_sort, g42_rle_checksum and g42_eeprom as the
//  Pocket builds them (g42_sdpram block RAMs) side by side with the MiSTer
//  core's (inferred arrays; renamed *_ref by run.sh), the same random
//  stimulus into both, every output compared every clock. The EEPROM's
//  Pocket-only port (four bytes on another clock) is checked against the
//  reference's array. Pushes go to the sort only in its build phase, which
//  its assertion requires.
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//============================================================================

`timescale 1ns/1ps
module tb_eqv;
	import g42_pkg::*;
	logic clk = 0, bclk = 0;
	always #5 clk = ~clk;
	always #7 bclk = ~bclk;
	int errs = 0, cyc = 0;
	logic rst_n;

	// ---------------- objram ----------------
	logic snap_start, snap_hold, vram_ack; logic [15:0] vram_dout; logic [7:0] obj_index; logic [4:0] cmask;
	wire [14:0] va_r, va_d, oc_r, oc_d; wire vr_r, vr_d, sb_r, sb_d, p_r, p_d, hf_r, hf_d;
	wire [7:0] po_r, po_d, pord_r, pord_d; wire [4:0] col_r, col_d; wire [2:0] pri_r, pri_d;
	wire signed [9:0] x_r, x_d, y_r, y_d; wire [15:0] s_r, s_d;
	g42_rle_objram_ref R1 (.clk, .rst_n, .snap_start, .snap_busy(sb_r), .snap_hold, .vram_addr(va_r), .vram_req(vr_r),
		.vram_dout, .vram_ack, .push(p_r), .push_obj(po_r), .push_order(pord_r), .obj_index, .color_mask(cmask),
		.obj_code(oc_r), .obj_hflip(hf_r), .obj_color(col_r), .obj_priority(pri_r), .obj_xpos(x_r), .obj_ypos(y_r), .obj_scale(s_r));
	g42_rle_objram     D1 (.clk, .rst_n, .snap_start, .snap_busy(sb_d), .snap_hold, .vram_addr(va_d), .vram_req(vr_d),
		.vram_dout, .vram_ack, .push(p_d), .push_obj(po_d), .push_order(pord_d), .obj_index, .color_mask(cmask),
		.obj_code(oc_d), .obj_hflip(hf_d), .obj_color(col_d), .obj_priority(pri_d), .obj_xpos(x_d), .obj_ypos(y_d), .obj_scale(s_d));
	wire [100:0] o1_r = {va_r, vr_r, sb_r, p_r, po_r, pord_r, oc_r, hf_r, col_r, pri_r, x_r, y_r, s_r};
	wire [100:0] o1_d = {va_d, vr_d, sb_d, p_d, po_d, pord_d, oc_d, hf_d, col_d, pri_d, x_d, y_d, s_d};

	// ---------------- sort ----------------
	logic clear_start, push_raw, walk_start, walk_next; wire push = push_raw && (R2.state == 3'd2); logic [7:0] push_obj, push_order;
	wire cb_r, cb_d, wv_r, wv_d, wd_r, wd_d; wire [7:0] wo_r, wo_d;
	g42_rle_sort_ref R2 (.clk, .rst_n, .clear_start, .clear_busy(cb_r), .push, .push_obj, .push_order, .walk_start, .walk_next,
		.walk_obj(wo_r), .walk_valid(wv_r), .walk_done(wd_r));
	g42_rle_sort     D2 (.clk, .rst_n, .clear_start, .clear_busy(cb_d), .push, .push_obj, .push_order, .walk_start, .walk_next,
		.walk_obj(wo_d), .walk_valid(wv_d), .walk_done(wd_d));
	wire [10:0] o2_r = {cb_r, wv_r, wd_r, wo_r}, o2_d = {cb_d, wv_d, wd_d, wo_d};

	// ---------------- checksum ----------------
	logic acc_rst_n, load_active, load_we, cksum_start; logic [24:0] load_addr; logic [15:0] load_data, w0;
	wire [22:0] rw_r, rw_d; wire [14:0] wa_r, wa_d; wire [15:0] wdat_r, wdat_d; wire we_r, we_d, bz_r, bz_d;
	g42_rle_checksum_ref R3 (.clk, .rst_n, .acc_rst_n, .load_active, .load_addr, .load_data, .load_we, .rom_words(rw_r),
		.cksum_start, .objram_word0(w0), .wr_addr(wa_r), .wr_data(wdat_r), .wr_en(we_r), .busy(bz_r));
	g42_rle_checksum     D3 (.clk, .rst_n, .acc_rst_n, .load_active, .load_addr, .load_data, .load_we, .rom_words(rw_d),
		.cksum_start, .objram_word0(w0), .wr_addr(wa_d), .wr_data(wdat_d), .wr_en(we_d), .busy(bz_d));
	wire [55:0] o3_r = {rw_r, wa_r, wdat_r, we_r, bz_r}, o3_d = {rw_d, wa_d, wdat_d, we_d, bz_d};

	// ---------------- eeprom ----------------
	logic [10:0] ca, da, na; logic [7:0] cd, dd, nd; logic cw, cu, dwe, nwr; logic [8:0] baddr;
	wire [7:0] cq_r, cq_d, nq_r, nq_d; wire nd_r, nd_d; wire [31:0] bq;
	g42_eeprom_ref R4 (.clk, .rst_n, .cpu_addr(ca), .cpu_din(cd), .cpu_wr(cw), .cpu_unlock(cu), .cpu_dout(cq_r),
		.def_we(dwe), .def_addr(da), .def_din(dd), .nv_wr(nwr), .nv_addr(na), .nv_din(nd), .nv_dout(nq_r), .nv_dirty(nd_r));
	g42_eeprom     D4 (.clk, .rst_n, .cpu_addr(ca), .cpu_din(cd), .cpu_wr(cw), .cpu_unlock(cu), .cpu_dout(cq_d),
		.def_we(dwe), .def_addr(da), .def_din(dd), .nv_wr(nwr), .nv_addr(na), .nv_din(nd), .nv_dout(nq_d), .nv_dirty(nd_d),
		.bclk, .b_addr(baddr), .b_q(bq));
	wire [16:0] o4_r = {cq_r, nq_r, nd_r}, o4_d = {cq_d, nq_d, nd_d};

	// bridge port: b_q one bclk after b_addr, against the reference array (writes only while bclk reads are idle-checked)
	logic [8:0] baddr_q;
	always @(posedge bclk) begin
		baddr_q <= baddr;
		baddr   <= $urandom;
	end
	int bchecks = 0;
	always @(negedge bclk) if (cyc > 20 && quiet) begin
		automatic logic [31:0] want = {R4.mem[baddr_q*4+3], R4.mem[baddr_q*4+2], R4.mem[baddr_q*4+1], R4.mem[baddr_q*4]};
		bchecks++;
		if (bq !== want) begin errs++; if (errs < 10) $display("%0d eeprom b_q %h want %h (addr %0d)", cyc, bq, want, baddr_q); end
	end
	logic quiet;   // no EEPROM write in the last few clocks (the dual-clock read is undefined during one)
	int lastw = 0;

	int ch [4] = '{0, 0, 0, 0};
	int snaps = 0, nz = 0;
	always @(posedge clk) begin if (D1.snap_we) snaps++; if (oc_d != 0) nz++; end
	always @(posedge clk) begin
		cyc <= cyc + 1;
		if (cyc > 3) begin
			if (o1_r !== o1_d) begin errs++; if (errs < 10) $display("%0d objram %h / %h", cyc, o1_r, o1_d); end
			if (o2_r !== o2_d) begin errs++; if (errs < 10) $display("%0d sort %h / %h", cyc, o2_r, o2_d); end
			if (o3_r !== o3_d) begin errs++; if (errs < 10) $display("%0d cksum %h / %h", cyc, o3_r, o3_d); end
			if (o4_r !== o4_d) begin errs++; if (errs < 10) $display("%0d eeprom %h / %h", cyc, o4_r, o4_d); end
			if (push) ch[0]++; if (wv_r && walk_next) ch[1]++; if (we_r) ch[2]++; if (nd_r) ch[3]++;
		end
	end

	int phase;
	always @(posedge clk) begin
		// objram: snap now and then, acks often
		snap_start <= ($urandom % 3000) == 0;
		snap_hold  <= ($urandom % 8) == 0;
		vram_ack   <= vr_r && ($urandom % 4 != 0);
		vram_dout  <= $urandom; obj_index <= $urandom; cmask <= $urandom;
		// sort: clear, pushes, walks
		clear_start <= ($urandom % 2000) == 0;
		push_raw    <= p_r ? 1'b1 : ($urandom % 50) == 0;
		push_obj    <= p_r ? po_r : $urandom; push_order <= p_r ? pord_r : $urandom;
		walk_start  <= ($urandom % 1500) == 0;
		walk_next   <= wv_r && ($urandom % 3 == 0);
		// checksum: a "load" phase then checksums
		acc_rst_n   <= cyc > 2;
		load_active <= phase == 0;
		load_we     <= (phase == 0) && ($urandom % 2);
		load_addr   <= {$urandom} % 25'h1FFFFFF; load_data <= $urandom;
		cksum_start <= (phase == 1) && ($urandom % 1000) == 0;
		w0          <= $urandom % 300;
		// eeprom
		ca <= $urandom; cd <= $urandom; da <= $urandom; dd <= $urandom; na <= $urandom; nd <= $urandom;
		cu  <= ($urandom % 4) == 0;
		cw  <= ($urandom % 3) == 0;
		dwe <= (phase == 0) && ($urandom % 3 == 0);
		nwr <= (phase == 0) && ($urandom % 5 == 0);
	end
	always @(posedge clk) begin
		if (cw || dwe || nwr) lastw <= cyc;
		quiet <= (cyc - lastw) > 6 && !(cw || dwe || nwr);
	end

	initial begin
		rst_n = 0; phase = 0;
		repeat (4) @(posedge clk); rst_n = 1;
		repeat (20000) @(posedge clk); phase = 1;
		repeat (300000) @(posedge clk);
		rst_n = 0; repeat (3) @(posedge clk); rst_n = 1;
		repeat (100000) @(posedge clk);
		$display("snapshot writes %0d, non-zero object codes read %0d", snaps, nz);
		$display("pushes %0d walks %0d cksum writes %0d eeprom writes %0d, bridge checks %0d", ch[0], ch[1], ch[2], ch[3], bchecks);
		$display("%s (%0d mismatches)", errs == 0 ? "EQUIVALENT" : "DIFFERENT", errs);
		$finish;
	end
endmodule
