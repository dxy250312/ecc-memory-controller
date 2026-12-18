`timescale 1ns/1ps
module tb_acx720_uart;
    localparam BIT_NS=160;
    reg clk=0;always #10 clk=~clk;
    reg reset_n=0,uart_rx=1;
    wire uart_tx;
    wire [7:0] led;
    acx720_ecc_top #(.CLK_HZ(800000),.BAUD(100000)) dut(.*);
    reg [7:0] bytes[0:1023],request[0:15],response[0:15],value;
    integer received=0,base_index,checks=0,i,j,fd;
    reg [7:0] seq=0,checksum;
    reg [31:0] data;
    reg [38:0] raw;
    // Independent bit-level UART decoder, rather than reusing DUT RX logic.
    initial forever begin
        @(negedge uart_tx);#(BIT_NS/2);
        if(uart_tx!==0)$fatal(1,"Bad UART start");
        for(integer b=0;b<8;b=b+1)begin #(BIT_NS);value[b]=uart_tx;end
        #(BIT_NS);if(uart_tx!==1)$fatal(1,"Bad UART stop");
        bytes[received]=value;received=received+1;
    end
    task send_byte(input [7:0] v);
        begin
            uart_rx=0;#(BIT_NS);
            for(integer b=0;b<8;b=b+1)begin uart_rx=v[b];#(BIT_NS);end
            uart_rx=1;#(BIT_NS);
        end
    endtask
    task command(input [7:0] cmd,input [15:0] address,input [63:0] payload,input [3:0] mask,input bit bad_checksum);
        begin
            @(negedge clk);base_index=received;
            request[0]=8'ha5;request[1]=cmd;request[2]=seq;request[3]=address[7:0];request[4]=address[15:8];
            for(integer b=0;b<8;b=b+1)request[5+b]=payload[b*8+:8];
            request[13]={4'b0,mask};request[14]=0;checksum=0;
            for(integer b=0;b<15;b=b+1)checksum=checksum^request[b];
            request[15]=checksum^(bad_checksum ? 8'h01 : 8'h00);
            for(integer b=0;b<16;b=b+1)send_byte(request[b]);
            wait(received>=base_index+16);#20;
            for(integer b=0;b<16;b=b+1)response[b]=bytes[base_index+b];
            checksum=0;for(integer b=0;b<15;b=b+1)checksum=checksum^response[b];
            if(response[0]!==8'h5a || response[1]!==cmd || response[2]!==seq || response[15]!==checksum)
                $fatal(1,"Response framing/checksum mismatch cmd=%h seq=%h",cmd,seq);
            data={response[7],response[6],response[5],response[4]};
            raw={response[12][6:0],response[11],response[10],response[9],response[8]};
            seq=seq+1'b1;checks=checks+1;
            repeat(12)@(negedge clk);
        end
    endtask
    initial begin
        repeat(5)@(negedge clk);reset_n=1;
        wait(led[1]);
        command(1,9,64'h12345678,15,0);if(response[3])$fatal(1,"UART write failed");
        command(0,9,0,15,0);if(data!==32'h12345678 || response[3])$fatal(1,"UART read failed");
        command(1,9,64'haabbccdd,5,0);
        command(0,9,0,15,0);if(data!==32'h12bb56dd)$fatal(1,"UART masked write failed");
        command(2,9,64'h4,0,0);
        command(3,9,0,0,0);if(response[3]!==1)$fatal(1,"UART raw peek failed");
        command(0,9,0,0,0);if(data!==32'h12bb56dd || response[3]!==1)$fatal(1,"UART correction failed");
        command(0,9,0,0,0);if(response[3])$fatal(1,"UART repair not committed");
        command(2,9,64'h3,0,0);
        command(1,9,0,1,0);if(response[3]!==6)$fatal(1,"UART UE partial write not rejected");
        command(1,9,64'h12345678,15,0);
        command(0,256,0,0,0);if(response[3]!==8'h80)$fatal(1,"Address range check missing");
        command(1,9,0,15,1);if(response[3]!==8'h40)$fatal(1,"Bad checksum executed");
        command(0,9,0,0,0);if(data!==32'h12345678)$fatal(1,"Rejected packet altered memory");
        // Bounded scrub, interval=0, limit=16: payload bytes 05 00 00 10 00.
        command(8'h20,0,64'h0000000010000005,0,0);if(response[3])$fatal(1,"Scrub config failed");
        command(2,21,64'h100,0,0);
        repeat(2000)@(negedge clk);
        command(3,21,0,0,0);if(response[3])$fatal(1,"UART background scrub failed");
        command(8'h30,0,64'd64,0,0);
        if(response[3] || data<64*4 || raw==0)$fatal(1,"Board benchmark failed");
        command(8'h20,0,0,0,0);
        // Progress configuration and readback. Rejected packets must preserve it.
        command(8'h22,0,64'h0000000300000400,0,0);if(response[3])$fatal(1,"Progress budget config failed");
        command(8'h10,15,0,0,0);if(data!=1024)$fatal(1,"Progress budget readback failed");
        command(8'h10,16,0,0,0);if(data!=3)$fatal(1,"Progress flags readback failed");
        command(8'h10,17,0,0,0);if(data!=3)$fatal(1,"Grouped deadline policy readback failed");
        command(8'h22,0,64'h0000000300000000,0,0);if(response[3]!==8'h80)$fatal(1,"Zero progress budget accepted");
        command(8'h10,15,0,0,0);if(data!=1024)$fatal(1,"Rejected budget changed configuration");
        command(8'h22,0,64'h0000000400000800,0,0);if(response[3]!==8'h80)$fatal(1,"Reserved progress flag accepted");
        command(8'h10,16,0,0,0);if(data!=3)$fatal(1,"Rejected flags changed configuration");
        // Select mode 3 with interval 0 and wait guard 64, then exercise traffic.
        command(8'h20,0,64'h0000000040000007,0,0);if(response[3])$fatal(1,"Progress mode rejected");
        command(8'h30,0,64'd1024,0,0);
        if(response[3] || data<1024*4 || raw==0)$fatal(1,"Progress benchmark failed");
        command(8'h10,9,0,0,0);if(data==0)$fatal(1,"Scan round statistics missing");
        command(8'h10,10,0,0,0);if(data==0)$fatal(1,"Scan duration statistics missing");
        // Both ablation switches are independently addressable, including both off.
        command(8'h22,0,64'h0000000200001000,0,0);if(response[3])$fatal(1,"Guard-only ablation rejected");
        command(8'h10,16,0,0,0);if(data!=2)$fatal(1,"Guard-only flags wrong");
        command(8'h22,0,64'h0000000100001000,0,0);if(response[3])$fatal(1,"Feedback-only ablation rejected");
        command(8'h10,16,0,0,0);if(data!=1)$fatal(1,"Feedback-only flags wrong");
        command(8'h22,0,64'h0000000000001000,0,0);if(response[3])$fatal(1,"Both-off ablation rejected");
        command(8'h10,16,0,0,0);if(data!=0)$fatal(1,"Both-off flags wrong");
        command(8'h20,0,0,0,0);
        command(8'h21,0,0,0,0);if(response[3])$fatal(1,"UART BIST start failed");
        wait(dut.bist_done);
        command(8'h10,6,0,0,0);
        if(data!=2560 || !response[13][2] || response[13][3])$fatal(1,"UART BIST status failed");
        // Invalid operation and reserved configuration bits must be rejected.
        command(8'h99,0,0,0,0);if(response[3]!==8'h80)$fatal(1,"Invalid command accepted");
        command(8'h20,0,8,0,0);if(response[3]!==8'h80)$fatal(1,"Reserved scrub config accepted");
        fd=$fopen("uart_summary.txt","w");$fdisplay(fd,"PASS uart_packets=%0d bit_level_8n1=1 checksum_rejection=1 invalid_address=1 benchmark=1 mbist=1 progress_mode=1 progress_budget=1 ablation_switches=1",checks);$fclose(fd);
        $display("UART_TEST_PASS packets=%0d",checks);$finish;
    end
    initial begin #5000000;$fatal(1,"UART watchdog state=%0d received=%0d",dut.state,received);end
endmodule
