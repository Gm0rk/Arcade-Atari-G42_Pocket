//============================================================================
//  Atari G42 for Analogue Pocket -- simulation
//  tb_pocket.sv -- the Pocket board (rtl/pocket/g42_pocket.sv) on models of
//  the Pocket's SDRAM, PSRAM and SRAM, loaded through the bridge
//
//  What the host does, in order: waits for the SDRAM's power-up (Setup),
//  writes the ROM file (prog/test_rom.hex: a 68000 test program, see
//  prog/make_test_rom.py) to data slot 0 at 0x10000000 and a save file to
//  slot 1 at 0x20000000, one 32-bit bridge write every GAP clk_74a clocks,
//  sets "all complete" and releases reset. Then the 68000 runs the program
//  from the PSRAM, with its stack and work RAM in the SRAM; it writes its
//  results to block RAM, where this testbench reads them.
//
//  Then the save slot is read back through rtl/pocket/pocket_nvram.sv with
//  the Pocket's buffered reads (the word for a read strobe is taken at the
//  next): it must be the save file loaded, with the byte the program wrote.
//  The data slot size table model must hold the save slot's size.
//
//  rtl/pocket/pocket_video.sv's output is checked against Analogue's rules
//  all the way: one clock of VS, one of HS per line, never together, HS at
//  least 3 clocks after VS, no HS while DE, RGB 0 outside DE; frame and line
//  sizes and the status colour of the idle frames are reported.
//
//  Plusargs: +gap=N (clk_74a clocks between bridge words after the 2 of
//  each write, default 86: a word every 88 clocks, the fastest Analogue's
//  bridge peripheral moves them, apf/io_bridge_peripheral.v),
//  +burst=N (the first N words of the image with no gap: the FIFO test),
//  +nosave (no save file), +wronggame (a ROM file of another game: the
//  screen turns red and the game stays held, so the run times out).
//
//  Built with TB_SYSTEM (sim_pocket/run.sh with SYSTEM=1), the board is the
//  system bitstream's (core_top G42_SYSTEM: Guardians and Danger Express):
//  the test ROM's header still says Danger Express, +guardian makes it say
//  Guardians of the 'Hood, and +wronggame (Road Riot 4WD) is refused. The
//  configuration the core runs with is reported and checked against the
//  header's.
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//============================================================================

`timescale 1ns/1ps

module tb_pocket;
	import g42_pkg::*;

`ifdef TB_SYSTEM
	// core_top.v G42_SYSTEM
	localparam [63:0] GAME_CFG = 64'h00_00_00_04_00_3F_00_00;
	localparam [63:0] CFG_MASK = 64'hFC_FD_F3_FF_FF_FF_00_00;
	localparam int    PRESCAN  = 5120;
	localparam bit    NO_RR    = 1'b1;
