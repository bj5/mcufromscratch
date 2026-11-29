//==============================================================================
// RV32I + Zicsr Instruction Decoder (Verilog-2001)
//==============================================================================
`include "rv32i_defines.vh"

module rv32i_decoder (
    input  wire [31:0] inst,
    output reg  [4:0]  rs1,
    output reg  [4:0]  rs2,
    output reg  [4:0]  rd,
    output reg  [31:0] imm,
    output reg  [3:0]  alu_op,
    output reg         alu_src_a_pc,   // 1: PC, 0: rs1
    output reg         alu_src_b_imm,  // 1: imm, 0: rs2
    output reg         reg_write,
    output reg         uses_rs1,
    output reg         uses_rs2,
    output reg         mem_read,
    output reg         mem_write,
    output reg  [2:0]  mem_funct3,
    output reg         is_branch,
    output reg  [2:0]  branch_funct3,
    output reg         is_jal,
    output reg         is_jalr,
    output reg  [1:0]  csr_op,
    output reg         csr_use_imm,
    output reg         is_ecall,
    output reg         is_ebreak,
    output reg         is_mret,
    output reg         illegal_inst
);

    wire [6:0] opcode = inst[6:0];
    wire [2:0] funct3 = inst[14:12];
    wire [6:0] funct7 = inst[31:25];

    wire [31:0] imm_i = {{20{inst[31]}}, inst[31:20]};
    wire [31:0] imm_s = {{20{inst[31]}}, inst[31:25], inst[11:7]};
    wire [31:0] imm_b = {{19{inst[31]}}, inst[31], inst[7], inst[30:25], inst[11:8], 1'b0};
    wire [31:0] imm_u = {inst[31:12], 12'd0};
    wire [31:0] imm_j = {{11{inst[31]}}, inst[31], inst[19:12], inst[20], inst[30:21], 1'b0};
    wire [31:0] imm_z = {27'd0, inst[19:15]};

    always @(*) begin
        rs1           = inst[19:15];
        rs2           = inst[24:20];
        rd            = inst[11:7];
        imm           = 32'd0;
        alu_op        = `ALU_ADD;
        alu_src_a_pc  = 1'b0;
        alu_src_b_imm = 1'b0;
        reg_write     = 1'b0;
        uses_rs1      = 1'b0;
        uses_rs2      = 1'b0;
        mem_read      = 1'b0;
        mem_write     = 1'b0;
        mem_funct3    = funct3;
        is_branch     = 1'b0;
        branch_funct3 = funct3;
        is_jal        = 1'b0;
        is_jalr       = 1'b0;
        csr_op        = `CSR_OP_NONE;
        csr_use_imm   = 1'b0;
        is_ecall      = 1'b0;
        is_ebreak     = 1'b0;
        is_mret       = 1'b0;
        illegal_inst  = 1'b0;

        case (opcode)
            `OPCODE_LUI: begin
                imm           = imm_u;
                alu_op        = `ALU_COPY_B;
                alu_src_b_imm = 1'b1;
                reg_write     = 1'b1;
            end

            `OPCODE_AUIPC: begin
                imm           = imm_u;
                alu_op        = `ALU_ADD;
                alu_src_a_pc  = 1'b1;
                alu_src_b_imm = 1'b1;
                reg_write     = 1'b1;
            end

            `OPCODE_JAL: begin
                imm       = imm_j;
                is_jal    = 1'b1;
                reg_write = 1'b1;
            end

            `OPCODE_JALR: begin
                if (funct3 == 3'b000) begin
                    imm       = imm_i;
                    is_jalr   = 1'b1;
                    uses_rs1  = 1'b1;
                    reg_write = 1'b1;
                end else begin
                    illegal_inst = 1'b1;
                end
            end

            `OPCODE_BRANCH: begin
                imm       = imm_b;
                is_branch = 1'b1;
                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
                case (funct3)
                    `BR_BEQ, `BR_BNE, `BR_BLT, `BR_BGE, `BR_BLTU, `BR_BGEU: ;
                    default: illegal_inst = 1'b1;
                endcase
            end

            `OPCODE_LOAD: begin
                imm           = imm_i;
                alu_op        = `ALU_ADD;
                alu_src_b_imm = 1'b1;
                uses_rs1      = 1'b1;
                mem_read      = 1'b1;
                reg_write     = 1'b1;
                case (funct3)
                    `MEM_BYTE, `MEM_HALF, `MEM_WORD, `MEM_BYTE_U, `MEM_HALF_U: ;
                    default: illegal_inst = 1'b1;
                endcase
            end

            `OPCODE_STORE: begin
                imm           = imm_s;
                alu_op        = `ALU_ADD;
                alu_src_b_imm = 1'b1;
                uses_rs1      = 1'b1;
                uses_rs2      = 1'b1;
                mem_write     = 1'b1;
                case (funct3)
                    `MEM_BYTE, `MEM_HALF, `MEM_WORD: ;
                    default: illegal_inst = 1'b1;
                endcase
            end

            `OPCODE_OP_IMM: begin
                imm           = imm_i;
                alu_src_b_imm = 1'b1;
                uses_rs1      = 1'b1;
                reg_write     = 1'b1;
                case (funct3)
                    3'b000: alu_op = `ALU_ADD;
                    3'b010: alu_op = `ALU_SLT;
                    3'b011: alu_op = `ALU_SLTU;
                    3'b100: alu_op = `ALU_XOR;
                    3'b110: alu_op = `ALU_OR;
                    3'b111: alu_op = `ALU_AND;
                    3'b001: begin
                        if (funct7 == 7'b0000000) alu_op = `ALU_SLL;
                        else illegal_inst = 1'b1;
                    end
                    3'b101: begin
                        if (funct7 == 7'b0000000)      alu_op = `ALU_SRL;
                        else if (funct7 == 7'b0100000) alu_op = `ALU_SRA;
                        else                           illegal_inst = 1'b1;
                    end
                    default: illegal_inst = 1'b1;
                endcase
            end

            `OPCODE_OP: begin
                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
                reg_write = 1'b1;
                case (funct3)
                    3'b000: begin
                        if (funct7 == 7'b0000000)      alu_op = `ALU_ADD;
                        else if (funct7 == 7'b0100000) alu_op = `ALU_SUB;
                        else                           illegal_inst = 1'b1;
                    end
                    3'b001: begin
                        if (funct7 == 7'b0000000) alu_op = `ALU_SLL;
                        else illegal_inst = 1'b1;
                    end
                    3'b010: begin
                        if (funct7 == 7'b0000000) alu_op = `ALU_SLT;
                        else illegal_inst = 1'b1;
                    end
                    3'b011: begin
                        if (funct7 == 7'b0000000) alu_op = `ALU_SLTU;
                        else illegal_inst = 1'b1;
                    end
                    3'b100: begin
                        if (funct7 == 7'b0000000) alu_op = `ALU_XOR;
                        else illegal_inst = 1'b1;
                    end
                    3'b101: begin
                        if (funct7 == 7'b0000000)      alu_op = `ALU_SRL;
                        else if (funct7 == 7'b0100000) alu_op = `ALU_SRA;
                        else                           illegal_inst = 1'b1;
                    end
                    3'b110: begin
                        if (funct7 == 7'b0000000) alu_op = `ALU_OR;
                        else illegal_inst = 1'b1;
                    end
                    3'b111: begin
                        if (funct7 == 7'b0000000) alu_op = `ALU_AND;
                        else illegal_inst = 1'b1;
                    end
                    default: illegal_inst = 1'b1;
                endcase
            end

            `OPCODE_MISC_MEM: begin
                // FENCE / FENCE.I treated as NOP in single-core in-order MCU
                if ((funct3 != 3'b000) && (funct3 != 3'b001)) begin
                    illegal_inst = 1'b1;
                end
            end

            `OPCODE_SYSTEM: begin
                case (funct3)
                    3'b000: begin
                        if ((inst[19:7] == 13'd0)) begin
                            case (inst[31:20])
                                12'h000: is_ecall     = 1'b1;
                                12'h001: is_ebreak    = 1'b1;
                                12'h302: is_mret      = 1'b1;
                                12'h105: ; // WFI treated as NOP
                                default: illegal_inst = 1'b1;
                            endcase
                        end else begin
                            illegal_inst = 1'b1;
                        end
                    end
                    3'b001: begin // CSRRW
                        csr_op      = `CSR_OP_RW;
                        uses_rs1    = 1'b1;
                        reg_write   = 1'b1;
                    end
                    3'b010: begin // CSRRS
                        csr_op      = `CSR_OP_RS;
                        uses_rs1    = 1'b1;
                        reg_write   = 1'b1;
                    end
                    3'b011: begin // CSRRC
                        csr_op      = `CSR_OP_RC;
                        uses_rs1    = 1'b1;
                        reg_write   = 1'b1;
                    end
                    3'b101: begin // CSRRWI
                        csr_op      = `CSR_OP_RW;
                        csr_use_imm = 1'b1;
                        imm         = imm_z;
                        reg_write   = 1'b1;
                    end
                    3'b110: begin // CSRRSI
                        csr_op      = `CSR_OP_RS;
                        csr_use_imm = 1'b1;
                        imm         = imm_z;
                        reg_write   = 1'b1;
                    end
                    3'b111: begin // CSRRCI
                        csr_op      = `CSR_OP_RC;
                        csr_use_imm = 1'b1;
                        imm         = imm_z;
                        reg_write   = 1'b1;
                    end
                    default: illegal_inst = 1'b1;
                endcase
            end

            default: begin
                illegal_inst = 1'b1;
            end
        endcase
    end

endmodule
