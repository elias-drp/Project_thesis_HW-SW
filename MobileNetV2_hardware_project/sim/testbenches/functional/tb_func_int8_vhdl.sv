`timescale 1ns/1ps

// Functional test of the INT8 VHDL design: mac_bias and mac_req (through vhdl_func_wrapper.vhd).
module tb_func_int8_vhdl;

    localparam DESIGN_NAME  = "INT8 VHDL";
    localparam int ACC_WIDTH    = 20;
    localparam int ACT_MAX      = 127;          // signed 8-bit activations
    localparam int OUT_MAX      = 127;
    localparam int MAX_WEIGHT   = 127;
    localparam int MAX_SHIFT    = 30;
    localparam int LATENCY      = 10;
    localparam bit TIE_EVEN     = 1;
    localparam bit USE_SHIFT    = 0;
    localparam bit INT8_WEIGHTS = 1;
    localparam bit SV_DESIGN    = 0;

    `include "func_common.svh"

    logic [8*N-1:0] act_flat;
    logic [8*N-1:0] weight_flat;
    logic [19:0]    bias_port;
    logic [31:0]    scale_port;
    wire  [20:0]    sum21;
    assign mac_out = $signed(sum21);

    for (genvar i = 0; i < N; i++) begin : g_flat
        assign act_flat[8*i +: 8] = activation[i];
    end

    task automatic apply_config();
        for (int i = 0; i < N; i++) weight_flat[8*i +: 8] = w[i];
        bias_port  = bias;
        scale_port = scale;
    endtask

    vhdl_func_wrapper u_dut (
        .clk(clk), .rst(rst), .din_valid(din_valid), .act_flat(act_flat), .weight_flat(weight_flat),
        .bias(bias_port), .scalar(scale_port), .mac_out(sum21), .mac_valid(mac_valid),
        .dout(dout), .dout_valid(dout_valid));

endmodule
