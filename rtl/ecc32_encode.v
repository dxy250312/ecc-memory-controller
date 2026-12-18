`timescale 1ns/1ps
module ecc32_encode(input wire [31:0] data, output wire [38:0] code);
    `include "ecc32_functions.vh"
    assign code=ecc_encode(data);
endmodule
