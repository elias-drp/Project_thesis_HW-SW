// dout = min(round_half_up(relu(din) * scale / 2^31), out_hi)
module int8_requant #(
    parameter int ACC_WIDTH   = 24,
    parameter int SCALE_WIDTH = 32,
    parameter int FRAC_BITS   = 31
)(
    input  logic                          clk,
    input  logic                          rst,
    input  logic                          din_valid,
    input  logic signed [ACC_WIDTH-1:0]   din,
    input  logic signed [SCALE_WIDTH-1:0] scale,       // Q31, never negative
    input  logic        [7:0]             out_hi,
    output logic        [7:0]             dout,
    output logic                          dout_valid
);
    localparam int PRODUCT_WIDTH = ACC_WIDTH + SCALE_WIDTH;

    logic signed [ACC_WIDTH-1:0]     din_pos;
    logic signed [PRODUCT_WIDTH-1:0] product;
    logic signed [PRODUCT_WIDTH-1:0] shifted;
    logic        [8:0]               rounded;
    logic        [7:0]               clipped;

    always_comb begin
        din_pos = din[ACC_WIDTH-1] ? '0 : din;         // ReLU before the multiplier, so it does not toggle on negative sums
        product = din_pos * scale;
        shifted = product >>> (FRAC_BITS - 1);         // bit 0 is the half bit
        rounded = shifted[8:1] + shifted[0];

        if (|shifted[PRODUCT_WIDTH-1:9] || rounded > out_hi)
            clipped = out_hi;
        else
            clipped = rounded[7:0];
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            dout       <= '0;
            dout_valid <= 1'b0;
        end else begin
            dout       <= clipped;
            dout_valid <= din_valid;
        end
    end
endmodule
