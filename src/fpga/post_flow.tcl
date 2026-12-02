# --------------------------------------------------------------------------
#
# post_flow.tcl - Quartus post-flow script of the Pocket project (AtariG42)
#
# After a compilation that reached the timing analysis, runs timing_paths.tcl
# with quartus_sta: writes output_files/<revision>.paths.txt (the worst setup
# paths, see that file), for any of the four revisions: RoadRiot4WD,
# GuardiansOfTheHood, DangerExpress (one bitstream per game) and AtariG42 (Guardians and Danger
# Express). Takes a minute or two. A problem is a warning in the
# Messages window; it never fails the build.
#
# Hooked up in the four revisions' .qsf:
#   set_global_assignment -name POST_FLOW_SCRIPT_FILE "quartus_sh:post_flow.tcl"
# By hand, without recompiling: quartus_sta -t timing_paths.tcl
# Adapted from the T-Unit Pocket port's post_flow.tcl.
#
# --------------------------------------------------------------------------

set post_revisions {RoadRiot4WD GuardiansOfTheHood DangerExpress AtariG42}
set post_dir      [file dirname [file normalize [info script]]]

proc post_msg {type text} {
	if {[catch {post_message -type $type "post_flow.tcl: $text"}]} {
		puts "post_flow.tcl: $text"
	}
}

proc post_sta_exe {} {
	global quartus
	if {[info exists quartus(binpath)]} {
		foreach name {quartus_sta.exe quartus_sta} {
			set path [file join $quartus(binpath) $name]
			if {[file isfile $path]} {
				return $path
			}
		}
	}
	return "quartus_sta"
}

proc post_timing_paths {revision} {
	global post_dir
	set script  [file join $post_dir timing_paths.tcl]
	set summary [file join output_files "$revision.sta.summary"]
	set map     [file join output_files "$revision.map.rpt"]
	set paths   [file join output_files "$revision.paths.txt"]

	if {![file exists $script]} {
		post_msg warning "no $script; timing paths not listed"
		return
	}
	if {![file exists $summary]} {
		post_msg warning "no $summary; the compilation did not reach the timing analysis, timing paths not listed"
		return
	}
	if {[file exists $map] && [file mtime $summary] < [file mtime $map]} {
		post_msg warning "$summary is older than this run's synthesis report; timing paths not listed"
		return
	}
	set started [clock seconds]
	post_msg info "listing the worst timing paths (takes a minute or two)"
	set failed [catch {exec [post_sta_exe] -t $script $revision 2>@1} output]
	if {![file exists $paths] || [file mtime $paths] < $started} {
		set lines [split [string trim $output] "\n"]
		set tail  [join [lrange $lines end-4 end] " | "]
		post_msg warning "timing_paths.tcl wrote no new $paths: $tail"
		return
	}
	if {$failed} {
		post_msg warning "quartus_sta reported a problem after writing $paths"
	}
	post_msg info "wrote [file normalize $paths]"
}

cd $post_dir
set post_revision [lindex $quartus(args) 2]
if {[lsearch -exact $post_revisions $post_revision] >= 0} {
	if {[catch {post_timing_paths $post_revision} err]} {
		post_msg warning "could not list the timing paths: $err"
	}
}
