`timescale 1ns/1ps
// ACX720 original/V2 board: 50 MHz, active-low S4 reset, CH340 UART, active-high LEDs.
// Binary request/response packets have 16 bytes and XOR checksum. See README.
module acx720_ecc_top #(parameter CLK_HZ=50000000,BAUD=115200,ENABLE_PROGRESS=1,PROGRESS_STYLE=3)(
    input wire clk,reset_n,uart_rx,
    output wire uart_tx,
    output wire [7:0] led
);
    (* ASYNC_REG="TRUE" *) reg [1:0] reset_sync;
    always @(posedge clk or negedge reset_n)
        if(!reset_n)reset_sync<=0;else reset_sync<={reset_sync[0],1'b1};
    wire rst_n=reset_sync[1];
    wire rx_valid,rx_error,tx_ready;
    wire [7:0] rx_data;
    wire tx_valid;
    wire [7:0] tx_data;
    uart_rx_byte #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) rx_unit(.clk(clk),.rst_n(rst_n),.rx(uart_rx),.valid(rx_valid),.data(rx_data),.framing_error(rx_error));
    uart_tx_byte #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) tx_unit(.clk(clk),.rst_n(rst_n),.valid(tx_valid),.data(tx_data),.ready(tx_ready),.tx(uart_tx));
    localparam RECEIVE=0,DISPATCH=1,HOST_REQ=2,HOST_WAIT=3,BUILD=4,SEND=5,BENCH_REQ=6,BENCH_WAIT=7;
    reg [3:0] state;
    reg [7:0] packet[0:15],reply[0:15];
    reg [4:0] rx_index,tx_index;
    reg [7:0] rx_checksum;
    reg [31:0] rx_timeout;
    reg [7:0] response_status;
    reg [31:0] response_data;
    reg [38:0] response_raw;
    reg protocol_error;
    reg scrub_enable;
    reg [1:0] scrub_mode;
    reg [15:0] scrub_interval,scrub_limit;
    reg [31:0] scrub_budget;
    reg scrub_feedback_enable,scrub_guard_enable;
    wire req_ready,rsp_valid;
    wire [31:0] rsp_rdata;
    wire [38:0] rsp_raw;
    wire [2:0] rsp_status;
    wire bist_ready,initialized,bist_busy,bist_done,bist_fail;
    reg bist_start;
    wire [7:0] bist_fail_addr,last_error_addr;
    wire [2:0] bist_fail_phase;
    wire [31:0] bist_operations,ce_count,ue_count,scrub_count,repair_count,host_count,max_scrub_wait;
    wire [3:0] debug_state;
    wire [31:0] debug_scrub_age;
    wire debug_scrub_pending;
    wire debug_scrub_complete,debug_progress_urgent;
    wire [7:0] debug_scrub_addr;
    wire [31:0] scan_rounds,scan_last_cycles,scan_max_cycles,scan_deadline_misses,debug_scan_elapsed;
    wire [8:0] debug_scan_words;
    reg [15:0] bench_length,bench_done;
    reg [31:0] bench_cycles,bench_scrub_base;
    wire bench_active=(state==BENCH_REQ || state==BENCH_WAIT);
    wire req_valid=state==HOST_REQ || state==BENCH_REQ;
    wire rsp_ready=state==HOST_WAIT || state==BENCH_WAIT;
    wire [1:0] req_op=bench_active ? 2'd0 : packet[1][1:0];
    wire [7:0] req_addr=bench_active ? bench_done[7:0] : packet[3];
    wire [31:0] req_wdata={packet[8],packet[7],packet[6],packet[5]};
    wire [38:0] req_fault_mask={packet[9][6:0],packet[8],packet[7],packet[6],packet[5]};
    wire [3:0] req_wstrb=packet[13][3:0];
    ecc_mem_ctrl #(.ENABLE_PROGRESS(ENABLE_PROGRESS),.PROGRESS_STYLE(PROGRESS_STYLE)) memory_system(
        .clk(clk),.rst_n(rst_n),.req_valid(req_valid),.req_ready(req_ready),.req_op(req_op),.req_addr(req_addr),
        .req_wdata(req_wdata),.req_wstrb(req_wstrb),.req_fault_mask(req_fault_mask),
        .rsp_valid(rsp_valid),.rsp_ready(rsp_ready),.rsp_rdata(rsp_rdata),.rsp_raw(rsp_raw),.rsp_status(rsp_status),
        .scrub_enable(scrub_enable),.scrub_mode(scrub_mode),.scrub_interval(scrub_interval),.scrub_limit(scrub_limit),
        .scrub_budget(scrub_budget),.scrub_feedback_enable(scrub_feedback_enable),.scrub_guard_enable(scrub_guard_enable),
        .bist_start(bist_start),.bist_ready(bist_ready),.initialized(initialized),.bist_busy(bist_busy),
        .bist_done(bist_done),.bist_fail(bist_fail),.bist_fail_addr(bist_fail_addr),.bist_fail_phase(bist_fail_phase),
        .bist_operations(bist_operations),.ce_count(ce_count),.ue_count(ue_count),.scrub_count(scrub_count),
        .repair_count(repair_count),.host_count(host_count),.last_error_addr(last_error_addr),
        .max_scrub_wait(max_scrub_wait),.debug_state(debug_state),.debug_scrub_age(debug_scrub_age),
        .debug_scrub_pending(debug_scrub_pending),.debug_scrub_complete(debug_scrub_complete),
        .debug_scrub_addr(debug_scrub_addr),.debug_progress_urgent(debug_progress_urgent),
        .scan_rounds(scan_rounds),.scan_last_cycles(scan_last_cycles),.scan_max_cycles(scan_max_cycles),
        .scan_deadline_misses(scan_deadline_misses),.debug_scan_elapsed(debug_scan_elapsed),.debug_scan_words(debug_scan_words)
    );
    assign led={protocol_error,bist_fail,bist_busy,(ue_count!=0),(ce_count!=0),scrub_enable,initialized,rsp_valid};
    assign tx_valid=state==SEND && tx_index<16;
    assign tx_data=reply[tx_index[3:0]];
    integer i;
    reg [7:0] checksum;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n)begin
            state<=RECEIVE;rx_index<=0;tx_index<=0;rx_checksum<=0;rx_timeout<=0;
            response_status<=0;response_data<=0;response_raw<=0;protocol_error<=0;
            scrub_enable<=0;scrub_mode<=2;scrub_interval<=63;scrub_limit<=32;bist_start<=0;
            scrub_budget<=4096;scrub_feedback_enable<=1;scrub_guard_enable<=1;
            bench_length<=0;bench_done<=0;bench_cycles<=0;bench_scrub_base<=0;
            for(i=0;i<16;i=i+1)begin packet[i]<=0;reply[i]<=0;end
        end else begin
            bist_start<=0;
            if(rx_error)protocol_error<=1;
            if(bench_active)bench_cycles<=bench_cycles+1'b1;
            case(state)
                RECEIVE: begin
                    if(rx_index!=0) begin
                        if(rx_timeout>=CLK_HZ/10)begin rx_index<=0;rx_checksum<=0;rx_timeout<=0;protocol_error<=1;end
                        else rx_timeout<=rx_timeout+1'b1;
                    end
                    if(rx_valid) begin
                        rx_timeout<=0;
                        if(rx_index==0)begin
                            if(rx_data==8'ha5)begin packet[0]<=rx_data;rx_checksum<=rx_data;rx_index<=1;end
                        end else begin
                            packet[rx_index[3:0]]<=rx_data;
                            if(rx_index==15)begin
                                rx_index<=0;response_status<=(rx_checksum==rx_data)?0:8'h40;
                                if(rx_checksum!=rx_data)protocol_error<=1;
                                state<=DISPATCH;
                            end else begin rx_checksum<=rx_checksum^rx_data;rx_index<=rx_index+1'b1;end
                        end
                    end
                end
                DISPATCH: begin
                    response_data<=0;response_raw<=0;
                    if(response_status!=0)state<=BUILD;
                    else case(packet[1])
                        0,1,2,3: if(packet[4]!=0)begin response_status<=8'h80;state<=BUILD;end
                                 else state<=HOST_REQ;
                        8'h10:begin
                            case(packet[3])
                                0:response_data<=ce_count;
                                1:response_data<=ue_count;
                                2:response_data<=scrub_count;
                                3:response_data<=repair_count;
                                4:response_data<=host_count;
                                5:response_data<=max_scrub_wait;
                                6:response_data<=bist_operations;
                                7:response_data<={24'b0,last_error_addr};
                                8:response_data<={24'b0,bist_fail_addr};
                                9:response_data<=scan_rounds;
                                10:response_data<=scan_last_cycles;
                                11:response_data<=scan_max_cycles;
                                12:response_data<=scan_deadline_misses;
                                13:response_data<=debug_scan_elapsed;
                                14:response_data<={23'b0,debug_scan_words};
                                15:response_data<=scrub_budget;
                                16:response_data<={30'b0,scrub_guard_enable,scrub_feedback_enable};
                                17:response_data<=PROGRESS_STYLE;
                                default:response_status<=8'h80;
                            endcase
                            state<=BUILD;
                        end
                        8'h20:begin
                            if(packet[5][7:3]!=0 || (!ENABLE_PROGRESS && packet[5][2:1]==3))response_status<=8'h80;
                            else begin
                                scrub_enable<=packet[5][0];scrub_mode<=packet[5][2:1];
                                scrub_interval<={packet[7],packet[6]};scrub_limit<={packet[9],packet[8]};
                            end
                            state<=BUILD;
                        end
                        8'h21:begin
                            if(bist_ready)begin bist_start<=1;state<=BUILD;end
                            else begin response_status<=8'h80;state<=BUILD;end
                        end
                        8'h22:begin
                            // Budget is little endian in payload[31:0]; payload byte 4
                            // carries independent feedback/guard enables for ablation.
                            if(!ENABLE_PROGRESS || {packet[8],packet[7],packet[6],packet[5]}==0 ||
                               packet[9][7:2]!=0 || packet[10]!=0 || packet[11]!=0 || packet[12]!=0)
                                response_status<=8'h80;
                            else begin
                                scrub_budget<={packet[8],packet[7],packet[6],packet[5]};
                                scrub_feedback_enable<=packet[9][0];scrub_guard_enable<=packet[9][1];
                            end
                            state<=BUILD;
                        end
                        8'h30:begin
                            if(!initialized || bist_busy || {packet[6],packet[5]}==0) begin response_status<=8'h80;state<=BUILD;end
                            else begin
                                bench_length<={packet[6],packet[5]};bench_done<=0;bench_cycles<=0;
                                bench_scrub_base<=scrub_count;state<=BENCH_REQ;
                            end
                        end
                        default:begin response_status<=8'h80;state<=BUILD;end
                    endcase
                end
                HOST_REQ:if(req_ready)state<=HOST_WAIT;
                HOST_WAIT:if(rsp_valid)begin
                    response_data<=rsp_rdata;response_raw<=rsp_raw;response_status<={5'b0,rsp_status};state<=BUILD;
                end
                BENCH_REQ:if(req_ready)state<=BENCH_WAIT;
                BENCH_WAIT:if(rsp_valid)begin
                    if(rsp_status[1])response_status<=response_status|8'h02;
                    bench_done<=bench_done+1'b1;
                    if(bench_done+1'b1==bench_length)begin
                        response_data<=bench_cycles+1'b1;response_raw<={7'b0,(scrub_count-bench_scrub_base)};state<=BUILD;
                    end else state<=BENCH_REQ;
                end
                BUILD:begin
                    reply[0]<=8'h5a;reply[1]<=packet[1];reply[2]<=packet[2];reply[3]<=response_status;
                    reply[4]<=response_data[7:0];reply[5]<=response_data[15:8];reply[6]<=response_data[23:16];reply[7]<=response_data[31:24];
                    reply[8]<=response_raw[7:0];reply[9]<=response_raw[15:8];reply[10]<=response_raw[23:16];reply[11]<=response_raw[31:24];reply[12]<={1'b0,response_raw[38:32]};
                    reply[13]<={3'b0,scrub_enable,bist_fail,bist_done,bist_busy,initialized};reply[14]<={5'b0,bist_fail_phase};
                    checksum=8'h5a^packet[1]^packet[2]^response_status;
                    for(i=0;i<4;i=i+1)checksum=checksum^response_data[i*8+:8];
                    for(i=0;i<4;i=i+1)checksum=checksum^response_raw[i*8+:8];
                    checksum=checksum^{1'b0,response_raw[38:32]}^{3'b0,scrub_enable,bist_fail,bist_done,bist_busy,initialized}^{5'b0,bist_fail_phase};
                    reply[15]<=checksum;tx_index<=0;state<=SEND;
                end
                SEND:if(tx_index==16)begin if(tx_ready)state<=RECEIVE;end
                     else if(tx_ready)tx_index<=tx_index+1'b1;
                default:state<=RECEIVE;
            endcase
        end
    end
endmodule
