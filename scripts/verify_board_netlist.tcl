# Functional simulation of the routed board netlist at its actual 50MHz/115200
# divider. No SDF timing simulation; static timing is checked by the build flow.
set root [file normalize [file join [file dirname [info script]] ..]]
set release [file join $root board_release 20261121 style3]
set dest [file join $release netlist_verification]
file mkdir $dest
set summary [file join $dest uart_summary.txt]
if {[file exists $summary]} {error "Existing netlist verification summary found"}
open_checkpoint [file join $release acx720_ecc_style3_routed.dcp]
write_verilog -force -mode funcsim [file join $dest acx720_ecc_funcsim.v]
close_project
set fd [open [file join $root sim tb_acx720_uart.sv] r];set original [read $fd];close $fd
set edits [list \
    {module tb_acx720_uart;} {module tb_board_netlist;} \
    {localparam BIT_NS=160;} {localparam BIT_NS=8680;} \
    {acx720_ecc_top #(.CLK_HZ(800000),.BAUD(100000)) dut(.*);} {acx720_ecc_top dut(.*);} \
    {wait(dut.bist_done);} {repeat(20000)@(negedge clk);} \
    {initial begin #5000000;$fatal(1,"UART watchdog state=%0d received=%0d",dut.state,received);end} \
    {initial begin #500000000;$fatal(1,"Board netlist UART watchdog received=%0d",received);end}]
foreach {before after} $edits {
    if {[llength [split $original $before]]==0 || [string first $before $original]<0} {error "Testbench adaptation marker missing: $before"}
}
set adapted [string map $edits $original]
if {[string first {dut.} $adapted]>=0} {error "Unexpected hierarchical dependency in adapted testbench"}
set fd [open [file join $dest tb_board_netlist.sv] w];puts -nonewline $fd $adapted;close $fd
set sim_project [file join $root board_release .netlist_sim]
create_project board_netlist_check $sim_project -part xc7a35tfgg484-2 -force
add_files [file join $dest acx720_ecc_funcsim.v]
add_files -fileset sim_1 [file join $dest tb_board_netlist.sv]
set_property top tb_board_netlist [get_filesets sim_1]
set_property xsim.simulate.runtime 0ns [get_filesets sim_1]
set_property -dict [list xsim.elaborate.xelab.more_options {-L unisims_ver -L unimacro_ver -L secureip}] [get_filesets sim_1]
update_compile_order -fileset sim_1
launch_simulation
run all
close_sim
set output [file join $sim_project board_netlist_check.sim sim_1 behav xsim uart_summary.txt]
if {![file exists $output]} {error "Routed functional simulation produced no new summary"}
set fd [open $output r];set result [string trim [read $fd]];close $fd
if {![string match {PASS uart_packets=42 *} $result]} {error "Board netlist verification failed: $result"}
file copy -force $output $summary
close_project
puts "BOARD_ROUTED_FUNCTIONAL_PASS $result"
