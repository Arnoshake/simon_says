`timescale 1ns / 1ps

module tb_simon_says;
    localparam int MAX_SEQ_LEN = 64;
    localparam int SIM_CLK_HZ  = 100_000;

    logic        clk;
    logic        speed_up_pulse;
    logic        speed_down_pulse;
    logic        start_game_pulse;
    logic        return_to_idle;
    logic [15:0] sw_sync;
    logic [3:0]  rightmost_sw;

    logic [1:0]  game_state;
    logic        seq_led_on;
    logic [3:0]  active_lane;
    logic [3:0]  speed_lvl;
    logic [13:0] score;

    int          err_cnt;
    logic [1:0]  prev_state;
    logic [3:0]  first_game_lane0;

    simon_says #(
        .MAX_SEQ_LEN (MAX_SEQ_LEN),
        .CLK_HZ      (SIM_CLK_HZ)
    ) dut (
        .clk              (clk),
        .speed_up_pulse   (speed_up_pulse),
        .speed_down_pulse (speed_down_pulse),
        .start_game_pulse (start_game_pulse),
        .return_to_idle   (return_to_idle),
        .sw_sync          (sw_sync),
        .rightmost_sw     (rightmost_sw),
        .game_state       (game_state),
        .seq_led_on       (seq_led_on),
        .active_lane      (active_lane),
        .speed_lvl        (speed_lvl),
        .score            (score)
    );

    // 100 MHz clock (10 ns period)
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    function automatic string state_name(input logic [1:0] st);
        case (st)
            2'd0:    return "IDLE";
            2'd1:    return "SHOW_SEQ";
            2'd2:    return "PLAYER_TURN";
            2'd3:    return "GAME_OVER";
            default: return "UNKNOWN";
        endcase
    endfunction

    // Print state transitions automatically as they happen
    always @(posedge clk) begin
        if (game_state !== prev_state) begin
            $display("[%0t] STATE: %s -> %s (speed=%0d, score=%0d, lane=%0d)",
                     $time, state_name(prev_state), state_name(game_state),
                     speed_lvl, score, active_lane);
            prev_state <= game_state;
        end
    end

    task automatic pulse_speed_up();
        @(posedge clk);
        #1;
        speed_up_pulse = 1'b1;
        @(posedge clk);
        #1;
        speed_up_pulse = 1'b0;
    endtask

    task automatic pulse_speed_down();
        @(posedge clk);
        #1;
        speed_down_pulse = 1'b1;
        @(posedge clk);
        #1;
        speed_down_pulse = 1'b0;
    endtask

    task automatic pulse_start_game();
        @(posedge clk);
        #1;
        start_game_pulse = 1'b1;
        @(posedge clk);
        #1;
        start_game_pulse = 1'b0;
    endtask

    task automatic pulse_return_idle();
        @(posedge clk);
        #1;
        return_to_idle = 1'b1;
        @(posedge clk);
        #1;
        return_to_idle = 1'b0;
    endtask

    task automatic toggle_lane(input logic [3:0] lane);
        @(posedge clk);
        #1; // Step past posedge so sw_sync changes cleanly ahead of the next sampling edge
        sw_sync = sw_sync ^ (16'h0001 << lane);
        @(posedge clk);
        #1; // Let NBA updates (sw_prev, turn_idx, score, fsmd state) settle
        $display("[%0t] TOGGLE lane=%0d | sw_sync=%h sw_prev=%h sw_toggle=%h turn_done=%b wrong=%b exp=%0d state=%s",
                 $time, lane, sw_sync, dut.sw_prev, dut.sw_toggle,
                 dut.turn_done, dut.wrong_input, dut.expected_lane, state_name(game_state));
    endtask

    task automatic wait_for_state(input logic [1:0] target, input int max_cycles);
        int cyc;
        cyc = 0;
        while ((game_state !== target) && (cyc < max_cycles)) begin
            @(posedge clk);
            cyc++;
        end
        if (game_state !== target) begin
            $display("[%0t] FAIL: timed out waiting for %s (stuck in %s)",
                     $time, state_name(target), state_name(game_state));
            err_cnt++;
        end
    endtask

    initial begin
        $timeformat(-6, 2, " us", 10);

        err_cnt          = 0;
        prev_state       = 2'd0;
        speed_up_pulse   = 1'b0;
        speed_down_pulse = 1'b0;
        start_game_pulse = 1'b0;
        return_to_idle   = 1'b0;
        sw_sync          = 16'h0000;
        rightmost_sw     = 4'd15;

        $display("=== Starting simon_says testbench (CLK_HZ=%0d) ===", SIM_CLK_HZ);
        repeat (5) @(posedge clk);

        // 1. Speed controls in IDLE
        if (game_state !== 2'd0) begin
            $display("[%0t] FAIL: expected IDLE at boot, got %s", $time, state_name(game_state));
            err_cnt++;
        end
        pulse_speed_up();
        pulse_speed_down();
        @(posedge clk);
        #1;
        if (speed_lvl === 4'd5) begin
            $display("[%0t] PASS: IDLE speed adjust (speed_lvl=%0d)", $time, speed_lvl);
        end else begin
            $display("[%0t] FAIL: speed_lvl=%0d (expected 5)", $time, speed_lvl);
            err_cnt++;
        end

        // 2. Start game and wait for Round 1 playback -> PLAYER_TURN
        pulse_start_game();
        wait_for_state(2'd1, 10);
        repeat (3) @(posedge clk);
        #1;
        first_game_lane0 = active_lane;
        $display("[%0t] INFO: Round 1 step 0 -> lane=%0d, led_on=%b",
                 $time, active_lane, seq_led_on);

        wait_for_state(2'd2, 200_000);
        repeat (2) @(posedge clk);
        if (game_state === 2'd2) begin
            $display("[%0t] PASS: Round 1 playback finished, in PLAYER_TURN", $time);
        end

        // 3. Play correct switch for Round 1 -> advances score to 1 and starts Round 2
        $display("[%0t] INFO: Toggling matching lane %0d", $time, first_game_lane0);
        toggle_lane(first_game_lane0);
        wait_for_state(2'd1, 20);
        if (score === 14'd1) begin
            $display("[%0t] PASS: Round 1 cleared (score=%0d, entering Round 2)", $time, score);
        end else begin
            $display("[%0t] FAIL: expected score=1 after Round 1, got %0d", $time, score);
            err_cnt++;
        end

        // 4. Wait for Round 2 playback -> PLAYER_TURN, then trigger wrong input
        wait_for_state(2'd2, 400_000);
        repeat (2) @(posedge clk);
        $display("[%0t] INFO: Toggling wrong lane %0d during Round 2",
                 $time, first_game_lane0 ^ 4'h1);
        toggle_lane(first_game_lane0 ^ 4'h1);
        wait_for_state(2'd3, 20);
        if (game_state === 2'd3) begin
            $display("[%0t] PASS: Wrong input moved game to GAME_OVER (final score=%0d)",
                     $time, score);
        end

        // 5. Quick restart from GAME_OVER -> fresh sequence & score reset
        pulse_start_game();
        wait_for_state(2'd1, 10);
        repeat (3) @(posedge clk);
        #1;
        if ((score === 14'd0) && (active_lane !== 4'hx)) begin
            $display("[%0t] PASS: Quick restart from GAME_OVER (score=%0d, new step 0 lane=%0d)",
                     $time, score, active_lane);
        end else begin
            $display("[%0t] FAIL: restart check failed (score=%0d, lane=%0d)",
                     $time, score, active_lane);
            err_cnt++;
        end

        // 6. Return to IDLE from GAME_OVER check
        wait_for_state(2'd2, 200_000);
        repeat (2) @(posedge clk);
        toggle_lane(active_lane ^ 4'h2);
        wait_for_state(2'd3, 20);
        pulse_return_idle();
        wait_for_state(2'd0, 10);
        if (game_state === 2'd0) begin
            $display("[%0t] PASS: return_to_idle moved GAME_OVER -> IDLE", $time);
        end

        $display("=== Summary: %0d error(s) ===", err_cnt);
        $finish;
    end
endmodule