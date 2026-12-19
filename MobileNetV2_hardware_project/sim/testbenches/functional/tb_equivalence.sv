`timescale 1ns/1ps

// The three designs with the same weights, bias and scale must give the same accumulator value and the
// same output for every input vector, and both must match a plain reference calculation.
module tb_equivalence;

    localparam int N           = 9;
    localparam int NUM_VECTORS = 2000;
    localparam int BIAS        = 1500;

    logic clk = 0, rst = 1, din_valid = 0;
    always #0.5 clk = ~clk;

    logic [7:0] activation [0:N-1];

    int w [N];
    logic signed [7:0] weight      [0:N-1];
    logic              weight_sign [0:N-1];
    logic        [2:0] shift3      [0:N-1];
    logic        [3:0] shift4      [0:N-1];

    wire [7:0] y_int8, y_pot3, y_pot4;
    wire       v_int8, v_pot3, v_pot4;

    int8_mac_requant u_int8 (.clk(clk), .rst(rst), .din_valid(din_valid), .activation(activation),
        .weight(weight), .bias(24'sd1500), .requant_scale(32'sd1 <<< 25), .out_hi(8'd255),
        .activation_output(y_int8), .activation_valid(v_int8));

    pot3_mac_requant u_pot3 (.clk(clk), .rst(rst), .din_valid(din_valid), .activation(activation),
        .weight_sign(weight_sign), .weight_shift(shift3), .bias(24'sd1500), .requant_shift(5'd6),
        .out_hi(8'd255), .activation_output(y_pot3), .activation_valid(v_pot3));

    pot4_mac_requant u_pot4 (.clk(clk), .rst(rst), .din_valid(din_valid), .activation(activation),
        .weight_sign(weight_sign), .weight_shift(shift4), .bias(32'sd1500), .requant_shift(6'd6),
        .out_hi(8'd255), .activation_output(y_pot4), .activation_valid(v_pot4));

    int seed = 32'h1234_5678;
    int exp_sum [NUM_VECTORS];
    int exp_out [NUM_VECTORS];
    int sent = 0, sums = 0, outputs = 0, errors = 0, zeros = 0, clipped = 0;
    longint stimulus_checksum = 0, output_checksum = 0;

    always @(negedge clk) begin
        if (u_int8.mac_valid === 1'b1) begin
            if (u_int8.mac_result !== 24'(exp_sum[sums]) || u_pot3.mac_result !== 24'(exp_sum[sums]) ||
                u_pot4.mac_result !== exp_sum[sums]) errors++;
            sums++;
        end
        if (v_int8 === 1'b1) begin
            if (v_pot3 !== 1'b1 || v_pot4 !== 1'b1 || y_int8 !== 8'(exp_out[outputs]) ||
                y_pot3 !== 8'(exp_out[outputs]) || y_pot4 !== 8'(exp_out[outputs])) errors++;
            if (y_int8 == 0)   zeros++;
            if (y_int8 == 255) clipped++;
            output_checksum += y_int8;
            outputs++;
        end
    end

    initial begin
        int value, sum;
        w[0] = 1;  w[1] = -4;  w[2] = 32;
        w[3] = 2;  w[4] = -2;  w[5] = 8;
        w[6] = -16; w[7] = 4;  w[8] = -4;
        for (int i = 0; i < N; i++) begin
            weight[i]      = w[i];
            weight_sign[i] = (w[i] < 0);
            shift3[i]      = $clog2(w[i] < 0 ? -w[i] : w[i]);
            shift4[i]      = shift3[i];
            activation[i]  = 0;
        end
        repeat (4) @(negedge clk);
        rst = 0;

        while (sent < NUM_VECTORS) begin
            @(negedge clk);
            sum = BIAS;
            for (int i = 0; i < N; i++) begin
                value = $dist_normal(seed, 0, 32);
                value = (value < 0) ? 0 : (value > 255) ? 255 : value;
                activation[i] = value;
                sum += value * w[i];
                stimulus_checksum += value;
            end
            exp_sum[sent] = sum;
            sum = (sum + 32) >>> 6;                        // round half up
            exp_out[sent] = (sum < 0) ? 0 : (sum > 255) ? 255 : sum;
            din_valid = 1;
            sent++;
        end
        @(negedge clk) din_valid = 0;
        repeat (10) @(negedge clk);

        $display("Input sets %0d, outputs %0d, mismatches %0d", sent, outputs, errors);
        $display("Zero outputs %0d, outputs at 255: %0d", zeros, clipped);
        $display("Stimulus checksum %0d, output checksum %0d", stimulus_checksum, output_checksum);
        if (errors == 0 && sums == NUM_VECTORS && outputs == NUM_VECTORS) $display("RESULT equivalence: PASS");
        else                                                             $display("RESULT equivalence: FAIL");
        $finish;
    end

endmodule
