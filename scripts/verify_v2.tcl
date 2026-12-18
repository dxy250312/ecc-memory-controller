set v2_scripts [file dirname [file normalize [info script]]]
source [file join $v2_scripts verify_all.tcl]
source [file join $v2_scripts run_feedback_tests.tcl]
source [file join $v2_scripts run_benchmark.tcl]
