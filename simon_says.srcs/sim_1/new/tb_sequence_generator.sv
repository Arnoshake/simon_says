`timescale 1ns / 1ps

module tb_sequence_generator;
    localparam int SEQUENCE_LEN    = 64;
    localparam int DATA_WIDTH      = 4;
    localparam int DONE_TIMEOUT_CY = SEQUENCE_LEN + 16;

    logic                  clk;
    logic                  enable;
    logic                  rst_n;
    logic [DATA_WIDTH-1:0] game_sequence [SEQUENCE_LEN-1:0];
    logic                  sequence_done;

    logic [DATA_WIDTH-1:0] prev_seq [SEQUENCE_LEN-1:0];
    bit                    has_prev_seq;
    int                    err_cnt;

    sequence_generator #(
        .SEQUENCE_LEN (SEQUENCE_LEN),
        .DATA_WIDTH   (DATA_WIDTH)
    ) dut (
        .clk           (clk),
        .enable        (enable),
        .rst_n         (rst_n),
        .game_sequence (game_sequence),
        .sequence_done (sequence_done)
    );

    // 100 MHz clock (10 ns period)
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    task automatic pulse_enable();
        @(posedge clk);
        enable <= 1'b1;
        @(posedge clk);
        enable <= 1'b0;
    endtask

    task automatic wait_for_gen_window();
        int cyc;
        bit saw_done;

        cyc      = 0;
        saw_done = 1'b0;

        while (cyc < DONE_TIMEOUT_CY) begin
            @(posedge clk);
            cyc++;
            if (sequence_done === 1'b1) begin
                saw_done = 1'b1;
                $display("[%0t] sequence_done asserted after %0d clock cycle(s).", $time, cyc);
                break;
            end
        end

        if (!saw_done) begin
            $display("[%0t] Note: sequence_done stayed 0 over %0d cycles; sampling game_sequence directly.",
                     $time, DONE_TIMEOUT_CY);
        end
    endtask

    task automatic check_and_log_sequence(input string label);
        int          nonzero_cnt;
        int          diff_from_prev_cnt;
        int          min_val;
        int          max_val;
        logic [15:0] seen_mask;

        nonzero_cnt      = 0;
        diff_from_prev_cnt = 0;
        min_val          = (1 << DATA_WIDTH) - 1;
        max_val          = 0;
        seen_mask        = '0;

        for (int i = 0; i < SEQUENCE_LEN; i++) begin
            int v;
            if (game_sequence[i] === 'x || game_sequence[i] === 'z) begin
                $error("[%0t] %s: game_sequence[%0d] is X/Z", $time, label, i);
                err_cnt++;
                continue;
            end

            v = int'(game_sequence[i]);
            if (v != 0) nonzero_cnt++;
            if (v < min_val) min_val = v;
            if (v > max_val) max_val = v;
            seen_mask[v] = 1'b1;

            if (has_prev_seq && (game_sequence[i] !== prev_seq[i])) begin
                diff_from_prev_cnt++;
            end
        end

        if (nonzero_cnt == 0) begin
            $error("[%0t] %s: entire game_sequence is zero (LFSR may be stuck in zero state)", $time, label);
            err_cnt++;
        end

        $display("[%0t] %s: done=%b | nonzero=%0d/%0d | min=%0d max=%0d | unique_lanes=%0d | diff_vs_prev=%0d",
                 $time, label, sequence_done, nonzero_cnt, SEQUENCE_LEN,
                 min_val, max_val, $countones(seen_mask), diff_from_prev_cnt);

        $display("    first16: %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
                 game_sequence[0],  game_sequence[1],  game_sequence[2],  game_sequence[3],
                 game_sequence[4],  game_sequence[5],  game_sequence[6],  game_sequence[7],
                 game_sequence[8],  game_sequence[9],  game_sequence[10], game_sequence[11],
                 game_sequence[12], game_sequence[13], game_sequence[14], game_sequence[15]);

        for (int i = 0; i < SEQUENCE_LEN; i++) begin
            prev_seq[i] = game_sequence[i];
        end
        has_prev_seq = 1'b1;
    endtask

    initial begin
        err_cnt      = 0;
        has_prev_seq = 1'b0;
        rst_n        = 1'b0;
        enable       = 1'b0;

        // 1. Assert active-low reset, then release
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 2. Run 1: single-cycle enable pulse
        pulse_enable();
        wait_for_gen_window();
        check_and_log_sequence("Run 1 (initial start)");

        // 3. Run 2: second single-cycle enable pulse after delay (quick-restart style)
        repeat (10) @(posedge clk);
        pulse_enable();
        wait_for_gen_window();
        check_and_log_sequence("Run 2 (re-enable)");

        // 4. Mid-run active-low reset check
        pulse_enable();
        repeat (3) @(posedge clk);
        rst_n = 1'b0;
        @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);
        pulse_enable();
        wait_for_gen_window();
        check_and_log_sequence("Run 3 (after rst_n pulse)");

        if (err_cnt == 0) begin
            $display("[%0t] tb_sequence_generator PASSED with 0 errors.", $time);
        end else begin
            $error("[%0t] tb_sequence_generator FAILED with %0d error(s).", $time, err_cnt);
        end

        $finish;
    end
endmodule