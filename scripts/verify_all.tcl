set scriptdir [file dirname [file normalize [info script]]]
source [file join $scriptdir run_tests.tcl]
source [file join $scriptdir run_uart_test.tcl]
