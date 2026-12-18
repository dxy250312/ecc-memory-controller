set root [file normalize [file join [file dirname [info script]] ..]]
file mkdir [file join $root evidence]
create_project -in_memory -part xc7a35tfgg484-2
set_property include_dirs [list [file join $root rtl]] [get_filesets sources_1]
read_verilog [glob [file join $root rtl *.v]]
synth_design -top ecc_mem_ctrl -part xc7a35tfgg484-2 -mode out_of_context
create_clock -name clk -period 20.000 [get_ports clk]
set_false_path -from [get_ports rst_n]
set data_inputs [get_ports -filter {DIRECTION == IN && NAME != clk && NAME != rst_n}]
set_input_delay -clock clk 2.000 $data_inputs
set_output_delay -clock clk 2.000 [all_outputs]
report_utilization -file [file join $root evidence core_utilization.rpt]
report_timing_summary -file [file join $root evidence core_timing_synth.rpt]
write_checkpoint -force [file join $root evidence ecc_core_synth.dcp]
close_project
