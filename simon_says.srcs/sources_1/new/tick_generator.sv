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
    always_comb begin
        clamped_speed      = (speed_active <= 4'd9) ? speed_active : 4'd9;
        step_period_cycles = SLOWEST_CYCLES - ((STEP_SPAN * 32'(clamped_speed)) / 32'd9);
        half_period_cycles = step_period_cycles >> 1;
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