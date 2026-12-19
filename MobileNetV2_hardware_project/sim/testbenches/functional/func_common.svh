// Shared functional tests, `include'd by the tb_func_*.sv testbenches. Two results are checked:
//   MAC      : sum = bias + activation[0]*w[0] + ... + activation[8]*w[8]
//   MAC+req  : out = clip(round(sum * scale / 2^31), 0, out_hi)     (PoT: round(sum / 2^shift))
//
// The including testbench defines: DESIGN_NAME, ACC_WIDTH, ACT_MAX, OUT_MAX, MAX_WEIGHT, MAX_SHIFT,
// LATENCY, TIE_EVEN, USE_SHIFT, INT8_WEIGHTS, SV_DESIGN, the DUT and the task apply_config().

    localparam int N = 9;

    logic clk = 0;
    logic rst = 1;
    logic din_valid = 0;
    logic [7:0] activation [0:N-1];
    int w [0:N-1];                       // weights as ordinary integers
    int bias   = 0;
    int scale  = 1 << 25;                // INT8 multiplier in Q31, 2^25 = 1/64
    int shift  = 6;                      // the same scale for the PoT designs
    int out_hi = 255;

    wire signed [31:0] mac_out;
    wire               mac_valid;
    wire        [7:0]  dout;
    wire               dout_valid;

    int checks = 0;
    int errors = 0;

    always #0.5 clk = ~clk;

    // ---------------- reference model (64 bit) ----------------
    function automatic longint ref_sum();
        longint s;
        s = bias;
        for (int i = 0; i < N; i++) s += longint'(activation[i]) * longint'(w[i]);
        return s;
    endfunction

    function automatic int ref_out(input longint sum);
        longint p, q, rem, half;
        int f, hi;
        p = USE_SHIFT ? sum : sum * longint'(scale);
        f = USE_SHIFT ? ((shift > 40) ? 40 : shift) : 31;   // any shift above 32 gives 0
        q = p >>> f;                                        // floor
        if (f > 0) begin
            rem  = p - (q <<< f);
            half = 64'sd1 <<< (f - 1);
            if (rem > half || (rem == half && (!TIE_EVEN || q[0]))) q = q + 1;
        end
        hi = (out_hi < OUT_MAX) ? out_hi : OUT_MAX;
        if (q < 0)  q = 0;
        if (q > hi) q = hi;
        return int'(q);
    endfunction

    // ---------------- helpers ----------------
    task automatic reset_dut();
        @(negedge clk) rst = 1;
        din_valid = 0;
        repeat (4) @(negedge clk);
        rst = 0;
    endtask

    task automatic acts(input int a0, a1, a2, a3, a4, a5, a6, a7, a8);
        activation[0] = a0; activation[1] = a1; activation[2] = a2;
        activation[3] = a3; activation[4] = a4; activation[5] = a5;
        activation[6] = a6; activation[7] = a7; activation[8] = a8;
    endtask

    task automatic weights(input int w0, w1, w2, w3, w4, w5, w6, w7, w8);
        w[0] = w0; w[1] = w1; w[2] = w2; w[3] = w3; w[4] = w4;
        w[5] = w5; w[6] = w6; w[7] = w7; w[8] = w8;
    endtask

    task automatic all_acts(input int a);    acts(a, a, a, a, a, a, a, a, a);    endtask
    task automatic all_weights(input int v); weights(v, v, v, v, v, v, v, v, v); endtask

    // ---------------- single vector with hand-calculated result ----------------
    // exp_up / exp_even: expected output for round-half-up / round-half-to-even designs
    task automatic run_case(input [8*34-1:0] name, input int exp_sum, input int exp_up, input int exp_even);
        int exp_out, got_sum, got_out, n_sum, n_out, latency;
        bit ok;
        exp_out = TIE_EVEN ? exp_even : exp_up;
        got_sum = 'x; got_out = 'x; n_sum = 0; n_out = 0; latency = 0;
        apply_config();
        @(negedge clk) din_valid = 1;
        @(negedge clk) din_valid = 0;
        for (int k = 1; k <= 20; k++) begin
            if (mac_valid  === 1'b1) begin got_sum = mac_out; n_sum++; end
            if (dout_valid === 1'b1) begin got_out = dout;    n_out++; latency = k; end
            @(negedge clk);
        end
        ok = (n_sum == 1) && (n_out == 1) && (latency == LATENCY) && (got_sum == exp_sum)
             && (got_out == exp_out) && (ref_sum() == exp_sum) && (ref_out(exp_sum) == exp_out);
        checks++;
        if (!ok) errors++;
        $display("  %s %11d %11d   %4d %4d   %2d   %s", name, got_sum, exp_sum, got_out, exp_out,
                 latency, ok ? "PASS" : "FAIL <--");
    endtask

    // ---------------- streaming with a scoreboard ----------------
    int q_sum[$];
    int q_out[$];

    task automatic check_outputs();
        int e;
        if (mac_valid === 1'b1) begin
            checks++;
            if (q_sum.size() == 0) begin errors++; $display("  FAIL: unexpected MAC output"); end
            else begin
                e = q_sum.pop_front();
                if (mac_out !== e) begin errors++; if (errors < 10) $display("  FAIL: MAC sum %0d, expected %0d", mac_out, e); end
            end
        end
        if (dout_valid === 1'b1) begin
            checks++;
            if (q_out.size() == 0) begin errors++; $display("  FAIL: unexpected output"); end
            else begin
                e = q_out.pop_front();
                if (dout !== e[7:0]) begin errors++; if (errors < 10) $display("  FAIL: output %0d, expected %0d", dout, e); end
            end
        end
    endtask

    task automatic expect_vector();
        q_sum.push_back(int'(ref_sum()));
        q_out.push_back(ref_out(ref_sum()));
    endtask

    task automatic drain();
        for (int k = 0; k < 20; k++) begin
            @(negedge clk);
            check_outputs();
            din_valid = 0;
        end
        if (q_sum.size() != 0 || q_out.size() != 0) begin
            errors++; $display("  FAIL: %0d results missing", q_out.size());
            q_sum.delete(); q_out.delete();
        end
    endtask

    task automatic random_parameters(input bit any_int8);
        for (int i = 0; i < N; i++) begin
            w[i] = 1 << $urandom_range(0, $clog2(MAX_WEIGHT + 1) - 1);
            if ($urandom_range(0, 1)) w[i] = -w[i];
        end
        shift = $urandom_range(4, 9);
        if (SV_DESIGN && $urandom_range(0, 3) == 0) shift = $urandom_range(0, MAX_SHIFT);
        scale = 1 << (31 - ((shift > 30) ? 30 : (shift < 1) ? 1 : shift));
        bias  = int'($urandom_range(0, 10000)) - 5000;
        out_hi = (SV_DESIGN && $urandom_range(0, 1)) ? $urandom_range(0, 255) : 255;
        if (INT8_WEIGHTS && any_int8) begin                 // any INT8 weight and any scale
            for (int i = 0; i < N; i++) w[i] = int'($urandom_range(0, 254)) - 127;
            scale = $urandom_range(1 << 20, 1 << 27);
        end
    endtask

    // Random gaps. SV designs get new weights, bias, scale and limit every cycle. The VHDL design has
    // no parameter registers, so there they are fixed within a batch.
    task automatic random_batches(input int batches, input int length);
        for (int b = 0; b < batches; b++) begin
            random_parameters(b[0]);
            apply_config();
            for (int v = 0; v < length; v++) begin
                @(negedge clk);
                check_outputs();
                if (SV_DESIGN) begin
                    random_parameters(v[0]);
                    apply_config();
                end
                din_valid = ($urandom_range(0, 9) < 8);
                for (int i = 0; i < N; i++) activation[i] = ($urandom_range(0, 3) == 0) ? 0 : $urandom_range(0, ACT_MAX);
                if (din_valid) expect_vector();
            end
            drain();
        end
    endtask

    // Reset in the middle of a stream: no valid output during or after it, then normal operation again
    task automatic reset_during_operation();
        all_acts(10); all_weights(4); bias = 0; shift = 6; scale = 1 << 25; out_hi = 255;
        apply_config();
        repeat (3) @(negedge clk) din_valid = 1;
        @(negedge clk) rst = 1;
        din_valid = 0;
        repeat (10) begin
            @(negedge clk);
            checks++;
            if (mac_valid !== 1'b0 || dout_valid !== 1'b0) begin errors++; $display("  FAIL: valid during reset"); end
            rst = 0;
        end
        @(negedge clk) din_valid = 1;
        expect_vector();
        drain();
    endtask

    // ---------------- test list ----------------
    initial begin
        int errors_before;
        int acc_max, max_sum;
        acc_max = (1 << (ACC_WIDTH - 1)) - 1;               // also right for 32 bit
        max_sum = N * ACT_MAX * MAX_WEIGHT;
        acts(0,0,0,0,0,0,0,0,0);
        all_weights(1);
        apply_config();
        reset_dut();

        $display("");
        $display("=== Functional test: %0s ===", DESIGN_NAME);
        $display("  test                                   MAC sum    expected   output exp  lat  result");

        all_acts(0);    all_weights(1);  bias = 0;    run_case("all zeros",                        0,     0,     0);
        all_acts(0);    all_weights(-1); bias = 0;    run_case("zero activations, neg. weights",   0,     0,     0);
        acts(1,2,3,4,5,6,7,8,9);
        weights(64,-32,16,-8,4,-2,1,1,1); bias = 0;   run_case("mixed signs, every lane differs",  48,    1,     1);
        all_acts(64);   all_weights(8);  bias = 0;    run_case("positive sum",                     4608,  72,    72);
        all_acts(64);   all_weights(-8); bias = 0;    run_case("negative sum gives 0 (ReLU)",      -4608, 0,     0);
        all_acts(0);    all_weights(1);  bias = 1500; run_case("bias only",                        1500,  23,    23);
        all_acts(10);   all_weights(4);  bias = -360; run_case("negative bias cancels the sum",    0,     0,     0);
        all_acts(10);   all_weights(-4); bias = 1000; run_case("bias lifts a negative sum",        640,   10,    10);
        all_acts(0);    all_weights(1);  bias = 95;   run_case("rounding: 1.48",                   95,    1,     1);
        bias = 96;                                    run_case("rounding: 1.50 (tie, odd)",        96,    2,     2);
        bias = 160;                                   run_case("rounding: 2.50 (tie, even)",       160,   3,     2);
        bias = 161;                                   run_case("rounding: 2.52",                   161,   3,     3);
        bias = -96;                                   run_case("rounding: -1.50 gives 0",          -96,   0,     0);
        all_acts(127);  all_weights(64); bias = 0;    run_case("saturation high",                  73152, OUT_MAX, OUT_MAX);
        all_acts(127);  all_weights(-64);bias = 0;    run_case("saturation low",                   -73152,0,     0);
        all_acts(ACT_MAX); all_weights(MAX_WEIGHT); bias = acc_max - max_sum;
                                                      run_case("largest accumulator value",        acc_max, OUT_MAX, OUT_MAX);
        all_weights(-MAX_WEIGHT);       bias = -acc_max - 1 + max_sum;
                                                      run_case("smallest accumulator value",       -acc_max - 1, 0, 0);
        if (ACT_MAX == 255) begin
            all_acts(255); all_weights(1); bias = 0;  run_case("activation 255 is read unsigned",  2295,  36,    36);
        end
        if (SV_DESIGN) begin
            out_hi = 100;
            all_acts(127); all_weights(64); bias = 0; run_case("clipped to out_hi (ReLU6)",        73152, 100,   100);
            out_hi = 255;
        end
        if (INT8_WEIGHTS) begin
            all_acts(127); weights(0,0,0,0,0,0,0,0,1);
                                         bias = 0;    run_case("zero weights are ignored",         127,   2,     2);
            all_acts(10); weights(53,-89,107,0,-41,77,-115,29,0);
                                         bias = 0;    run_case("weights that are not powers of 2", 210,   3,     3);
        end else begin
            errors_before = errors;
            shift = 8; bias = 0; scale = 1 << 23; all_acts(255);
            for (int s = 0; (1 << s) <= MAX_WEIGHT; s++) begin
                all_weights(1 << s);    apply_config(); @(negedge clk) din_valid = 1; expect_vector(); drain();
                all_weights(-(1 << s)); apply_config(); @(negedge clk) din_valid = 1; expect_vector(); drain();
            end
            $display("  every weight shift, both signs                                                   %s",
                     (errors == errors_before) ? "PASS" : "FAIL <--");
        end
        if (SV_DESIGN) begin
            errors_before = errors;
            reset_during_operation();
            $display("  reset during operation                                                           %s",
                     (errors == errors_before) ? "PASS" : "FAIL <--");
        end

        errors_before = errors;
        random_batches(200, 50);
        $display("  random streaming: 200 batches of 50 cycles with gaps                             %s",
                 (errors == errors_before) ? "PASS" : "FAIL <--");

        $display("");
        if (errors == 0) $display("RESULT %0s: PASS (%0d checks)", DESIGN_NAME, checks);
        else             $display("RESULT %0s: FAIL (%0d errors)", DESIGN_NAME, errors);
        $finish;
    end
