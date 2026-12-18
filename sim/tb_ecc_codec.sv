`timescale 1ns/1ps
module tb_ecc_codec;
    reg [31:0] source;
    wire [38:0] encoded;
    reg [38:0] received;
    wire [31:0] data;
    wire [38:0] corrected;
    wire ce,ue;
    wire [5:0] syndrome;
    ecc32_encode enc(.data(source),.code(encoded));
    ecc32_decode dec(.code(received),.data(data),.corrected(corrected),.ce(ce),.ue(ue),.syndrome(syndrome));
    integer i,j,k,p,pos,bit_index,checks=0,fd;
    reg parity;
    reg [31:0] rng=32'h8badf00d;
    function [31:0] random_step(input [31:0] x);
        reg [31:0] y;
        begin y=x^(x<<13);y=y^(y>>17);random_step=y^(y<<5);end
    endfunction
    initial begin
        source=1;#1;
        if(encoded!==39'h4000000007) $fatal(1,"Known encoding for data=1 failed");
        for(k=0;k<64;k=k+1) begin
            rng=random_step(rng);source=(k==0)?0:((k==1)?32'hffffffff:rng);#1;
            // Independent parity equations and systematic bit placement.
            if(^encoded) $fatal(1,"Overall parity is not even");
            bit_index=0;
            for(pos=1;pos<=38;pos=pos+1) if((pos&(pos-1))!=0) begin
                if(encoded[pos-1]!==source[bit_index]) $fatal(1,"Data position mismatch");
                bit_index=bit_index+1;
            end
            for(p=0;p<6;p=p+1) begin
                parity=0;
                for(pos=1;pos<=38;pos=pos+1) if((pos&(1<<p))!=0) parity=parity^encoded[pos-1];
                if(parity) $fatal(1,"Hamming parity equation failed");
            end
            received=encoded;#1;
            if(data!==source || ce || ue) $fatal(1,"Clean roundtrip failed");checks=checks+1;
            for(i=0;i<39;i=i+1) begin
                received=encoded^(39'b1<<i);#1;
                if(data!==source || corrected!==encoded || !ce || ue)
                    $fatal(1,"Single-bit correction failed k=%0d bit=%0d",k,i);
                checks=checks+1;
                for(j=i+1;j<39;j=j+1) begin
                    received=encoded^(39'b1<<i)^(39'b1<<j);#1;
                    if(!ue || ce || corrected!==received)
                        $fatal(1,"Double-bit detection failed k=%0d i=%0d j=%0d",k,i,j);
                    checks=checks+1;
                end
            end
        end
        fd=$fopen("codec_summary.txt","w");
        $fdisplay(fd,"PASS vectors=64 clean=64 single_bit_cases=2496 double_bit_cases=47424 total=%0d",checks);
        $fclose(fd);$display("CODEC_TEST_PASS checks=%0d",checks);$finish;
    end
endmodule
