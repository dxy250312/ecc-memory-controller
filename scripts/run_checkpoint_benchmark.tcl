set root [file normalize [file join [file dirname [info script]] ..]]
file mkdir [file join $root evidence]
open_project [file join $root vivado_project ecc_memory.xpr]
set tb [file join $root sim tb_scrub_benchmark_checkpoint.sv]
if {[llength [get_files -quiet $tb]]==0} {add_files -fileset sim_1 -norecurse $tb}
set_property file_type SystemVerilog [get_files $tb]
set simdir [file join $root vivado_project ecc_memory.sim sim_1 behav xsim]
set outputs {checkpoint_scrub_benchmark.csv checkpoint_scrub_latency_histogram.csv checkpoint_scrub_rounds.csv checkpoint_scrub_input_trace.csv checkpoint_scrub_fault_accumulation.csv checkpoint_scrub_benchmark_summary.txt}
foreach f $outputs {
    foreach directory [list $simdir [file join $root evidence]] {
        set target [file join $directory $f]
        if {[file exists $target]} {file delete $target}
    }
}
set_property top tb_scrub_benchmark_checkpoint [get_filesets sim_1]
set_property xsim.simulate.runtime 0ns [get_filesets sim_1]
launch_simulation
# Long quantitative runs intentionally avoid recording every BRAM word to WDB.
run all
close_sim
set summary [file join $simdir checkpoint_scrub_benchmark_summary.txt]
if {![file exists $summary]} {error "FAILED: comparative benchmark did not finish"}
set stream [open $summary r]
set result [read $stream]
close $stream
if {![string match "PASS*" $result]} {error "FAILED: comparative benchmark summary $result"}
foreach f $outputs {file copy -force [file join $simdir $f] [file join $root evidence $f]}
file copy -force [file join $simdir simulate.log] [file join $root evidence tb_scrub_benchmark_checkpoint.log]
set_property top tb_ecc_mem_ctrl [get_filesets sim_1]
set_property xsim.simulate.runtime all [get_filesets sim_1]
close_project
puts "COMPARATIVE_BENCHMARK_PASS"
