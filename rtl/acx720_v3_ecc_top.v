`timescale 1ns/1ps
// ACX720-V3, XC7A35T-FGG484. Pins independently checked against vendor V3 examples.
// LED0 shows initialization. All detailed status remains available over UART.
module acx720_v3_ecc_top (
    input wire clk,
    input wire reset_n,
    input wire uart_rx,
    output wire uart_tx,
    output wire led0
);
    wire [7:0] status_leds;
    acx720_ecc_top #(.CLK_HZ(50000000), .BAUD(115200),
                    .ENABLE_PROGRESS(1), .PROGRESS_STYLE(3)) controller (
        .clk(clk), .reset_n(reset_n), .uart_rx(uart_rx),
        .uart_tx(uart_tx), .led(status_leds)
    );
    assign led0 = status_leds[1];
endmodule
