`timescale 1ns/1ps
// Open-loop experiment: arrivals do not depend on ready, response, or policy.
// End-to-end latency includes the software-side FIFO waiting time. A fixed
// measurement window does not silently discard queued requests: right-censored
// requests and scan/revisit intervals are explicitly reported.
module tb_scrub_benchmark #(
    parameter integer POLICY=0, LOADS=4, CASES=16,
    parameter PREFIX=""
);
    localparam AW=8, DEPTH=256, WINDOW=65536;
    reg clk=0; always #10 clk=~clk;
    reg rst_n=0, req_valid=0, rsp_ready=1;
    wire req_ready, rsp_valid;
    reg [1:0] req_op=0;
    reg [AW-1:0] req_addr=0;
    reg [31:0] req_wdata=0;
    reg [3:0] req_wstrb=15;
    reg [38:0] req_fault_mask=0;
    wire [31:0] rsp_rdata;
    wire [38:0] rsp_raw;
    wire [2:0] rsp_status;
    reg scrub_enable=0;
    reg [1:0] scrub_mode=0;
    reg [15:0] scrub_interval=0, scrub_limit=16;
    reg [31:0] scrub_budget=4096;
    reg scrub_feedback_enable=1, scrub_guard_enable=1;
    reg bist_start=0;
    wire bist_ready, initialized, bist_busy, bist_done, bist_fail;
    wire [AW-1:0] bist_fail_addr,last_error_addr;
    wire [2:0] bist_fail_phase;
    wire [31:0] bist_operations,ce_count,ue_count,scrub_count,repair_count,host_count,max_scrub_wait;
    wire [3:0] debug_state;
    wire [31:0] debug_scrub_age;
    wire debug_scrub_pending,debug_scrub_complete,debug_progress_urgent;
    wire [AW-1:0] debug_scrub_addr;
    wire [31:0] scan_rounds,scan_last_cycles,scan_max_cycles,scan_deadline_misses,debug_scan_elapsed;
    wire [AW:0] debug_scan_words;
    ecc_mem_ctrl #(.AW(AW),.DEPTH(DEPTH),.PROGRESS_STYLE(POLICY)) dut(.*);

    // A separate raw-codeword observer classifies the injected faults. It uses
    // the same decoder RTL as the DUT, not an independent decoding algorithm.
    wire [31:0] fault_data;
    wire [38:0] fault_corrected;
    wire fault_ce,fault_ue;
    wire [5:0] fault_syndrome;
    ecc32_decode fault_observer(.code(dut.memory[255]),.data(fault_data),
        .corrected(fault_corrected),.ce(fault_ce),.ue(fault_ue),.syndrome(fault_syndrome));

    integer arrivals[0:WINDOW-1];
    integer accepted_at[0:WINDOW-1];
    integer latency_hist[0:WINDOW];
    integer last_visit[0:DEPTH-1];
    reg [31:0] reference_mem[0:DEPTH-1];
    integer fd,hist_fd,round_fd,input_fd,fault_fd,summary_fd;
    integer load_id,case_id,delta_id,phase_id,first_fault_cycle,t,a,b,generated,accepted,completed;
    integer in_flight,head,latency,wait_latency,service_latency;
    integer max_latency,max_wait,max_service,p99,cumulative;
    integer max_backlog,backlog,oldest_unfinished_age,unaccepted_age;
    integer revisit_max,first_visit_max,tail_max,unvisited,gap,paired_visits;
    integer observed_rounds,round_start,round_duration,round_max,round_misses;
    integer scan_incomplete_age,scan_lower_bound,revisit_lower_bound;
    integer urgent_cycles,scrub_completions,latency_samples;
    integer delta,first_repair_cycle,first_repaired,ce_second,ue_second;
    integer first_snapshot_collision,second_snapshot_collision;
    integer total_cases=0,total_fault_cases=0;
    longint total_latency,total_wait,total_service;
    reg [31:0] expected_response,sequence_fingerprint;
    reg [31:0] x;
    reg [1:0] generated_op;
    reg [3:0] generated_mask;
    reg [7:0] generated_addr;
    reg [31:0] generated_data;

    function automatic [31:0] random_step(input [31:0] value);
        reg [31:0] y;
        begin y=value^(value<<13);y=y^(y>>17);random_step=y^(y<<5);end
    endfunction
    function automatic bit has_arrival(input integer workload,input integer cycle);
        reg [31:0] arrival_v;
        begin
            arrival_v=random_step(32'h7654abcd^(cycle*32'h9e3779b9));
            case(workload)
                0: has_arrival=(cycle%32==0); // 1 / 32 cycles
                1: has_arrival=(cycle%4==0);  // baseline read capacity
                2: has_arrival=(cycle%2048<512 && cycle%2==0); // busy512,idle1536
                3: has_arrival=(cycle%4==0);  // 50% read,25% full,25% partial
                // Validation workloads are declared independently of results:
                // phase-shifted bursts, longer bursts, long busy/idle blocks,
                // and a deterministic irregular mixed read/write stream.
                4: has_arrival=((cycle+137)%4096<1024 && cycle%2==0);
                5: has_arrival=((cycle+509)%8192<2048 && cycle%3==0);
                6: has_arrival=(cycle%16384<8192 && cycle%4==0);
                7: has_arrival=(cycle%4096<1536) ? arrival_v[2:0]<3 : arrival_v[5:0]==0;
                default: has_arrival=0;
            endcase
        end
    endfunction
    // Index, workload, and fixed seed alone define every request.
    task automatic request_fields(input integer workload,input integer index,
            output reg [1:0] op,output reg [7:0] address,
            output reg [31:0] data,output reg [3:0] mask);
        reg [31:0] v;
        begin
            v=random_step(32'h51a7c0de^(index*32'h9e3779b9)^(workload*32'h10001));
            address=v[7:0];data=random_step(v);op=0;mask=15;
            if(workload==3 || workload==7) begin
                case(index%4)
                    1: begin op=1;mask=15;end
                    3: begin op=1;mask=4'b0001<<v[9:8];end
                    default: begin op=0;mask=15;end
                endcase
            end
        end
    endtask
    task configure(input integer variant);
        begin
            scrub_mode=0;scrub_limit=16;scrub_budget=4096;
            scrub_feedback_enable=1;scrub_guard_enable=1;
            case(variant)
                0: scrub_mode=0;
                1: scrub_mode=1;
                2: begin scrub_mode=2;scrub_limit=8;end
                3: begin scrub_mode=2;scrub_limit=12;end
                4: begin scrub_mode=2;scrub_limit=16;end
                5: begin scrub_mode=2;scrub_limit=24;end
                6: begin scrub_mode=2;scrub_limit=32;end
                7: begin scrub_mode=2;scrub_limit=48;end
                8: begin scrub_mode=2;scrub_limit=64;end
                9: begin scrub_mode=2;scrub_limit=96;end
                10: begin scrub_mode=2;scrub_limit=128;end
                11: begin scrub_mode=3;scrub_budget=4096;scrub_limit=128;end
                12: begin scrub_mode=3;scrub_budget=8192;scrub_limit=128;end
                13: begin scrub_mode=3;scrub_budget=4096;scrub_limit=128;scrub_feedback_enable=0;end
                14: begin scrub_mode=3;scrub_budget=4096;scrub_limit=128;scrub_guard_enable=0;end
                15: begin scrub_mode=3;scrub_budget=4096;scrub_limit=128;
                          scrub_feedback_enable=0;scrub_guard_enable=0;end
                16: begin scrub_mode=2;scrub_limit=13;end
                17: begin scrub_mode=2;scrub_limit=14;end
                18: begin scrub_mode=2;scrub_limit=15;end
                default: $fatal(1,"Unknown benchmark variant");
            endcase
        end
    endtask
    task reset_core;
        begin
            @(negedge clk);rst_n=0;req_valid=0;scrub_enable=0;rsp_ready=1;
            repeat(3) @(negedge clk);
            rst_n=1;
            while(!initialized) @(negedge clk);
            // Budget is latched while disabled. This edge precedes measurement.
            @(negedge clk);
            for(integer index=0;index<DEPTH;index=index+1) reference_mem[index]=0;
        end
    endtask
    task run_workload;
        begin
            configure(case_id);reset_core();
            generated=0;accepted=0;completed=0;in_flight=-1;
            total_latency=0;total_wait=0;total_service=0;
            max_latency=0;max_wait=0;max_service=0;max_backlog=0;
            revisit_max=0;first_visit_max=0;observed_rounds=0;paired_visits=0;
            round_start=0;round_max=0;round_misses=0;
            urgent_cycles=0;scrub_completions=0;
            sequence_fingerprint=0;
            for(a=0;a<=WINDOW;a=a+1) latency_hist[a]=0;
            for(a=0;a<DEPTH;a=a+1) last_visit[a]=-1;
            // t is the cycle of a rising-edge observation. Arrivals are released
            // on the preceding falling edge, including t=0.
            for(t=0;t<WINDOW;t=t+1) begin
                @(negedge clk);
                scrub_enable=1;
                if(has_arrival(load_id,t)) begin
                    arrivals[generated]=t;
                    request_fields(load_id,generated,generated_op,generated_addr,generated_data,generated_mask);
                    sequence_fingerprint=sequence_fingerprint^random_step(generated_data^t^{22'b0,generated_op,generated_addr}^{28'b0,generated_mask});
                    if(case_id==0)
                        $fdisplay(input_fd,"%0d,%0d,%0d,%0d,%0d,%08h,%01h",load_id,generated,t,generated_op,generated_addr,generated_data,generated_mask);
                    generated=generated+1;
                end
                req_valid=(accepted<generated);
                if(req_valid) request_fields(load_id,accepted,req_op,req_addr,req_wdata,req_wstrb);
                @(posedge clk);
                if(debug_progress_urgent) urgent_cycles=urgent_cycles+1;
                if(req_valid && req_ready) begin
                    if(in_flight!=-1) $fatal(1,"Two foreground transactions outstanding");
                    in_flight=accepted;accepted_at[accepted]=t;
                    wait_latency=t-arrivals[accepted];total_wait=total_wait+wait_latency;
                    if(wait_latency>max_wait) max_wait=wait_latency;
                    expected_response=reference_mem[req_addr];
                    if(req_op==1) for(b=0;b<4;b=b+1)
                        if(req_wstrb[b]) reference_mem[req_addr][b*8+:8]=req_wdata[b*8+:8];
                    accepted=accepted+1;
                end
                if(rsp_valid && rsp_ready) begin
                    if(in_flight<0 || in_flight!=completed) $fatal(1,"Response order mismatch");
                    request_fields(load_id,in_flight,generated_op,generated_addr,generated_data,generated_mask);
                    if(rsp_status!==0) $fatal(1,"Unexpected error in clean benchmark");
                    if(generated_op==0 && rsp_rdata!==expected_response)
                        $fatal(1,"Benchmark scoreboard failed workload=%0d case=%0d request=%0d",load_id,case_id,in_flight);
                    latency=t-arrivals[in_flight];service_latency=t-accepted_at[in_flight];
                    total_latency=total_latency+latency;total_service=total_service+service_latency;
                    latency_hist[latency]=latency_hist[latency]+1;
                    if(latency>max_latency) max_latency=latency;
                    if(service_latency>max_service) max_service=service_latency;
                    completed=completed+1;in_flight=-1;
                end
                if(debug_scrub_complete) begin
                    scrub_completions=scrub_completions+1;
                    a=debug_scrub_addr;
                    if(last_visit[a]>=0) begin
                        paired_visits=paired_visits+1;
                        gap=(t+1)-last_visit[a];
                        if(gap>revisit_max) revisit_max=gap;
                    end else if(t+1>first_visit_max) first_visit_max=t+1;
                    last_visit[a]=t+1;
                    if(a==DEPTH-1) begin
                        round_duration=(t+1)-round_start;
                        observed_rounds=observed_rounds+1;
                        if(round_duration>round_max) round_max=round_duration;
                        if(round_duration>scrub_budget) round_misses=round_misses+1;
                        $fdisplay(round_fd,"%0d,%0d,%0d,%0d,%0d,%0d,%0d",load_id,case_id,observed_rounds,round_start,t+1,round_duration,round_duration>scrub_budget);
                        round_start=t+1;
                    end
                end
                backlog=generated-completed;
                if(backlog>max_backlog) max_backlog=backlog;
                #1;
            end
            tail_max=0;unvisited=0;
            for(a=0;a<DEPTH;a=a+1) begin
                if(last_visit[a]<0) begin gap=WINDOW;unvisited=unvisited+1;end
                else gap=WINDOW-last_visit[a];
                if(gap>tail_max) tail_max=gap;
            end
            revisit_lower_bound=(tail_max>revisit_max)?tail_max:revisit_max;
            scan_incomplete_age=WINDOW-round_start;
            scan_lower_bound=(scan_incomplete_age>round_max)?scan_incomplete_age:round_max;
            oldest_unfinished_age=(completed<generated)?WINDOW-arrivals[completed]:0;
            unaccepted_age=(accepted<generated)?WINDOW-arrivals[accepted]:0;
            p99=-1;cumulative=0;latency_samples=0;
            for(a=0;a<=WINDOW;a=a+1) begin
                if(latency_hist[a]>0) begin
                    $fdisplay(hist_fd,"%0d,%0d,%0d,%0d",load_id,case_id,a,latency_hist[a]);
                    latency_samples=latency_samples+latency_hist[a];
                end
                cumulative=cumulative+latency_hist[a];
                if(p99<0 && completed>0 && cumulative*100>=completed*99) p99=a;
            end
            if(latency_samples!=completed || host_count!=accepted || scrub_count!=scrub_completions || scan_rounds!=observed_rounds)
                $fatal(1,"Independent monitor/counter mismatch load=%0d case=%0d host=%0d/%0d scrub=%0d/%0d rounds=%0d/%0d",load_id,case_id,host_count,accepted,scrub_count,scrub_completions,scan_rounds,observed_rounds);
            if(observed_rounds>0 && (scan_max_cycles!=round_max || scan_last_cycles!=round_duration || scan_deadline_misses!=round_misses))
                $fatal(1,"Scan-cycle accounting mismatch load=%0d case=%0d DUTmax=%0d TBmax=%0d",load_id,case_id,scan_max_cycles,round_max);
            $fdisplay(fd,"%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%08h,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0f,%0f,%0d,%0d,%0f,%0d,%0f,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
                load_id,case_id,scrub_mode,scrub_limit,scrub_budget,scrub_feedback_enable,scrub_guard_enable,WINDOW,sequence_fingerprint,
                generated,accepted,completed,generated-completed,generated-accepted,max_backlog,oldest_unfinished_age,unaccepted_age,
                1000.0*completed/WINDOW,completed?real'(total_latency)/completed:0.0,p99,max_latency,
                accepted?real'(total_wait)/accepted:0.0,max_wait,completed?real'(total_service)/completed:0.0,max_service,
                scrub_completions,observed_rounds,round_max,scan_incomplete_age,scan_lower_bound,round_misses,
                paired_visits?revisit_max:-1,tail_max,revisit_lower_bound,unvisited,first_visit_max,max_scrub_wait,debug_scrub_age,debug_scan_elapsed,debug_scan_words,urgent_cycles,repair_count,paired_visits);
            @(negedge clk);req_valid=0;scrub_enable=0;
            total_cases=total_cases+1;
            $display("BENCHMARK load=%0d case=%0d completed=%0d unfinished=%0d rounds=%0d scan_max=%0d p99=%0d",load_id,case_id,completed,generated-completed,observed_rounds,round_max,p99);
        end
    endtask

    task run_fault_case;
        begin
            configure(case_id);reset_core();
            first_repair_cycle=-1;first_repaired=0;ce_second=0;ue_second=0;
            first_snapshot_collision=0;second_snapshot_collision=0;
            // Foreground continuously reads address17. It cannot repair or
            // overwrite address255. Both faults occur strictly on falling edges.
            for(t=0;t<first_fault_cycle+delta+512;t=t+1) begin
                @(negedge clk);scrub_enable=1;req_valid=1;req_op=0;req_addr=17;
                if(t==first_fault_cycle) begin
                    first_snapshot_collision=dut.from_scrub && dut.address==255 && (debug_state==3 || debug_state==4);
                    dut.memory[255]=dut.memory[255]^39'b1;
                end
                if(t==first_fault_cycle+delta) begin
                    // A new flip after the RAM read but before its correction
                    // write can be overwritten by that already-pending write.
                    // Keep the fixed injection time and report this ordering.
                    second_snapshot_collision=dut.from_scrub && dut.address==255 && (debug_state==3 || debug_state==4);
                    first_repaired=(dut.memory[255]===39'b0);
                    dut.memory[255]=dut.memory[255]^(39'b1<<1);
                    #1;ce_second=fault_ce;ue_second=fault_ue;
                    if(first_repaired && (!fault_ce || fault_ue)) $fatal(1,"Repaired fault accumulation classification wrong");
                    if(!first_repaired && (!fault_ue || fault_ce)) $fatal(1,"Unrepaired two-bit classification wrong");
                end
                @(posedge clk);
                if(rsp_valid && (rsp_status!==0 || rsp_rdata!==0)) $fatal(1,"Fault reached protected foreground address");
                #1;
                if(t>=first_fault_cycle && t<first_fault_cycle+delta && first_repair_cycle<0 && dut.memory[255]===39'b0)
                    first_repair_cycle=t;
            end
            $fdisplay(fault_fd,"%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,255,0,1,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
                case_id,scrub_mode,scrub_limit,scrub_budget,scrub_feedback_enable,scrub_guard_enable,first_fault_cycle,delta,
                first_repaired,first_repair_cycle,ce_second,ue_second,repair_count,ue_count,scan_rounds,
                first_snapshot_collision,second_snapshot_collision,fault_ce,fault_ue);
            @(negedge clk);req_valid=0;scrub_enable=0;
            total_fault_cases=total_fault_cases+1;
        end
    endtask

    initial begin
        fd=$fopen({PREFIX,"scrub_benchmark.csv"},"w");
        hist_fd=$fopen({PREFIX,"scrub_latency_histogram.csv"},"w");
        round_fd=$fopen({PREFIX,"scrub_rounds.csv"},"w");
        input_fd=$fopen({PREFIX,"scrub_input_trace.csv"},"w");
        fault_fd=$fopen({PREFIX,"scrub_fault_accumulation.csv"},"w");
        if(!fd || !hist_fd || !round_fd || !input_fd || !fault_fd) $fatal(1,"Cannot create benchmark output");
        $fdisplay(fd,"load,case,mode,limit,budget,feedback,guard,window_cycles,sequence_fingerprint,arrived,accepted,completed,unfinished,not_accepted,max_backlog,oldest_unfinished_age,oldest_not_accepted_age,completed_per_1000_cycles,mean_completed_latency,p99_completed_latency,max_completed_latency,mean_accepted_wait,max_accepted_wait,mean_completed_service,max_completed_service,scrub_completions,complete_rounds,max_complete_round_cycles,incomplete_round_age,round_duration_lower_bound,completed_round_deadline_misses,max_observed_revisit_cycles,max_right_censored_revisit_age,revisit_lower_bound,unvisited_addresses,max_first_visit_wait,max_served_scrub_wait,pending_scrub_age,rtl_scan_elapsed,rtl_scan_words,progress_urgent_cycles,repairs,paired_visits");
        $fdisplay(hist_fd,"load,case,completed_latency_cycles,count");
        $fdisplay(round_fd,"load,case,round,start_cycle,end_cycle,duration_cycles,exceeds_budget");
        $fdisplay(input_fd,"load,request_index,arrival_cycle,operation,address,data_hex,byte_mask_hex");
        $fdisplay(fault_fd,"case,mode,limit,budget,feedback,guard,first_fault_cycle,delta_cycles,address,first_bit,second_bit,first_repaired_before_second,first_repair_cycle,ce_immediately_after_second,ue_immediately_after_second,final_repair_count,final_ue_count,final_rounds,first_snapshot_collision,second_snapshot_collision,final_raw_ce,final_raw_ue");
        for(load_id=0;load_id<LOADS;load_id=load_id+1)
            for(case_id=0;case_id<CASES;case_id=case_id+1) run_workload();
        for(phase_id=0;phase_id<3;phase_id=phase_id+1) begin
            case(phase_id)
                0: first_fault_cycle=100;
                1: first_fault_cycle=1700;
                2: first_fault_cycle=6000;
            endcase
            for(case_id=0;case_id<16;case_id=case_id+1)
                for(delta_id=0;delta_id<8;delta_id=delta_id+1) begin
                    delta=512<<delta_id;run_fault_case();
                end
        end
        $fclose(fd);$fclose(hist_fd);$fclose(round_fd);$fclose(input_fd);$fclose(fault_fd);
        summary_fd=$fopen({PREFIX,"scrub_benchmark_summary.txt"},"w");
        $fdisplay(summary_fd,"PASS workloads=%0d policies=%0d policy_style=%0d comparative_cases=%0d fault_accumulation_cases=%0d fault_phases=100/1700/6000 depth=256 window_cycles=65536 latency_includes_queue=1 deterministic_arrivals=1 scoreboard=PASS independent_counter_checks=PASS",LOADS,CASES,POLICY,total_cases,total_fault_cases);
        $fclose(summary_fd);
        $display("SCRUB_BENCHMARK_PASS cases=%0d fault_cases=%0d",total_cases,total_fault_cases);
        $finish;
    end
    initial begin #700000000;$fatal(1,"Benchmark watchdog");end
endmodule
