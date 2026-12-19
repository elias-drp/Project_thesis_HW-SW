// Nine-input INT8 dot product with bias: result = bias + sum(activation[i] * weight[i])
module int8_mac #(
    parameter int N         = 9,
    parameter int ACC_WIDTH = 24
)(
    input  logic                        clk,
    input  logic                        rst,
    input  logic                        din_valid,
    input  logic        [7:0]           activation [0:N-1],
    input  logic signed [7:0]           weight     [0:N-1],
    input  logic signed [ACC_WIDTH-1:0] bias,
    output logic signed [ACC_WIDTH-1:0] result,
    output logic                        result_valid
);
    logic signed [ACC_WIDTH-1:0] sum;

    always_comb begin
        sum = bias;
        for (int i = 0; i < N; i++)
            sum = sum + $signed({1'b0, activation[i]}) * weight[i];
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            result       <= '0;
            result_valid <= 1'b0;
        end else begin
            result       <= sum;
            result_valid <= din_valid;
        end
    end
endmodule
