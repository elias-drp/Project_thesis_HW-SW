// Stimulus shared by the gate-level power testbenches: same clock, activations and parameter sets.
//
//   Activations: normal (mean 0, std 32), clipped to 0..ACT_MAX, so about half are zero.
//   Parameters:  a new set every 100 vectors, 20 sets in total
//                  weights  normal (mean 0, std 1/3) within -1..1
//                  bias     normal (mean 0, std 1000) within -3000..3000, in INT8 accumulator units
//                  scale    2^-u with u uniform in 5..7, for the INT8 accumulator
// Every output is compared with a reference calculated from the values on the DUT inputs.
//
// The including testbench defines ACT_MAX, GAP_CYCLES (idle cycles after each parameter set), the DUT
// (outputs on dout / dout_valid), set_params(), expected_output() and start_vcd().

    localparam int N                 = 9;
    localparam int NUM_BLOCKS        = 20;
    localparam int VECTORS_PER_BLOCK = 100;
    localparam int WARMUP            = 10;        // vectors before the VCD starts
    localparam int NUM_VECTORS       = WARMUP + NUM_BLOCKS * VECTORS_PER_BLOCK;
    localparam int OUT_HI            = 255;

    localparam int W_FULL     = 32768;            // source weight value that means 1.0
    localparam int W_SIGMA    = 10923;            // 1/3
    localparam int BIAS_SIGMA = 1000;
    localparam int BIAS_LIMIT = 3000;

    logic clk = 0;
    logic rst = 1;
    logic din_valid = 0;
    logic [7:0] activation [0:N-1];
    wire  [7:0] dout;
    wire        dout_valid;

    always #0.5 clk = ~clk;

    int seed       = 32'h1234_5678;               // activations
    int param_seed = 32'h0BAD_CAFE;               // parameters

    int  w_src [0:N-1];                           // current parameter set before conversion
    int  bias_src;
    real scale_exp;                               // u

    int     expected [0:NUM_VECTORS-1];
    int     sent = 0, received = 0, mismatches = 0, zeros = 0, clipped = 0;
    longint stimulus_checksum = 0, parameter_checksum = 0, output_checksum = 0;

    function automatic logic [7:0] random_activation();
        int value;
        value = $dist_normal(seed, 0, 32);
        if (value > ACT_MAX) value = ACT_MAX;
        if (value < 0)       value = 0;
        return value[7:0];
    endfunction

    function automatic int truncated_normal(input int sigma, input int limit);
        int value;
        value = $dist_normal(param_seed, 0, sigma);
        while (value > limit || value < -limit) value = $dist_normal(param_seed, 0, sigma);
        return value;
    endfunction

    task draw_params();
        for (int i = 0; i < N; i++) begin
            w_src[i] = truncated_normal(W_SIGMA, W_FULL - 1);
            parameter_checksum += w_src[i];
        end
        bias_src  = truncated_normal(BIAS_SIGMA, BIAS_LIMIT);
        scale_exp = 5.0 + 2.0 * $dist_uniform(param_seed, 0, 65535) / 65535.0;
        parameter_checksum += bias_src + round_int(scale_exp * 1000.0);
    endtask

    // ---------------- conversion to the number formats ----------------
    function automatic int round_int(input real x);
        return (x >= 0.0) ? $rtoi(x + 0.5) : -$rtoi(0.5 - x);
    endfunction

    function automatic int int8_weight(input int src);
        return round_int(src * 127.0 / W_FULL);
    endfunction

    function automatic int int8_scale();          // Q31
        return round_int(2147483648.0 * $pow(2.0, -scale_exp));
    endfunction

    // Exponent e of the nearest power of two, |w| = 2^-e. PoT has no zero, so small weights get e_max.
    function automatic int pot_exponent(input int src, input int e_max);
        int e;
        if (src == 0) return e_max;
        e = round_int(-$ln((src < 0 ? -src : src) * 1.0 / W_FULL) / $ln(2.0));
        return (e > e_max) ? e_max : e;
    endfunction

    // full_scale: the integer weight that means 1.0 (128 for PoT 0-7, 32768 for PoT 0-15)
    function automatic int pot_bias(input int full_scale);
        return round_int(bias_src * (full_scale / 127.0));
    endfunction

    function automatic int pot_shift(input int full_scale);
        return round_int(scale_exp + $ln(full_scale / 127.0) / $ln(2.0));
    endfunction

    function automatic int clip(input longint value, input int hi);
        if (value < 0)  return 0;
        if (value > hi) return hi;
        return int'(value);
    endfunction

    // ---------------- stimulus and checking ----------------
    task apply_vector();
        din_valid = 1;
        for (int i = 0; i < N; i++) begin
            activation[i] = random_activation();
            stimulus_checksum += activation[i];
        end
        expected[sent] = expected_output();
        sent++;
        @(posedge clk);
        #0.1;
    endtask

    always @(negedge clk) begin                   // away from the active edge
        if (dout_valid === 1'b1) begin
            if (dout !== 8'(expected[received])) begin
                mismatches++;
                if (mismatches < 10) $display("Mismatch at output %0d: %0d, expected %0d", received, dout, expected[received]);
            end
            if (dout === 8'd0)   zeros++;
            if (dout === OUT_HI) clipped++;
            output_checksum += dout;
            received++;
        end
    end

    initial begin
        for (int i = 0; i < N; i++) activation[i] = 0;
        draw_params();
        set_params();
        repeat (4) @(posedge clk);
        #0.1 rst = 0;

        repeat (WARMUP) apply_vector();
        start_vcd();

        for (int block = 0; block < NUM_BLOCKS; block++) begin
            if (block > 0) begin
                draw_params();
                set_params();
            end
            repeat (VECTORS_PER_BLOCK) apply_vector();
            if (GAP_CYCLES > 0) begin
                din_valid = 0;
                repeat (GAP_CYCLES) @(posedge clk);
                #0.1;
            end
        end
        din_valid = 0;
        repeat (GAP_CYCLES + 2) @(posedge clk);

        $display("Input vectors %0d, outputs %0d, mismatches %0d", sent, received, mismatches);
        $display("Zero outputs %0d, outputs at out_hi %0d", zeros, clipped);
        $display("Stimulus checksum %0d, parameter checksum %0d, output checksum %0d",
                 stimulus_checksum, parameter_checksum, output_checksum);
        if (mismatches != 0 || received != sent) $fatal(1, "FAIL");
        $display("PASS");
        $finish;
    end
