# Compare the original uniform feedback and selected grouped-deadline design.
# UART, statistics, target part, constraints, and implementation settings match.
set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root evidence v3 implementation]
file mkdir $out
set_param general.maxThreads 2
foreach {name style} {linear 0 grouped 3} {
    set dest [file join $out $name]
    file mkdir $dest
    create_project -in_memory -part xc7a35tfgg484-2
    set_property include_dirs [list [file join $root rtl]] [get_filesets sources_1]
    read_verilog [glob [file join $root rtl *.v]]
    read_xdc [file join $root constraints acx720_v2.xdc]
    synth_design -top acx720_ecc_top -part xc7a35tfgg484-2 -no_lc -generic [list ENABLE_PROGRESS=1 PROGRESS_STYLE=$style]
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
    foreach item [list part=xc7a35tfgg484-2 top=acx720_ecc_top ENABLE_PROGRESS=1 PROGRESS_STYLE=$style clock_period_ns=20.000 synthesis_option=-no_lc constraints=constraints/acx720_v2.xdc flow=synth_design,opt_design,place_design,phys_opt_design,route_design vivado=[version -short]] {puts $record $item}
    close $record
    if {$style==3} {write_checkpoint -force [file join $dest acx720_ecc_grouped_routed.dcp]}
    close_project
}
puts "V3_PAIRED_IMPLEMENTATION_COMPLETE"
