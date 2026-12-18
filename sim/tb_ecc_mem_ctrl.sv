`timescale 1ns/1ps
module tb_ecc_mem_ctrl;
    localparam AW=5,DEPTH=32;
    reg clk=0;always #10 clk=~clk;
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
    reg [1:0] scrub_mode=2;
    reg [15:0] scrub_interval=0,scrub_limit=16;
    reg [31:0] scrub_budget=512;
    reg scrub_feedback_enable=1,scrub_guard_enable=1;
    reg bist_start=0;
    wire bist_ready,initialized,bist_busy,bist_done,bist_fail;
    wire [AW-1:0] bist_fail_addr,last_error_addr;
    wire [2:0] bist_fail_phase;
    wire [31:0] bist_operations,ce_count,ue_count,scrub_count,repair_count,host_count,max_scrub_wait;
    wire [3:0] debug_state;
    wire [31:0] debug_scrub_age;
    wire debug_scrub_pending;
    wire debug_scrub_complete,debug_progress_urgent;
    wire [AW-1:0] debug_scrub_addr;
    wire [31:0] scan_rounds,scan_last_cycles,scan_max_cycles,scan_deadline_misses,debug_scan_elapsed;
    wire [AW:0] debug_scan_words;
    ecc_mem_ctrl #(.AW(AW)) dut(.*);
    reg [31:0] reference_mem[0:DEPTH-1];
    reg [31:0] got_data,expected,rng=32'h5eed1234,held_data;
    reg [38:0] got_raw,clean_code,held_raw;
    reg [2:0] got_status,held_status;
    integer checks=0,i,j,k,mode,fd,perf_fd,trace_fd;
    integer accepted,completed,cycle_count=0,request_cycle,total_latency,max_latency,latency;
    integer perf_scrubs,perf_wait,stop_cycle,client_start,max_host_wait,wait_total;
    bit perf_active=0;
    integer single_cases=0,double_cases=0,random_pairs=0;
    function [31:0] random_step(input [31:0] x);
        reg [31:0] y;
        begin y=x^(x<<13);y=y^(y>>17);random_step=y^(y<<5);end
    endfunction
    always @(posedge clk) begin
        cycle_count=cycle_count+1;
        if(perf_active) begin
            if(req_valid && req_ready) begin
                accepted=accepted+1;request_cycle=cycle_count;
                wait_total=wait_total+cycle_count-client_start;
                if(cycle_count-client_start>max_host_wait)max_host_wait=cycle_count-client_start;
            end
            if(rsp_valid && rsp_ready) begin
                completed=completed+1;latency=cycle_count-request_cycle;
                total_latency=total_latency+latency;if(latency>max_latency)max_latency=latency;
                client_start=cycle_count+1;
            end
        end
        #1;
        if(cycle_count<1600)
            $fdisplay(trace_fd,"%0t,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",$time,rst_n,initialized,
                req_valid,req_ready,req_op,req_addr,debug_state,rsp_valid,rsp_status,rsp_rdata,
                scrub_count,repair_count,ce_count,ue_count,debug_scrub_age);
        if(rst_n && bist_busy && req_ready) $fatal(1,"Host ready during exclusive BIST");
    end
    task reset_core;
        begin
            @(negedge clk);rst_n=0;req_valid=0;rsp_ready=0;scrub_enable=0;bist_start=0;
            repeat(3) @(negedge clk);rst_n=1;
            while(!initialized) @(negedge clk);
            for(integer a=0;a<DEPTH;a=a+1) reference_mem[a]=0;
            checks=checks+1;
        end
    endtask
    task access(input [1:0] op,input [AW-1:0] addr,input [31:0] value,
                input [3:0] mask,input [38:0] faults,input integer hold_cycles);
        begin
            @(negedge clk);req_op=op;req_addr=addr;req_wdata=value;
            req_wstrb=mask;req_fault_mask=faults;req_valid=1;rsp_ready=0;
            @(posedge clk);while(!req_ready) @(posedge clk);
            @(negedge clk);req_valid=0;
            while(!rsp_valid) @(negedge clk);
            got_data=rsp_rdata;got_raw=rsp_raw;got_status=rsp_status;
            held_data=rsp_rdata;held_raw=rsp_raw;held_status=rsp_status;
            repeat(hold_cycles) begin
                @(negedge clk);
                if(!rsp_valid || rsp_rdata!==held_data || rsp_raw!==held_raw || rsp_status!==held_status)
                    $fatal(1,"Response changed under backpressure");
                if(req_ready) $fatal(1,"Accepted request with response blocked");
                checks=checks+1;
            end
            rsp_ready=1;@(posedge clk);@(negedge clk);rsp_ready=0;
            checks=checks+1;
        end
    endtask
    task expect_read(input [AW-1:0] addr,input [31:0] value,input [2:0] status);
        begin
            access(0,addr,0,15,0,2);
            if(got_status!==status || (!status[1] && got_data!==value))
                $fatal(1,"Read mismatch addr=%0d got=%h expected=%h status=%b expected_status=%b",addr,got_data,value,got_status,status);
        end
    endtask
    task start_bist;
        begin
            @(negedge clk);while(!bist_ready) @(negedge clk);
            bist_start=1;@(negedge clk);bist_start=0;
        end
    endtask
    initial begin
        trace_fd=$fopen("controller_trace.csv","w");
        $fdisplay(trace_fd,"time_ps,rst_n,initialized,req_valid,req_ready,op,addr,state,rsp_valid,status,data,scrubs,repairs,ce,ue,scrub_age");
        perf_fd=$fopen("arbitration.csv","w");
        $fdisplay(perf_fd,"mode,measurement_cycles,accepted,completed,scrubs,max_served_scrub_wait,pending_age_at_end,mean_request_wait,max_request_wait,mean_service_latency,max_service_latency");
        reset_core();
        for(i=0;i<DEPTH;i=i+1) expect_read(i,0,0);
        access(1,3,32'h12345678,15,0,0);expect_read(3,32'h12345678,0);
        access(3,3,0,0,0,0);clean_code=got_raw;
        // Every single bit including parity bits is corrected and written back.
        for(i=0;i<39;i=i+1) begin
            access(2,3,0,0,39'b1<<i,0);
            expect_read(3,32'h12345678,1);
            access(3,3,0,0,0,0);
            if(got_raw!==clean_code || got_status) $fatal(1,"Correction not written back bit %0d",i);
            single_cases=single_cases+1;
        end
        // Every two-bit position pair is detected and never silently repaired.
        for(i=0;i<39;i=i+1) for(j=i+1;j<39;j=j+1) begin
            access(2,3,0,0,(39'b1<<i)|(39'b1<<j),0);
            expect_read(3,0,2);
            access(3,3,0,0,0,0);
            if(got_raw!==(clean_code^((39'b1<<i)|(39'b1<<j)))) $fatal(1,"UE was overwritten");
            access(1,3,32'h12345678,15,0,0);double_cases=double_cases+1;
        end
        // Byte-write read-modify-write, first with correctable then uncorrectable data.
        access(2,3,0,0,39'b100,0);
        access(1,3,32'haabbccdd,4'b0101,0,3);
        if(got_status!==1) $fatal(1,"Partial write did not report repaired source");
        expect_read(3,32'h12bb56dd,0);
        access(2,3,0,0,39'b11,0);
        access(3,3,0,0,0,0);clean_code=got_raw;
        access(1,3,0,1,0,0);
        if(got_status!==6) $fatal(1,"Partial UE write was not rejected");
        access(3,3,0,0,0,0);if(got_raw!==clean_code) $fatal(1,"Rejected write changed memory");
        access(1,3,0,15,0,0);expect_read(3,0,0);
        for(i=0;i<DEPTH;i=i+1) access(1,i,0,15,0,0);
        // Deterministic randomized masked writes and reads against independent storage.
        for(k=0;k<1000;k=k+1) begin
            rng=random_step(rng);i=rng%DEPTH;
            rng=random_step(rng);expected=rng;
            rng=random_step(rng);j=rng%16;
            access(1,i,expected,j,0,k%3);
            for(integer b=0;b<4;b=b+1) if((j>>b)&1) reference_mem[i][b*8+:8]=expected[b*8+:8];
            expect_read(i,reference_mem[i],0);random_pairs=random_pairs+1;
        end
        // Background repair, no host read needed to trigger it.
        reset_core();access(1,7,32'h76543210,15,0,0);
        access(2,7,0,0,39'b1<<17,0);scrub_enable=1;
        wait(repair_count==1);@(negedge clk);scrub_enable=0;
        access(3,7,0,0,0,0);
        if(got_data!==32'h76543210 || got_status) $fatal(1,"Background scrub did not repair");
        // Host request arriving during scrub holds until atomic repair is committed.
        reset_core();access(1,0,32'h11112222,15,0,0);access(2,0,0,0,1,0);
        scrub_enable=1;
        wait(dut.from_scrub && debug_state==3);@(negedge clk);
        access(1,0,32'hcafebabe,15,0,0);scrub_enable=0;
        expect_read(0,32'hcafebabe,0);
        // UE scrub reports the error and leaves the raw contents untouched.
        reset_core();access(1,0,32'h12345678,15,0,0);access(2,0,0,0,3,0);
        access(3,0,0,0,0,0);clean_code=got_raw;scrub_enable=1;
        wait(ue_count!=0);@(negedge clk);scrub_enable=0;
        access(3,0,0,0,0,0);if(got_raw!==clean_code || !got_status[1]) $fatal(1,"UE scrub altered data");
        // March C- sequence performs exactly 10N logical memory operations.
        reset_core();start_bist();wait(bist_done);@(negedge clk);
        if(bist_fail || bist_operations!=10*DEPTH) $fatal(1,"Clean MBIST failed or wrong operation count");
        for(i=0;i<DEPTH;i=i+1) expect_read(i,0,0);
        start_bist();
        wait(dut.bist_phase==1 && debug_state==7);@(negedge clk);
        dut.memory[5]=dut.memory[5]^39'b1;
        wait(bist_done);@(negedge clk);
        if(!bist_fail || bist_fail_addr!=5 || bist_fail_phase!=1) $fatal(1,"MBIST missed raw codeword fault");
        // Reset during read/repair invalidates the transaction and reinitializes storage.
        access(1,0,32'h87654321,15,0,0);access(2,0,0,0,4,0);
        @(negedge clk);req_op=0;req_addr=0;req_valid=1;rsp_ready=0;
        wait(debug_state==4);reset_core();expect_read(0,0,0);
        // Identical saturated traffic: independent policy runs, same 2000-cycle window.
        for(mode=0;mode<3;mode=mode+1) begin
            reset_core();scrub_mode=mode;scrub_limit=16;scrub_interval=0;
            @(negedge clk);req_op=0;req_addr=17;req_valid=1;rsp_ready=1;scrub_enable=1;
            accepted=0;completed=0;total_latency=0;max_latency=0;
            client_start=cycle_count+1;max_host_wait=0;wait_total=0;perf_active=1;
            stop_cycle=cycle_count+2000;
            while(cycle_count<stop_cycle) @(negedge clk);
            perf_active=0;
            perf_scrubs=scrub_count;perf_wait=max_scrub_wait;
            if(mode==0 && perf_scrubs!=0) $fatal(1,"Foreground priority unexpectedly scrubbed");
            if(mode!=0 && perf_scrubs==0) $fatal(1,"Scrub starvation in fair mode");
            if(mode==2 && perf_wait>22) $fatal(1,"Bounded-wait limit exceeded with ready consumer: %0d",perf_wait);
            $fdisplay(perf_fd,"%0d,2000,%0d,%0d,%0d,%0d,%0d,%0f,%0d,%0f,%0d",mode,accepted,completed,perf_scrubs,perf_wait,debug_scrub_age,real'(wait_total)/accepted,max_host_wait,real'(total_latency)/completed,max_latency);
            req_valid=0;rsp_ready=1;scrub_enable=0;
        end
        fd=$fopen("controller_summary.txt","w");
        $fdisplay(fd,"PASS checks=%0d single_bit_writebacks=%0d double_bit_pairs=%0d random_write_read_pairs=%0d clean_mbist=1 injected_mbist=1 arbitration_modes=3",checks,single_cases,double_cases,random_pairs);
        $fclose(fd);$fclose(perf_fd);$fclose(trace_fd);
        $display("CONTROLLER_TEST_PASS checks=%0d",checks);$finish;
    end
    initial begin #3000000;$fatal(1,"Watchdog timeout state=%0d",debug_state);end
endmodule
