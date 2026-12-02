#
# user core constraints (Atari G42)
#
# Read by apf/apf_constraints.sdc after it has created clk_74a, clk_74b and
# bridge_spiclk and called derive_pll_clocks; do not call derive_pll_clocks
# again here. Listed nowhere else (a second read would create every clock
# twice).
#
# mf_pll_g42 (core_top mp1), one PLL from clk_74a:
#   [0] clk_sys     57.272727 MHz   the core
#   [1] clk_ram    114.545454 MHz   SDRAM controller, 2 x clk_sys
#   [2] clk_vid      7.159091 MHz   APF video, one clock per dot
#   [3] clk_vid_90   7.159091 MHz   the same, 90 degrees later
# They are related and timed against each other: clk_sys <-> clk_ram is the
# SDRAM request handshake (synchronous, exact 2:1), clk_sys -> clk_vid is the
# picture (each clk_vid edge takes one dot). clk_74a and the other APF clocks
# are asynchronous to them: every crossing there goes through the loader's
# asynchronous FIFO, a dual-clock RAM (the EEPROM's save slot port),
# two-flop synchronisers or a toggle handshake (rtl/pocket/pocket_dl.sv,
# pocket_audio.sv, g42_pocket.sv).
#

set clk_sys_pin {ic|mp1|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}
set clk_ram_pin {ic|mp1|altera_pll_i|general[1].gpll~PLL_OUTPUT_COUNTER|divclk}
set clk_vid_pin {ic|mp1|altera_pll_i|general[2].gpll~PLL_OUTPUT_COUNTER|divclk}
set clk_v90_pin {ic|mp1|altera_pll_i|general[3].gpll~PLL_OUTPUT_COUNTER|divclk}

# The SDRAM's clock: dram_clk is clk_ram inverted through a DDIO output
# (core_top dram_clk_ddio, datain_h 0, datain_l 1), so the chip samples each
# command half a clock (4.36 ns) after it leaves the I/O cell. It is in
# clk_ram's group.
create_generated_clock -name sdram_clk -invert \
 -source [get_pins -compatibility_mode $clk_ram_pin] \
 [get_ports {dram_clk}]

set_clock_groups -asynchronous \
 -group { bridge_spiclk } \
 -group { clk_74a } \
 -group { clk_74b } \
 -group [list $clk_sys_pin $clk_ram_pin $clk_vid_pin $clk_v90_pin sdram_clk]

# ---------------------------------------------------------------------------
# SDRAM pins. The chip is Alliance AS4C32M16MSA-6BIN (1.8 V Mobile SDRAM), at
# CAS latency 3: data out tAC 5.5 ns max after its clock edge, held tOH 2.5 ns
# min after the next; command, address, DQM and data in need 2.0 ns setup and
# 1.0 ns hold. Analogue gives no trace delays; 0.2 ns is allowed for each of
# the clock trace and the data trace (as the T-Unit port).
#
# Read data: the capture point is chosen at run time by the SDRAM self-test
# (rtl/mem/g42_sdram_selftest.sv): eight settings 4.4 ns apart, the rising
# edges of clk_ram at steps t7-t10 through dq_posedge (the I/O cell's input
# register) and the falling edges half a clock before them through
# dq_negedge (rtl/mem/sdram.sv rd_phase, rd_half). The chip is clocked by
# clk_ram inverted; its clock reaches the pin 1.4 ns (fast corner) to 3.5 ns
# (slow) after clk_ram reaches the I/O cells, so a word is at dq_posedge
# from tAC after the chip's edge plus that, to tOH after the next edge plus
# that. By the first Pocket compile's delays, the falling-edge sample one
# clock after the chip's edge is 3.7 ns too early at slow 85 C (the path
# this file timed then) and the next one too late at fast 0 C; the
# rising-edge sample one and a half clocks after the chip's edge is inside
# the window at every corner, with about 0.7 ns of setup (slow 85 C) and
# 0.5 ns of hold (fast 0 C) to spare (the T-Unit port's capture point
# too). That path is timed: setup one clock later than
# the default relationship, hold on the edge before it (the next word must
# not reach the register before that edge's hold time). The falling-edge
# samples are alternatives the self-test uses only if they read correctly;
# they are not timed.
# ---------------------------------------------------------------------------
set_input_delay -clock sdram_clk -max [expr {5.5 + 0.2 + 0.2}] [get_ports {dram_dq[*]}]
set_input_delay -clock sdram_clk -min 2.5                     [get_ports {dram_dq[*]}]
set_multicycle_path -setup -end 2 -from [get_clocks {sdram_clk}] \
 -to [get_registers {*|sdram:sdram|dq_posedge[*]}]
set_false_path -from [get_ports {dram_dq[*]}] -to [get_registers {*|sdram:sdram|dq_negedge[*]}]

