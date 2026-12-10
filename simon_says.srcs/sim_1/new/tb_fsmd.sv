`timescale 1ns / 1ps

module tb_fsmd;

    localparam logic [1:0] S_IDLE        = 2'd0;
    localparam logic [1:0] S_SHOW_SEQ    = 2'd1;
    localparam logic [1:0] S_PLAYER_TURN = 2'd2;
    localparam logic [1:0] S_GAME_OVER   = 2'd3;

    logic       clk              = 1'b0;
    logic       start_game_pulse = 1'b0;
    logic       seq_done         = 1'b0;
    logic       wrong_input      = 1'b0;
    logic       turn_done        = 1'b0;
    logic       return_to_idle   = 1'b0;
    logic [1:0] game_state;

    int errors = 0;

    // 100 MHz clock (10 ns period)
    always #5 clk = ~clk;

    fsmd dut (
        .clk              (clk),
        .start_game_pulse (start_game_pulse),
        .seq_done         (seq_done),
        .wrong_input      (wrong_input),
        .turn_done        (turn_done),
        .return_to_idle   (return_to_idle),
        .game_state       (game_state)
    );

    // Apply a 1-cycle input combination and verify the resulting state on the next clock edge
    task automatic apply_and_check(
        input logic       t_start,
        input logic       t_seq_done,
        input logic       t_wrong,
        input logic       t_turn_done,
        input logic       t_ret_idle,
        input logic [1:0] expected_state,
        input string      desc
    );
        @(negedge clk);
        start_game_pulse = t_start;
        seq_done         = t_seq_done;
        wrong_input      = t_wrong;
        turn_done        = t_turn_done;
        return_to_idle   = t_ret_idle;

        @(posedge clk);
        #1; // Let nonblocking state register settle
        if (game_state !== expected_state) begin
            $error("FAIL [%0t] %s: expected state %0d, got %0d",
                   $time, desc, expected_state, game_state);
            errors++;
        end

        // Clear pulses before next cycle
        @(negedge clk);
        start_game_pulse = 1'b0;
        seq_done         = 1'b0;
        wrong_input      = 1'b0;
        turn_done        = 1'b0;
        return_to_idle   = 1'b0;
    endtask

    initial begin
        #1;
        // 1. Power-up state check
        if (game_state !== S_IDLE) begin
            $error("FAIL [%0t] Initial state: expected S_IDLE (0), got %0d", $time, game_state);
            errors++;
        end

        // 2. S_IDLE: ignore unrelated signals, transition only on start_game_pulse
        apply_and_check(0, 1, 0, 0, 0, S_IDLE,     "IDLE ignores seq_done");
        apply_and_check(0, 0, 1, 0, 0, S_IDLE,     "IDLE ignores wrong_input");
        apply_and_check(0, 0, 0, 1, 0, S_IDLE,     "IDLE ignores turn_done");
        apply_and_check(0, 0, 0, 0, 1, S_IDLE,     "IDLE ignores return_to_idle");
        apply_and_check(1, 0, 0, 0, 0, S_SHOW_SEQ, "IDLE -> SHOW_SEQ on start_game_pulse");

        // 3. S_SHOW_SEQ: hold on idle/irrelevant pulses, advance on seq_done
        apply_and_check(0, 0, 0, 0, 0, S_SHOW_SEQ,    "SHOW_SEQ holds when inputs low");
        apply_and_check(0, 0, 1, 0, 0, S_SHOW_SEQ,    "SHOW_SEQ ignores wrong_input");
        apply_and_check(0, 0, 0, 1, 0, S_SHOW_SEQ,    "SHOW_SEQ ignores turn_done");
        apply_and_check(0, 0, 0, 0, 1, S_SHOW_SEQ,    "SHOW_SEQ ignores return_to_idle");
        apply_and_check(1, 1, 0, 0, 0, S_SHOW_SEQ,    "SHOW_SEQ priority: start_game_pulse beats seq_done");
        apply_and_check(0, 1, 0, 0, 0, S_PLAYER_TURN, "SHOW_SEQ -> PLAYER_TURN on seq_done");

        // 4. S_PLAYER_TURN: hold on idle/irrelevant pulses, advance on turn_done
        apply_and_check(0, 0, 0, 0, 0, S_PLAYER_TURN, "PLAYER_TURN holds when inputs low");
        apply_and_check(0, 1, 0, 0, 0, S_PLAYER_TURN, "PLAYER_TURN ignores seq_done");
        apply_and_check(0, 0, 0, 0, 1, S_PLAYER_TURN, "PLAYER_TURN ignores return_to_idle");
        apply_and_check(0, 0, 0, 1, 0, S_SHOW_SEQ,    "PLAYER_TURN -> SHOW_SEQ on turn_done");

        // Return to S_PLAYER_TURN to test priority and wrong_input
        apply_and_check(0, 1, 0, 0, 0, S_PLAYER_TURN, "SHOW_SEQ -> PLAYER_TURN for fault tests");
        apply_and_check(1, 0, 1, 0, 0, S_SHOW_SEQ,    "PLAYER_TURN priority: start_game_pulse beats wrong_input");
        apply_and_check(0, 1, 0, 0, 0, S_PLAYER_TURN, "SHOW_SEQ -> PLAYER_TURN for wrong_input priority");
        apply_and_check(0, 0, 1, 1, 0, S_GAME_OVER,   "PLAYER_TURN priority: wrong_input beats turn_done");

        // 5. S_GAME_OVER: hold on idle/irrelevant pulses, test quick restart and return_to_idle
        apply_and_check(0, 0, 0, 0, 0, S_GAME_OVER, "GAME_OVER holds when inputs low");
        apply_and_check(0, 1, 0, 0, 0, S_GAME_OVER, "GAME_OVER ignores seq_done");
        apply_and_check(0, 0, 1, 0, 0, S_GAME_OVER, "GAME_OVER ignores wrong_input");
        apply_and_check(0, 0, 0, 1, 0, S_GAME_OVER, "GAME_OVER ignores turn_done");
        apply_and_check(1, 0, 0, 0, 1, S_SHOW_SEQ,  "GAME_OVER priority: start_game_pulse beats return_to_idle");

        // Walk back to GAME_OVER and test return_to_idle -> S_IDLE
        apply_and_check(0, 1, 0, 0, 0, S_PLAYER_TURN, "SHOW_SEQ -> PLAYER_TURN");
        apply_and_check(0, 0, 1, 0, 0, S_GAME_OVER,   "PLAYER_TURN -> GAME_OVER");
        apply_and_check(0, 0, 0, 0, 1, S_IDLE,        "GAME_OVER -> IDLE on return_to_idle");

        if (errors == 0)
            $display("=== ALL FSMD TESTS PASSED (0 errors) ===");
        else
            $display("=== FSMD TESTS FAILED (%0d errors) ===", errors);

        $finish;
    end

endmodule