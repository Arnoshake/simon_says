`timescale 1ns / 1ps

module tick_gen #(
    parameter int CLK_HZ          = 100_000_000,
    parameter int SLOWEST_STEP_MS = 1500, // speed_active = 0 (1.50 s per step)
    parameter int FASTEST_STEP_MS = 400   // speed_active = 9 (0.40 s per step)
)(
    input  logic       clk,
    input  logic       active,       // High during S_SHOW_SEQ
    input  logic       reset_cnt,    // Clears counter on round/game start
    input  logic [3:0] speed_active, // Latched speed (0..9)
    output logic       led_on_phase, // High during first half of step
    output logic       step_tick     // 1-cycle pulse at end of step interval
);

    localparam int SLOWEST_CYCLES = (CLK_HZ / 1000) * SLOWEST_STEP_MS;
    localparam int FASTEST_CYCLES = (CLK_HZ / 1000) * FASTEST_STEP_MS;
    localparam int STEP_SPAN      = (SLOWEST_CYCLES >= FASTEST_CYCLES)
                                    ? (SLOWEST_CYCLES - FASTEST_CYCLES)
                                    : 0;

    logic [3:0] clamped_speed;
    logic [31:0] step_period_cycles;
    logic [31:0] half_period_cycles;
    logic [31:0] cycle_cnt;

    // Clamp speed_active into 0..9 and linearly scale step duration from slowest (0) to fastest (9)
    logic [31:0] target_period_comb;
    always_comb begin
        clamped_speed      = (speed_active <= 4'd9) ? speed_active : 4'd9;
        case (clamped_speed)
            4'd0:    target_period_comb = SLOWEST_CYCLES;
            4'd1:    target_period_comb = SLOWEST_CYCLES - ((STEP_SPAN * 1) / 9);
            4'd2:    target_period_comb = SLOWEST_CYCLES - ((STEP_SPAN * 2) / 9);
            4'd3:    target_period_comb = SLOWEST_CYCLES - ((STEP_SPAN * 3) / 9);
            4'd4:    target_period_comb = SLOWEST_CYCLES - ((STEP_SPAN * 4) / 9);
            4'd5:    target_period_comb = SLOWEST_CYCLES - ((STEP_SPAN * 5) / 9);
            4'd6:    target_period_comb = SLOWEST_CYCLES - ((STEP_SPAN * 6) / 9);
            4'd7:    target_period_comb = SLOWEST_CYCLES - ((STEP_SPAN * 7) / 9);
            4'd8:    target_period_comb = SLOWEST_CYCLES - ((STEP_SPAN * 8) / 9);
            default: target_period_comb = FASTEST_CYCLES;
        endcase
    end
    
    always_ff @(posedge clk) begin
        step_period_cycles <= target_period_comb;
        half_period_cycles <= target_period_comb >> 1;
    end

    // Drive led_on_phase during the first half of the step and pulse step_tick at the end
    always_comb begin
        led_on_phase = active && (cycle_cnt < half_period_cycles);
        step_tick    = 1'b0;

        if (active && !reset_cnt && (step_period_cycles > 32'd0) &&
            (cycle_cnt == (step_period_cycles - 32'd1))) begin
            step_tick = 1'b1;
        end
    end

    // Count clock cycles while active; clear on inactive or reset_cnt
    always_ff @(posedge clk) begin
        if (!active || reset_cnt) begin
            cycle_cnt <= 32'd0;
        end else if (cycle_cnt >= (step_period_cycles - 32'd1)) begin
            cycle_cnt <= 32'd0;
        end else begin
            cycle_cnt <= cycle_cnt + 32'd1;
        end
    end

    initial begin
        cycle_cnt = 32'd0;
    end

endmodule