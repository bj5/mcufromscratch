//==============================================================================
// RV32I 32-bit Combinational ALU (Verilog-2001)
//==============================================================================
`include "rv32i_defines.vh"

module rv32i_alu (
    input  wire [3:0]  alu_op,
    input  wire [31:0] op_a,
    input  wire [31:0] op_b,
    output reg  [31:0] result
);

    wire [4:0] shamt;
    assign shamt = op_b[4:0];

    always @(*) begin
        case (alu_op)
            `ALU_ADD:    result = op_a + op_b;
            `ALU_SUB:    result = op_a - op_b;
            `ALU_SLL:    result = op_a << shamt;
            `ALU_SLT:    result = ($signed(op_a) < $signed(op_b)) ? 32'd1 : 32'd0;
            `ALU_SLTU:   result = (op_a < op_b) ? 32'd1 : 32'd0;
            `ALU_XOR:    result = op_a ^ op_b;
            `ALU_SRL:    result = op_a >> shamt;
            `ALU_SRA:    result = $signed(op_a) >>> shamt;
            `ALU_OR:     result = op_a | op_b;
            `ALU_AND:    result = op_a & op_b;
            `ALU_COPY_B: result = op_b;
            default:     result = 32'd0;
        endcase
    end

endmodule
