set root [file normalize [file join [file dirname [info script]] ..]]
open_project [file join $root vivado_project ecc_memory.xpr]
add_files -fileset sim_1 [file join $root sim tb_scrub_feedback_checkpoint.sv]
set simdir [file join $root vivado_project ecc_memory.sim sim_1 behav xsim]
file mkdir [file join $root evidence]
foreach name {checkpoint_feedback_summary.txt checkpoint_feedback_cases.txt} {
    foreach base [list $simdir [file join $root evidence]] {
        set target [file join $base $name]
        if {[file exists $target]} {file delete $target}
    }
}
set_property top tb_scrub_feedback_checkpoint [get_filesets sim_1]
set_property xsim.simulate.runtime 0ns [get_filesets sim_1]
update_compile_order -fileset sim_1
launch_simulation
log_wave -r /tb_scrub_feedback_checkpoint/*
run all
close_sim
if {![file exists [file join $simdir checkpoint_feedback_summary.txt]]} {error "Directed progress-feedback test failed"}
foreach name {checkpoint_feedback_summary.txt checkpoint_feedback_cases.txt tb_scrub_feedback_checkpoint_behav.wdb} {
    file copy -force [file join $simdir $name] [file join $root evidence $name]
}
file copy -force [file join $simdir simulate.log] [file join $root evidence tb_scrub_feedback_checkpoint.log]
set_property top tb_ecc_mem_ctrl [get_filesets sim_1]
set_property xsim.simulate.runtime all [get_filesets sim_1]
close_project
