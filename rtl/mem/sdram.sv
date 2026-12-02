//============================================================================
//  Atari G42 for Analogue Pocket
//  sdram.sv -- SDRAM controller for the Pocket's 64 MB SDRAM
//
//  The MiSTer core's sdram.sv, unchanged in its access slot, read capture
//  and request protocol, for the Pocket's AS4C32M16MSA-6 (mobile SDR SDRAM,
//  1.8 V, 166 MHz grade). Differences from the MiSTer controller:
//    - 32M x 16: four banks of 8192 rows x 1024 columns. Word address bits
//      [9:0] are the column, [22:10] the row and {0, [23]} the bank, so the
//      core's 25-bit byte address (12 MB used) stays in banks 0 and 1.
//    - no chip select pin (the Pocket ties it active): DESELECT becomes NOP
//      with CKE low during the power-up wait;
//    - the EXTENDED MODE REGISTER is loaded after the mode register (all
//      banks refreshed, full drive strength), as mobile SDRAM requires;
//    - a refresh slot of 13 clocks (113 ns), past the part's tRFC (80 ns);
//    - 286 us of clock before the first command (the part asks for 200;
//      the MiSTer controller waited 143), and the command register powers
//      up as NOP (a power-up 000 would be LOAD MODE);
//    - init_done: the power-up sequence is over. core_top reports Setup to
//      the Pocket only then, since the Pocket starts sending the data slots
//      at Setup and the loader's FIFO cannot hold a ROM image (the T-Unit
//      port's v0.1.5 finding);
//    - DQM is a two-bit pin;
//    - the rising-edge read sample goes through dq_posedge, the I/O cell's
//      register, so every capture setting loads dout a step after its
//      sample: a read at a rising-edge setting takes a clock more than on
//      MiSTer (writes are unchanged).
//  Modified for Arcade-Atari-G42_Pocket (2026), as listed here.
//  The Pocket chip's limits checked here at 114.545 MHz (8.73 ns): ACTIVE to
//  READ/WRITE 4 clocks (tRCD 18 ns); ACTIVE to ACTIVE in a bank 8 or more
//  (tRAS 48 + tRP 18 ns = 66 ns; tRC 60); WRITE with auto precharge to the
//  next ACTIVE 4 or more (tDAL 33 ns); refresh to the next command 13
//  (tRFC 80 ns).
//  The chip clock comes from the top level (core_top: clk inverted through
//  a DDIO output, so the chip samples commands half a clock after they
//  leave), and the read capture point is still set at runtime by the
//  g42_sdram_selftest sweep, so the same controller adapts to the board.
//
//  Single port, one 16-bit word per access, auto precharge on every access,
//  no bursts. Written from the JEDEC SDR SDRAM specification.
//
//  Timing at clk = 114.545448 MHz (8.73 ns):
//      tRC 60 ns (7 clk)  tRCD 18 ns (3)  tRP 18 ns (3)  tRAS 42 ns (5)  CL 3
//
//  Access slot (tN = N clocks after ACTIVE):
//      t0  ACTIVE (row, bank)
//      t4  READ or WRITE with auto precharge (tRCD: 4 clk = 35 ns)
//      t8  read data captured (nominal; t7-t10 selectable, see rd_phase)
//      t9  earliest next ACTIVE: tRC = 9 clk = 78.6 ns, ~12.7 M accesses/s
//  READ/WRITE cannot move before t4: auto precharge starts one clock after
//  it, and tRAS must still be met.
//
//  Read capture: the command outputs are registered, so a command written at
//  edge N is sampled by the chip at N+1 and CL 3 puts the word on DQ at N+4
//  (t8). t7 samples while the bus is still turning around and returns
//  plausible but unstable words. The usable window also depends on the -90
//  degree SDRAM_CLK phase and on fitter placement, so the capture step
//  (rd_phase) and edge (rd_half) are runtime inputs; the top level sets them
//  from a boot-time self-test sweep or the OSD. Margins: core_constraints.sdc.
//
//  Clock domain: clk (clk_ram). The requester runs on clk_sys = clk_ram / 2
//  from the same PLL, phase-aligned, so the crossing is synchronous; ready is
//  held for two clk cycles so clk_sys sees it once. If clk_ram stops being an
//  exact 2x clk_sys, this handshake needs a synchroniser.
//============================================================================

