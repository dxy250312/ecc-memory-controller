`timescale 1ns/1ps
// Both policies share the exact same workload generator and monitors.
module tb_scrub_benchmark_checkpoint;
    tb_scrub_benchmark #(.POLICY(2),.LOADS(8),.CASES(19),.PREFIX("checkpoint_")) experiment();
endmodule
