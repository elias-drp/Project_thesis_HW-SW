`timescale 1ns/1ps

// Gate-level power testbench: mac_req (INT8 VHDL). No parameter registers in that design, so the pipeline is drained between sets.
module tb_vhdl_mac_req_gate;

    localparam int ACT_MAX    = 127;
    localparam int GAP_CYCLES = 12;

    `include "power_stimulus.svh"

    logic signed [7:0]  weight [0:N-1];
    logic signed [19:0] bias;
    logic signed [31:0] scalar;

    // Gate-level netlist: array ports are flattened to name_i_
    mac_req dut (
        .clk(clk), .rst(rst), .din_valid(din_valid),
        .din_act_8_(activation[8]),
        .din_act_7_(activation[7]),
        .din_act_6_(activation[6]),
        .din_act_5_(activation[5]),
        .din_act_4_(activation[4]),
        .din_act_3_(activation[3]),
        .din_act_2_(activation[2]),
        .din_act_1_(activation[1]),
        .din_act_0_(activation[0]),
        .din_weight_8_(weight[8]),
        .din_weight_7_(weight[7]),
        .din_weight_6_(weight[6]),
        .din_weight_5_(weight[5]),
        .din_weight_4_(weight[4]),
        .din_weight_3_(weight[3]),
        .din_weight_2_(weight[2]),
        .din_weight_1_(weight[1]),
        .din_weight_0_(weight[0]),
        .bias(bias), .scalar(scalar),
        .dout(dout),
        .dout_valid(dout_valid)
    );

    task set_params();
        for (int i = 0; i < N; i++) weight[i] = int8_weight(w_src[i]);
        bias   = bias_src;
        scalar = int8_scale();
    endtask

    // This design rounds ties to even and saturates at 127
    function automatic int expected_output();
        longint sum, p, q, rem;
        sum = bias;
        for (int i = 0; i < N; i++) sum += longint'(activation[i]) * longint'(weight[i]);
        p   = sum * scalar;
        q   = p >>> 31;
        rem = p - (q <<< 31);
        if (rem > (64'sd1 <<< 30) || (rem == (64'sd1 <<< 30) && q[0])) q++;
        return clip(q, 127);
    endfunction

    task start_vcd();
        $dumpfile("../../sim/vcd/mac_req_vhdl_gate.vcd");
        $dumpvars(0, tb_vhdl_mac_req_gate);
    endtask

endmodule
