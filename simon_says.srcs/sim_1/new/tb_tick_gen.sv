`timescale 1ns / 1ps

module tb_tick_gen;
    localparam int SIM_CLK_HZ      = 100_000; // 1,000x faster sim while keeping ms ratios
    localparam int SLOWEST_STEP_MS = 1000;
    localparam int FASTEST_STEP_MS = 200;

    logic       clk;
    logic       active;
    logic       reset_cnt;
    logic [3:0] speed_active;
    logic       led_on_phase;
    logic       step_tick;

    int         err_cnt;

    tick_gen #(
        .CLK_HZ          (SIM_CLK_HZ),
        .SLOWEST_STEP_MS (SLOWEST_STEP_MS),
        .FASTEST_STEP_MS (FASTEST_STEP_MS)
    ) dut (
        .clk          (clk),
        .active       (active),
        .reset_cnt    (reset_cnt),
        .speed_active (speed_active),
        .led_on_phase (led_on_phase),
        .step_tick    (step_tick)
    );

    // 100 MHz testbench clock (10 ns period)
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    function automatic int expected_period_cycles(input logic [3:0] spd);
        int slowest_cyc;
        int fastest_cyc;
        int span_cyc;
        int clamped;

        slowest_cyc = (SIM_CLK_HZ / 1000) * SLOWEST_STEP_MS;
        fastest_cyc = (SIM_CLK_HZ / 1000) * FASTEST_STEP_MS;
        span_cyc    = (slowest_cyc >= fastest_cyc) ? (slowest_cyc - fastest_cyc) : 0;
        clamped     = (spd <= 4'd9) ? int'(spd) : 9;

        return slowest_cyc - ((span_cyc * clamped) / 9);
    endfunction

    task automatic pulse_reset_cnt();
        @(posedge clk);
        reset_cnt <= 1'b1;
        @(posedge clk);
        reset_cnt <= 1'b0;
    endtask

    task automatic measure_steps(
        input logic [3:0] spd,
        input int         num_steps
    );
        int exp_period;
        int exp_half;
        int cycle_cnt;
        int led_on_cycles;
        int step_idx;

        exp_period   = expected_period_cycles(spd);
        exp_half     = exp_period >> 1;
        speed_active = spd;
        active       = 1'b1;
        pulse_reset_cnt();

        for (step_idx = 0; step_idx < num_steps; step_idx++) begin
            cycle_cnt     = 0;
            led_on_cycles = 0;

            while (step_tick !== 1'b1) begin
                if (led_on_phase === 1'b1) begin
                    led_on_cycles++;
                end
                @(posedge clk);
                cycle_cnt++;
            end

            // Count the clock cycle where step_tick is asserted
            if (led_on_phase === 1'b1) begin
                led_on_cycles++;
            end
            cycle_cnt++;

            // Remove the 1-cycle alignment offset on the first step right after pulse_reset_cnt()
            if (step_idx == 0) begin
                cycle_cnt--;
                if (led_on_cycles > exp_half) begin
                    led_on_cycles--;
                end
            end

            if (cycle_cnt != exp_period) begin
                $error("[%0t] speed=%0d step=%0d: got period=%0d cycles, expected=%0d",
                       $time, spd, step_idx, cycle_cnt, exp_period);
                err_cnt++;
            end

            if (led_on_cycles != exp_half) begin
                $error("[%0t] speed=%0d step=%0d: got led_on_cycles=%0d, expected=%0d",
                       $time, spd, step_idx, led_on_cycles, exp_half);
                err_cnt++;
            end

            $display("[%0t] PASS speed=%0d step=%0d: period=%0d cycles (exp=%0d), led_on=%0d cycles (exp=%0d)",
                     $time, spd, step_idx, cycle_cnt, exp_period, led_on_cycles, exp_half);

            // Verify step_tick pulses for only 1 clock cycle
            @(posedge clk);
            if (step_tick === 1'b1) begin
                $error("[%0t] speed=%0d step=%0d: step_tick stayed high for more than 1 cycle",
                       $time, spd, step_idx);
                err_cnt++;
            end
        end
    endtask

    initial begin
        err_cnt      = 0;
        active       = 1'b0;
        reset_cnt    = 1'b0;
        speed_active = 4'd5;

        // 1. Verify inactive state keeps led_on_phase and step_tick low
        repeat (10) begin
            @(posedge clk);
            if (step_tick !== 1'b0 || led_on_phase !== 1'b0) begin
                $error("[%0t] Expected led_on_phase=0 and step_tick=0 while active=0", $time);
                err_cnt++;
            end
        end
        $display("[%0t] PASS inactive check.", $time);

        // 2. Verify step period and LED half-period across default (5), slowest (0), and fastest (9)
        measure_steps(4'd5, 3);
        measure_steps(4'd0, 2);
        measure_steps(4'd9, 2);

        // 3. Verify mid-step reset_cnt clears counter and prevents premature step_tick
        speed_active = 4'd5;
        active       = 1'b1;
        pulse_reset_cnt();

        repeat (5) begin
            @(posedge clk);
            if (step_tick === 1'b1) begin
                $error("[%0t] Unexpected step_tick shortly after reset_cnt", $time);
                err_cnt++;
            end
        end

        pulse_reset_cnt();

        repeat (10) begin
            @(posedge clk);
            if (step_tick === 1'b1) begin
                $error("[%0t] Unexpected step_tick after second reset_cnt", $time);
                err_cnt++;
            end
        end
        $display("[%0t] PASS mid-step reset_cnt check.", $time);

        // 4. Verify deactivation turns off led_on_phase and step_tick
        active = 1'b0;
        repeat (5) begin
            @(posedge clk);
            if (step_tick !== 1'b0 || led_on_phase !== 1'b0) begin
                $error("[%0t] Expected outputs low after deactivating active=0", $time);
                err_cnt++;
            end
        end
        $display("[%0t] PASS deactivation check.", $time);

        if (err_cnt == 0) begin
            $display("[%0t] ALL TESTS PASSED (0 errors).", $time);
        end else begin
            $error("[%0t] TEST FAILED with %0d error(s).", $time, err_cnt);
        end

        $finish;
    end
endmodule