// INT8 MAC followed by requantization, two pipeline stages
module int8_mac_requant #(
    parameter int N         = 9,
    parameter int ACC_WIDTH = 24
)(
    input  logic                        clk,
    input  logic                        rst,
    input  logic                        din_valid,
    input  logic        [7:0]           activation [0:N-1],
    input  logic signed [7:0]           weight     [0:N-1],
    input  logic signed [ACC_WIDTH-1:0] bias,
    input  logic signed [31:0]          requant_scale,
    input  logic        [7:0]           out_hi,
    output logic        [7:0]           activation_output,
    output logic                        activation_valid
);
    logic signed [ACC_WIDTH-1:0] mac_result;
    logic                        mac_valid;
    logic signed [31:0]          scale_aligned;
    logic        [7:0]           out_hi_aligned;

    // The requantization parameters follow the MAC result into the second stage
    always_ff @(posedge clk) begin
        scale_aligned  <= requant_scale;
        out_hi_aligned <= out_hi;
    end

    int8_mac #(.N(N), .ACC_WIDTH(ACC_WIDTH)) mac_inst (
        .clk(clk), .rst(rst), .din_valid(din_valid),
        .activation(activation), .weight(weight), .bias(bias),
        .result(mac_result), .result_valid(mac_valid)
    );

    int8_requant #(.ACC_WIDTH(ACC_WIDTH)) requant_inst (
        .clk(clk), .rst(rst), .din_valid(mac_valid),
        .din(mac_result), .scale(scale_aligned), .out_hi(out_hi_aligned),
        .dout(activation_output), .dout_valid(activation_valid)
    );
endmodule
