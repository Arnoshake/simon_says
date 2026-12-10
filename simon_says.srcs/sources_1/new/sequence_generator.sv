`timescale 1ns / 1ps
/*
Created by Vander and customized by Zach for the sequence_done pulse and making sure it has a seed upon boot
*/
module sequence_generator #(
    parameter int SEQUENCE_LEN = 64,
    parameter int DATA_WIDTH   = 4,
    parameter logic [31:0] SEED = 32'hDEADBEEF // Must be non-zero!
)(
    input  logic                  rst_n,
    input  logic                  clk,
    input  logic                  enable,
    output logic [DATA_WIDTH-1:0] game_sequence [SEQUENCE_LEN-1:0],
    output logic                  sequence_done
);

    // 32-bit internal LFSR state
    logic [31:0] lfsr_state;
    logic [6:0]  gen_idx;
    logic        generating;

    // 32-bit Galois LFSR step function (maximal-length polynomial: x^32 + x^22 + x^2 + x^1 + 1)
    function automatic logic [31:0] next_lfsr(input logic [31:0] current);
        logic feedback;
        feedback  = current[0];
        next_lfsr = current >> 1;
        if (feedback) begin
            next_lfsr ^= 32'h80200003; // Tap mask
        end
    endfunction

    // Generate a DATA_WIDTH-bit value and advance LFSR state by DATA_WIDTH steps
    function automatic logic [31:0] step_word(
        input  logic [31:0]           start_state,
        output logic [DATA_WIDTH-1:0] word_out
    );
        logic [31:0] s;
        logic [DATA_WIDTH-1:0] w;
        begin
            s = start_state;
            w = '0;
            for (int b = 0; b < DATA_WIDTH; b++) begin
                s    = next_lfsr(s);
                w[b] = s[0];
            end
            word_out  = w;
            step_word = s;
        end
    endfunction

    // Required because simon_says ties rst_n = 1'b1; prevents LFSR from powering up at 0
    initial begin
        lfsr_state    = (SEED == 32'h0) ? 32'h1 : SEED;
        sequence_done = 1'b0;
        generating    = 1'b0;
        gen_idx       = '0;
//        for (int i = 0; i < SEQUENCE_LEN; i++) begin
//            game_sequence[i] = '0;
//        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lfsr_state    <= (SEED == 32'h0) ? 32'h1 : SEED;
            sequence_done <= 1'b0;
            generating    <= 1'b0;
            gen_idx       <= '0;
//            for (int i = 0; i < SEQUENCE_LEN; i++) begin
//                game_sequence[i] <= '0;
//            end
        end else if (enable) begin
            generating    <= 1'b1;
            gen_idx       <= '0;
            sequence_done <= 1'b0;
        end else if (generating) begin
            logic [31:0] next_s;
            logic [DATA_WIDTH-1:0] lane_val;
            next_s = step_word(lfsr_state, lane_val);

            game_sequence[gen_idx] <= lane_val;
            lfsr_state             <= next_s;

            if (gen_idx == SEQUENCE_LEN - 1) begin
                generating    <= 1'b0;
                sequence_done <= 1'b1;
            end else begin
                gen_idx <= gen_idx + 7'd1;
            end
        end else begin
            lfsr_state    <= next_lfsr(lfsr_state); // Free-run for random seed on button press
            sequence_done <= 1'b0;
        end
    end

endmodule