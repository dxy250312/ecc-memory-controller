// Shortened extended Hamming (39,32). Positions 1..38 contain six
// Hamming parity bits at powers of two; bit 38 is overall even parity.
function [38:0] ecc_encode;
    input [31:0] data;
    reg [38:0] code;
    reg parity;
    integer pos, bit_index, p;
    begin
        code = 0; bit_index = 0;
        for (pos=1; pos<=38; pos=pos+1)
            if ((pos & (pos-1)) != 0) begin
                code[pos-1] = data[bit_index]; bit_index = bit_index+1;
            end
        for (p=0; p<6; p=p+1) begin
            parity = 0;
            for (pos=1; pos<=38; pos=pos+1)
                if ((pos & (1<<p)) != 0) parity = parity ^ code[pos-1];
            code[(1<<p)-1] = parity;
        end
        code[38] = ^code[37:0];
        ecc_encode = code;
    end
endfunction
