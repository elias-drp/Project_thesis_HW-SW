`timescale 1ns/1ps

// Requantizers on their own: every shift amount, halfway cases, accumulator limits and clipping
module tb_requant;

    logic clk = 0, rst = 1, din_valid = 0;
    always #0.5 clk = ~clk;

    int din = 0;                       // 32 bit, cut to each design's accumulator width
    int scale = 0;
    int shift = 0;
    logic [7:0] out_hi = 255;

    wire [7:0] y_int8, y_pot3, y_pot4;
    wire       v_int8, v_pot3, v_pot4;

    int8_requant #(.ACC_WIDTH(24)) u_int8 (.clk(clk), .rst(rst), .din_valid(din_valid),
        .din(din[23:0]), .scale(scale), .out_hi(out_hi), .dout(y_int8), .dout_valid(v_int8));
    pot_requant #(.ACC_WIDTH(24), .SHIFT_WIDTH(5)) u_pot3 (.clk(clk), .rst(rst), .din_valid(din_valid),
        .din(din[23:0]), .shift(shift[4:0]), .out_hi(out_hi), .dout(y_pot3), .dout_valid(v_pot3));
    pot_requant #(.ACC_WIDTH(32), .SHIFT_WIDTH(6)) u_pot4 (.clk(clk), .rst(rst), .din_valid(din_valid),
        .din(din), .shift(shift[5:0]), .out_hi(out_hi), .dout(y_pot4), .dout_valid(v_pot4));

    int checks = 0, errors = 0;

    function automatic int clip(input longint r);
        if (r < 0)      return 0;
        if (r > out_hi) return out_hi;
        return int'(r);
    endfunction

    // round_half_up(a / 2^s) = floor((a + 2^(s-1)) / 2^s). Above 40 the result is 0 for any 32 bit a.
    function automatic int ref_pot(input longint a, input int s);
        if (s > 40) return 0;
        if (s == 0) return clip(a);
        return clip((a + (64'sd1 <<< (s - 1))) >>> s);
    endfunction

    function automatic int ref_int8(input longint a);
        return clip((a * longint'(scale) + (64'sd1 <<< 30)) >>> 31);
    endfunction

    task automatic compare(input string name, input int got, input int want, input logic valid);
        checks++;
        if (got !== want || valid !== 1'b1) begin
            errors++;
            if (errors < 10) $display("  FAIL %s: din %0d shift %0d scale %0d out_hi %0d: got %0d, expected %0d",
                                      name, din, shift, scale, out_hi, got, want);
        end
    endtask

    task automatic apply(input int value);
        int acc24;
        @(negedge clk);
        din = value;
        din_valid = 1;
        @(negedge clk);
        din_valid = 0;
        acc24 = $signed(din[23:0]);
        compare("INT8",     y_int8, ref_int8(acc24), v_int8);
        compare("PoT 0-7",  y_pot3, ref_pot(acc24, shift[4:0]), v_pot3);
        compare("PoT 0-15", y_pot4, ref_pot(din, shift[5:0]), v_pot4);
    endtask

    // the values around n + 0.5, for several n
    task automatic around_ties(input longint step);
        longint base;
        for (int n = -3; n <= 3; n++) begin
            base = n * step + step / 2;
            for (int d = -1; d <= 1; d++) apply(int'(base + d));
        end
        for (int n = 253; n <= 257; n++) for (int d = -1; d <= 1; d++) apply(int'(n * step - step / 2 + d));
        for (int n = 510; n <= 513; n++) apply(int'(n * step - step / 2));
    endtask

    int scales [5];

    initial begin
        scales[0] = 0; scales[1] = 1; scales[2] = 1 << 25; scales[3] = 1 << 30; scales[4] = 32'h7fff_ffff;
        repeat (4) @(negedge clk);
        checks++;
        if ({v_int8, v_pot3, v_pot4} !== 3'b000) begin errors++; $display("  FAIL: valid during reset"); end
        rst = 0;

        for (int s = 0; s < 64; s++) begin
            shift = s;
            scale = (s >= 1 && s <= 31) ? 1 << (31 - s) : scales[s % 5];
            out_hi = 255;
            apply(0); apply(1); apply(-1);
            apply((1 << 23) - 1); apply(-(1 << 23));
            apply(32'h7fff_ffff); apply(32'h8000_0000);
            if (s >= 1 && s <= 31) around_ties(64'sd1 <<< s);
            repeat (100) apply($urandom);
            repeat (100) apply($urandom_range(0, 1 << ((s % 20) + 9)));
        end

        for (int i = 0; i < 5; i++) begin
            scale = scales[i]; shift = 6;
            apply(0); apply(1); apply(-1); apply((1 << 23) - 1); apply(-(1 << 23));
            repeat (500) apply($urandom);
        end

        for (int hi = 0; hi <= 255; hi++) begin        // every clipping limit, at and around it
            out_hi = hi; shift = 6; scale = 1 << 25;
            for (int d = -1; d <= 1; d++) apply((hi + d) * 64);
        end

        if (errors == 0) $display("RESULT requantizers: PASS (%0d checks)", checks);
        else             $display("RESULT requantizers: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
