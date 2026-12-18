`timescale 1ns/1ps
module ecc32_decode (
    input wire [38:0] code,
    output reg [31:0] data,
    output reg [38:0] corrected,
    output reg ce, ue,
    output reg [5:0] syndrome
);
    integer pos, p, bit_index;
    reg overall;
    always @* begin
        syndrome=0;
        for (p=0; p<6; p=p+1)
            for (pos=1; pos<=38; pos=pos+1)
                if ((pos & (1<<p)) != 0)
                    syndrome[p] = syndrome[p] ^ code[pos-1];
        overall=^code;
        corrected=code; ce=0; ue=0;
        if (overall) begin
            if (syndrome==0) begin corrected[38]=~code[38]; ce=1; end
            else if (syndrome<=38) begin
                corrected[syndrome-1]=~code[syndrome-1]; ce=1;
            end else ue=1;
        end else if (syndrome!=0) ue=1;
        data=0; bit_index=0;
        for (pos=1; pos<=38; pos=pos+1)
            if ((pos & (pos-1)) != 0) begin
                data[bit_index]=corrected[pos-1]; bit_index=bit_index+1;
            end
    end
endmodule
