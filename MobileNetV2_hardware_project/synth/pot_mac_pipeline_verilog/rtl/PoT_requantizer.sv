// dout = min(round_half_up(relu(din) / 2^shift), out_hi)
module pot_requant #(
    parameter int ACC_WIDTH   = 24,
    parameter int SHIFT_WIDTH = 5
)(
    input  logic                          clk,
    input  logic                          rst,
    input  logic                          din_valid,
    input  logic signed [ACC_WIDTH-1:0]   din,
    input  logic        [SHIFT_WIDTH-1:0] shift,
    input  logic        [7:0]             out_hi,
    output logic        [7:0]             dout,
    output logic                          dout_valid
);
    logic        [ACC_WIDTH-1:0] din_pos;
    logic        [ACC_WIDTH:0]   shifted;
    logic        [8:0]         rounded;
    logic        [7:0]         clipped;

    always_comb begin
        din_pos = din[ACC_WIDTH-1] ? '0 : din;         // ReLU before the shifter
        shifted = {din_pos, 1'b0} >> shift;            // bit 0 is the half bit
        rounded = shifted[8:1] + shifted[0];

        if (|shifted[ACC_WIDTH:9] || rounded > out_hi)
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
