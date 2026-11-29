//============================================================================
//  Atari G42 for Analogue Pocket
//  pocket_nvram.sv -- EEPROM save slot readback, its size table entry and
//  the Core Settings, on the Pocket's bridge (clk_74a)
//
//  Save slot (data.json id SLOT_ID, nonvolatile, at 0x20000000): the Pocket
//  writes the save file into the core when it starts (rtl/pocket/pocket_dl.sv
//  takes those writes to the EEPROM through the core's NVRAM download, ioctl
//  index 2) and reads it back when the core is quit, the Pocket sleeps or
//  powers off: those reads come here. The file is the 2816 EEPROM's 2048
//  bytes in order, the same as the MiSTer core's .nvm; the bridge sends byte
//  0 of a word in bits 31:24, and the EEPROM's bridge port (g42_eeprom b_*)
//  gives byte 0 in bits 7:0, so each word is byte-reversed.
//
//  Bridge reads are buffered (Analogue's bus page): the word the Pocket takes
//  during a read is the one the core latched at the previous read strobe, so
//  the read data is latched on bridge_rd, as core_bridge_cmd does (the
//  T-Unit port's v0.1.10 finding). The EEPROM port takes its address straight
//  from the bridge and its output is ready a clock later, long before the
//  strobe.
//
//  Size table: the Pocket saves as many bytes as the slot's entry in the
//  data slot ID/size table says, which is the loaded size. This module finds
//  the entry with SLOT_ID (the table's order is not documented) and keeps its
//  size at SLOT_SIZE, so a save is written even when none was loaded. If no
//  entry has SLOT_ID after a pass over all 32, it writes one at SLOT_INDEX
//  (the slot's place in data.json). (As the T-Unit port's pocket_nvram.sv.)
//
//  Core Settings (interact.json, write only):
//    0x40000000  Service Mode (check box): the board's test switch, on while
//                the box is ticked. The games read it as a switch position.
//    0x40000004  Wheel Sensitivity (list, Road Riot 4WD): 0 medium, 1 high,
//                2 low, as the MiSTer core's Controls page.
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//============================================================================

`default_nettype none

module pocket_nvram #(
	parameter  [7:0] NV_HI      = 8'h20,           // save slot at 0x20000000
	parameter [15:0] SLOT_ID    = 16'd1,           // the save slot's id in data.json
	parameter  [4:0] SLOT_INDEX = 5'd1,            // and its place there (0 is the ROM)
	parameter [31:0] SLOT_SIZE  = 32'h0000_0800,   // 2 KB
	parameter  [7:0] SET_HI     = 8'h40            // Core Settings at 0x40000000
) (
	input  wire         clk,                       // the bridge's clock

	input  wire  [31:0] bridge_addr,
	input  wire         bridge_rd,
	input  wire         bridge_wr,
	input  wire  [31:0] bridge_wr_data,
	output logic [31:0] rd_data = 32'd0,           // bridge read data for 0x20xxxxxx and 0x40xxxxxx

	// the EEPROM's bridge port (g42_core nv_b*), clocked by clk
	output wire  [8:0]  nv_addr,
	input  wire  [31:0] nv_q,

	// data slot ID/size table (core_bridge_cmd's datatable port)
	output logic [9:0]  dt_addr = 10'd0,
	output logic        dt_wren = 1'b0,
	output logic [31:0] dt_data = 32'd0,
	input  wire  [31:0] dt_q,

	output logic        svc_test    = 1'b0,        // the test switch (synchronise at the board)
	output logic [1:0]  sensitivity = 2'd0         // Road Riot's wheel (synchronise at the board)
);

	function automatic [31:0] brev(input [31:0] d);
		brev = {d[7:0], d[15:8], d[23:16], d[31:24]};
	endfunction

	// ---- save slot data ----
	assign nv_addr = bridge_addr[10:2];

	// read data for the next read (buffered reads)
	always_ff @(posedge clk)
		if (bridge_rd)
			rd_data <= (bridge_addr[31:24] == SET_HI) ? (bridge_addr[2] ? {30'd0, sensitivity} : {31'd0, svc_test})
			                                          : brev(nv_q);

	// ---- size table: find SLOT_ID's entry (word 2i: id in 15:0, word 2i+1: size) ----
	localparam [2:0] T_ID = 3'd0, T_SIZE = 3'd1, T_NEXT = 3'd2, T_ADD = 3'd3, T_RESTART = 3'd4;

	logic [4:0] t_i     = 5'd0;                    // entry 0-31
	logic [2:0] t_st    = T_ID;
	logic [1:0] t_wait  = 2'd0;                    // the table's q lags its address by 2 clocks
	logic       t_found = 1'b0;                    // SLOT_ID seen in this pass

	always_ff @(posedge clk) begin
		dt_wren <= 1'b0;
		if (t_wait != 2'd0)
			t_wait <= t_wait - 2'd1;
		else
			case (t_st)
			T_ID: begin
				// dt_addr = 2 * t_i was set 3 clocks ago
				if (dt_q[15:0] == SLOT_ID) begin
					t_found <= 1'b1;
					dt_addr <= {4'd0, t_i, 1'b1};
					t_st    <= T_SIZE;
					t_wait  <= 2'd2;
				end
				else
					t_st <= T_NEXT;
			end
			T_SIZE: begin
				if (dt_q != SLOT_SIZE) begin
					dt_data <= SLOT_SIZE;
					dt_wren <= 1'b1;                   // at dt_addr = 2 * t_i + 1
				end
				t_st <= T_NEXT;
			end
			T_NEXT: begin
				if (t_i == 5'd31) begin
					t_i     <= 5'd0;
					t_found <= 1'b0;
					if (!t_found) begin
						// no entry for the save slot: write its id at its data.json place
						dt_addr <= {4'd0, SLOT_INDEX, 1'b0};
						dt_data <= {16'd0, SLOT_ID};
						dt_wren <= 1'b1;
						t_st    <= T_ADD;
					end
					else
						t_st <= T_RESTART;
				end
				else begin
					t_i     <= t_i + 5'd1;
					dt_addr <= {4'd0, t_i + 5'd1, 1'b0};
					t_st    <= T_ID;
					t_wait  <= 2'd2;
				end
			end
			T_ADD: begin
				// and its size
				dt_addr <= {4'd0, SLOT_INDEX, 1'b1};
				dt_data <= SLOT_SIZE;
				dt_wren <= 1'b1;
				t_st    <= T_RESTART;
			end
			default: begin
				dt_addr <= 10'd0;
				t_st    <= T_ID;
				t_wait  <= 2'd2;
			end
			endcase
	end

	// ---- Core Settings ----
	always_ff @(posedge clk)
		if (bridge_wr && bridge_addr[31:24] == SET_HI && bridge_addr[23:3] == 21'd0)
			case (bridge_addr[2])
			1'b0: svc_test    <= (bridge_wr_data != 32'd0);
			1'b1: sensitivity <= bridge_wr_data[1:0];
			endcase

endmodule

`default_nettype wire
