//============================================================================
//  Atari G42 for Analogue Pocket
//  pocket_dl.sv -- the Pocket's data slots to the core's MiSTer-style ioctl bus
//
//  g42_core loads its ROM image and its saved EEPROM through the byte stream
//  MiSTer's hps_io gives it (ioctl_download, ioctl_index, ioctl_wr,
//  ioctl_addr, ioctl_dout, ioctl_wait), so its loading logic (g42_rom_loader,
//  the SDRAM self-test, the object prescan, the EEPROM factory image) runs
//  unchanged. The Pocket writes the slots as 32-bit bridge writes on clk_74a
//  (big-endian words, bridge_addr = slot base + byte offset); this module
//  takes them into clk through an asynchronous FIFO and sends them on as
//  bytes, the word's bits 31:24 first:
//
//    0x10000000  slot 0, the ROM file (tools/pocket_rom_pack.py):
//        0x0000  header, 4 KB: word 0 "G42P" (0x47343250), words 1-2 the
//                game's eight configuration bytes (the MRA's <rom index="1">,
//                byte 0 in word 1 bits 31:24), word 3 the image length.
//        0x1000  the image (MRA <rom index="0">) -> ioctl index 0, address
//                = offset - 0x1000
//    0x20000000  slot 1, the saved EEPROM (2 KB) -> ioctl index 2
//
//  The header's configuration bytes are compared with the bitstream's (CFG)
//  in the bits CFG_MASK selects: a ROM file whose bytes differ there is not
//  started (cfg_ok low, a red screen). A game's own bitstream fixes all 64
//  bits (core_top: one Quartus revision per game); the system bitstream
//  (Guardians of the 'Hood and Danger Express) fixes the bits the two games
//  share and takes the rest from the header (hdr_cfg, to g42_core).
//
//  rom_ok: the host has said the slots are complete (dataslot_allcomplete),
//  the FIFO is empty, the header was accepted and at least its length of
//  image arrived. It falls when a new download starts.
//
//  The 68000 program, the image's first 512 KB, also goes to the PSRAM as
//  16-bit words (prog_*), where the 68000 reads it with no wait states
//  (g42_top EXT_PROG). rom_start pulses with the first image byte (the SRAM
//  work RAM is cleared then).
//
//  The bridge has no wait signal, so the FIFO must not overflow. Analogue's
//  bridge peripheral (apf/io_bridge_peripheral.v) moves a word in 8 SPI
//  bytes, at most one every 88 clk_74a clocks (1.18 us, its comment), and
//  the core takes a word in about 33 clk_sys clocks (0.58 us: four bytes and
//  two SDRAM writes, measured in sim_pocket with +burst=31), so the FIFO only
//  has to ride out the SDRAM's refresh slots: it holds 32 words, in MLAB.
//  fifo_overflow latches if it ever overflows (a magenta screen).
//
//  Clock domains: clk_74a (bridge side), clk (clk_sys, ioctl side).
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//============================================================================

