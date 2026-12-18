`timescale 1ns/1ps
// Both policies share the exact same workload generator and monitors.
module tb_scrub_benchmark_reference;
    tb_scrub_benchmark #(.POLICY(0),.LOADS(8),.CASES(19),.PREFIX("reference_")) experiment();
endmodule
