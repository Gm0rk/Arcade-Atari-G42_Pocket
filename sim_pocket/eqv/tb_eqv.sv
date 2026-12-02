//============================================================================
//  Atari G42 for Analogue Pocket
//  tb_eqv.sv -- the Pocket's explicit-RAM memories against the MiSTer core's
//
//  g42_rle_objram, g42_rle_sort, g42_rle_checksum, g42_rle_render and
//  g42_eeprom as the Pocket builds them (g42_sdpram block RAMs) side by side with the MiSTer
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

	// ---------------- render ----------------
	// One object at a time, its inputs held from start until done; ROM
	// words random, acknowledged after a random wait.
	logic        r_start; logic [22:0] r_ptr; logic [2:0] r_mode; logic [11:0] r_base; logic r_hflip;
	logic [7:0]  r_y0; logic [8:0] r_nrows; logic [31:0] r_sy0; logic [25:0] r_dy, r_dx; logic [27:0] r_sx0;
	logic [8:0]  r_dest0, r_bound; logic [11:0] r_limit; logic [15:0] r_rom_dout; logic r_rom_ack;
	wire [24:0] ra_r, ra_d; wire rq_r, rq_d; wire [8:0] fx_r, fx_d; wire [7:0] fy_r, fy_d;
	wire [11:0] fp_r, fp_d; wire fw_r, fw_d, dn_r, dn_d;
	g42_rle_render_ref R5 (.clk, .rst_n(rst_n && r_rst_n), .start(r_start), .data_ptr(r_ptr), .mode(r_mode), .pix_base(r_base),
		.hflip(r_hflip), .y0(r_y0), .nrows(r_nrows), .sourcey0(r_sy0), .dy(r_dy), .dx(r_dx), .sourcex0(r_sx0),
		.dest0(r_dest0), .bound(r_bound), .src_limit(r_limit), .rom_addr(ra_r), .rom_req(rq_r), .rom_dout(r_rom_dout),
		.rom_ack(r_rom_ack), .fb_x(fx_r), .fb_y(fy_r), .fb_pixel(fp_r), .fb_we(fw_r), .done(dn_r));
	g42_rle_render     D5 (.clk, .rst_n(rst_n && r_rst_n), .start(r_start), .data_ptr(r_ptr), .mode(r_mode), .pix_base(r_base),
		.hflip(r_hflip), .y0(r_y0), .nrows(r_nrows), .sourcey0(r_sy0), .dy(r_dy), .dx(r_dx), .sourcex0(r_sx0),
		.dest0(r_dest0), .bound(r_bound), .src_limit(r_limit), .rom_addr(ra_d), .rom_req(rq_d), .rom_dout(r_rom_dout),
		.rom_ack(r_rom_ack), .fb_x(fx_d), .fb_y(fy_d), .fb_pixel(fp_d), .fb_we(fw_d), .done(dn_d));
	wire [62:0] o5_r = {ra_r, rq_r, fx_r, fy_r, fp_r, fw_r, dn_r}, o5_d = {ra_d, rq_d, fx_d, fy_d, fp_d, fw_d, dn_d};
	logic r_busy, r_rst_n; int r_age, r_objs = 0, r_pix = 0, r_timeouts = 0, r_wait;
	always @(posedge clk) begin
		r_start <= 1'b0;
		r_rst_n <= 1'b1;
		if (!rst_n) begin
			r_busy <= 1'b0; r_age <= 0;
		end else if (!r_busy) begin
			r_ptr <= $urandom; r_mode <= $urandom; r_base <= $urandom;
			r_y0 <= $urandom % 216; r_nrows <= 1 + $urandom % 24; r_sy0 <= $urandom % 32'h00080000;
			r_dy <= 26'h4000 + $urandom % 26'h30000; r_dx <= 26'h4000 + $urandom % 26'h30000;
			r_sx0 <= $urandom % 28'h00100000; begin
				// drawn from dest0 towards bound: rightwards, or leftwards with hflip
				automatic int a = $urandom % 336, b = $urandom % 336;
				automatic bit hf = $urandom;
				automatic int lo = a < b ? a : b, hi = a < b ? b : a;
				r_hflip <= hf; r_dest0 <= 9'(hf ? hi : lo); r_bound <= 9'(hf ? lo : hi);
			end
			r_limit <= $urandom;
			r_start <= 1'b1; r_busy <= 1'b1; r_age <= 0; r_objs <= r_objs + 1;
		end else begin
			r_age <= r_age + 1;
			if (dn_r) r_busy <= 1'b0;
			else if (r_age > 60000) begin r_busy <= 1'b0; r_rst_n <= 1'b0; r_timeouts <= r_timeouts + 1; end
		end
		if (fw_r) r_pix <= r_pix + 1;
		// ROM: answer a request after 1 to 8 clocks
		r_rom_ack <= 1'b0;
		if (rq_r && !r_rom_ack) begin
			if (r_wait == 0) begin
				r_rom_ack  <= 1'b1;
				// a row's count word (fetcher in F_SKIP or F_HDR) fits the bank
				r_rom_dout <= (R5.fstate == 3'd2 || R5.fstate == 3'd3) ? 16'($urandom % 48) : 16'($urandom);
				r_wait     <= 1 + $urandom % 8;
			end
			else r_wait <= r_wait - 1;
		end
	end
	initial r_wait = 1;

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
			if (o5_r !== o5_d) begin errs++; if (errs < 10) $display("%0d render %h / %h", cyc, o5_r, o5_d); end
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
		$display("render: %0d objects, %0d pixels written, %0d cut short", r_objs, r_pix, r_timeouts);
		$display("snapshot writes %0d, non-zero object codes read %0d", snaps, nz);
		$display("pushes %0d walks %0d cksum writes %0d eeprom writes %0d, bridge checks %0d", ch[0], ch[1], ch[2], ch[3], bchecks);
		$display("%s (%0d mismatches)", errs == 0 ? "EQUIVALENT" : "DIFFERENT", errs);
		$finish;
	end
endmodule
