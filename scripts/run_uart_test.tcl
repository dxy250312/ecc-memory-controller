set root [file normalize [file join [file dirname [info script]] ..]]
open_project [file join $root vivado_project ecc_memory.xpr]
add_files [glob [file join $root rtl *.v]]
add_files -fileset sim_1 [file join $root sim tb_acx720_uart.sv]
set simdir [file join $root vivado_project ecc_memory.sim sim_1 behav xsim]
foreach f [list [file join $simdir uart_summary.txt] [file join $root evidence uart_summary.txt]] {if {[file exists $f]} {file delete $f}}
set_property top tb_acx720_uart [get_filesets sim_1]
set_property xsim.simulate.runtime 0ns [get_filesets sim_1]
launch_simulation
log_wave -r /tb_acx720_uart/*
run all
close_sim
if {![file exists [file join $simdir uart_summary.txt]]} {error "UART test failed"}
foreach f {uart_summary.txt tb_acx720_uart_behav.wdb} {file copy -force [file join $simdir $f] [file join $root evidence $f]}
file copy -force [file join $simdir simulate.log] [file join $root evidence tb_acx720_uart.log]
set_property top tb_ecc_mem_ctrl [get_filesets sim_1]
set_property xsim.simulate.runtime all [get_filesets sim_1]
set_property top acx720_ecc_top [get_filesets sources_1]
add_files -fileset constrs_1 [file join $root constraints acx720_v2.xdc]
close_project