foreach dram_grp {
	{dram_a[*]}
	{dram_ba[*]}
	{dram_dq[*]}
	{dram_dqm[*]}
	{dram_ras_n}
	{dram_cas_n}
	{dram_we_n}
	{dram_cke}
} {
	set grp_ports [get_ports -nowarn $dram_grp]
	if {[get_collection_size $grp_ports] == 0} {
		post_message -type warning "core_constraints.sdc: no port matches $dram_grp"
	} else {
		set_output_delay -clock sdram_clk -max [expr {2.0 + 0.2}]  $grp_ports
		set_output_delay -clock sdram_clk -min [expr {-1.0 - 0.2}] $grp_ports
	}
}

# The capture setting: from clk_sys, changed only between accesses and
# registered on clk_ram as rd_phase_q / rd_half_q.
set_false_path -to [get_registers {*|sdram:sdram|rd_phase_q*}]
set_false_path -to [get_registers {*|sdram:sdram|rd_half_q*}]

# ---------------------------------------------------------------------------
# PSRAM and SRAM: asynchronous parts, driven and sampled by fixed-length state
# machines (rtl/pocket/g42_psram.sv, g42_sram.sv) with 9 ns or more of margin
# per step, their registers in the I/O cells (the .qsf's fast I/O
# registers). Not timed as clocked interfaces.
# ---------------------------------------------------------------------------
set_false_path -to   [get_ports {cram0_* sram_*}]
set_false_path -from [get_ports {cram0_dq[*] sram_dq[*]}]

# ---------------------------------------------------------------------------
# Multicycle paths, as the MiSTer core's Arcade-Atari-G42.sdc. Claim one only
# where the enable rate is guaranteed.
# ---------------------------------------------------------------------------
# 68000: its enables are 2 clk_sys apart at 14.318 MHz.
set_multicycle_path -from [get_registers {*u_board|u_cpu|*}] -to [get_registers {*u_board|u_cpu|*}] -setup -end 2
set_multicycle_path -from [get_registers {*u_board|u_cpu|*}] -to [get_registers {*u_board|u_cpu|*}] -hold  -end 1

# JSA III 6502: g42_jsa3 keeps any two enables at least 8 clk_sys apart
# (CE_GAP). Change the two together.
set_multicycle_path -from [get_registers {*u_jsa3|u_cpu|*}] -to [get_registers {*u_jsa3|u_cpu|*}] -setup -end 8
set_multicycle_path -from [get_registers {*u_jsa3|u_cpu|*}] -to [get_registers {*u_jsa3|u_cpu|*}] -hold  -end 7

# YM2151 (jt51): the two inputs of its pitch modulation, the channel registers
# (jt51_reg_ch: kc, kf, pms) and the LFO's output (jt51_lfo pm), to its phase
# generator (jt51_pg keycode_II): 13 logic levels, 18.3 ns at slow 0 C. Build 5
# (Guardians) failed from jt51_reg_ch by 1.1 ns; with that one given two
# clocks, Build 6 failed from jt51_lfo pm by 0.2 ns (Guardians) and 1.4 ns
# (Danger Express), the only failing clk_sys paths in both. Every end loads
# only on jt51's cen_p1: jt51_reg_ch's outputs in its one "if (cen)" block,
# jt51_lfo's pm in its "else if (cen)" block, every jt51_pg register in
# "if (cen)" (its sep32 probes are simulation only); jt51 gives all three
# cen_p1, which g42_jsa3 makes from ce_ym (g42_ce: one clock in 16) and every
# other ce_ym: one clock in 32.
set_multicycle_path -from [get_registers {*|jt51_reg_ch:u_csr_ch|*}] -to [get_registers {*|jt51:u_ym|jt51_pg:u_pg|*}] -setup -end 2
set_multicycle_path -from [get_registers {*|jt51_reg_ch:u_csr_ch|*}] -to [get_registers {*|jt51:u_ym|jt51_pg:u_pg|*}] -hold  -end 1
set_multicycle_path -from [get_registers {*|jt51:u_ym|jt51_lfo:u_lfo|pm[*]}] -to [get_registers {*|jt51:u_ym|jt51_pg:u_pg|*}] -setup -end 2
set_multicycle_path -from [get_registers {*|jt51:u_ym|jt51_lfo:u_lfo|pm[*]}] -to [get_registers {*|jt51:u_ym|jt51_pg:u_pg|*}] -hold  -end 1

# ---------------------------------------------------------------------------
# After a fit, check the SDRAM paths in full (timing_paths.tcl lists them in
# output_files/<revision>.paths.txt), or in the Timing Analyzer console:
#   report_timing -hold -npaths 50 -detail full_path -to   [get_ports {dram_dq[*]}]
#   report_timing -hold -npaths 50 -detail full_path -from [get_ports {dram_dq[*]}]
# ---------------------------------------------------------------------------
