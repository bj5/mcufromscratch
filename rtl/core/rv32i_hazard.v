//==============================================================================
// RV32I Hazard Detection & Data Forwarding Unit (Verilog-2001)
//==============================================================================
module rv32i_hazard (
    // ID stage sources (for Load-Use detection)
    input  wire        id_valid,
    input  wire        id_uses_rs1,
    input  wire        id_uses_rs2,
    input  wire [4:0]  id_rs1,
    input  wire [4:0]  id_rs2,
    // EX stage destination & flags
    input  wire        ex_valid,
    input  wire        ex_mem_read,
    input  wire [4:0]  ex_rd,
    input  wire [4:0]  ex_rs1,
    input  wire [4:0]  ex_rs2,
    // MEM stage destination
    input  wire        mem_valid,
    input  wire        mem_reg_write,
    input  wire        mem_is_load,
    input  wire [4:0]  mem_rd,
    // WB stage destination
    input  wire        wb_valid,
    input  wire        wb_reg_write,
    input  wire [4:0]  wb_rd,
    // Outputs
    output wire [1:0]  fwd_rs1_sel,   // 00: id_ex, 01: ex_mem, 10: mem_wb
    output wire [1:0]  fwd_rs2_sel,   // 00: id_ex, 01: ex_mem, 10: mem_wb
    output wire        load_use_stall
);

    // Load-Use stall: instruction in EX is a Load and instruction in ID reads its rd
    wire match_rs1 = id_uses_rs1 && (id_rs1 != 5'd0) && (id_rs1 == ex_rd);
    wire match_rs2 = id_uses_rs2 && (id_rs2 != 5'd0) && (id_rs2 == ex_rd);

    assign load_use_stall = id_valid && ex_valid && ex_mem_read && (ex_rd != 5'd0) &&
                            (match_rs1 || match_rs2);

    // Forwarding to EX stage
    // Priority: EX/MEM (only if not load; if it were load, load_use_stall already delayed EX by 1 cycle so it's now in MEM/WB) > MEM/WB > ID/EX
    assign fwd_rs1_sel = (ex_rs1 != 5'd0 && mem_valid && mem_reg_write && !mem_is_load && (mem_rd == ex_rs1)) ? 2'b01 :
                         (ex_rs1 != 5'd0 && wb_valid  && wb_reg_write  && (wb_rd == ex_rs1))                  ? 2'b10 :
                         2'b00;

    assign fwd_rs2_sel = (ex_rs2 != 5'd0 && mem_valid && mem_reg_write && !mem_is_load && (mem_rd == ex_rs2)) ? 2'b01 :
                         (ex_rs2 != 5'd0 && wb_valid  && wb_reg_write  && (wb_rd == ex_rs2))                  ? 2'b10 :
                         2'b00;

endmodule
