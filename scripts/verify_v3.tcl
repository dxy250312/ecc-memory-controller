set task_scripts [file dirname [info script]]
source [file join $task_scripts verify_all.tcl]
source [file join $task_scripts run_feedback_tests.tcl]
source [file join $task_scripts run_guarded_tests.tcl]
source [file join $task_scripts run_reference_benchmark.tcl]
source [file join $task_scripts run_guarded_benchmark.tcl]
puts "V3_ALL_TESTS_PASS"
