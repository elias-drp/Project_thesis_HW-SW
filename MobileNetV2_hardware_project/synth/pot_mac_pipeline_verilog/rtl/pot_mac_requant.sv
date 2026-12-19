// PoT 0-7 MAC followed by requantization, two pipeline stages
module pot3_mac_requant #(
    parameter int N         = 9,
    parameter int ACC_WIDTH = 24
)(
    input  logic                        clk,
    input  logic                        rst,
    input  logic                        din_valid,
    input  logic        [7:0]           activation   [0:N-1],
    input  logic                        weight_sign  [0:N-1],
    input  logic        [2:0]           weight_shift [0:N-1],    // largest shift minus exponent
    input  logic signed [ACC_WIDTH-1:0] bias,
    input  logic        [4:0]           requant_shift,
    input  logic        [7:0]           out_hi,
    output logic        [7:0]           activation_output,
    output logic                        activation_valid
);
    logic signed [ACC_WIDTH-1:0] mac_result;
    logic                        mac_valid;
    logic        [4:0]           shift_aligned;
    logic        [7:0]           out_hi_aligned;

    // The requantization parameters follow the MAC result into the second stage
    always_ff @(posedge clk) begin
        shift_aligned  <= requant_shift;
        out_hi_aligned <= out_hi;
    end

    pot_mac #(.N(N), .SHIFT_WIDTH(3), .ACC_WIDTH(ACC_WIDTH)) mac_inst (
        .clk(clk), .rst(rst), .din_valid(din_valid),
        .activation(activation), .weight_sign(weight_sign), .weight_shift(weight_shift), .bias(bias),
        .result(mac_result), .result_valid(mac_valid)
    );

    pot_requant #(.ACC_WIDTH(ACC_WIDTH), .SHIFT_WIDTH(5)) requant_inst (
        .clk(clk), .rst(rst), .din_valid(mac_valid),
        .din(mac_result), .shift(shift_aligned), .out_hi(out_hi_aligned),
        .dout(activation_output), .dout_valid(activation_valid)
    );
endmodule

// PoT 0-15 MAC followed by requantization, two pipeline stages
module pot4_mac_requant #(
    parameter int N         = 9,
    parameter int ACC_WIDTH = 32
)(
    input  logic                        clk,
    input  logic                        rst,
    input  logic                        din_valid,
    input  logic        [7:0]           activation   [0:N-1],
    input  logic                        weight_sign  [0:N-1],
    input  logic        [3:0]           weight_shift [0:N-1],    // largest shift minus exponent
    input  logic signed [ACC_WIDTH-1:0] bias,
    input  logic        [5:0]           requant_shift,
    input  logic        [7:0]           out_hi,
    output logic        [7:0]           activation_output,
    output logic                        activation_valid
);
    logic signed [ACC_WIDTH-1:0] mac_result;
    logic                        mac_valid;
    logic        [5:0]           shift_aligned;
    logic        [7:0]           out_hi_aligned;

    // The requantization parameters follow the MAC result into the second stage
    always_ff @(posedge clk) begin
        shift_aligned  <= requant_shift;
        out_hi_aligned <= out_hi;
    end

    pot_mac #(.N(N), .SHIFT_WIDTH(4), .ACC_WIDTH(ACC_WIDTH)) mac_inst (
        .clk(clk), .rst(rst), .din_valid(din_valid),
        .activation(activation), .weight_sign(weight_sign), .weight_shift(weight_shift), .bias(bias),
        .result(mac_result), .result_valid(mac_valid)
    );

    pot_requant #(.ACC_WIDTH(ACC_WIDTH), .SHIFT_WIDTH(6)) requant_inst (
        .clk(clk), .rst(rst), .din_valid(mac_valid),
        .din(mac_result), .shift(shift_aligned), .out_hi(out_hi_aligned),
        .dout(activation_output), .dout_valid(activation_valid)
    );
endmodule
