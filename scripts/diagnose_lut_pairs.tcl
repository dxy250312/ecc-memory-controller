# Read-only inspection of an already routed checkpoint. Run only after the
# implementation process has finished to avoid competing for workstation RAM.
# Example:
# vivado -mode batch -source scripts/diagnose_lut_pairs.tcl -tclargs \
#   <routed.dcp> <matching_drc.rpt> <new_output_directory>
# This script does not set design properties or run synthesis/place/route.
if {$argc != 3} {error "Expected: routed_checkpoint matching_drc_report output_directory"}
set checkpoint [file normalize [lindex $argv 0]]
set drc_file [file normalize [lindex $argv 1]]
set out [file normalize [lindex $argv 2]]
if {![file exists $checkpoint] || ![file exists $drc_file]} {error "Checkpoint/report missing"}
file mkdir $out
set stream [open $drc_file r]
set drc_text [read $stream]
close $stream
set sites [lsort -unique [regexp -all -inline {SLICE_X[0-9]+Y[0-9]+} $drc_text]]
if {[llength $sites]==0} {error "No SLICE sites in the supplied DRC report"}
open_checkpoint $checkpoint
set f [open [file join $out lut_pair_details.txt] w]
puts $f "checkpoint=$checkpoint"
puts $f "drc_report=$drc_file"
puts $f "vivado=[version -short]"
puts $f "sites=$sites"
puts $f "Inspection only: raw INITs require input-pin mapping before equivalence comparison."

proc dump_properties {stream label object} {
    puts $stream "$label $object"
    foreach property [lsort [list_property $object]] {
        if {[catch {get_property $property $object} value]} {
            puts $stream "  $property=<unavailable>"
        } else {
            puts $stream "  $property=$value"
        }
    }
}
proc dump_net {stream net} {
    dump_properties $stream NET $net
    foreach driver [get_pins -quiet -of_objects $net -filter {DIRECTION == OUT}] {
        puts $stream "  DRIVER_PIN=$driver"
        foreach source_cell [get_cells -quiet -of_objects $driver] {
            puts $stream "  DRIVER_CELL=$source_cell REF_NAME=[get_property REF_NAME $source_cell]"
        }
    }
    foreach port [get_ports -quiet -of_objects $net] {puts $stream "  EXTERNAL_PORT=$port"}
}

foreach site_name $sites {
    puts $f "\nSITE $site_name"
    set site [get_sites -quiet $site_name]
    if {[llength $site]==0} {puts $f "NOT_FOUND";continue}
    dump_properties $f SITE_PROPERTIES $site
    foreach suffix {A6LUT A5LUT B6LUT B5LUT C6LUT C5LUT D6LUT D5LUT} {
        set bel [get_bels -quiet ${site_name}/${suffix}]
        if {[llength $bel]==0} {continue}
        puts $f "\nBEL $bel"
        foreach cell [get_cells -quiet -of_objects $bel] {
            # Includes REF_NAME, INIT, LOC/BEL, LUTNM, HLUTNM, SOFT_HLUTNM,
            # LOCK_PINS and placement flags when exposed by this Vivado build.
            dump_properties $f CELL $cell
            foreach pin [get_pins -quiet -of_objects $cell] {
                dump_properties $f LOGICAL_PIN $pin
                foreach net [get_nets -quiet -of_objects $pin] {dump_net $f $net}
            }
        }
        foreach physical_pin [get_bel_pins -quiet -of_objects $bel] {
            dump_properties $f BEL_PIN $physical_pin
            # Physical nodes expose the sixth input's connectivity even when
            # a logical LUT5 has no I5 pin. Absence alone is not a VCC proof.
            foreach node [get_nodes -quiet -of_objects $physical_pin] {
                dump_properties $f ROUTING_NODE $node
            }
        }
    }
    foreach pin [get_site_pins -quiet -of_objects $site] {
        dump_properties $f SITE_PIN $pin
        foreach node [get_nodes -quiet -of_objects $pin] {dump_properties $f SITE_ROUTING_NODE $node}
    }
}
close $f
close_design
puts "LUT_PAIR_INSPECTION_WRITTEN [file join $out lut_pair_details.txt]"
