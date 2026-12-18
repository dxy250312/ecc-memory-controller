`timescale 1ns/1ps
// Single-clock, atomic 32-bit ECC SRAM controller. All addresses are WORD addresses.
// Modes: 0 foreground priority; 1 alternating; 2 wait threshold; 3 scan-progress feedback.
// MBIST is destructive and exclusive. Synchronous active-low reset restarts zero initialization.
module ecc_mem_ctrl #(
    parameter AW=8,
    parameter DEPTH=(1<<AW),
    parameter ENABLE_PROGRESS=1,
    // 0 uniform; 1 round slack; 2 half-round experiment; 3 round slack + group ages.
    parameter PROGRESS_STYLE=0
) (
    input wire clk, rst_n,
    input wire req_valid,
    output wire req_ready,
    input wire [1:0] req_op, // 0 read/repair, 1 byte-masked write, 2 XOR fault, 3 raw peek
    input wire [AW-1:0] req_addr,
    input wire [31:0] req_wdata,
    input wire [3:0] req_wstrb,
    input wire [38:0] req_fault_mask,
    output wire rsp_valid,
    input wire rsp_ready,
    output reg [31:0] rsp_rdata,
    output reg [38:0] rsp_raw,
    output reg [2:0] rsp_status, // [0] corrected [1] uncorrectable [2] operation rejected
    input wire scrub_enable,
    input wire [1:0] scrub_mode,
    input wire [15:0] scrub_interval,
    input wire [15:0] scrub_limit,
    input wire [31:0] scrub_budget,
    input wire scrub_feedback_enable, scrub_guard_enable,
    input wire bist_start,
    output wire bist_ready,
    output reg initialized,
    output reg bist_busy, bist_done, bist_fail,
    output reg [AW-1:0] bist_fail_addr,
    output reg [2:0] bist_fail_phase,
    output reg [31:0] bist_operations,
    output reg [31:0] ce_count, ue_count, scrub_count, repair_count,
    output reg [31:0] host_count,
    output reg [AW-1:0] last_error_addr,
    output reg [31:0] max_scrub_wait,
    output wire [3:0] debug_state,
    output wire [31:0] debug_scrub_age,
    output wire debug_scrub_pending,
    output wire debug_scrub_complete,
    output wire [AW-1:0] debug_scrub_addr,
    output wire debug_progress_urgent,
    output reg [31:0] scan_rounds, scan_last_cycles, scan_max_cycles, scan_deadline_misses,
    output wire [31:0] debug_scan_elapsed,
    output wire [AW:0] debug_scan_words
);
    `include "ecc32_functions.vh"
    localparam INIT=0, IDLE=1, READ_ISSUE=2, EVAL=3, WRITE=4,
               RESPONSE=5, B_WRITE=6, B_READ=7, B_CHECK=8;
    reg [3:0] state;
    reg [AW-1:0] address, init_addr, scrub_addr, bist_addr;
    reg [1:0] operation;
    reg [31:0] write_data;
    reg [3:0] strobes;
    reg [38:0] fault_mask, write_code;
    reg from_scrub;
    reg [2:0] bist_phase;
    reg scrub_pending, last_was_scrub;
    reg [15:0] interval_timer;
    reg [31:0] scrub_age;
    wire ce, ue;
    reg [31:0] scan_elapsed, scan_budget;
    reg [AW:0] scan_words;
    reg scrub_epoch_valid;
    wire [31:0] scan_next_cycles=scan_elapsed==32'hffffffff ? scan_elapsed : scan_elapsed+1'b1;
    wire scan_active=initialized && scrub_enable && !bist_busy && !bist_start;
    // A completed word includes the correction write when a single-bit error was found.
    wire scrub_physical_complete=from_scrub && ((state==EVAL && !ce) || state==WRITE);
    assign debug_scrub_complete=rst_n && scan_active && scrub_epoch_valid && scrub_physical_complete;
    assign debug_scrub_addr=address;
    assign debug_scan_elapsed=scan_elapsed;
    assign debug_scan_words=scan_words;
    wire scan_end=debug_scrub_complete && scan_words==DEPTH-1;
    localparam DEBT_W=AW+34;
    generate if(ENABLE_PROGRESS) begin: progress_feedback
        // debt = elapsed * DEPTH - completed_words * latched_budget.
        // Constant additions replace a run-time multiplier or divider.
        reg signed [DEBT_W-1:0] debt;
        wire signed [DEBT_W-1:0] tick_cost=scan_elapsed==32'hffffffff ? 0 : DEPTH;
        wire signed [DEBT_W-1:0] word_credit=$signed({{(DEBT_W-32){1'b0}},scan_budget});
        // Reserve four cycles per remaining word (including a possible repair)
        // and five cycles for one non-preemptible foreground transaction.
        // This postpones forced scrubs while sufficient scan slack remains.
        wire first_checkpoint=(PROGRESS_STYLE==2) && scan_words<(DEPTH/2);
        wire [31:0] checkpoint_budget=first_checkpoint ? (scan_budget>>1) : scan_budget;
        wire [AW:0] remaining_words=(first_checkpoint ? (DEPTH/2) : DEPTH)-scan_words;
        wire [AW+2:0] remaining_work={remaining_words,2'b00};
        wire [32:0] projected_finish={1'b0,scan_elapsed}+remaining_work+33'd5;
        wire group_urgent;
        if(PROGRESS_STYLE==3) begin: group_age_guard
            // A small timestamp table preserves inspection history across scan
            // boundaries. Each group stores its FIRST completed visit, committed
            // only after the LAST word completes, so a partial group cannot erase
            // the previous deadline. No reset on the distributed timestamp RAM.
            localparam GB=(AW<4)?AW:4;
            localparam GW=(1<<GB), NG=DEPTH/GW, GIW=(AW>GB)?AW-GB:1;
            reg [31:0] active_cycles, first_visit_cycle;
            reg [NG-1:0] valid_groups;
            (* ram_style="distributed" *) reg [31:0] first_visit_stamp[0:NG-1];
            wire [GIW-1:0] next_group=scrub_addr>>GB;
            wire [GIW-1:0] completed_group=address>>GB;
            wire [31:0] previous_first=valid_groups[next_group] ? first_visit_stamp[next_group] : 32'b0;
            wire [31:0] group_age=active_cycles-previous_first;
            wire [GB:0] words_to_group_end=GW-scrub_addr[GB-1:0];
            wire [GB+2:0] group_work={words_to_group_end,2'b00};
            assign group_urgent=({1'b0,group_age}+group_work+33'd5)>={1'b0,scan_budget};
            always @(posedge clk) begin
                if(!rst_n || !scan_active) begin
                    active_cycles<=0;first_visit_cycle<=0;valid_groups<=0;
                end else begin
                    active_cycles<=active_cycles+1'b1;
                    if(debug_scrub_complete && address[GB-1:0]==0)
                        first_visit_cycle<=active_cycles;
                    if(debug_scrub_complete && address[GB-1:0]==GW-1)
                        valid_groups[completed_group]<=1'b1;
                end
            end
            always @(posedge clk)
                if(rst_n && scan_active && debug_scrub_complete && address[GB-1:0]==GW-1)
                    first_visit_stamp[completed_group]<=first_visit_cycle;
        end else begin: no_group_age_guard
            assign group_urgent=1'b0;
        end
        assign debug_progress_urgent=(PROGRESS_STYLE!=0) ?
            (scan_active && ((projected_finish>={1'b0,checkpoint_budget}) || group_urgent)) : (debt>0);
        always @(posedge clk) begin
            if(!rst_n || !scan_active || scan_end) debt<=0;
            else if(debug_scrub_complete) debt<=debt+tick_cost-word_credit;
            else debt<=debt+tick_cost;
        end
    end else begin: no_progress_feedback
        assign debug_progress_urgent=1'b0;
    end endgenerate
    wire progress_grant=(scrub_feedback_enable && debug_progress_urgent) ||
        (scrub_guard_enable && scrub_age >= {16'b0,scrub_limit});
    wire choose_scrub = scrub_enable && scrub_pending &&
        (!req_valid || (scrub_mode==1 && !last_was_scrub) ||
         (scrub_mode==2 && scrub_age >= {16'b0,scrub_limit}) ||
         (scrub_mode==3 && progress_grant));
    // A scrub already in flight may finish after disable/re-enable. Its write
    // must finish atomically, but it must not count toward the restarted scan.
    always @(posedge clk) begin
        if(!rst_n || !scan_active) scrub_epoch_valid<=0;
        else if(state==IDLE && choose_scrub && !bist_start) scrub_epoch_valid<=1;
        else if(scrub_physical_complete) scrub_epoch_valid<=0;
    end
    assign req_ready=initialized && state==IDLE && !bist_start && !choose_scrub;
    assign bist_ready=initialized && state==IDLE;
    assign rsp_valid=state==RESPONSE;
    assign debug_state=state;
    assign debug_scrub_age=scrub_age;
    assign debug_scrub_pending=scrub_pending;

    // A synchronous single-port RAM; no reset on the memory or RAM read register.
    (* ram_style="block" *) reg [38:0] memory [0:DEPTH-1];
    reg [38:0] ram_q;
    reg ram_en, ram_we;
    reg [AW-1:0] ram_addr;
    reg [38:0] ram_d;
    wire [31:0] decoded;
    wire [38:0] corrected;
    wire [5:0] syndrome;
    ecc32_decode decoder(.code(ram_q),.data(decoded),.corrected(corrected),
        .ce(ce),.ue(ue),.syndrome(syndrome));
    // Statistics are cumulative since reset. Disabling scrubbing or MBIST discards
    // the partial scan; the next scan restarts at address zero. A new budget is
    // sampled while disabled and at the next round boundary, never mid-round.
    always @(posedge clk) begin
        if(!rst_n) begin
            scan_elapsed<=0;scan_words<=0;scan_budget<=1;
            scan_rounds<=0;scan_last_cycles<=0;scan_max_cycles<=0;scan_deadline_misses<=0;
        end else if(!scan_active) begin
            scan_elapsed<=0;scan_words<=0;scan_budget<=scrub_budget==0 ? 1 : scrub_budget;
        end else if(scan_end) begin
            scan_rounds<=scan_rounds+1'b1;scan_last_cycles<=scan_next_cycles;
            if(scan_next_cycles>scan_max_cycles) scan_max_cycles<=scan_next_cycles;
            if(scan_next_cycles>scan_budget) scan_deadline_misses<=scan_deadline_misses+1'b1;
            scan_elapsed<=0;scan_words<=0;scan_budget<=scrub_budget==0 ? 1 : scrub_budget;
        end else begin
            scan_elapsed<=scan_next_cycles;
            if(debug_scrub_complete) scan_words<=scan_words+1'b1;
        end
    end
    wire bist_expect_one=(bist_phase==2 || bist_phase==4);
    wire bist_write_one=(bist_phase==1 || bist_phase==3);
    // MBIST tests all 39 physical codeword bits, including ECC storage cells.
    // Intermediate all-one words need not be valid ECC. Final phase leaves valid zero.
    wire [38:0] bist_expected=bist_expect_one ? {39{1'b1}} : 39'b0;
    function [31:0] merge_bytes;
        input [31:0] old_data, new_data;
        input [3:0] mask;
        integer byte_index;
        begin
            merge_bytes=old_data;
            for(byte_index=0;byte_index<4;byte_index=byte_index+1)
                if(mask[byte_index]) merge_bytes[byte_index*8+:8]=new_data[byte_index*8+:8];
        end
    endfunction
    always @* begin
        ram_en=0; ram_we=0; ram_addr=address; ram_d=write_code;
        case(state)
            INIT: begin ram_en=1;ram_we=1;ram_addr=init_addr;ram_d=ecc_encode(0);end
            READ_ISSUE: ram_en=1;
            WRITE: begin ram_en=1;ram_we=1;end
            B_WRITE: begin
                ram_en=1;ram_we=1;ram_addr=bist_addr;
                ram_d=bist_write_one ? {39{1'b1}} : 39'b0;
            end
            B_READ: begin ram_en=1;ram_addr=bist_addr;end
            default: begin end
        endcase
    end
    always @(posedge clk) if(ram_en) begin
        if(ram_we) memory[ram_addr]<=ram_d;
        else ram_q<=memory[ram_addr];
    end

    // Advance one March element after its per-address read/write sequence.
    task bist_advance;
        begin
            if ((bist_phase==3 || bist_phase==4) ? bist_addr==0 : bist_addr==DEPTH-1) begin
                if(bist_phase==5) begin
                    bist_busy<=0;bist_done<=1;state<=IDLE;
                end else begin
                    bist_phase<=bist_phase+1'b1;
                    bist_addr<=(bist_phase==2 || bist_phase==3) ? DEPTH-1 : 0;
                    state<=B_READ;
                end
            end else begin
                bist_addr<=(bist_phase==3 || bist_phase==4) ? bist_addr-1'b1 : bist_addr+1'b1;
                state<=(bist_phase==0) ? B_WRITE : B_READ;
            end
        end
    endtask

    // Synchronous control reset avoids asynchronously changing BRAM address pins.
    always @(posedge clk) begin
        if(!rst_n) begin
            state<=INIT;init_addr<=0;initialized<=0;address<=0;
            operation<=0;write_data<=0;strobes<=0;fault_mask<=0;write_code<=0;from_scrub<=0;
            rsp_rdata<=0;rsp_raw<=0;rsp_status<=0;
            scrub_addr<=0;scrub_pending<=0;interval_timer<=0;scrub_age<=0;last_was_scrub<=0;
            bist_busy<=0;bist_done<=0;bist_fail<=0;bist_fail_addr<=0;bist_fail_phase<=0;
            bist_operations<=0;bist_addr<=0;bist_phase<=0;
            ce_count<=0;ue_count<=0;scrub_count<=0;repair_count<=0;
            host_count<=0;last_error_addr<=0;max_scrub_wait<=0;
        end else begin
            // Pending requests are generated by cycles, not only idle cycles.
            if(!initialized || !scrub_enable || bist_busy || bist_start) begin
                scrub_pending<=0;interval_timer<=0;scrub_age<=0;scrub_addr<=0;
            end else if(scrub_pending) begin
                if(scrub_age!=32'hffffffff) scrub_age<=scrub_age+1'b1;
            end else if(interval_timer>=scrub_interval) begin
                scrub_pending<=1;scrub_age<=0;interval_timer<=0;
            end else interval_timer<=interval_timer+1'b1;

            case(state)
                INIT: if(init_addr==DEPTH-1) begin initialized<=1;state<=IDLE;end
                      else init_addr<=init_addr+1'b1;
                IDLE: begin
                    if(bist_start) begin
                        bist_busy<=1;bist_done<=0;bist_fail<=0;
                        bist_fail_addr<=0;bist_fail_phase<=0;bist_operations<=0;
                        bist_phase<=0;bist_addr<=0;state<=B_WRITE;
                    end else if(choose_scrub) begin
                        address<=scrub_addr;from_scrub<=1;state<=READ_ISSUE;
                        scrub_addr<=(scrub_addr==DEPTH-1) ? 0 : scrub_addr+1'b1;
                        scrub_pending<=0;scrub_age<=0;last_was_scrub<=1;
                        if(scrub_age>max_scrub_wait) max_scrub_wait<=scrub_age;
                    end else if(req_valid && req_ready) begin
                        host_count<=host_count+1'b1;
                        address<=req_addr;operation<=req_op;write_data<=req_wdata;
                        strobes<=req_wstrb;fault_mask<=req_fault_mask;
                        from_scrub<=0;last_was_scrub<=0;
                        rsp_rdata<=0;rsp_raw<=0;rsp_status<=0;
                        if(req_op==1 && req_wstrb==4'hf) begin
                            write_code<=ecc_encode(req_wdata);state<=WRITE;
                        end else state<=READ_ISSUE;
                    end
                end
                READ_ISSUE: state<=EVAL;
                EVAL: begin
                    if(from_scrub) begin
                        scrub_count<=scrub_count+1'b1;
                        if(ce) begin
                            ce_count<=ce_count+1'b1;repair_count<=repair_count+1'b1;
                            last_error_addr<=address;write_code<=corrected;state<=WRITE;
                        end else begin
                            if(ue) begin ue_count<=ue_count+1'b1;last_error_addr<=address;end
                            state<=IDLE;
                        end
                    end else if(operation==2) begin
                        write_code<=ram_q^fault_mask;state<=WRITE;
                    end else if(operation==3) begin
                        rsp_raw<=ram_q;rsp_rdata<=decoded;rsp_status<={1'b0,ue,ce};state<=RESPONSE;
                    end else begin
                        rsp_raw<=ram_q;rsp_rdata<=decoded;rsp_status<={1'b0,ue,ce};
                        if(ce || ue) last_error_addr<=address;
                        if(ce) ce_count<=ce_count+1'b1;
                        if(ue) ue_count<=ue_count+1'b1;
                        if(operation==1) begin
                            if(ue) begin rsp_status<=3'b110;state<=RESPONSE;end
                            else begin
                                write_code<=ecc_encode(merge_bytes(decoded,write_data,strobes));
                                if(ce) repair_count<=repair_count+1'b1;
                                state<=WRITE;
                            end
                        end else if(ce) begin
                            write_code<=corrected;repair_count<=repair_count+1'b1;state<=WRITE;
                        end else state<=RESPONSE;
                    end
                end
                WRITE: if(from_scrub) state<=IDLE;else state<=RESPONSE;
                RESPONSE: if(rsp_ready) state<=IDLE;
                B_READ: begin bist_operations<=bist_operations+1'b1;state<=B_CHECK;end
                B_CHECK: begin
                    // Compare RAW codewords so ECC correction cannot hide a fault.
                    if(ram_q!==bist_expected) begin
                        if(!bist_fail) begin bist_fail_addr<=bist_addr;bist_fail_phase<=bist_phase;end
                        bist_fail<=1;
                    end
                    if(bist_phase==5) bist_advance();else state<=B_WRITE;
                end
                B_WRITE: begin
                    bist_operations<=bist_operations+1'b1;
                    bist_advance();
                end
                default: state<=INIT;
            endcase
        end
    end
endmodule
