set root [file normalize [file join [file dirname [info script]] ..]]
create_project ecc_memory [file join $root vivado_project] -part xc7a35tfgg484-2 -force
set_property target_language Verilog [current_project]
add_files [glob [file join $root rtl *.v]]
set_property include_dirs [list [file join $root rtl]] [get_filesets sources_1]
set_property top acx720_ecc_top [get_filesets sources_1]
add_files -fileset constrs_1 [file join $root constraints acx720_v2.xdc]
add_files -fileset sim_1 [glob [file join $root sim *.sv]]
set_property include_dirs [list [file join $root rtl]] [get_filesets sim_1]
set_property top tb_ecc_mem_ctrl [get_filesets sim_1]
set_property xsim.simulate.runtime all [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
close_project
