`timescale 1ns/1ps
// Directed tests complement the workload benchmark. AW=3 shortens corner cases;
// the benchmark separately exercises the full 256-word configuration.
module tb_scrub_feedback_guarded;
    localparam AW=6, DEPTH=64, GB=4, NG=4;
    reg clk=0; always #10 clk=~clk;
    reg rst_n=0,req_valid=0,rsp_ready=0;
    wire req_ready,rsp_valid;
    reg [1:0] req_op=0;
    reg [AW-1:0] req_addr=0;
    reg [31:0] req_wdata=0;
    reg [3:0] req_wstrb=15;
    reg [38:0] req_fault_mask=0;
    wire [31:0] rsp_rdata;
    wire [38:0] rsp_raw;
    wire [2:0] rsp_status;
    reg scrub_enable=0;
    reg [1:0] scrub_mode=3;
    reg [15:0] scrub_interval=0,scrub_limit=16;
    reg [31:0] scrub_budget=512;
    reg scrub_feedback_enable=1,scrub_guard_enable=1,bist_start=0;
    wire bist_ready,initialized,bist_busy,bist_done,bist_fail;
    wire [AW-1:0] bist_fail_addr,last_error_addr,debug_scrub_addr;
    wire [2:0] bist_fail_phase;
    wire [31:0] bist_operations,ce_count,ue_count,scrub_count,repair_count;
    wire [31:0] host_count,max_scrub_wait,debug_scrub_age;
    wire [31:0] scan_rounds,scan_last_cycles,scan_max_cycles,scan_deadline_misses;
    wire [31:0] debug_scan_elapsed;
    wire [AW:0] debug_scan_words;
    wire [3:0] debug_state;
    wire debug_scrub_pending,debug_scrub_complete,debug_progress_urgent;
    ecc_mem_ctrl #(.AW(AW),.PROGRESS_STYLE(3)) dut(.*);

    integer checks=0,cases=0,fd,log_fd,c,fb,gd,round_before,words_before,held_elapsed;
    integer completed_before,host_before,round_cycles_before;
    reg [31:0] held_data,held_raw_low;
    reg [2:0] held_status;
    reg [DEPTH-1:0] visited=0;
    integer old_words,old_rounds;
    reg sample_active,sample_complete;
    reg [AW-1:0] sample_addr;
    reg signed [63:0] arithmetic_debt;
    reg [31:0] reference_clock=0,reference_first=0,reference_stamp[0:NG-1];
    reg [NG-1:0] reference_valid=0;
    reg [31:0] reference_age;
    integer reference_group,stamp_index;
    reg expected_urgent;


    // This checker uses multiplication in the testbench instead of reproducing
    // the RTL accumulator. It also verifies full, non-duplicated address coverage.
    always @(posedge clk) begin
        old_words=debug_scan_words;old_rounds=scan_rounds;
        sample_active=rst_n && initialized && scrub_enable && !bist_busy && !bist_start;
        sample_complete=debug_scrub_complete;sample_addr=debug_scrub_addr;
        if(!rst_n || !sample_active) begin
            reference_clock=0;reference_first=0;reference_valid=0;
        end else begin
            if(sample_complete && sample_addr[GB-1:0]==0) reference_first=reference_clock;
            if(sample_complete && sample_addr[GB-1:0]==(1<<GB)-1) begin
                reference_stamp[sample_addr>>GB]=reference_first;
                reference_valid[sample_addr>>GB]=1;
            end
            reference_clock=reference_clock+1'b1;
        end
        #1;
        if(!rst_n || !sample_active) visited=0;
        else if(debug_scan_words!=old_words || scan_rounds!=old_rounds) begin
            if(!sample_complete) $fatal(1,"Progress changed without completed scrub");
            if(visited[sample_addr]) $fatal(1,"Duplicate address %0d in one scan",sample_addr);
            visited[sample_addr]=1'b1;
            if(scan_rounds!=old_rounds) begin
                if(visited!={DEPTH{1'b1}}) $fatal(1,"Incomplete address coverage at round end");
                visited=0;
            end
            checks=checks+1;
        end
        if(rst_n) begin
            arithmetic_debt=$signed({1'b0,debug_scan_elapsed})*DEPTH;
            arithmetic_debt=arithmetic_debt-$signed({1'b0,debug_scan_words})*$signed({1'b0,dut.scan_budget});
            if($signed(dut.progress_feedback.debt)!==arithmetic_debt)
                $fatal(1,"Debt mismatch actual=%0d independent=%0d",$signed(dut.progress_feedback.debt),arithmetic_debt);
            if(dut.progress_feedback.group_age_guard.active_cycles!==reference_clock ||
               dut.progress_feedback.group_age_guard.valid_groups!==reference_valid)
                $fatal(1,"Timestamp clock/validity disagrees with completion-event model");
            for(stamp_index=0;stamp_index<NG;stamp_index=stamp_index+1)
                if(reference_valid[stamp_index] &&
                   dut.progress_feedback.group_age_guard.first_visit_stamp[stamp_index]!==reference_stamp[stamp_index])
                    $fatal(1,"Group timestamp does not preserve its first actual completion");
            reference_group=dut.scrub_addr>>GB;
            reference_age=reference_clock-(reference_valid[reference_group]?reference_stamp[reference_group]:32'b0);
            expected_urgent=initialized && scrub_enable && !bist_busy && !bist_start &&
                (($unsigned(debug_scan_elapsed)+64'd4*(DEPTH-$unsigned(debug_scan_words))+64'd5 >= $unsigned(dut.scan_budget)) ||
                 ($unsigned(reference_age)+64'd4*((1<<GB)-dut.scrub_addr[GB-1:0])+64'd5 >= $unsigned(dut.scan_budget)));
            if(debug_progress_urgent!==expected_urgent) $fatal(1,"Independent age/remaining-work urgency mismatch");
            if(bist_busy && req_ready) $fatal(1,"Host accepted during MBIST");
            checks=checks+1;
        end
    end
    task reset_core;
        begin
            @(negedge clk);rst_n=0;req_valid=0;rsp_ready=0;scrub_enable=0;bist_start=0;
            scrub_mode=3;scrub_interval=0;scrub_limit=16;scrub_budget=512;
            scrub_feedback_enable=1;scrub_guard_enable=1;
            repeat(3) @(negedge clk);rst_n=1;
            while(!initialized) @(negedge clk);
            @(negedge clk);
        end
    endtask
    task record_case(input [255:0] name);
        begin cases=cases+1;$fdisplay(log_fd,"PASS %0s",name);$display("FEEDBACK_CASE_PASS %0s",name);end
    endtask
    task stop_scrub;
        begin
            @(negedge clk);scrub_enable=0;req_valid=0;rsp_ready=1;
            repeat(6) @(negedge clk);
            if(debug_scan_words!=0 || debug_scan_elapsed!=0) $fatal(1,"Stopped scan not reset");
        end
    endtask
    task start_bist;
        begin
            @(negedge clk);while(!bist_ready) @(negedge clk);
            bist_start=1;@(negedge clk);bist_start=0;
        end
    endtask
    initial begin
        log_fd=$fopen("guarded_feedback_cases.txt","w");
        reset_core();
        // Address zero contains a CE. EVAL is not a completed repair; WRITE is.
        dut.memory[0]=39'b1;
        scrub_enable=1;
        wait(dut.from_scrub && debug_state==3 && dut.ce);@(negedge clk);
        if(debug_scrub_complete || debug_scan_words!=0 || dut.memory[0]==0)
            $fatal(1,"CE was counted before correction write");
        @(negedge clk);
        if(debug_state!=4 || !debug_scrub_complete || debug_scan_words!=0 || dut.memory[0]==0)
            $fatal(1,"Correction completion event missing at write");
        @(negedge clk);
        if(dut.memory[0]!==0 || debug_scan_words!=1) $fatal(1,"Repair commit/progress mismatch");
        wait(scan_rounds==1);@(negedge clk);
        if(scan_last_cycles<3*DEPTH+1) $fatal(1,"Round time omitted repair cost");
        record_case("repair_actual_completion");stop_scrub();

        // Live budget input is not applied to a partly completed round.
        reset_core();scrub_budget=1000;@(negedge clk);scrub_enable=1;
        wait(debug_scan_words==2);@(negedge clk);scrub_budget=1;
        if(dut.scan_budget!=1000) $fatal(1,"Initial budget not captured");
        wait(scan_rounds==1);@(negedge clk);
        if(scan_deadline_misses!=0 || dut.scan_budget!=1) $fatal(1,"Budget changed in active round");
        wait(scan_rounds==2);@(negedge clk);
        if(scan_deadline_misses!=1) $fatal(1,"Next-round budget not applied");
        record_case("budget_round_latching");stop_scrub();

        // A blocked foreground response is atomic: urgent scrubs must wait.
        reset_core();req_op=0;req_addr=6;req_valid=1;rsp_ready=0;
        @(posedge clk);while(!req_ready) @(posedge clk);
        @(negedge clk);req_valid=0;
        wait(rsp_valid);@(negedge clk);
        held_data=rsp_rdata;held_raw_low=rsp_raw[31:0];held_status=rsp_status;
        scrub_enable=1;scrub_budget=512;
        repeat(1000) begin
            @(negedge clk);
            if(!rsp_valid || req_ready || debug_scrub_complete || scan_rounds!=0 ||
               rsp_rdata!==held_data || rsp_raw[31:0]!==held_raw_low || rsp_status!==held_status)
                $fatal(1,"Response/backpressure atomicity failed");
        end
        if(!debug_progress_urgent || debug_scan_elapsed<999) $fatal(1,"Blocked time not accounted");
        // Accelerate the unreachable-in-a-short-run 32-bit counter boundary by
        // depositing a consistent elapsed/debt pair while the response stalls.
        // These values are verification stimulus, not benchmark measurements.
        dut.scan_elapsed=32'hfffffff0;
        dut.progress_feedback.debt=(64'sd4294967280*DEPTH); // (2^32-16)*DEPTH
        repeat(32) @(negedge clk);
        if(debug_scan_elapsed!==32'hffffffff || !debug_progress_urgent ||
           $signed(dut.progress_feedback.debt)!==(64'sd4294967295*DEPTH))
            $fatal(1,"Elapsed/debt saturation wrapped or lost urgency");
        rsp_ready=1;
        wait(scan_rounds==1);@(negedge clk);
        if(scan_deadline_misses!=1 || scan_last_cycles<1000) $fatal(1,"Blocked deadline miss not reported");
        record_case("long_response_backpressure");stop_scrub();

        // One-cycle disable in CE EVAL: old atomic write may finish, but belongs
        // to an abandoned epoch. New scan must cover 0..DEPTH-1 exactly once.
        reset_core();dut.memory[3]=39'b1;scrub_enable=1;
        wait(dut.from_scrub && debug_state==3 && debug_scrub_addr==3 && dut.ce);
        @(negedge clk);scrub_enable=0;
        @(negedge clk);scrub_enable=1;
        if(debug_state!=4 || debug_scrub_complete) $fatal(1,"Abandoned correction counted in new epoch");
        @(negedge clk);
        if(dut.memory[3]!==0 || debug_scan_words!=0) $fatal(1,"Abandoned repair did not commit cleanly");
        wait(scan_rounds==1);@(negedge clk);
        if(scan_last_cycles<3*DEPTH) $fatal(1,"Restart completed a partial scan");
        record_case("disable_during_repair_epoch");stop_scrub();

        // MBIST discards partial progress and begins a new scan at address zero.
        reset_core();scrub_enable=1;
        wait(debug_scan_words>=3);start_bist();
        wait(bist_busy);@(negedge clk);
        if(debug_scan_words!=0 || debug_scan_elapsed!=0) $fatal(1,"MBIST kept partial progress");
        wait(bist_done);@(negedge clk);
        if(bist_fail || bist_operations!=10*DEPTH) $fatal(1,"MBIST basic check failed");
        wait(debug_scrub_complete);@(negedge clk);
        if(debug_scrub_addr!=0) $fatal(1,"MBIST restart did not begin at zero");
        wait(scan_rounds==1);@(negedge clk);
        record_case("mbist_scan_restart");stop_scrub();

        // Explicitly infeasible and zero budgets report misses, never success.
        reset_core();scrub_budget=0;@(negedge clk);scrub_enable=1;
        wait(scan_rounds==2);@(negedge clk);
        if(dut.scan_budget!=1 || scan_deadline_misses!=2 || scan_last_cycles<3*DEPTH)
            $fatal(1,"Infeasible zero budget was not normalized/reported");
        record_case("infeasible_budget_misses");stop_scrub();

        // Ablation under continuous foreground requests: each enabled mechanism
        // independently prevents starvation. With both disabled it is mode 0.
        for(fb=0;fb<2;fb=fb+1) for(gd=0;gd<2;gd=gd+1) begin
            reset_core();scrub_feedback_enable=fb;scrub_guard_enable=gd;
            req_op=0;req_addr=6;req_valid=1;rsp_ready=1;scrub_enable=1;
            repeat(5000) @(negedge clk);
            if(host_count==0) $fatal(1,"Foreground made no progress");
            if(!fb && !gd) begin
                if(scrub_count!=0 || scan_rounds!=0) $fatal(1,"Both-off ablation unexpectedly scrubbed");
            end else if(scan_rounds==0) $fatal(1,"Enabled scheduling mechanism starved");
            $fdisplay(log_fd,"ablation feedback=%0d guard=%0d host=%0d scans=%0d",fb,gd,host_count,scan_rounds);
            stop_scrub();
        end
        record_case("feedback_guard_ablations");

        // Reset while a correction is pending discards all progress/statistics.
        reset_core();dut.memory[0]=39'b1;scrub_enable=1;
        wait(dut.from_scrub && debug_state==4);reset_core();
        if(scan_rounds || debug_scan_words || scan_deadline_misses || debug_progress_urgent)
            $fatal(1,"Reset retained progress state");
        record_case("reset_during_correction");

        // A short burst can finish without forced inspection when slack is ample.
        reset_core();scrub_budget=1024;scrub_guard_enable=0;
        req_valid=1;rsp_ready=1;req_op=0;req_addr=6;
        @(negedge clk);scrub_enable=1;
        repeat(16) @(negedge clk);
        if(scrub_count!=0 || host_count==0) $fatal(1,"Ample slack still interrupted the burst");
        record_case("slack_defers_short_burst");stop_scrub();

        // Check real completed deadlines with five-cycle masked writes and a
        // first round containing correctable errors in every stored codeword.
        for(c=0;c<2;c=c+1) begin
            reset_core();scrub_budget=(c==0)?512:1024;scrub_guard_enable=0;
            for(integer index=0;index<DEPTH;index=index+1) dut.memory[index]=39'b1;
            req_valid=1;rsp_ready=1;req_op=1;req_addr=6;req_wstrb=1;req_wdata=32'ha5;
            @(negedge clk);scrub_enable=1;
            repeat(5000) @(negedge clk);
            if(scan_rounds<5 || scan_deadline_misses!=0 || scan_max_cycles>scrub_budget || host_count==0)
                $fatal(1,"Feasible mixed-write deadline failed B=%0d rounds=%0d max=%0d misses=%0d",scrub_budget,scan_rounds,scan_max_cycles,scan_deadline_misses);
            stop_scrub();
        end
        record_case("slack_correctable_mixed_deadlines");


        // Accelerated rollover is a directed counter test, never performance data.
        reset_core();scrub_enable=1;req_valid=1;rsp_ready=1;req_op=0;
        wait(scan_rounds>=2);@(negedge clk);rsp_ready=0;
        wait(rsp_valid);@(negedge clk);
        dut.progress_feedback.group_age_guard.active_cycles=32'hfffffff0;
        reference_clock=32'hfffffff0;
        for(stamp_index=0;stamp_index<NG;stamp_index=stamp_index+1) begin
            dut.progress_feedback.group_age_guard.first_visit_stamp[stamp_index]=32'hffffff00;
            reference_stamp[stamp_index]=32'hffffff00;
        end
        repeat(32) @(negedge clk);
        if(reference_clock!==32'h10 || dut.progress_feedback.group_age_guard.group_age!==32'd272)
            $fatal(1,"Modular group age failed across clock wrap");
        reset_core();record_case("group_timestamp_counter_wrap");

        fd=$fopen("guarded_feedback_summary.txt","w");
        $fdisplay(fd,"PASS directed_cases=%0d cycle_checks=%0d ablation_combinations=4 depth=%0d",cases,checks,DEPTH);
        $fclose(fd);$fclose(log_fd);
        $display("FEEDBACK_TEST_PASS directed_cases=%0d cycle_checks=%0d",cases,checks);$finish;
    end
    initial begin #3000000;$fatal(1,"Feedback watchdog state=%0d case=%0d",debug_state,cases);end
endmodule
