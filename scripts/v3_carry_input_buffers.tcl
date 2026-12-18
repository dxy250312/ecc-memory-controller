# Identity LUTs on direct CARRY4 S inputs. The initial release placement showed
# PDRC pair-equation warnings on otherwise empty LUT slots adjacent to carries.
# Each inserted LUT1 has INIT=2'h2 (O=I0), preserving the combinational function.
# Existing LUT-driven S inputs are retained. No timing or DRC check is waived.
proc v3_buffer_carry_s {destination} {
    set stream [open [file join $destination carry_input_buffers.txt] w]
    set count 0
    foreach carry [get_cells -hierarchical -filter {REF_NAME == CARRY4}] {
        for {set index 0} {$index < 4} {incr index} {
            set pin [get_pins [format {%s/S[%d]} $carry $index]]
            set net [get_nets -of_objects $pin]
            if {[llength $net] != 1} {error "Missing carry S net: $pin"}
            set segment [get_nets -segments -of_objects $pin]
            set drivers [get_pins -quiet -of_objects $segment -filter {DIRECTION == OUT}]
            set driven_by_lut 0
            foreach cell [get_cells -quiet -of_objects $drivers] {
                if {[string match LUT* [get_property REF_NAME $cell]]} {set driven_by_lut 1}
            }
            if {$driven_by_lut} continue
            # Place the new primitive inside the carry's logical hierarchy.
            # Netlist edits across hierarchy otherwise only issue a warning and
            # leave pins disconnected, so verify both connections explicitly.
            set parent [join [lrange [split $carry /] 0 end-1] /]
            # Rebuilt synthesis names can contain slashes without a matching
            # hierarchy cell. Walk up to a real non-primitive parent.
            while {$parent ne ""} {
                set parent_cell [get_cells -quiet $parent]
                if {[llength $parent_cell] == 1 && ![get_property IS_PRIMITIVE $parent_cell]} {break}
                set parent [join [lrange [split $parent /] 0 end-1] /]
            }
            set name board_carry_s_identity_$count
            if {$parent ne ""} {set name ${parent}/$name}
            create_cell -reference LUT1 $name
            set_property INIT {2'h2} [get_cells $name]
            set_property DONT_TOUCH true [get_cells $name]
            disconnect_net -net $net -objects $pin
            connect_net -net $net -objects [get_pins $name/I0]
            create_net ${name}_out
            connect_net -net [get_nets ${name}_out] -objects [list [get_pins $name/O] $pin]
            if {[llength [get_nets -of_objects [get_pins $name/I0]]]!=1 ||
                [llength [get_nets -of_objects $pin]]!=1} {error "Identity buffer connection failed: $name"}
            set_property DONT_TOUCH true [get_nets ${name}_out]
            puts $stream "$carry S$index old_net=$net buffer=$name INIT=2'h2"
            incr count
        }
    }
    close $stream
    puts "BOARD_CARRY_IDENTITY_BUFFERS count=$count"
    return $count
}
