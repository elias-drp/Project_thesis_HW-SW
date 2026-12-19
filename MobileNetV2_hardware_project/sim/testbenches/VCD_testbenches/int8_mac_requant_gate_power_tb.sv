`timescale 1ns/1ps

// Gate-level power testbench: int8_mac_requant
module tb_int8_mac_requant_gate;

    localparam int ACT_MAX    = 255;
    localparam int GAP_CYCLES = 0;

    `include "power_stimulus.svh"

    logic signed [7:0]  weight [0:N-1];
    logic signed [23:0] bias;
    logic signed [31:0] requant_scale;
    logic        [7:0]  out_hi = OUT_HI;

    // Gate-level netlist: array ports are flattened to name_i_
    int8_mac_requant dut (
        .clk(clk), .rst(rst), .din_valid(din_valid),
        .activation_0_(activation[0]), .activation_1_(activation[1]), .activation_2_(activation[2]), .activation_3_(activation[3]), .activation_4_(activation[4]), .activation_5_(activation[5]), .activation_6_(activation[6]), .activation_7_(activation[7]), .activation_8_(activation[8]),
        .weight_0_(weight[0]), .weight_1_(weight[1]), .weight_2_(weight[2]), .weight_3_(weight[3]), .weight_4_(weight[4]), .weight_5_(weight[5]), .weight_6_(weight[6]), .weight_7_(weight[7]), .weight_8_(weight[8]),
        .bias(bias), .requant_scale(requant_scale), .out_hi(out_hi),
        .activation_output(dout), .activation_valid(dout_valid)
    );

    task set_params();
        for (int i = 0; i < N; i++) weight[i] = int8_weight(w_src[i]);
        bias          = bias_src;
        requant_scale = int8_scale();
    endtask

    function automatic int expected_output();
        longint sum;
        sum = bias;
        for (int i = 0; i < N; i++) sum += longint'(activation[i]) * longint'(weight[i]);
        return clip((sum * requant_scale + (64'sd1 <<< 30)) >>> 31, out_hi);
    endfunction

    task start_vcd();
        $dumpfile("../../sim/vcd/int8_mac_requant_gate.vcd");
        $dumpvars(0, tb_int8_mac_requant_gate);
    endtask

endmodule
