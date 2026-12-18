# Paired implementation comparison; the only synthesis configuration difference
# is the compile-time progress-feedback feature flag. This uses the complete
# UART board top for both designs, so the I/O constraints and top-level workload
# interfaces are identical. No bitstream is generated.
set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root evidence legacy_feature_comparison]
file mkdir $out
set_param general.maxThreads 2
foreach {name enable} {baseline 0 progress 1} {
    set dest [file join $out $name]
    file mkdir $dest
    create_project -in_memory -part xc7a35tfgg484-2
    set_property include_dirs [list [file join $root rtl]] [get_filesets sources_1]
    read_verilog [glob [file join $root rtl *.v]]
    read_xdc [file join $root constraints acx720_v2.xdc]
    # Use the same no-combining setting for both variants. The default flow
    # raised paired-LUT equation DRC warnings; keep that attempt separately.
    synth_design -top acx720_ecc_top -part xc7a35tfgg484-2 -no_lc -generic [list ENABLE_PROGRESS=$enable PROGRESS_STYLE=0]
    report_utilization -file [file join $dest utilization_synth.rpt]
    opt_design
    place_design
    phys_opt_design
    route_design
    report_utilization -file [file join $dest utilization_routed.rpt]
    report_timing_summary -delay_type min_max -report_unconstrained -file [file join $dest timing_routed.rpt]
    report_route_status -file [file join $dest route_status.rpt]
    report_drc -file [file join $dest drc.rpt]
    set record [open [file join $dest configuration.txt] w]
    puts $record "part=xc7a35tfgg484-2"
    puts $record "top=acx720_ecc_top"
    puts $record "ENABLE_PROGRESS=$enable"
    puts $record "PROGRESS_STYLE=0"
    puts $record "clock_period_ns=20.000"
    puts $record "constraints=constraints/acx720_v2.xdc"
    puts $record "flow=synth_design,opt_design,place_design,phys_opt_design,route_design"
    puts $record "synthesis_option=-no_lc"
    puts $record "vivado=[version -short]"
    puts $record "clock_ports=[get_ports clk]"
    close $record
    if {$enable} {write_checkpoint -force [file join $dest acx720_ecc_progress_routed.dcp]}
    close_project
}
puts "PAIRED_IMPLEMENTATION_COMPLETE"