`default_nettype none

module pocket_dl #(
	parameter [7:0]  ROM_HI = 8'h10,           // bridge_addr[31:24] of the ROM slot
	parameter [7:0]  NV_HI  = 8'h20,           // and of the save slot
	parameter [63:0] CFG      = 64'd0,         // the bitstream's game configuration
	parameter [63:0] CFG_MASK = 64'hFFFF_FFFF_FFFF_FFFF  // the bits of it a ROM file must match
) (
	// ---- APF bridge (clk_74a) ---------------------------------------------------
	input  wire         clk_74a,
	input  wire         bridge_wr,
	input  wire  [31:0] bridge_addr,
	input  wire  [31:0] bridge_wr_data,
	input  wire         dataslot_requestwrite,
	input  wire         dataslot_allcomplete,

	// ---- Core (clk) --------------------------------------------------------------
	input  wire         clk,
	input  wire         rst_n,               // clk domain (PLL locked)

	output logic        ioctl_download,
	output logic [15:0] ioctl_index,
	output logic        ioctl_wr,
	output logic [26:0] ioctl_addr,
	output logic [7:0]  ioctl_dout,
	input  wire         ioctl_wait,

	output logic        prog_wr,             // one clock: PSRAM word write
	output logic [21:0] prog_addr,
	output logic [15:0] prog_din,
	input  wire         prog_busy,

	output logic        rom_start,           // one clock: the image began
	output logic        rom_ok,              // see above
	output logic        hdr_seen,            // a header with the magic arrived
	output logic        cfg_ok,              // ... and its game is this bitstream's
	output wire  [63:0] hdr_cfg,             // the header's configuration bytes (held until the next header)
	output logic        fifo_overflow        // sticky (clk_74a)
);

	localparam [31:0] MAGIC = 32'h47343250;  // "G42P"

	//========================================================================
	//  clk_74a: bridge writes into the FIFO
	//========================================================================
	// Entry: {save, word offset [23:2], data}. The bridge sends a word in
	// far more than one clk_74a clock, so a write is taken on its first clock.
	localparam int FW  = 1 + 22 + 32;
	localparam int FAW = 5;                  // 32 entries

	(* ramstyle = "MLAB" *) logic [FW-1:0] fifo [2**FAW];
	logic [FAW:0]   wptr_bin  = '0, wptr_gray = '0;   // clk_74a
	logic [FAW:0]   rptr_bin  = '0, rptr_gray = '0;   // clk
	logic [FAW:0]   rptr_gray_w1, rptr_gray_w2;
	logic [FAW:0]   wptr_gray_r1, wptr_gray_r2;

	function automatic [FAW:0] bin2gray(input [FAW:0] b);
		bin2gray = b ^ (b >> 1);
	endfunction

	logic bridge_wr_d = 1'b0;
	wire  wr_rom  = (bridge_addr[31:24] == ROM_HI);
	wire  wr_save = (bridge_addr[31:24] == NV_HI) && (bridge_addr[23:11] == 13'd0);
	wire  wr_take = bridge_wr && !bridge_wr_d && (wr_rom || wr_save);
	wire  w_full  = (wptr_gray == {~rptr_gray_w2[FAW:FAW-1], rptr_gray_w2[FAW-2:0]});

	initial fifo_overflow = 1'b0;

	always_ff @(posedge clk_74a) begin
		bridge_wr_d  <= bridge_wr;
		rptr_gray_w1 <= rptr_gray;
		rptr_gray_w2 <= rptr_gray_w1;
		if (wr_take) begin
			if (w_full) fifo_overflow <= 1'b1;
			else begin
				fifo[wptr_bin[FAW-1:0]] <= {wr_save, bridge_addr[23:2], bridge_wr_data};
				wptr_bin  <= wptr_bin + 1'b1;
				wptr_gray <= bin2gray(wptr_bin + 1'b1);
			end
		end
	end

	// Loading: from the first "data slot request write" (a pulse) to "all
	// complete" (a level, set by the host's last load command).
	logic loading_74 = 1'b0;
	always_ff @(posedge clk_74a) begin
		if (dataslot_requestwrite)     loading_74 <= 1'b1;
		else if (dataslot_allcomplete) loading_74 <= 1'b0;
	end

	//========================================================================
	//  clk: FIFO out
	//========================================================================
	logic loading_s1, loading_s2, complete_s1, complete_s2;
	always_ff @(posedge clk) begin
		wptr_gray_r1 <= wptr_gray;
		wptr_gray_r2 <= wptr_gray_r1;
		loading_s1   <= loading_74;
		loading_s2   <= loading_s1;
		complete_s1  <= dataslot_allcomplete;
		complete_s2  <= complete_s1;
	end

	wire fifo_empty = (rptr_gray == wptr_gray_r2);

	// The RAM's read port: q is fifo[rd_addr] one clock after rd_addr.
	logic [FAW-1:0] rd_addr;
	logic [FW-1:0]  fifo_q;
	always_ff @(posedge clk) fifo_q <= fifo[rd_addr];

	logic [FW-1:0] word;
	logic          have;                     // word holds an entry to send
	logic          fetch, fetch_d;           // an entry is coming out of the RAM
	logic [1:0]    bcnt;                     // byte within the word
	logic          gap;                      // one idle clock between bytes
	logic          img_seen;                 // the image download has begun
	logic [7:0]    pbyte_hi;                 // even byte, for the PSRAM word

	wire        w_save = word[FW-1];
	wire [23:0] w_off  = {word[FW-2:32], 2'b00};
	wire [31:0] w_data = word[31:0];
	wire        w_hdr  = !w_save && (w_off[23:12] == 12'd0);
	wire [23:0] i_off  = w_off - 24'h001000;  // image offset of a ROM word
	wire [23:0] b_off  = (w_save ? w_off : i_off) + {22'd0, bcnt};
	wire [7:0]  b_val  = w_data[31 - 8*bcnt -: 8];

	// The program copy: the PSRAM write of an odd byte waits until the
	// controller is free (it always is: a word takes 7 of the ~25 clocks
	// between byte pairs).
	wire b_prog = !w_save && (b_off < 24'h080000);
	wire b_send = have && !w_hdr && !gap && !ioctl_wait && !(b_prog && b_off[0] && prog_busy);

	// The header
	logic [31:0] hdr_cfg_hi, hdr_cfg_lo, hdr_len;
	logic        hdr_magic;
	logic [24:0] img_bytes;                  // image bytes received

	always_ff @(posedge clk) begin
		ioctl_wr  <= 1'b0;
		prog_wr   <= 1'b0;
		rom_start <= 1'b0;

		if (!rst_n) begin
			rptr_bin       <= '0;
			rptr_gray      <= '0;
			rd_addr        <= '0;
			have           <= 1'b0;
			fetch          <= 1'b0;
			gap            <= 1'b0;
			bcnt           <= 2'd0;
			ioctl_download <= 1'b0;
			ioctl_index    <= 16'd0;
			ioctl_addr     <= '0;
			img_seen       <= 1'b0;
			hdr_magic      <= 1'b0;
			hdr_cfg_hi     <= '0;
			hdr_cfg_lo     <= '0;
			hdr_len        <= '0;
			img_bytes      <= '0;
		end
		else begin
			gap <= 1'b0;

			// Take the next entry: address the RAM (fetch), its output is
			// registered a clock later and latched into word the clock after
			// that (fetch_d, below).
			if (ioctl_download && !have && !fetch && !fetch_d && !fifo_empty) begin
				rd_addr   <= rptr_bin[FAW-1:0];
				rptr_bin  <= rptr_bin + 1'b1;
				rptr_gray <= bin2gray(rptr_bin + 1'b1);
				fetch     <= 1'b1;
			end
			else fetch <= 1'b0;

			// The header words go to registers
			if (have && w_hdr) begin
				have <= 1'b0;
				case (w_off[11:2])
				10'd0: hdr_magic  <= (w_data == MAGIC);
				10'd1: hdr_cfg_hi <= w_data;
				10'd2: hdr_cfg_lo <= w_data;
				10'd3: hdr_len    <= w_data;
				default: ;
				endcase
			end

			// Send a byte
			if (b_send) begin
				ioctl_wr    <= 1'b1;
				ioctl_index <= w_save ? 16'd2 : 16'd0;
				ioctl_addr  <= {3'd0, b_off};
				ioctl_dout  <= b_val;
				gap         <= 1'b1;
				bcnt        <= bcnt + 1'b1;
				if (bcnt == 2'd3) begin
					have <= 1'b0;
					if (!w_save) img_bytes <= img_bytes + 25'd4;
				end

				if (!w_save && !img_seen) begin
					img_seen  <= 1'b1;
					rom_start <= 1'b1;
				end

				if (b_prog) begin
					if (!b_off[0]) pbyte_hi <= b_val;
					else begin
						prog_wr   <= 1'b1;
						prog_addr <= {4'd0, b_off[18:1]};
						prog_din  <= {pbyte_hi, b_val};
					end
				end
			end

			// The download: from the host's first request until the FIFO is
			// empty after "all complete". A new download forgets the header.
			if (loading_s2 && !ioctl_download) begin
				ioctl_download <= 1'b1;
				img_seen       <= 1'b0;
				hdr_magic      <= 1'b0;
				img_bytes      <= '0;
			end
			else if (!loading_s2 && fifo_empty && !have && !fetch && !fetch_d && !ioctl_wait && !ioctl_wr)
				ioctl_download <= 1'b0;
		end

		// The entry fetched last clock is in fifo_q now
		if (rst_n && fetch_d) begin
			word <= fifo_q;
			have <= 1'b1;
			bcnt <= 2'd0;
			gap  <= 1'b1;                        // index and address settle first
		end
	end

	always_ff @(posedge clk) fetch_d <= rst_n && fetch;

	assign hdr_seen = hdr_magic;
	assign hdr_cfg  = {hdr_cfg_hi, hdr_cfg_lo};
	assign cfg_ok   = hdr_magic && ((hdr_cfg & CFG_MASK) == (CFG & CFG_MASK));

	always_ff @(posedge clk) begin
		if (!rst_n) rom_ok <= 1'b0;
		else        rom_ok <= complete_s2 && !loading_s2 && !ioctl_download && cfg_ok
		                      && (hdr_len != 32'd0) && ({7'd0, img_bytes} >= hdr_len);
	end

endmodule

`default_nettype wire
