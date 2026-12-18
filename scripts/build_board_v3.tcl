set root [file normalize [file join [file dirname [info script]] ..]]
set dest [file join $root board_release 20261121_v3 style3]
if {$argc > 0} {set dest [file normalize [lindex $argv 0]]}
file mkdir $dest
set bitfile [file join $dest acx720_v3_ecc_style3.bit]
if {[file exists $bitfile]} {error "Refusing to overwrite an existing release bitstream"}
set_param general.maxThreads 2
create_project -in_memory -part xc7a35tfgg484-2
set_property include_dirs [list [file join $root rtl]] [get_filesets sources_1]
read_verilog [glob [file join $root rtl *.v]]
read_xdc [file join $root constraints acx720_v3_35t.xdc]
synth_design -top acx720_v3_ecc_top -part xc7a35tfgg484-2 -no_lc
opt_design
write_checkpoint -force [file join $dest pre_buffer.dcp]
source [file join $root scripts v3_carry_input_buffers.tcl]
set buffers [v3_buffer_carry_s $dest]
set_property LUTNM DISABLED [get_cells -hierarchical -filter {REF_NAME =~ LUT*}]
place_design
phys_opt_design
route_design
report_utilization -file [file join $dest utilization_routed.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -file [file join $dest timing_routed.rpt]
report_route_status -file [file join $dest route_status.rpt]
report_io -file [file join $dest io.rpt]
report_drc -name V3ReleaseDRC -file [file join $dest drc.rpt]
set violations [get_drc_violations -quiet -name V3ReleaseDRC]
set stream [open [file join $dest drc.rpt] r];set drc [read $stream];close $stream
if {![regexp {Checks found:\s*(\d+)} $drc -> count]} {
    if {[string match {*No DRC violations were found*} $drc]} {set count 0} else {error "Unrecognized DRC report"}
}
if {$count != [llength $violations]} {error "DRC report count mismatch"}
foreach violation $violations {
    set check [get_property NAME $violation]
    set severity [get_property SEVERITY $violation]
    puts "V3_DRC name=$check severity=$severity"
    if {![string match "CFGBVS-1*" $check] || $severity ni {Warning WARNING}} {
        error "Unexpected DRC violation: $check ($severity)"
    }
}
set setup [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]
set hold [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]
if {$setup eq "" || $hold eq "" || $setup<0 || $hold<0} {error "Timing failed: setup=$setup hold=$hold"}
set stream [open [file join $dest route_status.rpt] r];set route [read $stream];close $stream
if {![regexp {nets with routing errors[^:]*:\s*0\s*:} $route]} {error "Routing errors not verified zero"}
write_checkpoint -force [file join $dest acx720_v3_ecc_style3_routed.dcp]
write_bitstream $bitfile
set stream [open [file join $dest release_status.txt] w]
foreach line [list status=BITSTREAM_GENERATED board=ACX720_V3 part=xc7a35tfgg484-2 \
    PROGRESS_STYLE=3 clock_hz=50000000 baud=115200 setup_slack_ns=$setup hold_slack_ns=$hold \
    drc_violations=[llength $violations] allowed_drc=CFGBVS-1_only carry_identity_buffers=$buffers \
    configuration_voltage_metadata=not_verified sram_jtag_only=1 flash_programmed=0 \
    vivado=[version -short] bitstream=$bitfile] {puts $stream $line}
close $stream
close_project
puts "V3_BOARD_RELEASE_READY $bitfile"
