# --------------------------------------------------------------------------
#
# timing_paths.tcl - list the worst setup paths of the last compilation
#
# Run after every compilation by post_flow.tcl (POST_FLOW_SCRIPT_FILE in
# the four revisions' .qsf). By hand, from this folder (src/fpga) and without recompiling:
#   quartus_sta -t timing_paths.tcl                      (revision RoadRiot4WD)
#   quartus_sta -t timing_paths.tcl GuardiansOfTheHood   (or DangerExpress, AtariG42)
# (quartus_sta is in the Quartus bin64 folder, e.g.
#  C:\intelFPGA_lite\18.1\quartus\bin64\quartus_sta.exe)
#
# Writes output_files/<revision>.paths.txt. The Pocket project analyses four
# corners (multicorner analysis is on) and the slow 0C one is often the worst,
# so for each slow corner the file has: the 100 worst setup paths of every
# clock in summary, then up to 600 of the core clock (clk_sys) in summary (if
# the list ends in positive slack, every failing path is in it), then the worst
# path to each clk_sys endpoint (one per endpoint, up to 1000: one bad block
# cannot fill the list), then the 10 worst
# core-clock paths in full. Then, for all four corners, the SDRAM pins' worst
# setup and hold paths in full (v0.1.5).
# Adapted from the T-Unit Pocket port's timing_paths.tcl.
#
# --------------------------------------------------------------------------

set project  "AtariG42"
set revision "RoadRiot4WD"
if {[info exists quartus(args)] && [llength $quartus(args)] >= 1} {
	set revision [lindex $quartus(args) 0]
}
set out_file "output_files/$revision.paths.txt"
set core_clk {ic|mp1|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}

project_open $project -revision $revision
create_timing_netlist
read_sdc
update_timing_netlist

file delete -force $out_file

proc heading {text} {
	global out_file
	set fh [open $out_file a]
	puts $fh "\n===== $text ====="
	close $fh
}

foreach_in_collection oc [get_available_operating_conditions] {
	set oc_name $oc
	catch {set oc_name [get_operating_conditions_info -display_name $oc]}
	if {![string match -nocase "*slow*" $oc_name]} {
		continue
	}
	set_operating_conditions $oc
	update_timing_netlist

	heading "$oc_name: 100 worst setup paths of every clock"
	foreach_in_collection clk [all_clocks] {
		set name [get_clock_info -name $clk]
		report_timing -setup -to_clock $name -npaths 100 -detail summary -file $out_file -append
	}
	heading "$oc_name: core clock (clk_sys), up to 600 worst setup paths"
	report_timing -setup -to_clock $core_clk -npaths 600 -detail summary -file $out_file -append
	heading "$oc_name: core clock (clk_sys), the worst path to each endpoint (up to 1000 endpoints)"
	report_timing -setup -to_clock $core_clk -npaths 1000 -nworst 1 -detail summary -file $out_file -append
	heading "$oc_name: core clock (clk_sys), the 10 worst setup paths in full"
	report_timing -setup -to_clock $core_clk -npaths 10 -detail full_path -file $out_file -append
}

# SDRAM pins: setup and hold at every corner, in full (the read data's hold is the
# tight one, and it is tightest at the fast corners)
foreach_in_collection oc [get_available_operating_conditions] {
	set oc_name $oc
	catch {set oc_name [get_operating_conditions_info -display_name $oc]}
	set_operating_conditions $oc
	update_timing_netlist
	foreach chk {setup hold} {
		heading "$oc_name: SDRAM read data (from dram_dq), the 3 worst $chk paths in full"
		report_timing -$chk -from [get_ports {dram_dq[*]}] -npaths 3 -detail full_path -file $out_file -append
		heading "$oc_name: SDRAM outputs (to dram_*), the 3 worst $chk paths in full"
		report_timing -$chk -to [get_ports {dram_a[*] dram_ba[*] dram_dqm[*] dram_ras_n dram_cas_n dram_we_n dram_dq[*]}] \
			-npaths 3 -detail full_path -file $out_file -append
	}
}

delete_timing_netlist
project_close
puts "timing_paths.tcl: wrote $out_file"
