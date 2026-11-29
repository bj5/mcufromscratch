//==============================================================================
// RV32I 32x32 Register File with WB->ID Transparent Forwarding (Verilog-2001)
//==============================================================================
module rv32i_regfile (
    input  wire        clk,
    input  wire        rst_n,
    // Read ports (ID stage)
    input  wire [4:0]  rs1_addr,
    input  wire [4:0]  rs2_addr,
    output wire [31:0] rs1_data,
    output wire [31:0] rs2_data,
    // Write port (WB stage)
    input  wire        wb_we,
    input  wire [4:0]  wb_rd_addr,
    input  wire [31:0] wb_rd_data
);

    reg [31:0] regs [1:31];
    integer i;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 1; i <= 31; i = i + 1) begin
                regs[i] <= 32'd0;
            end
        end else begin
            if (wb_we && (wb_rd_addr != 5'd0)) begin
                regs[wb_rd_addr] <= wb_rd_data;
            end
        end
    end

    // Combinational read with WB->ID bypass
    assign rs1_data = (rs1_addr == 5'd0) ? 32'd0 :
                      ((wb_we && (wb_rd_addr == rs1_addr)) ? wb_rd_data : regs[rs1_addr]);

    assign rs2_data = (rs2_addr == 5'd0) ? 32'd0 :
                      ((wb_we && (wb_rd_addr == rs2_addr)) ? wb_rd_data : regs[rs2_addr]);

endmodule
