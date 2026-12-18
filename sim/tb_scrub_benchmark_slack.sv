`timescale 1ns/1ps
// Both policies share the exact same workload generator and monitors.
module tb_scrub_benchmark_slack;
    tb_scrub_benchmark #(.POLICY(1),.LOADS(8),.CASES(19),.PREFIX("slack_")) experiment();
endmodule
