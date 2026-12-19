`timescale 1ns/1ps

// Functional test of pot3_mac_requant. Weights are applied as (sign, left shift); there is no zero weight.
module tb_func_pot_3bit;

    localparam DESIGN_NAME  = "PoT 0-7";
    localparam int ACC_WIDTH    = 24;
    localparam int ACT_MAX      = 255;
    localparam int OUT_MAX      = 255;
    localparam int MAX_WEIGHT   = 128;
    localparam int MAX_SHIFT    = 31;
    localparam int LATENCY      = 2;
    localparam bit TIE_EVEN     = 0;
    localparam bit USE_SHIFT    = 1;
    localparam bit INT8_WEIGHTS = 0;
    localparam bit SV_DESIGN    = 1;

    `include "func_common.svh"

    logic                        weight_sign  [0:N-1];
    logic        [2:0]           weight_shift [0:N-1];
    logic signed [ACC_WIDTH-1:0] bias_port;
    logic        [4:0]           shift_port;
    logic        [7:0]           out_hi_port;

    task automatic apply_config();
        for (int i = 0; i < N; i++) begin
            weight_sign[i]  = (w[i] < 0);
            weight_shift[i] = $clog2((w[i] < 0) ? -w[i] : w[i]);
        end
        bias_port   = bias;
        shift_port  = shift;
        out_hi_port = out_hi;
    endtask

    pot3_mac_requant dut (
        .clk(clk), .rst(rst), .din_valid(din_valid), .activation(activation),
        .weight_sign(weight_sign), .weight_shift(weight_shift),
        .bias(bias_port), .requant_shift(shift_port), .out_hi(out_hi_port),
        .activation_output(dout), .activation_valid(dout_valid));

    assign mac_out   = dut.mac_result;
    assign mac_valid = dut.mac_valid;

endmodule