`default_nettype none

module sdram (
	// ---- SDRAM pins -------------------------------------------------------
	inout  wire [15:0] SDRAM_DQ,
	output logic [12:0] SDRAM_A,
	output logic [1:0]  SDRAM_BA,
	output logic [1:0]  SDRAM_DQM,
	output logic        SDRAM_nRAS,
	output logic        SDRAM_nCAS,
	output logic        SDRAM_nWE,
	output logic        SDRAM_CKE,

	// ---- Control ----------------------------------------------------------
	input  wire         init,          // hold high until the PLL is locked
	// Read capture step: 0 = t8, 1 = t9, 2 = t10, 3 = t7.
	input  wire  [1:0]  rd_phase,
	// Sample DQ on the falling edge half a clock (4.36 ns) before the selected
	// step. With rd_phase this gives eight sample points ~4.4 ns apart.
	input  wire         rd_half,

	// ---- Debug ------------------------------------------------------------
	// AUTO REFRESH commands issued; about 147,000 per second when healthy.
	output logic [31:0] dbg_refresh_count,
	// DQ at t7, t8, t9 and t10 of the latest read (a step is sampled only if
	// the slot runs that long, i.e. up to cap_end).
	output logic [15:0] dbg_dq7,
	output logic [15:0] dbg_dq8,
	output logic [15:0] dbg_dq9,
	output logic [15:0] dbg_dq10,
	input  wire         clk,       // clk_ram, 114.545448 MHz

	// ---- Request port -----------------------------------------------------
	// Assert rd or we with addr (and din) held stable until ready pulses. Both
	// must then drop before the next request is accepted (see req_armed).
	input  wire [24:0]  addr,      // byte address; bit 0 ignored
	input  wire [15:0]  din,
	output logic [15:0] dout,
	input  wire         rd,
	input  wire         we,
	output logic        ready,     // 2 clk cycles, so clk_sys sees it once
	output logic        init_done  // the power-up sequence is over (level)
);

	//------------------------------------------------------------------------
	// Command encoding: {nRAS, nCAS, nWE} (no chip select on the Pocket)
	//------------------------------------------------------------------------
	// The power-up wait issues NOP with CKE low (the MiSTer controller's
	// DESELECT).
	localparam [2:0] CMD_DESELECT   = 3'b111;
	localparam [2:0] CMD_NOP        = 3'b111;
	localparam [2:0] CMD_ACTIVE     = 3'b011;
	localparam [2:0] CMD_READ       = 3'b101;
	localparam [2:0] CMD_WRITE      = 3'b100;
	localparam [2:0] CMD_PRECHARGE  = 3'b010;
	localparam [2:0] CMD_REFRESH    = 3'b001;
	localparam [2:0] CMD_LOADMODE   = 3'b000;

	logic [2:0] cmd = CMD_NOP;
	assign {SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} = cmd;

	//------------------------------------------------------------------------
	// Mode register
	//------------------------------------------------------------------------
	//   A[2:0]   = 000   burst length 1
	//   A[3]     = 0     sequential burst
	//   A[6:4]   = 011   CAS latency 3
	//   A[8:7]   = 00    standard operation
	//   A[9]     = 1     single-location write
	//   A[12:10] = 0
	//
	// CL 3, not 2: a -7 part is rated for CL 2 only up to about 100 MHz.
	//------------------------------------------------------------------------
	localparam [12:0] MODE_REG = 13'b0_00_1_00_011_0_000;

	// Extended mode register (BA = 2'b10): A[2:0] = 000 refresh the whole
	// array, A[6:5] = 00 full drive strength, everything else 0.
	localparam [12:0] EXT_MODE_REG = 13'd0;

	//------------------------------------------------------------------------
	// Address decomposition: 1024 columns, 8192 rows
	//------------------------------------------------------------------------
	wire [23:0] word_addr = addr[24:1];
	wire [1:0]  a_bank    = {1'b0, word_addr[23]};
	wire [12:0] a_row     = word_addr[22:10];
	wire [9:0]  a_col     = word_addr[9:0];

	//------------------------------------------------------------------------
	// Bidirectional data bus
	//------------------------------------------------------------------------
	logic [15:0] dq_out;
	logic        dq_oe;
	assign SDRAM_DQ = dq_oe ? dq_out : 16'hZZZZ;

	// DQM is low in normal operation: every access is a full 16-bit word. A
	// byte-write path would need the two bits driven in the WRITE cycle.
	logic dqm;
	assign SDRAM_DQM = {dqm, dqm};

	//------------------------------------------------------------------------
	// Clock enable
	//------------------------------------------------------------------------
	// Registered, not constant: JEDEC requires CKE low through the power-up
	// wait. A constant would also be optimised away, removing the SDRAM_CKE
	// port and voiding the set_output_delay constraint for every pin listed
	// with it.
	logic cke = 1'b0;
	assign SDRAM_CKE = cke;

	initial init_done = 1'b0;

	//------------------------------------------------------------------------
	// Refresh
	//------------------------------------------------------------------------
	// 8192 rows every 64 ms: one AUTO REFRESH per 7.8 us = 894 clocks.
	// Requested every 780 clocks (6.8 us) to leave margin for waiting on an
	// access in flight. Refresh is only issued between access slots.
	//------------------------------------------------------------------------
	typedef enum logic [2:0] {
		S_INIT_WAIT, S_INIT_PRE, S_INIT_REF, S_INIT_MODE, S_INIT_EMODE,
		S_IDLE, S_ACCESS, S_REFRESH
	} state_t;

	state_t     state;
	logic [3:0] step;
	logic [15:0] init_cnt;
	logic [3:0] init_refs;

	localparam int REFRESH_INTERVAL = 780;
	localparam int REFRESH_SLOT     = 13;  // 113 ns, past tRFC of the 512 Mbit part

	logic [11:0] refresh_cnt;
	logic        refresh_pending;

	always_ff @(posedge clk) begin
		if (init) begin
			refresh_cnt     <= '0;
			refresh_pending <= 1'b0;
		end else begin
			if (refresh_cnt >= REFRESH_INTERVAL) begin
				refresh_cnt     <= '0;
				refresh_pending <= 1'b1;
			end else begin
				refresh_cnt <= refresh_cnt + 1'b1;
			end
			if (state == S_REFRESH && step == 0) refresh_pending <= 1'b0;
		end
	end

	//------------------------------------------------------------------------
	// Main state machine
	//------------------------------------------------------------------------
	// (state_t, state and step are declared before the refresh counter,
	// which reads them.)

	logic       req_we;

	// One access per request. rd and we are levels, held by the arbiter until
	// it sees ready, but the access returns to S_IDLE before ready is
	// asserted. Without req_armed, S_IDLE would start a second access to the
	// same address, whose ready and data would be taken as the answer to the
	// next request. req_armed clears when an access is accepted and re-arms
	// once rd and we are both low; the arbiter drops them for at least one
	// clk_sys cycle (two clk) between grants.
	logic       req_armed;
	logic [1:0] ready_sr;
	logic       ready_pend;

	// Pocket: DQ is sampled on every rising edge into dq_posedge, the I/O
	// cell's input register (the .qsf's FAST_INPUT_REGISTER on it), and dout
	// loads the sample one step later: a sample at step cap_step is in dout
	// at cap_end = cap_step + 1. The chip's clock reaches its pin 1.4 to 3.5
	// ns after clk reaches the I/O cells (the DDIO output and pin; fast and
	// slow corners of the first compile), so a word is at the register from
	// up to 1.4 clocks after the clk edge that clocks the chip; the
	// rising-edge sample 1.5 clocks after it is the one the SDC times (t9 at
	// the Pocket's delays). On MiSTer dout loaded DQ straight from the pin at
	// cap_step. Modified for Arcade-Atari-G42_Pocket (2026).
	logic [15:0] dq_posedge;
	always_ff @(posedge clk) dq_posedge <= SDRAM_DQ;

	// Falling-edge copy of DQ, half a period (4.36 ns) ahead of the
	// rising-edge sample; used when rd_half is set. On the Pocket it is a
	// core register (FAST_INPUT_REGISTER off), an alternative the self-test
	// tries and the SDC does not time; on MiSTer it was the I/O cell's.
	logic [15:0] dq_negedge;
	always_ff @(negedge clk) dq_negedge <= SDRAM_DQ;

	// The sample moves into a second register on the next falling edge and
	// dout loads it one step later (cap_end = cap_step + 1). The sample time
	// is unchanged: half a clock before step cap_step.
	logic [15:0] dq_neg2;
	always_ff @(negedge clk) dq_neg2 <= dq_negedge;

	// Capture step: rd_phase 0 -> t8, 1 -> t9, 2 -> t10, 3 -> t7, so the
	// default is the nominal CL 3 cycle.
	//
	// rd_phase and rd_half come from clk_sys and change only between
	// accesses. They are registered here, and the SDC declares the paths into
	// rd_phase_q / rd_half_q false: the value is quasi-static and the first
	// access to use a new setting starts several clocks later. Unregistered,
	// they would form a clk_sys -> clk_ram path (mux, add, compare, 16-bit
	// capture enable) timed against the 8.73 ns edge spacing.
	logic [1:0] rd_phase_q;
	logic       rd_half_q;
	logic [3:0] cap_step;     // step whose edge (or the falling edge
							  // half a clock before it) is sampled
	logic [3:0] cap_end;      // step at which dout is loaded (reads)
	logic [3:0] wr_end;       // step at which a write's slot ends: as on
							  // MiSTer, cap_step + rd_half
	always_ff @(posedge clk) begin
		rd_phase_q <= rd_phase;
		rd_half_q  <= rd_half;
		cap_step   <= (rd_phase_q == 2'd3) ? 4'd6                   // t7
										   : 4'd7 + {2'd0, rd_phase_q};
		cap_end    <= cap_step + 4'd1;          // Pocket: both edges via a register
		wr_end     <= cap_step + {3'd0, rd_half_q};
	end

	assign ready = |ready_sr;

	always_ff @(posedge clk) begin
		// Defaults every cycle, overridden below, so a stale ACTIVE or WRITE
		// is never held on the command bus.
		cmd      <= CMD_NOP;
		dq_oe    <= 1'b0;
		dqm      <= 1'b0;
		ready_sr <= {ready_sr[0], 1'b0};
		if (!rd && !we) req_armed <= 1'b1;

		// ready is asserted one clock after dout is loaded. Every clk_sys edge
		// is also a clk_ram edge, so changing both on the same edge could let
		// the arbiter capture the new ready with the old data; the delay gives
		// dout a full clk period of stability first.
		if (ready_pend) begin
			ready_sr   <= 2'b11;
			ready_pend <= 1'b0;
		end

		if (init) begin
			state     <= S_INIT_WAIT;
			init_done <= 1'b0;
			init_cnt  <= '0;
			init_refs <= '0;
			step      <= '0;
			ready_sr   <= '0;
			ready_pend <= 1'b0;
			req_armed  <= 1'b1;       // a request already waiting is taken
			dqm       <= 1'b1;
			cke       <= 1'b0;          // held low until the wait completes
			cmd       <= CMD_DESELECT;
			SDRAM_A   <= '0;
			SDRAM_BA  <= '0;
		end
		else begin
			case (state)

			//================================================================
			//  Power-up initialisation
			//================================================================
			// 200 us of stable clock before any command (the Pocket's part):
			// 22909 clocks at 114.5 MHz, rounded up to 32768 (286 us).
			S_INIT_WAIT: begin
				dqm <= 1'b1;
				// CKE low and the part deselected for the whole wait; CKE
				// rises on the final cycle so it is stable for PRECHARGE ALL.
				cmd <= CMD_DESELECT;
				if (init_cnt == 16'd32767) begin
					cke   <= 1'b1;
					state <= S_INIT_PRE;
					step  <= '0;
				end else begin
					cke      <= 1'b0;
					init_cnt <= init_cnt + 1'b1;
				end
			end

			// PRECHARGE ALL BANKS (A10 = 1)
			S_INIT_PRE: begin
				dqm <= 1'b1;
				if (step == 0) begin
					cmd     <= CMD_PRECHARGE;
					SDRAM_A <= 13'b0010000000000;
				end
				if (step == 3) begin
					state <= S_INIT_REF;
					step  <= '0;
				end else begin
					step <= step + 1'b1;
				end
			end

			// Eight AUTO REFRESH cycles, as the spec requires.
			S_INIT_REF: begin
				dqm <= 1'b1;
				if (step == 0) cmd <= CMD_REFRESH;
				if (step == REFRESH_SLOT - 1) begin
					step <= '0;
					if (init_refs == 4'd7) state <= S_INIT_MODE;
					else                   init_refs <= init_refs + 1'b1;
				end else begin
					step <= step + 1'b1;
				end
			end

			// LOAD MODE REGISTER, then tMRD (2 clocks) before any command.
			S_INIT_MODE: begin
				dqm <= 1'b1;
				if (step == 0) begin
					cmd      <= CMD_LOADMODE;
					SDRAM_A  <= MODE_REG;
					SDRAM_BA <= 2'b00;
				end
				if (step == 3) begin
					state <= S_INIT_EMODE;
					step  <= '0;
				end else begin
					step <= step + 1'b1;
				end
			end

			// LOAD (EXTENDED) MODE REGISTER, BA = 2'b10, then tMRD.
			S_INIT_EMODE: begin
				dqm <= 1'b1;
				if (step == 0) begin
					cmd      <= CMD_LOADMODE;
					SDRAM_A  <= EXT_MODE_REG;
					SDRAM_BA <= 2'b10;
				end
				if (step == 3) begin
					state     <= S_IDLE;
					step      <= '0;
					init_done <= 1'b1;
				end else begin
					step <= step + 1'b1;
				end
			end

			//================================================================
			//  Idle: pick refresh or an access
			//================================================================
			// Refresh wins: it is bounded to one slot, and an access can wait.
			S_IDLE: begin
				step <= '0;
				if (refresh_pending) begin
					state <= S_REFRESH;
				end
				else if ((rd || we) && req_armed) begin
					req_armed <= 1'b0;
					req_we   <= we;
					state    <= S_ACCESS;
					// ACTIVE is issued here, at t0 of the slot.
					cmd      <= CMD_ACTIVE;
					SDRAM_A  <= a_row;
					SDRAM_BA <= a_bank;

				end
			end

			//================================================================
			//  Refresh slot
			//================================================================
			S_REFRESH: begin
				if (step == 0) begin
					cmd               <= CMD_REFRESH;
					dbg_refresh_count <= dbg_refresh_count + 1'b1;
				end
				if (step == REFRESH_SLOT - 1) begin
					state <= S_IDLE;
					step  <= '0;
				end else begin
					step <= step + 1'b1;
				end
			end

			//================================================================
			//  Access slot
			//================================================================
			// step 0 is t1; t0 was the ACTIVE issued in S_IDLE.
			S_ACCESS: begin
				step <= step + 1'b1;

				case (step)
				4'd3: begin
					// t4: READ or WRITE. A10 = 1 selects auto precharge;
					// A[12:11] must be zero, the column is on A[9:0].
					SDRAM_A  <= {2'b00, 1'b1, a_col};
					SDRAM_BA <= a_bank;
					if (req_we) begin
						cmd    <= CMD_WRITE;
						dq_out <= din;
						dq_oe  <= 1'b1;
					end else begin
						cmd <= CMD_READ;
					end
				end

				default: begin
					// dbg_dq probes: DQ at t7..t10 (dq_posedge a step later),
					// as far as the slot runs.
					if (!req_we) begin
						if (step == 4'd7)  dbg_dq7  <= dq_posedge;
						if (step == 4'd8)  dbg_dq8  <= dq_posedge;
						if (step == 4'd9)  dbg_dq9  <= dq_posedge;
						if (step == 4'd10) dbg_dq10 <= dq_posedge;
					end

					// Capture at the runtime-selected step (see cap_end). A
					// write's slot ends at wr_end, as on MiSTer.
					if (step == (req_we ? wr_end : cap_end)) begin
						if (!req_we)
							dout <= rd_half_q ? dq_neg2 : dq_posedge;
						ready_pend <= 1'b1;   // ready follows dout by a clock
						state      <= S_IDLE;
						step       <= '0;
					end
				end
				endcase
			end

			default: state <= S_IDLE;
			endcase
		end
	end

`ifdef SIMULATION
	// synthesis translate_off
	//------------------------------------------------------------------------
	// Command-sequence assertions: tRCD, and no command during the power-up
	// wait. They catch structural mistakes, not wrong timing constants.
	//------------------------------------------------------------------------
	logic [2:0] last_cmd;
	int         since_active;

	always_ff @(posedge clk) begin
		last_cmd <= cmd;

		if (cmd == CMD_ACTIVE) since_active <= 0;
		else                   since_active <= since_active + 1;

		if (cmd == CMD_READ || cmd == CMD_WRITE) begin
			if (since_active < 3)
				$fatal(1, "sdram: tRCD violated -- READ/WRITE %0d clocks after ACTIVE",
					   since_active + 1);
		end

		if (cmd != CMD_NOP && state inside {S_INIT_WAIT})
			$fatal(1, "sdram: command issued during the power-up wait");
	end
	// synthesis translate_on
`endif

endmodule

`default_nettype wire
