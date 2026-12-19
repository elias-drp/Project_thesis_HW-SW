// Nine-input PoT dot product with bias: result = bias + sum((-1)^sign[i] * (activation[i] << shift[i]))
//
// A negative term is added as ~term + 1. Instead of sign extending each term, its top bit is inverted,
// which adds 2^(TERM_WIDTH-1) per term. SIGN_FIX removes that for all N terms at once.
module pot_mac #(
    parameter int N           = 9,
    parameter int SHIFT_WIDTH = 3,
    parameter int ACC_WIDTH   = 24
)(
    input  logic                          clk,
    input  logic                          rst,
    input  logic                          din_valid,
    input  logic        [7:0]             activation   [0:N-1],
    input  logic                          weight_sign  [0:N-1],
    input  logic        [SHIFT_WIDTH-1:0] weight_shift [0:N-1],
    input  logic signed [ACC_WIDTH-1:0]   bias,
    output logic signed [ACC_WIDTH-1:0]   result,
    output logic                          result_valid
);
    localparam int TERM_WIDTH = 8 + (1 << SHIFT_WIDTH);      // activation, largest shift and sign
    localparam logic [ACC_WIDTH-1:0] SIGN_FIX = ACC_WIDTH'(-(N << (TERM_WIDTH-1)));

    logic [TERM_WIDTH-1:0] aligned, term;
    logic [ACC_WIDTH-1:0]  sum;

    always_comb begin
        sum = SIGN_FIX + bias;
        for (int i = 0; i < N; i++) begin
            aligned = TERM_WIDTH'(activation[i]) << weight_shift[i];
            term    = weight_sign[i] ? ~aligned : aligned;
            sum     = sum + {~term[TERM_WIDTH-1], term[TERM_WIDTH-2:0]} + weight_sign[i];
        end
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
