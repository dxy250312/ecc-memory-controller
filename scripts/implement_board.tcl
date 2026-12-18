set root [file normalize [file join [file dirname [info script]] ..]]
file mkdir [file join $root evidence]
create_project -in_memory -part xc7a35tfgg484-2
set_property include_dirs [list [file join $root rtl]] [get_filesets sources_1]
read_verilog [glob [file join $root rtl *.v]]
read_xdc [file join $root constraints acx720_v2.xdc]
synth_design -top acx720_ecc_top -part xc7a35tfgg484-2
report_utilization -file [file join $root evidence board_utilization_synth.rpt]
opt_design
place_design
phys_opt_design
route_design
report_utilization -file [file join $root evidence board_utilization_routed.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -file [file join $root evidence board_timing_routed.rpt]
report_route_status -file [file join $root evidence board_route_status.rpt]
report_drc -file [file join $root evidence board_drc.rpt]
write_checkpoint -force [file join $root evidence acx720_ecc_routed.dcp]
# Do not guess configuration bank voltage; no bitstream until actual revision is checked.
close_project
