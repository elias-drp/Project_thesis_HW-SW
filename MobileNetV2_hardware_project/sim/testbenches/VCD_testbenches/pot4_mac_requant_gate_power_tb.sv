`timescale 1ns/1ps

// Gate-level power testbench: pot4_mac_requant (PoT 0-15)
module tb_pot4_mac_requant_gate;

    localparam int ACT_MAX    = 255;
    localparam int GAP_CYCLES = 0;

    `include "power_stimulus.svh"

    logic                      weight_sign  [0:N-1];
    logic        [3:0]         weight_shift [0:N-1];    // 15 - e
    logic signed [31:0]        bias;
    logic        [5:0]         requant_shift;
    logic        [7:0]         out_hi = OUT_HI;

    // Gate-level netlist: array ports are flattened to name_i_
    pot4_mac_requant dut (
        .clk(clk), .rst(rst), .din_valid(din_valid),
        .activation_0_(activation[0]), .activation_1_(activation[1]), .activation_2_(activation[2]), .activation_3_(activation[3]), .activation_4_(activation[4]), .activation_5_(activation[5]), .activation_6_(activation[6]), .activation_7_(activation[7]), .activation_8_(activation[8]),
        .weight_sign_0_(weight_sign[0]), .weight_sign_1_(weight_sign[1]), .weight_sign_2_(weight_sign[2]), .weight_sign_3_(weight_sign[3]), .weight_sign_4_(weight_sign[4]), .weight_sign_5_(weight_sign[5]), .weight_sign_6_(weight_sign[6]), .weight_sign_7_(weight_sign[7]), .weight_sign_8_(weight_sign[8]),
        .weight_shift_0_(weight_shift[0]), .weight_shift_1_(weight_shift[1]), .weight_shift_2_(weight_shift[2]), .weight_shift_3_(weight_shift[3]), .weight_shift_4_(weight_shift[4]), .weight_shift_5_(weight_shift[5]), .weight_shift_6_(weight_shift[6]), .weight_shift_7_(weight_shift[7]), .weight_shift_8_(weight_shift[8]),
        .bias(bias), .requant_shift(requant_shift), .out_hi(out_hi),
        .activation_output(dout), .activation_valid(dout_valid)
    );

    task set_params();
        for (int i = 0; i < N; i++) begin
            weight_sign[i]  = (w_src[i] < 0);
            weight_shift[i] = 15 - pot_exponent(w_src[i], 15);
        end
        bias          = pot_bias(32768);
        requant_shift = pot_shift(32768);
    endtask

    function automatic int expected_output();
        longint sum, term;
        sum = bias;
        for (int i = 0; i < N; i++) begin
            term = longint'(activation[i]) << weight_shift[i];
            sum += weight_sign[i] ? -term : term;
        end
        return clip((sum + (64'sd1 <<< (requant_shift - 1))) >>> requant_shift, out_hi);
    endfunction

    task start_vcd();
        $dumpfile("../../sim/vcd/pot4_mac_requant_gate.vcd");
        $dumpvars(0, tb_pot4_mac_requant_gate);
    endtask

endmodule
