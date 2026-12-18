# Standalone board release. Does not modify the simulation project or old evidence.
# vivado -mode batch -source scripts/build_board_bitstream.tcl -tclargs 3
set root [file normalize [file join [file dirname [info script]] ..]]
set style 3
if {$argc > 0} {set style [lindex $argv 0]}
if {$style ni {0 3}} {error "Use PROGRESS_STYLE 0 or 3"}
set dest [file join $root board_release 20261121 style$style]
file mkdir $dest
set bitfile [file join $dest acx720_ecc_style${style}.bit]
if {[file exists $bitfile]} {error "Existing release bitstream found. Archive or choose a fresh build directory before rerunning."}
set_param general.maxThreads 2
create_project -in_memory -part xc7a35tfgg484-2
set_property include_dirs [list [file join $root rtl]] [get_filesets sources_1]
read_verilog [glob [file join $root rtl *.v]]
read_xdc [file join $root constraints acx720_v2.xdc]
read_xdc [file join $root constraints acx720_config_voltage.xdc]
synth_design -top acx720_ecc_top -part xc7a35tfgg484-2 -no_lc -generic [list ENABLE_PROGRESS=1 PROGRESS_STYLE=$style]
report_utilization -file [file join $dest utilization_synth.rpt]
opt_design
write_checkpoint -force [file join $dest acx720_pre_buffer.dcp]
source [file join $root scripts board_carry_input_buffers.tcl]
set carry_buffer_count [board_buffer_carry_s $dest]
# -no_lc stops synthesis combining, but the placer can still combine LUTs.
# Prevent such packing in this conservative board-release build (UG912 LUTNM).
# No RTL changes and no DRC severity changes or waivers are used.
set lut_cells [get_cells -hierarchical -filter {REF_NAME =~ LUT*}]
if {[llength $lut_cells]==0} {error "No LUT primitives found"}
set_property LUTNM DISABLED $lut_cells
puts "BOARD_RELEASE_NO_LUT_COMBINING cells=[llength $lut_cells]"
place_design
phys_opt_design
route_design
report_utilization -file [file join $dest utilization_routed.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -file [file join $dest timing_routed.rpt]
report_route_status -file [file join $dest route_status.rpt]
report_io -file [file join $dest io.rpt]
report_drc -name BoardReleaseDRC -file [file join $dest drc.rpt]
set violations [get_drc_violations -name BoardReleaseDRC -quiet]
set fd [open [file join $dest drc.rpt] r];set drc_text [read $fd];close $fd
if {![regexp {Checks found:\s*(\d+)} $drc_text -> drc_count]} {
    if {[string match {*No DRC violations were found*} $drc_text]} {set drc_count 0} else {error "Unable to verify DRC report count"}
}
if {$drc_count != [llength $violations]} {error "DRC object count and report count disagree"}
if {[llength $violations]!=0} {error "DRC is not clean; refusing bitstream: $violations"}
set setup_path [get_timing_paths -delay_type max -max_paths 1]
set hold_path [get_timing_paths -delay_type min -max_paths 1]
if {[llength $setup_path]!=1 || [llength $hold_path]!=1} {error "Missing setup/hold timing result"}
set setup_slack [get_property SLACK $setup_path]
set hold_slack [get_property SLACK $hold_path]
if {$setup_slack < 0 || $hold_slack < 0} {error "Timing failed: setup=$setup_slack hold=$hold_slack"}
set fd [open [file join $dest route_status.rpt] r];set route_text [read $fd];close $fd
if {![regexp {nets with routing errors[^:]*:\s*0\s*:} $route_text]} {error "Routing error count not verified as zero"}
write_checkpoint -force [file join $dest acx720_ecc_style${style}_routed.dcp]
write_bitstream $bitfile
set fd [open [file join $dest release_status.txt] w]
foreach line [list status=BITSTREAM_GENERATED board=ACX720_original_or_V2 part=xc7a35tfgg484-2 \
    PROGRESS_STYLE=$style CFGBVS=[get_property CFGBVS [current_design]] \
    CONFIG_VOLTAGE=[get_property CONFIG_VOLTAGE [current_design]] clock_period_ns=20.000 \
    setup_slack_ns=$setup_slack hold_slack_ns=$hold_slack drc_violations=0 \
    lut_combining=disabled carry_identity_buffers=$carry_buffer_count hardware_programmed=0 flash_programmed=0 vivado=[version -short] bitstream=$bitfile] {puts $fd $line}
close $fd
close_project
puts "BOARD_RELEASE_READY $bitfile"
