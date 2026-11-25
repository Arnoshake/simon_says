`timescale 1ns / 1ps

module sequence_generator #(
    parameter SEQUENCE_LEN=64,
    parameter DATA_WIDTH=4,
    parameter logic [31:0] SEED = 32'hDEADBEEF // Must be non-zero!
)(
    input  logic       rst_n,
    input  logic       clk,
    input  logic       enable,
    output logic [DATA_WIDTH-1:0] game_sequence[SEQUENCE_LEN-1:0]
);
    
    // 32-bit internal LFSR state
    logic [31:0] lfsr_state;

    // 32-bit Galois LFSR step function (maximal-length polynomial: x^32 + x^22 + x^2 + x^1 + 1)
    function automatic logic [31:0] next_lfsr(input logic [31:0] current);
        logic feedback;
        feedback = current[0];
        next_lfsr = current >> 1;
        if (feedback) begin
            next_lfsr ^= 32'h80200003; // Tap mask
        end
    endfunction
    
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // Safeguard: an LFSR locked at 0 will output 0 forever
            lfsr_state <= (SEED == 32'h0) ? 32'h1 : SEED;
            
            for (int i = 0; i < SEQUENCE_LEN; i++) begin
                game_sequence[i] <= '0;
            end
        end else if (enable) begin //initially had enable here
            // Temporary variable to step the LFSR multiple times in one clock cycle
            logic [31:0] temp_lfsr;
            temp_lfsr = lfsr_state;

            // Populate every element and bit of the unpacked array
            for (int i = 0; i < SEQUENCE_LEN; i++) begin
                for (int b = 0; b < DATA_WIDTH; b++) begin
                    temp_lfsr      = next_lfsr(temp_lfsr);
                    game_sequence[i][b] <= temp_lfsr[0];
                end
            end

            // Commit the final LFSR state for the next clock cycle
            lfsr_state <= temp_lfsr;
        end
    end
    
endmodule
