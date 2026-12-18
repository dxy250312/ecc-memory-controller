`timescale 1ns/1ps
// Both policies share the exact same workload generator and monitors.
module tb_scrub_benchmark_guarded;
    tb_scrub_benchmark #(.POLICY(3),.LOADS(8),.CASES(19),.PREFIX("guarded_")) experiment();
endmodule
