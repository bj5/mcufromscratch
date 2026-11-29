//==============================================================================
// RV32I Machine-Mode CSR Unit (Zicsr) (Verilog-2001)
//==============================================================================
`include "rv32i_defines.vh"

module rv32i_csr (
    input  wire        clk,
    input  wire        rst_n,
    // CSR instruction access (EX stage)
    input  wire [11:0] csr_addr,
    input  wire [1:0]  csr_op,
    input  wire [31:0] csr_wdata,
    input  wire        csr_we,      // Qualified write enable (not suppressed by stall/trap)
    output reg  [31:0] csr_rdata,
    // Instruction retire counter pulse
    input  wire        inst_retire,
    // External & timer interrupts (level sensitive)
    input  wire        timer_irq,
    input  wire        ext_irq,
    // Trap / MRET control
    input  wire        trap_enter,
    input  wire [31:0] trap_pc,
    input  wire [31:0] trap_cause,
    input  wire [31:0] trap_val,
    input  wire        mret_exec,
    // Outputs to core
    output wire [31:0] mtvec_out,
    output wire [31:0] mepc_out,
    output wire        irq_pending,
    output wire [31:0] irq_cause
);

    // CSR registers
    reg        mstatus_mie;
    reg        mstatus_mpie;
    reg        mie_mtie;
    reg        mie_meie;
    reg [31:0] mtvec;
    reg [31:0] mscratch;
    reg [31:0] mepc;
    reg [31:0] mcause;
    reg [31:0] mtval;
    reg [63:0] mcycle;
    reg [63:0] minstret;

    wire [31:0] mstatus_val = {19'd0, 2'b11, 3'd0, mstatus_mpie, 3'd0, mstatus_mie, 3'd0};
    wire [31:0] mie_val     = {20'd0, mie_meie, 3'd0, mie_mtie, 7'd0};
    wire [31:0] mip_val     = {20'd0, ext_irq,  3'd0, timer_irq, 7'd0};

    assign mtvec_out = mtvec;
    assign mepc_out  = mepc;

    // Interrupt arbitration: MEI > MTI
    wire mei_active = mie_meie && ext_irq;
    wire mti_active = mie_mtie && timer_irq;
    assign irq_pending = mstatus_mie && (mei_active || mti_active);
    assign irq_cause   = mei_active ? `CAUSE_IRQ_MEI : `CAUSE_IRQ_MTI;

    // Combinational CSR read
    always @(*) begin
        case (csr_addr)
            `CSR_MSTATUS:   csr_rdata = mstatus_val;
            `CSR_MISA:      csr_rdata = 32'h4000_0100; // RV32I
            `CSR_MIE:       csr_rdata = mie_val;
            `CSR_MTVEC:     csr_rdata = mtvec;
            `CSR_MSCRATCH:  csr_rdata = mscratch;
            `CSR_MEPC:      csr_rdata = mepc;
            `CSR_MCAUSE:    csr_rdata = mcause;
            `CSR_MTVAL:     csr_rdata = mtval;
            `CSR_MIP:       csr_rdata = mip_val;
            `CSR_MCYCLE:    csr_rdata = mcycle[31:0];
            `CSR_MINSTRET:  csr_rdata = minstret[31:0];
            `CSR_MCYCLEH:   csr_rdata = mcycle[63:32];
            `CSR_MINSTRETH: csr_rdata = minstret[63:32];
            `CSR_MVENDORID: csr_rdata = 32'd0;
            `CSR_MARCHID:   csr_rdata = 32'd0;
            `CSR_MIMPID:    csr_rdata = 32'h0001_0000;
            `CSR_MHARTID:   csr_rdata = 32'd0;
            default:        csr_rdata = 32'd0;
        endcase
    end

    // Next CSR write value computation
    reg [31:0] csr_next_val;
    always @(*) begin
        case (csr_op)
            `CSR_OP_RW: csr_next_val = csr_wdata;
            `CSR_OP_RS: csr_next_val = csr_rdata | csr_wdata;
            `CSR_OP_RC: csr_next_val = csr_rdata & (~csr_wdata);
            default:    csr_next_val = csr_rdata;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mstatus_mie  <= 1'b0;
            mstatus_mpie <= 1'b0;
            mie_mtie     <= 1'b0;
            mie_meie     <= 1'b0;
            mtvec        <= 32'd0;
            mscratch     <= 32'd0;
            mepc         <= 32'd0;
            mcause       <= 32'd0;
            mtval        <= 32'd0;
            mcycle       <= 64'd0;
            minstret     <= 64'd0;
        end else begin
            mcycle <= mcycle + 64'd1;
            if (inst_retire) begin
                minstret <= minstret + 64'd1;
            end

            if (trap_enter) begin
                mepc         <= {trap_pc[31:2], 2'b00};
                mcause       <= trap_cause;
                mtval        <= trap_val;
                mstatus_mpie <= mstatus_mie;
                mstatus_mie  <= 1'b0;
            end else if (mret_exec) begin
                mstatus_mie  <= mstatus_mpie;
                mstatus_mpie <= 1'b1;
            end else if (csr_we) begin
                case (csr_addr)
                    `CSR_MSTATUS: begin
                        mstatus_mie  <= csr_next_val[3];
                        mstatus_mpie <= csr_next_val[7];
                    end
                    `CSR_MIE: begin
                        mie_mtie <= csr_next_val[7];
                        mie_meie <= csr_next_val[11];
                    end
                    `CSR_MTVEC: begin
                        mtvec <= {csr_next_val[31:2], 2'b00}; // Direct mode
                    end
                    `CSR_MSCRATCH: begin
                        mscratch <= csr_next_val;
                    end
                    `CSR_MEPC: begin
                        mepc <= {csr_next_val[31:2], 2'b00};
                    end
                    `CSR_MCAUSE: begin
                        mcause <= csr_next_val;
                    end
                    `CSR_MTVAL: begin
                        mtval <= csr_next_val;
                    end
                    `CSR_MCYCLE: begin
                        mcycle[31:0] <= csr_next_val;
                    end
                    `CSR_MCYCLEH: begin
                        mcycle[63:32] <= csr_next_val;
                    end
                    `CSR_MINSTRET: begin
                        minstret[31:0] <= csr_next_val;
                    end
                    `CSR_MINSTRETH: begin
                        minstret[63:32] <= csr_next_val;
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