`else
	localparam [63:0] GAME_CFG = 64'h01_00_00_04_00_3F_10_00;   // Danger Express
	localparam [63:0] CFG_MASK = 64'hFF_FF_FF_FF_FF_FF_FF_FF;
	localparam int    PRESCAN  = 4096;
	localparam bit    NO_RR    = 1'b0;
`endif
	localparam int    ROM_WORDS = 17408;

	//------------------------------------------------------------------------
	//  Clocks: clk_sys 57.272727 MHz and clk_ram twice that, aligned (one
	//  PLL); clk_vid the dot rate, 0.5 ns after a clk_sys edge; clk_74a on
	//  its own.
	//------------------------------------------------------------------------
	localparam realtime T_RAM = 1000.0 / 114.545454 / 2.0;     // half period
	logic clk_ram = 1'b0, clk_sys = 1'b0, clk_vid = 1'b0, clk_74a = 1'b0;
	always #(T_RAM) clk_ram = !clk_ram;
	always @(posedge clk_ram) clk_sys <= !clk_sys;
	int vdiv = 0;
	always @(posedge clk_ram) begin
		vdiv <= (vdiv == 7) ? 0 : vdiv + 1;
		if (vdiv == 0) clk_vid <= #(0.5) !clk_vid;     // 16 clk_ram = 8 clk_sys per clk_vid period
	end
	initial begin
		#(3.1);
		forever #(13.468 / 2.0) clk_74a = !clk_74a;
	end

	logic pll_locked = 1'b0;
	initial #(1000.0) pll_locked = 1'b1;

	//------------------------------------------------------------------------
	//  The board and the chips
	//------------------------------------------------------------------------
	logic        bridge_wr = 1'b0, bridge_rd = 1'b0;
	logic [31:0] bridge_addr = 32'd0, bridge_wr_data = 32'd0;
	logic        requestwrite = 1'b0, allcomplete = 1'b0, host_reset = 1'b1;

	wire  [15:0] dram_dq, cram0_dq, sram_dq;
	wire  [12:0] dram_a;
	wire  [1:0]  dram_ba, dram_dqm;
	wire         dram_ras_n, dram_cas_n, dram_we_n, dram_cke, sdram_init_done;
	wire  [21:16] cram0_a;
	wire         cram0_clk, cram0_adv_n, cram0_cre, cram0_ce0_n, cram0_ce1_n, cram0_oe_n, cram0_we_n, cram0_ub_n, cram0_lb_n;
	wire  [16:0] sram_a;
	wire         sram_oe_n, sram_we_n, sram_ub_n, sram_lb_n;
	wire         ce_pix, vid_hs, vid_vs, vid_hb, vid_vb, running;
	wire  [7:0]  vid_r, vid_g, vid_b;
	wire signed [15:0] audio;
	wire  [8:0]  nv_baddr;
	wire  [31:0] nv_bq;
	wire         svc_test;
	wire  [1:0]  sensitivity;

	g42_pocket #(.GAME_CFG(GAME_CFG), .CFG_MASK(CFG_MASK), .NO_RR(NO_RR), .PRESCAN(PRESCAN),
	             .DEBUG_STATUS(1'b1)) board (
		.clk_74a               (clk_74a),
		.bridge_wr             (bridge_wr),
		.bridge_addr           (bridge_addr),
		.bridge_wr_data        (bridge_wr_data),
		.dataslot_requestwrite (requestwrite),
		.dataslot_allcomplete  (allcomplete),
		.host_reset            (host_reset),
		.svc_test              (svc_test),
		.sensitivity           (sensitivity),
		.cont1_key             (32'd0),
		.cont2_key             (32'd0),
		.cont3_key             (32'd0),
		.cont1_joy             (32'h8080_8080),
		.nv_baddr              (nv_baddr),
		.nv_bq                 (nv_bq),
		.clk                   (clk_sys),
		.clk_ram               (clk_ram),
		.pll_locked            (pll_locked),
		.dram_dq               (dram_dq),
		.dram_a                (dram_a),
		.dram_ba               (dram_ba),
		.dram_dqm              (dram_dqm),
		.dram_ras_n            (dram_ras_n),
		.dram_cas_n            (dram_cas_n),
		.dram_we_n             (dram_we_n),
		.dram_cke              (dram_cke),
		.sdram_init_done       (sdram_init_done),
		.cram0_a               (cram0_a),
		.cram0_dq              (cram0_dq),
		.cram0_clk             (cram0_clk),
		.cram0_adv_n           (cram0_adv_n),
		.cram0_cre             (cram0_cre),
		.cram0_ce0_n           (cram0_ce0_n),
		.cram0_ce1_n           (cram0_ce1_n),
		.cram0_oe_n            (cram0_oe_n),
		.cram0_we_n            (cram0_we_n),
		.cram0_ub_n            (cram0_ub_n),
		.cram0_lb_n            (cram0_lb_n),
		.sram_a                (sram_a),
		.sram_dq               (sram_dq),
		.sram_oe_n             (sram_oe_n),
		.sram_we_n             (sram_we_n),
		.sram_ub_n             (sram_ub_n),
		.sram_lb_n             (sram_lb_n),
		.ce_pix                (ce_pix),
		.vid_r                 (vid_r),
		.vid_g                 (vid_g),
		.vid_b                 (vid_b),
		.vid_hs                (vid_hs),
		.vid_vs                (vid_vs),
		.vid_hb                (vid_hb),
		.vid_vb                (vid_vb),
		.audio                 (audio),
		.running               (running)
	);

	sdram_chip sdram (
		.clk   (!clk_ram),       // core_top's DDIO: clk_ram inverted
		.cke   (dram_cke),
		.a     (dram_a),
		.ba    (dram_ba),
		.ras_n (dram_ras_n),
		.cas_n (dram_cas_n),
		.we_n  (dram_we_n),
		.dqm   (dram_dqm),
		.dq    (dram_dq)
	);

	psram_chip psram (
		.a     (cram0_a),
		.dq    (cram0_dq),
		.adv_n (cram0_adv_n),
		.ce0_n (cram0_ce0_n),
		.oe_n  (cram0_oe_n),
		.we_n  (cram0_we_n),
		.ub_n  (cram0_ub_n),
		.lb_n  (cram0_lb_n)
	);

	sram_chip sram (
		.a    (sram_a),
		.dq   (sram_dq),
		.oe_n (sram_oe_n),
		.we_n (sram_we_n),
		.ub_n (sram_ub_n),
		.lb_n (sram_lb_n)
	);

	//------------------------------------------------------------------------
	//  The save slot and settings on the bridge, with a data slot table model
	//  (port A of core_bridge_cmd's mf_datatable: q two clocks after addr)
	//------------------------------------------------------------------------
	wire  [31:0] nv_rd_data;
	wire  [9:0]  dt_addr;
	wire         dt_wren;
	wire  [31:0] dt_data;
	logic [31:0] dt_q = 32'd0, dt_q1 = 32'd0;
	logic [31:0] dtab [0:1023];
	initial begin
		for (int i = 0; i < 1024; i++) dtab[i] = 32'd0;
		dtab[0] = 32'd0;            // slot 0 (the ROM): id 0
		dtab[1] = 32'd0;
	end
	always @(posedge clk_74a) begin
		if (dt_wren) dtab[dt_addr] <= dt_data;
		dt_q1 <= dtab[dt_addr];
		dt_q  <= dt_q1;
	end

	pocket_nvram nvram (
		.clk            (clk_74a),
		.bridge_addr    (bridge_addr),
		.bridge_rd      (bridge_rd),
		.bridge_wr      (bridge_wr),
		.bridge_wr_data (bridge_wr_data),
		.rd_data        (nv_rd_data),
		.nv_addr        (nv_baddr),
		.nv_q           (nv_bq),
		.dt_addr        (dt_addr),
		.dt_wren        (dt_wren),
		.dt_data        (dt_data),
		.dt_q           (dt_q),
		.svc_test       (svc_test),
		.sensitivity    (sensitivity)
	);

	//------------------------------------------------------------------------
	//  Video out, and Analogue's rules on it
	//------------------------------------------------------------------------
	wire [23:0] video_rgb;
	wire        video_de, video_hs, video_vs;

	pocket_video video (
		.clk_vid   (clk_vid),
		.vid_r     (vid_r),
		.vid_g     (vid_g),
		.vid_b     (vid_b),
		.vid_hs    (vid_hs),
		.vid_vs    (vid_vs),
		.vid_hb    (vid_hb),
		.vid_vb    (vid_vb),
		.video_rgb (video_rgb),
		.video_de  (video_de),
		.video_hs  (video_hs),
		.video_vs  (video_vs)
	);

	int  v_frames = 0, v_lines = 0, v_de = 0, v_since_vs = 1000, v_errors = 0;
	int  v_line_de = 0, v_last_lines = -1, v_last_de = -1, v_de_lines = 0;
	logic [23:0] v_colour = 24'hFFFFFF, v_first = 24'd0;
	logic        v_first_set = 1'b0;
	always @(posedge clk_vid) begin
		if (video_vs && video_hs) begin $display("video: ERROR VS and HS in one clock"); v_errors++; end
		if (video_hs && video_de) begin $display("video: ERROR HS during DE"); v_errors++; end
		if (!video_de && video_rgb != 24'd0) begin $display("video: ERROR RGB %h outside DE", video_rgb); v_errors++; end
		if (video_hs && v_since_vs < 3) begin $display("video: ERROR HS %0d clocks after VS", v_since_vs); v_errors++; end
		v_since_vs <= video_vs ? 0 : (v_since_vs < 1000 ? v_since_vs + 1 : v_since_vs);
		if (video_de) begin
			v_line_de <= v_line_de + 1;
			if (!v_first_set) begin v_first <= video_rgb; v_first_set <= 1'b1; end
		end
		if (video_hs) begin
			v_lines <= v_lines + 1;
			if (v_line_de != 0) begin
				if (v_frames > 0 && v_last_de != -1 && v_line_de != v_last_de) begin   // from the first VS
					$display("video: ERROR a line of %0d DE clocks after lines of %0d", v_line_de, v_last_de); v_errors++;
				end
				v_last_de  <= v_line_de;
				v_de_lines <= v_de_lines + 1;
			end
			v_line_de <= 0;
		end
		if (video_vs) begin
			if (v_frames > 1 && v_lines != v_last_lines && v_last_lines != -1)
				$display("video: frame %0d had %0d lines (the last %0d): a switch between the idle and the game's frames",
				         v_frames, v_lines, v_last_lines);
			if (v_frames > 0 && (v_first != v_colour)) begin
				$display("video: frame %0d at %0.2f ms: first pixel %h, %0d lines, %0d with DE (%0d dots)",
				         v_frames, $realtime / 1e6, v_first, v_lines, v_de_lines, v_last_de);
				v_colour = v_first;
			end
			v_last_lines <= v_lines;
			v_lines      <= 0;
			v_de_lines   <= 0;
			v_first_set  <= 1'b0;
			v_frames     <= v_frames + 1;
		end
	end

	//------------------------------------------------------------------------
	//  The host
	//------------------------------------------------------------------------
	logic [31:0] rom [0:ROM_WORDS-1];
	int          gap = 86, burst = 0;
	logic        nosave = 1'b0;

	function automatic [31:0] save_word(input int i);
		logic [7:0] b [4];
		for (int k = 0; k < 4; k++) b[k] = 8'((4 * i + k) * 7 + 3);
		save_word = {b[0], b[1], b[2], b[3]};
	endfunction

	task automatic bwrite(input [31:0] addr, input [31:0] data, input int wait_clocks);
		@(posedge clk_74a);
		bridge_addr <= addr; bridge_wr_data <= data; bridge_wr <= 1'b1;
		@(posedge clk_74a);
		bridge_wr <= 1'b0;
		repeat (wait_clocks) @(posedge clk_74a);
	endtask

	// A buffered read: the word latched at this strobe is the previous one's answer.
	task automatic bread(input [31:0] addr, output [31:0] prev);
		@(posedge clk_74a);
		bridge_addr <= addr;
		repeat (4) @(posedge clk_74a);
		prev = nv_rd_data;
		bridge_rd <= 1'b1;
		@(posedge clk_74a);
		bridge_rd <= 1'b0;
		repeat (8) @(posedge clk_74a);
	endtask

	realtime t_load0, t_load1, t_full;
	int      fifo_max = 0;
	logic    drained = 1'b0;
	always @(posedge clk_74a) begin
		automatic int occ = int'(board.dl.wptr_bin - board.dl.rptr_bin) & 63;
		if (occ > fifo_max) begin fifo_max = occ; t_full = $realtime; end
		// after a burst: how fast the core empties the FIFO
		if (burst > 0 && !drained && fifo_max >= 8 && occ == 0) begin
			drained = 1'b1;
			$display("loader: the FIFO's %0d words drained in %0.2f us: %0.0f ns a word", fifo_max,
			         ($realtime - t_full) / 1000.0, ($realtime - t_full) / (fifo_max - 1));
		end
	end

	initial begin
		if (!$value$plusargs("gap=%d", gap)) gap = 86;
		if (!$value$plusargs("burst=%d", burst)) burst = 0;
		nosave = $test$plusargs("nosave");
		$readmemh("prog/test_rom.hex", rom);
		if ($test$plusargs("guardian")) begin                     // Guardians of the 'Hood's configuration
			rom[1] = 32'h0202_0C04;
			rom[2] = 32'h003F_128E;
		end
		if ($test$plusargs("wronggame")) rom[1] = 32'h0001_0302;   // Road Riot's configuration: a red screen, held

		wait (sdram_init_done);
		$display("host: SDRAM ready (Setup) at %0.1f us", $realtime / 1000.0);
		repeat (200) @(posedge clk_74a);

		t_load0 = $realtime;
		@(posedge clk_74a) requestwrite <= 1'b1;
		@(posedge clk_74a) requestwrite <= 1'b0;
		repeat (20) @(posedge clk_74a);
		for (int i = 0; i < ROM_WORDS; i++)
			bwrite(32'h1000_0000 + 4 * i, rom[i], (i >= 1024 && i < 1024 + burst) ? 0 : gap);
		if (!nosave) begin
			@(posedge clk_74a) requestwrite <= 1'b1;
			@(posedge clk_74a) requestwrite <= 1'b0;
			repeat (20) @(posedge clk_74a);
			for (int i = 0; i < 512; i++)
				bwrite(32'h2000_0000 + 4 * i, save_word(i), gap);
		end
		t_load1 = $realtime;
		repeat (50) @(posedge clk_74a);
		allcomplete <= 1'b1;
		$display("host: %0d ROM words%s written in %0.2f ms (a word every %0d clk_74a clocks; FIFO up to %0d words)",
		         ROM_WORDS, nosave ? "" : " and 512 save words", (t_load1 - t_load0) / 1e6, gap + 2, fifo_max);
		repeat (500) @(posedge clk_74a);
		host_reset <= 1'b0;
		$display("host: reset released at %0.2f ms", $realtime / 1e6);
	end

	//------------------------------------------------------------------------
	//  Progress and the results
	//------------------------------------------------------------------------
	function automatic [15:0] ram_word(input int a);     // a: byte offset from $FF0000 (< $8000)
		ram_word = {board.core.u_board.u_ram.u_hi.mem[a >> 1], board.core.u_board.u_ram.u_lo.mem[a >> 1]};
	endfunction

	// While the game runs, its raster must be the idle frames' (g42_pocket:
	// released in step), so switching between them never breaks a frame.
	int raster_errors = 0;
	always @(posedge clk_sys) if (running && board.show_brd) begin
		if ({board.brd_hs, board.brd_vs, board.brd_hb, board.brd_vb} !=
		    {board.idl_hs_d, board.idl_vs_d, board.idl_hb_d, board.idl_vb_d}) begin
			if (raster_errors < 5) $display("board: ERROR the game's raster is not the idle frames' at %0.3f ms", $realtime / 1e6);
			raster_errors++;
		end
	end

	logic running_d = 1'b0, rom_ok_d = 1'b0;
	always @(posedge clk_sys) begin
		running_d <= running;
		rom_ok_d  <= board.rom_ok;
		if (board.rom_ok && !rom_ok_d) $display("board: ROM file accepted at %0.2f ms", $realtime / 1e6);
		if (running && !running_d)     $display("board: the game left reset at %0.2f ms (SDRAM self-test %s, capture setting %0d)",
		                                        $realtime / 1e6, board.core.st_pass ? "passed" : "FAILED", board.core.cap_sel);
		if (!running && running_d)     $display("board: the game was reset at %0.2f ms", $realtime / 1e6);
	end

	string names [1:6] = '{"SRAM work RAM sum (stack in SRAM)", "block RAM work RAM sum", "SRAM byte writes",
	                       "RAM at $E80000", "palette read back", "EEPROM write and read back"};
	int fails = 0;

	initial begin
		automatic logic [31:0] w, prev;
		automatic int errs;
		forever begin
			#(10000.0);
			if (ram_word('h1FF0) == 16'hBADF) begin
				$display("cpu: ERROR an unexpected exception at %0.2f ms", $realtime / 1e6);
				fails++; break;
			end
			if (ram_word('h1FFC) == 16'h600D && ram_word('h1FFE) == 16'hC0DE) break;
			if ($realtime > 120e6) begin
				$display("TIMEOUT: the program did not finish (running %0d, rom_ok %0d, fifo_overflow %0d, PC area unknown)",
				         running, board.rom_ok, board.fifo_overflow);
				fails++; break;
			end
		end
		$display("cpu: finished at %0.2f ms", $realtime / 1e6);
		for (int n = 1; n <= 6; n++) begin
			w[15:0] = ram_word('h1F00 + 2 * n);
			$display("  check %0d %-36s %s (%h)", n, names[n], w[15:0] == 16'h600D ? "ok" : "FAILED", w[15:0]);
			if (w[15:0] != 16'h600D) fails++;
		end
		if (board.core.u_palette.u_lo.mem[8] != 8'h1F || board.core.u_palette.u_hi.mem[8] != 8'h7C) begin
			$display("  palette RAM entry 8 is not $7C1F"); fails++;
		end

		// the save slot, read back the way the Pocket reads it
		errs = 0;
		for (int i = 0; i <= 512; i++) begin
			bread(32'h2000_0000 + 4 * (i < 512 ? i : 0), prev);
			if (i > 0) begin
				automatic logic [31:0] want = nosave ? 32'hFFFF_FFFF : save_word(i - 1);
				if (i - 1 == 4) want[31:24] = 8'hC3;              // EEPROM byte $10: the program's write
				if (prev != want) begin
					if (errs < 4) $display("  save word %0d: %h, want %h", i - 1, prev, want);
					errs++;
				end
			end
		end
		$display("  save slot read back: %s (%0d of 512 words wrong)", errs == 0 ? "ok" : "FAILED", errs);
		if (errs) fails++;
		begin
			automatic int found = -1;
			for (int i = 0; i < 32; i++) if (dtab[2 * i][15:0] == 16'd1) found = i;
			if (found < 0 || dtab[2 * found + 1] != 32'h800) begin
				$display("  data slot table: no entry for slot 1 with size 0x800"); fails++;
			end
			else $display("  data slot table: slot 1 at entry %0d, size 0x%0h", found, dtab[2 * found + 1]);
		end

		#(40e6);    // a few more frames of the running game
		sdram.report();
		$display("psram_chip: %0d reads, %0d writes, %0d errors; sram_chip: %0d reads, %0d writes, %0d errors",
		         psram.reads, psram.writes, psram.errors, sram.reads, sram.writes, sram.errors);
		$display("video: %0d frames, %0d rule errors", v_frames, v_errors);
		$display("board: the game's raster differed from the idle frames' in %0d clocks", raster_errors);
		fails += sdram.errors + psram.errors + sram.errors + v_errors + raster_errors;
		if (board.fifo_overflow) begin $display("loader: the FIFO overflowed"); end
		$display("board: the core runs configuration %h, the ROM file's header %h%h", board.core.cfg, rom[1], rom[2]);
		if (!$test$plusargs("wronggame") && board.core.cfg !== {rom[1], rom[2]}) begin
			$display("board: they differ"); fails++;
		end
		$display("%s (%0d failures)", fails == 0 ? "PASS" : "FAIL", fails);
		$finish;
	end

endmodule
