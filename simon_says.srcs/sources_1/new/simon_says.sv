`timescale 1ns / 1ps

module simon_says #(
    parameter int MAX_SEQ_LEN = 64,
    parameter int CLK_HZ      = 100_000_000
)(
    input  logic        clk,              // 100 MHz system clock
    input  logic        speed_up_pulse,   // 1-cycle pulse from btnU
    input  logic        speed_down_pulse, // 1-cycle pulse from btnD
    input  logic        start_game_pulse, // 1-cycle pulse from btnC
    input  logic        return_to_idle,   // 1-cycle pulse to return to IDLE from GAME_OVER
    input  logic [15:0] sw_sync,          // Debounced switch states (stay in position)
    input  logic [3:0]  rightmost_sw,     // Latched upper lane bound (0..15)
    output logic [1:0]  game_state,       // 0: IDLE, 1: SHOW_SEQ, 2: PLAYER_TURN, 3: GAME_OVER
    output logic        seq_led_on,       // 1 while illuminating a sequence step
    output logic [3:0]  active_lane,      // Active sequence lane (0..15)
    output logic [3:0]  speed_lvl,        // Speed setting (0..9)
    output logic [13:0] score             // Player score (0..9999)
);

    typedef enum logic [1:0] {
        S_IDLE        = 2'd0,
        S_SHOW_SEQ    = 2'd1,
        S_PLAYER_TURN = 2'd2,
        S_GAME_OVER   = 2'd3
    } state_t;

    state_t state_q;

    // -------------------------------------------------------------------------
    // 1. Datapath & Sequence Storage Signals
    // -------------------------------------------------------------------------
    logic [3:0]  latched_speed;
    logic [3:0]  master_sequence [MAX_SEQ_LEN-1:0];
    logic [$clog2(MAX_SEQ_LEN+1)-1:0] seq_len; // tracks what round the game is one
    logic [$clog2(MAX_SEQ_LEN)-1:0]   play_idx; // tracks the seq as its being displayed
    logic [$clog2(MAX_SEQ_LEN)-1:0]   turn_idx; // tracks the players inputs
    logic [15:0] sw_prev;

    // Tick generator & status flags
    logic        reset_tick_cnt;
    logic        led_on_phase;
    logic        step_tick;

    logic        seq_done;
    logic        wrong_input;
    logic        turn_done;

    // Sequence generator control
    logic        seq_gen_enable;
    logic        seq_gen_enable_d; //latched one
    logic        seq_gen_reset;
    logic        seq_gen_done;

    // -------------------------------------------------------------------------
    // 2. Submodule Instantiations
    // -------------------------------------------------------------------------
    fsmd u_fsmd (
        .clk              (clk),
        .start_game_pulse (start_game_pulse),
        .seq_done         (seq_done),
        .wrong_input      (wrong_input),
        .turn_done        (turn_done),
        .return_to_idle   (return_to_idle),
        .game_state       (game_state)
    );

    assign state_q = state_t'(game_state);
    state_t prev_state_q;
    always_ff @(posedge clk) begin
        prev_state_q <= state_q;
    end

    tick_gen #(
        .CLK_HZ (CLK_HZ)
    ) u_tick_gen (
        .clk          (clk),
        .active       (state_q == S_SHOW_SEQ),
        .reset_cnt    (reset_tick_cnt),
        .speed_active (latched_speed),
        .led_on_phase (led_on_phase),
        .step_tick    (step_tick)
    );

    sequence_generator #(
        .SEQUENCE_LEN (MAX_SEQ_LEN),
        .DATA_WIDTH   (4)
    ) u_sequence_generator (
        .clk           (clk),
        .enable        (seq_gen_enable_d),
        .rst_n         (seq_gen_reset),
        .game_sequence (master_sequence),
        .sequence_done (seq_gen_done)
    );

    // -------------------------------------------------------------------------
    // 3. Combinational Phase Status & Control Flags
    // -------------------------------------------------------------------------
    logic [15:0] sw_toggle;
    logic        sw_toggled;
    logic [3:0]  expected_lane;

    assign sw_toggle  = sw_sync ^ sw_prev;
    assign sw_toggled = (sw_toggle != 16'd0);
    assign seq_gen_enable = ((state_q == S_IDLE) || (state_q == S_GAME_OVER)) && start_game_pulse;

    assign expected_lane = (master_sequence[turn_idx] <= rightmost_sw)
                           ? master_sequence[turn_idx]
                           : ((rightmost_sw == 4'd0)
                              ? 4'd0
                              : (master_sequence[turn_idx] % ({1'b0, rightmost_sw} + 5'd1)));

    always_ff @(posedge clk) begin
        seq_gen_enable_d <= seq_gen_enable;
    end
    always_comb begin
        reset_tick_cnt = 1'b0;
        seq_done       = 1'b0;
        wrong_input    = 1'b0;
        turn_done      = 1'b0;
        seq_gen_reset  = 1'b1; // Active-low reset: 1 during normal operation

        if (start_game_pulse || ((prev_state_q == S_GAME_OVER) && (state_q == S_SHOW_SEQ))) begin
            seq_gen_reset = 1'b0;
        end

        // Assert seq_done on the final step's step_tick during playback
        if ((state_q == S_SHOW_SEQ) && step_tick &&
            (($bits(seq_len))'(play_idx) == (seq_len - ($bits(seq_len))'(1)))) begin
            seq_done = 1'b1;
        end

        // Reset tick generator when starting a game or entering S_SHOW_SEQ
        if (((prev_state_q != S_SHOW_SEQ) && (state_q == S_SHOW_SEQ)) || start_game_pulse) begin
            reset_tick_cnt = 1'b1;
        end
        // Drive wrong_input and turn_done when a switch toggles during S_PLAYER_TURN
        if ((state_q == S_PLAYER_TURN) && sw_toggled) begin
            if (!($onehot(sw_toggle) && sw_toggle[expected_lane])) begin
                wrong_input = 1'b1;
            end else if (($bits(seq_len))'(turn_idx) == (seq_len - ($bits(seq_len))'(1))) begin
                turn_done = 1'b1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 4. Switch Edge Tracker (Runs Every Cycle)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        sw_prev <= sw_sync;
    end

    // -------------------------------------------------------------------------
    // 5. Phase A: Idle Configuration & Game Initialization
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (state_q == S_IDLE) begin
            if (speed_up_pulse) begin
                speed_lvl <= (speed_lvl < 4'd9) ? (speed_lvl + 4'd1) : 4'd9;
            end else if (speed_down_pulse) begin
                speed_lvl <= (speed_lvl > 4'd0) ? (speed_lvl - 4'd1) : 4'd0;
            end
        end

        if (((state_q == S_IDLE) || (state_q == S_GAME_OVER)) && start_game_pulse) begin
            latched_speed <= speed_lvl;
        end
    end

    // -------------------------------------------------------------------------
    // 6. Phase B: Sequence Playback (S_SHOW_SEQ)
    // -------------------------------------------------------------------------
    
    // note that play_idx and seq_len are different bit widths due to 0 vs 1 indexing (idx vs len)
    
    always_ff @(posedge clk) begin
        if (((state_q == S_IDLE) || (state_q == S_GAME_OVER)) && start_game_pulse) begin
            play_idx   <= '0;
            seq_led_on <= 1'b0;
        end else if (state_q == S_SHOW_SEQ) begin
            // TODO: Set active_lane from master_sequence[play_idx] (clamped/masked to rightmost_sw)
            active_lane <= (master_sequence[play_idx] <= rightmost_sw) // make sure the sequence idx is within the active lane
                           ? master_sequence[play_idx] // sequence idx is within the lane
                           : ((rightmost_sw == 4'd0) //if the sequence idx is outside the active lane due to the active lane being 1 switch wide
                              ? 4'd0 // sets the active lane to that single switch
                              : (master_sequence[play_idx] % ({1'b0, rightmost_sw} + 5'd1))); // otherwise modulus the sequence so it is within
            // TODO: Drive seq_led_on from led_on_phase
            seq_led_on <= led_on_phase;
            // TODO: Increment play_idx on step_tick while play_idx < seq_len - 1; reset play_idx/turn_idx when done
            
            // Step to next sequence entry on step_tick
            if (step_tick) begin
                if (play_idx < (seq_len - ($bits(play_idx))'(1))) begin
                    play_idx <= play_idx + ($bits(play_idx))'(1);  //increment to the next entry if not at end
                end else begin
                    play_idx <= '0; // if you're at the end, reset your idx for the next entry to begin
                end
            end
        end else begin
            seq_led_on <= 1'b0; //safety to ensure LED is off outside of this phase
        end
    end

    // -------------------------------------------------------------------------
    // 7. Phase C: Player Turn & Score Progression (S_PLAYER_TURN)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (((state_q == S_IDLE) || (state_q == S_GAME_OVER)) && start_game_pulse) begin
            score    <= '0;
            seq_len  <= ($bits(seq_len))'(1);
            turn_idx <= '0;
        end else if ((state_q == S_SHOW_SEQ) && step_tick &&
                     !(play_idx < (seq_len - ($bits(play_idx))'(1)))) begin
            turn_idx <= '0;
        end else if (state_q == S_PLAYER_TURN) begin
            if (sw_toggled) begin
                // Require a single switch toggle on the expected lane
                if ($onehot(sw_toggle) && sw_toggle[expected_lane]) begin
                    if (($bits(seq_len))'(turn_idx) < (seq_len - ($bits(seq_len))'(1))) begin
                        turn_idx <= turn_idx + ($bits(turn_idx))'(1);
                    end else begin
                        turn_idx <= '0;
                        score <= (score < 14'd9999) ? (score + 14'd1) : 14'd9999;
                        if (seq_len < ($bits(seq_len))'(MAX_SEQ_LEN)) begin
                            seq_len <= seq_len + ($bits(seq_len))'(1);
                        end
                    end
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // 8. Phase D: Game Over Housekeeping (S_GAME_OVER)
    // -------------------------------------------------------------------------
    // TODO: If start_game_pulse is used for quick restart, re-initialize game state/sequence here
    // (Handled in single-driver blocks above so Vivado does not infer multiple drivers)

    // -------------------------------------------------------------------------
    // 9. Power-Up Defaults
    // -------------------------------------------------------------------------
    initial begin
        speed_lvl     = 4'd5;
        latched_speed = 4'd5;
        score         = 14'd0;
        active_lane   = 4'd0;
        seq_led_on    = 1'b0;
        seq_len       = '0;
        play_idx      = '0;
        turn_idx      = '0;
        sw_prev       = 16'd0;
        seq_gen_enable_d = 1'b0;
        for (int i = 0; i < MAX_SEQ_LEN; i++) begin
            master_sequence[i] = 4'd0;
        end
    end

endmodule