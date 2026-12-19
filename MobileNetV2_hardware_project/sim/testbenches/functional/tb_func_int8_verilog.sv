`timescale 1ns/1ps

// Functional test of int8_mac_requant
module tb_func_int8_verilog;

    localparam DESIGN_NAME  = "INT8 Verilog";
    localparam int ACC_WIDTH    = 24;
    localparam int ACT_MAX      = 255;
    localparam int OUT_MAX      = 255;
    localparam int MAX_WEIGHT   = 127;
    localparam int MAX_SHIFT    = 30;
    localparam int LATENCY      = 2;
    localparam bit TIE_EVEN     = 0;
    localparam bit USE_SHIFT    = 0;
    localparam bit INT8_WEIGHTS = 1;
    localparam bit SV_DESIGN    = 1;

    `include "func_common.svh"

    logic signed [7:0]           weight [0:N-1];
    logic signed [ACC_WIDTH-1:0] bias_port;
    logic signed [31:0]          scale_port;
    logic        [7:0]           out_hi_port;

    task automatic apply_config();
        for (int i = 0; i < N; i++) weight[i] = w[i];
        bias_port   = bias;
        scale_port  = scale;
        out_hi_port = out_hi;
    endtask

    int8_mac_requant dut (
        .clk(clk), .rst(rst), .din_valid(din_valid), .activation(activation), .weight(weight),
        .bias(bias_port), .requant_scale(scale_port), .out_hi(out_hi_port),
        .activation_output(dout), .activation_valid(dout_valid));

    assign mac_out   = dut.mac_result;
    assign mac_valid = dut.mac_valid;

endmodule
