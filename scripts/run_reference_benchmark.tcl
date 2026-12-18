set root [file normalize [file join [file dirname [info script]] ..]]
file mkdir [file join $root evidence]
open_project [file join $root vivado_project ecc_memory.xpr]
set tb [file join $root sim tb_scrub_benchmark_reference.sv]
if {[llength [get_files -quiet $tb]]==0} {add_files -fileset sim_1 -norecurse $tb}
set_property file_type SystemVerilog [get_files $tb]
set simdir [file join $root vivado_project ecc_memory.sim sim_1 behav xsim]
set outputs {reference_scrub_benchmark.csv reference_scrub_latency_histogram.csv reference_scrub_rounds.csv reference_scrub_input_trace.csv reference_scrub_fault_accumulation.csv reference_scrub_benchmark_summary.txt}
foreach f $outputs {
    foreach directory [list $simdir [file join $root evidence]] {
        set target [file join $directory $f]
        if {[file exists $target]} {file delete $target}
    }
}
set_property top tb_scrub_benchmark_reference [get_filesets sim_1]
set_property xsim.simulate.runtime 0ns [get_filesets sim_1]
launch_simulation
# Long quantitative runs intentionally avoid recording every BRAM word to WDB.
run all
close_sim
set summary [file join $simdir reference_scrub_benchmark_summary.txt]
if {![file exists $summary]} {error "FAILED: comparative benchmark did not finish"}
set stream [open $summary r]
set result [read $stream]
close $stream
if {![string match "PASS*" $result]} {error "FAILED: comparative benchmark summary $result"}
foreach f $outputs {file copy -force [file join $simdir $f] [file join $root evidence $f]}
file copy -force [file join $simdir simulate.log] [file join $root evidence tb_scrub_benchmark_reference.log]
set_property top tb_ecc_mem_ctrl [get_filesets sim_1]
set_property xsim.simulate.runtime all [get_filesets sim_1]
close_project
puts "COMPARATIVE_BENCHMARK_PASS"
