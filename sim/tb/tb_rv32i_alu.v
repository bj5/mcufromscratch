`timescale 1ns/1ps
`include "rv32i_defines.vh"

module tb_rv32i_alu;
    reg  [3:0]  alu_op;
    reg  [31:0] op_a;
    reg  [31:0] op_b;
    wire [31:0] result;

    rv32i_alu dut (
        .alu_op (alu_op),
        .op_a   (op_a),
        .op_b   (op_b),
        .result (result)
    );

    integer errs;

    task check;
        input [3:0]  op;
        input [31:0] a;
        input [31:0] b;
        input [31:0] expected;
        begin
            alu_op = op;
            op_a   = a;
            op_b   = b;
            #1;
            if (result !== expected) begin
                $display("FAIL: op=%0d a=0x%08X b=0x%08X got=0x%08X exp=0x%08X", op, a, b, result, expected);
                errs = errs + 1;
            end
        end
    endtask

    initial begin
        errs = 0;
        check(`ALU_ADD,    32'h0000_0010, 32'hFFFF_FFF0, 32'h0000_0000);
        check(`ALU_SUB,    32'h0000_0005, 32'h0000_000A, 32'hFFFF_FFFB);
        check(`ALU_SLL,    32'h0000_0001, 32'h0000_0024, 32'h0000_0010); // shamt=4
        check(`ALU_SLT,    32'hFFFF_FFFF, 32'h0000_0001, 32'h0000_0001);
        check(`ALU_SLTU,   32'hFFFF_FFFF, 32'h0000_0001, 32'h0000_0000);
        check(`ALU_XOR,    32'hA5A5_5A5A, 32'hFFFF_0000, 32'h5A5A_5A5A);
        check(`ALU_SRL,    32'h8000_0000, 32'h0000_0004, 32'h0800_0000);
        check(`ALU_SRA,    32'h8000_0000, 32'h0000_0004, 32'hF800_0000);
        check(`ALU_OR,     32'h1234_0000, 32'h0000_5678, 32'h1234_5678);
        check(`ALU_AND,    32'hFFFF_00FF, 32'h1234_5678, 32'h1234_0078);
        check(`ALU_COPY_B, 32'h1111_2222, 32'hCAFE_BABE, 32'hCAFE_BABE);

        if (errs == 0)
            $display("tb_rv32i_alu: ALL TESTS PASSED");
        else
            $display("ERROR: tb_rv32i_alu FAILED (%0d errors)", errs);
        $finish;
    end
endmodule
