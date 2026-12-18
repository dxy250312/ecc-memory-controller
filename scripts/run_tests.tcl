set root [file normalize [file join [file dirname [info script]] ..]]
file mkdir [file join $root evidence]
open_project [file join $root vivado_project ecc_memory.xpr]
set simdir [file join $root vivado_project ecc_memory.sim sim_1 behav xsim]
foreach {top summary} {tb_ecc_codec codec_summary.txt tb_ecc_mem_ctrl controller_summary.txt} {
    foreach f [list [file join $simdir $summary] [file join $root evidence $summary]] {
        if {[file exists $f]} {file delete $f}
    }
    set_property top $top [get_filesets sim_1]
    set_property xsim.simulate.runtime 0ns [get_filesets sim_1]
    launch_simulation
    log_wave -r /$top/*
    if {$top eq "tb_ecc_mem_ctrl"} {
        open_vcd [file join $root evidence controller_excerpt.vcd]
        log_vcd [get_objects -r /$top/*]
        run 30000 ns
        close_vcd
    }
    run all
    close_sim
    if {![file exists [file join $simdir $summary]]} {error "FAILED: $top did not produce summary"}
    foreach f [list $summary ${top}_behav.wdb] {
        if {[file exists [file join $simdir $f]]} {file copy -force [file join $simdir $f] [file join $root evidence $f]}
    }
    file copy -force [file join $simdir simulate.log] [file join $root evidence ${top}.log]
    if {$top eq "tb_ecc_mem_ctrl"} {
        foreach f {controller_trace.csv arbitration.csv} {file copy -force [file join $simdir $f] [file join $root evidence $f]}
    }
}
set_property top tb_ecc_mem_ctrl [get_filesets sim_1]
set_property xsim.simulate.runtime all [get_filesets sim_1]
close_project
