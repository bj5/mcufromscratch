//==============================================================================
// RV32I + Zicsr Constants and Definitions (Verilog-2001)
//==============================================================================
`ifndef RV32I_DEFINES_VH
`define RV32I_DEFINES_VH

// Base Opcodes (inst[6:0])
`define OPCODE_LUI      7'b0110111
`define OPCODE_AUIPC    7'b0010111
`define OPCODE_JAL      7'b1101111
`define OPCODE_JALR     7'b1100111
`define OPCODE_BRANCH   7'b1100011
`define OPCODE_LOAD     7'b0000011
`define OPCODE_STORE    7'b0100011
`define OPCODE_OP_IMM   7'b0010011
`define OPCODE_OP       7'b0110011
`define OPCODE_MISC_MEM 7'b0001111
`define OPCODE_SYSTEM   7'b1110011

// ALU Operations (4-bit)
`define ALU_ADD         4'd0
`define ALU_SUB         4'd1
`define ALU_SLL         4'd2
`define ALU_SLT         4'd3
`define ALU_SLTU        4'd4
`define ALU_XOR         4'd5
`define ALU_SRL         4'd6
`define ALU_SRA         4'd7
`define ALU_OR          4'd8
`define ALU_AND         4'd9
`define ALU_COPY_B      4'd10

// Branch funct3
`define BR_BEQ          3'b000
`define BR_BNE          3'b001
`define BR_BLT          3'b100
`define BR_BGE          3'b101
`define BR_BLTU         3'b110
`define BR_BGEU         3'b111

// Load/Store funct3
`define MEM_BYTE        3'b000
`define MEM_HALF        3'b001
`define MEM_WORD        3'b010
`define MEM_BYTE_U      3'b100
`define MEM_HALF_U      3'b101

// CSR Operations (funct3 for SYSTEM)
`define CSR_OP_NONE     2'd0
`define CSR_OP_RW       2'd1
`define CSR_OP_RS       2'd2
`define CSR_OP_RC       2'd3

// Machine CSR Addresses
`define CSR_MSTATUS     12'h300
`define CSR_MISA        12'h301
`define CSR_MIE         12'h304
`define CSR_MTVEC       12'h305
`define CSR_MSCRATCH    12'h340
`define CSR_MEPC        12'h341
`define CSR_MCAUSE      12'h342
`define CSR_MTVAL       12'h343
`define CSR_MIP         12'h344
`define CSR_MCYCLE      12'hB00
`define CSR_MINSTRET    12'hB02
`define CSR_MCYCLEH     12'hB80
`define CSR_MINSTRETH   12'hB82
`define CSR_MVENDORID   12'hF11
`define CSR_MARCHID     12'hF12
`define CSR_MIMPID      12'hF13
`define CSR_MHARTID     12'hF14

// Trap Causes (mcause)
`define CAUSE_MISALIGNED_FETCH  32'h0000_0000
`define CAUSE_ILLEGAL_INST      32'h0000_0002
`define CAUSE_BREAKPOINT        32'h0000_0003
`define CAUSE_MISALIGNED_LOAD   32'h0000_0004
`define CAUSE_MISALIGNED_STORE  32'h0000_0006
`define CAUSE_ECALL_M           32'h0000_000B

`define CAUSE_IRQ_MTI           32'h8000_0007
`define CAUSE_IRQ_MEI           32'h8000_000B

// NOP Instruction (ADDI x0, x0, 0)
`define RV32I_NOP               32'h0000_0013

`endif
