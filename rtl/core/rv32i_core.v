//==============================================================================
// RV32I + Zicsr 5-Stage Pipelined Processor Core with AXI4-Lite Data Master
// Standard Verilog-2001
//==============================================================================
`include "rv32i_defines.vh"

module rv32i_core #(
    parameter [31:0] MAIN_RESET_PC    = 32'h0000_0000,
    parameter [31:0] BOOTROM_RESET_PC = 32'h0001_0000
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        boot_mode,       // 0: Main RAM (0x0000_0000), 1: BootROM (0x0001_0000)

    // Synchronous Instruction Memory Interface (1-cycle read latency)
    output wire        imem_en,
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,

    // AXI4-Lite Master Interface (Data / Peripherals)
    output reg  [31:0] m_axi_awaddr,
    output reg  [2:0]  m_axi_awprot,
    output reg         m_axi_awvalid,
    input  wire        m_axi_awready,

    output reg  [31:0] m_axi_wdata,
    output reg  [3:0]  m_axi_wstrb,
    output reg         m_axi_wvalid,
    input  wire        m_axi_wready,

    input  wire [1:0]  m_axi_bresp,
    input  wire        m_axi_bvalid,
    output reg         m_axi_bready,

    output reg  [31:0] m_axi_araddr,
    output reg  [2:0]  m_axi_arprot,
    output reg         m_axi_arvalid,
    input  wire        m_axi_arready,

    input  wire [31:0] m_axi_rdata,
    input  wire [1:0]  m_axi_rresp,
    input  wire        m_axi_rvalid,
    output reg         m_axi_rready,

    // Interrupt inputs
    input  wire        timer_irq,
    input  wire        ext_irq
);

    wire [31:0] reset_pc = boot_mode ? BOOTROM_RESET_PC : MAIN_RESET_PC;

    //--------------------------------------------------------------------------
    // Pipeline Control Signals
    //--------------------------------------------------------------------------
    wire mem_stall;
    wire load_use_stall;
    wire ex_redirect;
    wire [31:0] ex_redirect_pc;

    wire stall_if = mem_stall || (load_use_stall && !ex_redirect);
    wire stall_id = stall_if;

    //--------------------------------------------------------------------------
    // IF Stage
    //--------------------------------------------------------------------------
    reg  [31:0] pc_reg;
    reg  [31:0] if_id_pc;
    reg         if_id_valid;

    assign imem_en   = !stall_if;
    assign imem_addr = pc_reg;

    // Synchronous I-Mem output directly feeds ID stage
    wire [31:0] id_inst = imem_rdata;

    //--------------------------------------------------------------------------
    // ID Stage
    //--------------------------------------------------------------------------
    wire [4:0]  id_rs1;
    wire [4:0]  id_rs2;
    wire [4:0]  id_rd;
    wire [31:0] id_imm;
    wire [3:0]  id_alu_op;
    wire        id_alu_src_a_pc;
    wire        id_alu_src_b_imm;
    wire        id_reg_write;
    wire        id_uses_rs1;
    wire        id_uses_rs2;
    wire        id_mem_read;
    wire        id_mem_write;
    wire [2:0]  id_mem_funct3;
    wire        id_is_branch;
    wire [2:0]  id_branch_funct3;
    wire        id_is_jal;
    wire        id_is_jalr;
    wire [1:0]  id_csr_op;
    wire        id_csr_use_imm;
    wire        id_is_ecall;
    wire        id_is_ebreak;
    wire        id_is_mret;
    wire        id_illegal_inst;

    rv32i_decoder u_decoder (
        .inst          (id_inst),
        .rs1           (id_rs1),
        .rs2           (id_rs2),
        .rd            (id_rd),
        .imm           (id_imm),
        .alu_op        (id_alu_op),
        .alu_src_a_pc  (id_alu_src_a_pc),
        .alu_src_b_imm (id_alu_src_b_imm),
        .reg_write     (id_reg_write),
        .uses_rs1      (id_uses_rs1),
        .uses_rs2      (id_uses_rs2),
        .mem_read      (id_mem_read),
        .mem_write     (id_mem_write),
        .mem_funct3    (id_mem_funct3),
        .is_branch     (id_is_branch),
        .branch_funct3 (id_branch_funct3),
        .is_jal        (id_is_jal),
        .is_jalr       (id_is_jalr),
        .csr_op        (id_csr_op),
        .csr_use_imm   (id_csr_use_imm),
        .is_ecall      (id_is_ecall),
        .is_ebreak     (id_is_ebreak),
        .is_mret       (id_is_mret),
        .illegal_inst  (id_illegal_inst)
    );

    wire [31:0] id_rs1_data;
    wire [31:0] id_rs2_data;

    // WB signals declared early for regfile & hazard
    reg         mem_wb_valid;
    reg         mem_wb_reg_write;
    reg  [4:0]  mem_wb_rd;
    reg  [31:0] mem_wb_wdata;

    wire        wb_rf_we = mem_wb_valid && mem_wb_reg_write && !mem_stall;

    rv32i_regfile u_regfile (
        .clk        (clk),
        .rst_n      (rst_n),
        .rs1_addr   (id_rs1),
        .rs2_addr   (id_rs2),
        .rs1_data   (id_rs1_data),
        .rs2_data   (id_rs2_data),
        .wb_we      (wb_rf_we),
        .wb_rd_addr (mem_wb_rd),
        .wb_rd_data (mem_wb_wdata)
    );

    //--------------------------------------------------------------------------
    // ID/EX Pipeline Registers
    //--------------------------------------------------------------------------
    reg         id_ex_valid;
    reg  [31:0] id_ex_pc;
    reg  [31:0] id_ex_inst;
    reg  [4:0]  id_ex_rs1;
    reg  [4:0]  id_ex_rs2;
    reg  [4:0]  id_ex_rd;
    reg  [31:0] id_ex_rs1_data;
    reg  [31:0] id_ex_rs2_data;
    reg  [31:0] id_ex_imm;
    reg  [3:0]  id_ex_alu_op;
    reg         id_ex_alu_src_a_pc;
    reg         id_ex_alu_src_b_imm;
    reg         id_ex_reg_write;
    reg         id_ex_mem_read;
    reg         id_ex_mem_write;
    reg  [2:0]  id_ex_mem_funct3;
    reg         id_ex_is_branch;
    reg  [2:0]  id_ex_branch_funct3;
    reg         id_ex_is_jal;
    reg         id_ex_is_jalr;
    reg  [1:0]  id_ex_csr_op;
    reg         id_ex_csr_use_imm;
    reg  [11:0] id_ex_csr_addr;
    reg         id_ex_is_ecall;
    reg         id_ex_is_ebreak;
    reg         id_ex_is_mret;
    reg         id_ex_illegal_inst;

    //--------------------------------------------------------------------------
    // EX/MEM Pipeline Registers (declared for hazard unit)
    //--------------------------------------------------------------------------
    reg         ex_mem_valid;
    reg         ex_mem_reg_write;
    reg         ex_mem_mem_read;
    reg         ex_mem_mem_write;
    reg  [2:0]  ex_mem_mem_funct3;
    reg  [4:0]  ex_mem_rd;
    reg  [31:0] ex_mem_alu_res;
    reg  [31:0] ex_mem_wdata;

    //--------------------------------------------------------------------------
    // Hazard & Forwarding Unit
    //--------------------------------------------------------------------------
    wire [1:0] fwd_rs1_sel;
    wire [1:0] fwd_rs2_sel;

    rv32i_hazard u_hazard (
        .id_valid      (if_id_valid),
        .id_uses_rs1   (id_uses_rs1),
        .id_uses_rs2   (id_uses_rs2),
        .id_rs1        (id_rs1),
        .id_rs2        (id_rs2),
        .ex_valid      (id_ex_valid),
        .ex_mem_read   (id_ex_mem_read),
        .ex_rd         (id_ex_rd),
        .ex_rs1        (id_ex_rs1),
        .ex_rs2        (id_ex_rs2),
        .mem_valid     (ex_mem_valid),
        .mem_reg_write (ex_mem_reg_write),
        .mem_is_load   (ex_mem_mem_read),
        .mem_rd        (ex_mem_rd),
        .wb_valid      (mem_wb_valid),
        .wb_reg_write  (mem_wb_reg_write),
        .wb_rd         (mem_wb_rd),
        .fwd_rs1_sel   (fwd_rs1_sel),
        .fwd_rs2_sel   (fwd_rs2_sel),
        .load_use_stall(load_use_stall)
    );

    //--------------------------------------------------------------------------
    // EX Stage
    //--------------------------------------------------------------------------
    reg [31:0] ex_rs1_fwd;
    reg [31:0] ex_rs2_fwd;

    always @(*) begin
        case (fwd_rs1_sel)
            2'b01:   ex_rs1_fwd = ex_mem_alu_res;
            2'b10:   ex_rs1_fwd = mem_wb_wdata;
            default: ex_rs1_fwd = id_ex_rs1_data;
        endcase
        case (fwd_rs2_sel)
            2'b01:   ex_rs2_fwd = ex_mem_alu_res;
            2'b10:   ex_rs2_fwd = mem_wb_wdata;
            default: ex_rs2_fwd = id_ex_rs2_data;
        endcase
    end

    wire [31:0] alu_op_a = id_ex_alu_src_a_pc  ? id_ex_pc  : ex_rs1_fwd;
    wire [31:0] alu_op_b = id_ex_alu_src_b_imm ? id_ex_imm : ex_rs2_fwd;
    wire [31:0] ex_alu_res;

    rv32i_alu u_alu (
        .alu_op (id_ex_alu_op),
        .op_a   (alu_op_a),
        .op_b   (alu_op_b),
        .result (ex_alu_res)
    );

    // Branch Comparator
    reg ex_branch_cond;
    always @(*) begin
        case (id_ex_branch_funct3)
            `BR_BEQ:  ex_branch_cond = (ex_rs1_fwd == ex_rs2_fwd);
            `BR_BNE:  ex_branch_cond = (ex_rs1_fwd != ex_rs2_fwd);
            `BR_BLT:  ex_branch_cond = ($signed(ex_rs1_fwd) < $signed(ex_rs2_fwd));
            `BR_BGE:  ex_branch_cond = ($signed(ex_rs1_fwd) >= $signed(ex_rs2_fwd));
            `BR_BLTU: ex_branch_cond = (ex_rs1_fwd < ex_rs2_fwd);
            `BR_BGEU: ex_branch_cond = (ex_rs1_fwd >= ex_rs2_fwd);
            default:  ex_branch_cond = 1'b0;
        endcase
    end

    wire        ex_branch_taken  = id_ex_valid && ((id_ex_is_branch && ex_branch_cond) || id_ex_is_jal || id_ex_is_jalr);
    wire [31:0] ex_jalr_sum      = ex_rs1_fwd + id_ex_imm;
    wire [31:0] ex_branch_target = id_ex_is_jalr ? {ex_jalr_sum[31:1], 1'b0} : (id_ex_pc + id_ex_imm);
    wire        ex_misaligned_fetch = ex_branch_taken && (ex_branch_target[1:0] != 2'b00);

    // Load / Store alignment check
    wire ex_misaligned_mem =
        ((id_ex_mem_funct3 == `MEM_HALF || id_ex_mem_funct3 == `MEM_HALF_U) && (ex_alu_res[0] != 1'b0)) ||
        ((id_ex_mem_funct3 == `MEM_WORD) && (ex_alu_res[1:0] != 2'b00));

    wire ex_misaligned_load  = id_ex_valid && id_ex_mem_read  && ex_misaligned_mem;
    wire ex_misaligned_store = id_ex_valid && id_ex_mem_write && ex_misaligned_mem;

    // Synchronous Exceptions in EX
    wire ex_sync_trap = id_ex_valid && (
        id_ex_illegal_inst ||
        id_ex_is_ecall     ||
        id_ex_is_ebreak    ||
        ex_misaligned_fetch ||
        ex_misaligned_load  ||
        ex_misaligned_store
    );

    reg [31:0] ex_sync_cause;
    reg [31:0] ex_sync_tval;
    always @(*) begin
        if (id_ex_illegal_inst) begin
            ex_sync_cause = `CAUSE_ILLEGAL_INST;
            ex_sync_tval  = id_ex_inst;
        end else if (id_ex_is_ecall) begin
            ex_sync_cause = `CAUSE_ECALL_M;
            ex_sync_tval  = 32'd0;
        end else if (id_ex_is_ebreak) begin
            ex_sync_cause = `CAUSE_BREAKPOINT;
            ex_sync_tval  = id_ex_pc;
        end else if (ex_misaligned_fetch) begin
            ex_sync_cause = `CAUSE_MISALIGNED_FETCH;
            ex_sync_tval  = ex_branch_target;
        end else if (ex_misaligned_load) begin
            ex_sync_cause = `CAUSE_MISALIGNED_LOAD;
            ex_sync_tval  = ex_alu_res;
        end else begin
            ex_sync_cause = `CAUSE_MISALIGNED_STORE;
            ex_sync_tval  = ex_alu_res;
        end
    end

    // CSR Unit
    wire [31:0] csr_rdata;
    wire [31:0] csr_mtvec;
    wire [31:0] csr_mepc;
    wire        csr_irq_pending;
    wire [31:0] csr_irq_cause;

    // Async interrupt only fires on a valid non-trapping, non-mret EX instruction when pipeline isn't stalled
    wire ex_is_mret_valid = id_ex_valid && id_ex_is_mret;
    wire ex_irq_take      = csr_irq_pending && id_ex_valid && !ex_sync_trap && !ex_is_mret_valid;

    wire ex_trap_enter = !mem_stall && (ex_sync_trap || ex_irq_take);
    wire ex_mret_exec  = !mem_stall && ex_is_mret_valid && !ex_irq_take;

    // Per RISC-V spec: CSRRS/CSRRC with rs1==x0 (or uimm==0) does NOT write the CSR
    wire ex_csr_write_req = id_ex_valid && (id_ex_csr_op != `CSR_OP_NONE) &&
                            ((id_ex_csr_op == `CSR_OP_RW) || (id_ex_rs1 != 5'd0));
    wire ex_csr_we        = !mem_stall && !ex_sync_trap && !ex_irq_take && ex_csr_write_req;
    wire [31:0] ex_csr_wdata = id_ex_csr_use_imm ? id_ex_imm : ex_rs1_fwd;

    wire inst_retire_pulse = mem_wb_valid && !mem_stall;

    rv32i_csr u_csr (
        .clk         (clk),
        .rst_n       (rst_n),
        .csr_addr    (id_ex_csr_addr),
        .csr_op      (id_ex_csr_op),
        .csr_wdata   (ex_csr_wdata),
        .csr_we      (ex_csr_we),
        .csr_rdata   (csr_rdata),
        .inst_retire (inst_retire_pulse),
        .timer_irq   (timer_irq),
        .ext_irq     (ext_irq),
        .trap_enter  (ex_trap_enter),
        .trap_pc     (id_ex_pc),
        .trap_cause  (ex_sync_trap ? ex_sync_cause : csr_irq_cause),
        .trap_val    (ex_sync_trap ? ex_sync_tval  : 32'd0),
        .mret_exec   (ex_mret_exec),
        .mtvec_out   (csr_mtvec),
        .mepc_out    (csr_mepc),
        .irq_pending (csr_irq_pending),
        .irq_cause   (csr_irq_cause)
    );

    // Redirect decision (active in EX when !mem_stall)
    assign ex_redirect = !mem_stall && (
        ex_sync_trap ||
        ex_irq_take  ||
        ex_is_mret_valid ||
        (ex_branch_taken && !ex_misaligned_fetch)
    );

    assign ex_redirect_pc = (ex_sync_trap || ex_irq_take) ? csr_mtvec :
                            ex_is_mret_valid              ? csr_mepc  :
                            ex_branch_target;

    // EX Result selection
    wire [31:0] ex_result = (id_ex_is_jal || id_ex_is_jalr) ? (id_ex_pc + 32'd4) :
                            (id_ex_csr_op != `CSR_OP_NONE)  ? csr_rdata :
                            ex_alu_res;

    wire ex_squash = ex_sync_trap || ex_irq_take;

    //--------------------------------------------------------------------------
    // MEM Stage (AXI4-Lite Data Master FSM)
    //--------------------------------------------------------------------------
    localparam [2:0] MEM_IDLE   = 3'd0;
    localparam [2:0] MEM_R_ADDR = 3'd1;
    localparam [2:0] MEM_R_DATA = 3'd2;
    localparam [2:0] MEM_W_WAIT = 3'd3;
    localparam [2:0] MEM_DONE   = 3'd4;

    reg [2:0]  mem_state;
    reg        aw_done;
    reg        w_done;
    reg [31:0] mem_rdata_latched;

    wire ex_mem_is_mem_op = ex_mem_valid && (ex_mem_mem_read || ex_mem_mem_write);
    assign mem_stall = ex_mem_is_mem_op && (mem_state != MEM_DONE);

    // Byte / Halfword / Word Write Strobe & Shifted Write Data
    reg [3:0]  mem_wstrb_calc;
    reg [31:0] mem_wdata_calc;
    always @(*) begin
        case (ex_mem_mem_funct3)
            `MEM_BYTE: begin
                mem_wstrb_calc = 4'b0001 << ex_mem_alu_res[1:0];
                mem_wdata_calc = {4{ex_mem_wdata[7:0]}};
            end
            `MEM_HALF: begin
                mem_wstrb_calc = ex_mem_alu_res[1] ? 4'b1100 : 4'b0011;
                mem_wdata_calc = {2{ex_mem_wdata[15:0]}};
            end
            default: begin // MEM_WORD
                mem_wstrb_calc = 4'b1111;
                mem_wdata_calc = ex_mem_wdata;
            end
        endcase
    end

    // Byte / Halfword / Word Read Data Alignment & Extension
    reg [31:0] mem_load_formatted;
    wire [31:0] rdata_shifted = mem_rdata_latched >> {ex_mem_alu_res[1:0], 3'b000};
    always @(*) begin
        case (ex_mem_mem_funct3)
            `MEM_BYTE:   mem_load_formatted = {{24{rdata_shifted[7]}},  rdata_shifted[7:0]};
            `MEM_BYTE_U: mem_load_formatted = {24'd0,                     rdata_shifted[7:0]};
            `MEM_HALF:   mem_load_formatted = {{16{rdata_shifted[15]}}, rdata_shifted[15:0]};
            `MEM_HALF_U: mem_load_formatted = {16'd0,                     rdata_shifted[15:0]};
            default:     mem_load_formatted = mem_rdata_latched;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_state         <= MEM_IDLE;
            aw_done           <= 1'b0;
            w_done            <= 1'b0;
            mem_rdata_latched <= 32'd0;
            m_axi_awaddr      <= 32'd0;
            m_axi_awprot      <= 3'b000;
            m_axi_awvalid     <= 1'b0;
            m_axi_wdata       <= 32'd0;
            m_axi_wstrb       <= 4'b0000;
            m_axi_wvalid      <= 1'b0;
            m_axi_bready      <= 1'b0;
            m_axi_araddr      <= 32'd0;
            m_axi_arprot      <= 3'b000;
            m_axi_arvalid     <= 1'b0;
            m_axi_rready      <= 1'b0;
        end else begin
            case (mem_state)
                MEM_IDLE: begin
                    if (ex_mem_valid && ex_mem_mem_read) begin
                        m_axi_araddr  <= {ex_mem_alu_res[31:2], 2'b00};
                        m_axi_arprot  <= 3'b000;
                        m_axi_arvalid <= 1'b1;
                        mem_state     <= MEM_R_ADDR;
                    end else if (ex_mem_valid && ex_mem_mem_write) begin
                        m_axi_awaddr  <= {ex_mem_alu_res[31:2], 2'b00};
                        m_axi_awprot  <= 3'b000;
                        m_axi_awvalid <= 1'b1;
                        m_axi_wdata   <= mem_wdata_calc;
                        m_axi_wstrb   <= mem_wstrb_calc;
                        m_axi_wvalid  <= 1'b1;
                        m_axi_bready  <= 1'b1;
                        aw_done       <= 1'b0;
                        w_done        <= 1'b0;
                        mem_state     <= MEM_W_WAIT;
                    end
                end

                MEM_R_ADDR: begin
                    if (m_axi_arvalid && m_axi_arready) begin
                        m_axi_arvalid <= 1'b0;
                        m_axi_rready  <= 1'b1;
                        mem_state     <= MEM_R_DATA;
                    end
                end

                MEM_R_DATA: begin
                    if (m_axi_rvalid && m_axi_rready) begin
                        mem_rdata_latched <= m_axi_rdata;
                        m_axi_rready      <= 1'b0;
                        mem_state         <= MEM_DONE;
                    end
                end

                MEM_W_WAIT: begin
                    if (m_axi_awvalid && m_axi_awready) begin
                        m_axi_awvalid <= 1'b0;
                        aw_done       <= 1'b1;
                    end
                    if (m_axi_wvalid && m_axi_wready) begin
                        m_axi_wvalid <= 1'b0;
                        w_done       <= 1'b1;
                    end
                    if ((aw_done || (m_axi_awvalid && m_axi_awready)) &&
                        (w_done  || (m_axi_wvalid  && m_axi_wready))  &&
                        m_axi_bvalid && m_axi_bready) begin
                        m_axi_bready <= 1'b0;
                        mem_state    <= MEM_DONE;
                    end
                end

                MEM_DONE: begin
                    mem_state <= MEM_IDLE;
                end

                default: mem_state <= MEM_IDLE;
            endcase
        end
    end

    //--------------------------------------------------------------------------
    // Pipeline Registers Sequential Update
    //--------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_reg              <= reset_pc;
            if_id_pc            <= reset_pc;
            if_id_valid         <= 1'b0;

            id_ex_valid         <= 1'b0;
            id_ex_pc            <= 32'd0;
            id_ex_inst          <= `RV32I_NOP;
            id_ex_rs1           <= 5'd0;
            id_ex_rs2           <= 5'd0;
            id_ex_rd            <= 5'd0;
            id_ex_rs1_data      <= 32'd0;
            id_ex_rs2_data      <= 32'd0;
            id_ex_imm           <= 32'd0;
            id_ex_alu_op        <= `ALU_ADD;
            id_ex_alu_src_a_pc  <= 1'b0;
            id_ex_alu_src_b_imm <= 1'b0;
            id_ex_reg_write     <= 1'b0;
            id_ex_mem_read      <= 1'b0;
            id_ex_mem_write     <= 1'b0;
            id_ex_mem_funct3    <= 3'd0;
            id_ex_is_branch     <= 1'b0;
            id_ex_branch_funct3 <= 3'd0;
            id_ex_is_jal        <= 1'b0;
            id_ex_is_jalr       <= 1'b0;
            id_ex_csr_op        <= `CSR_OP_NONE;
            id_ex_csr_use_imm   <= 1'b0;
            id_ex_csr_addr      <= 12'd0;
            id_ex_is_ecall      <= 1'b0;
            id_ex_is_ebreak     <= 1'b0;
            id_ex_is_mret       <= 1'b0;
            id_ex_illegal_inst  <= 1'b0;

            ex_mem_valid        <= 1'b0;
            ex_mem_reg_write    <= 1'b0;
            ex_mem_mem_read     <= 1'b0;
            ex_mem_mem_write    <= 1'b0;
            ex_mem_mem_funct3   <= 3'd0;
            ex_mem_rd           <= 5'd0;
            ex_mem_alu_res      <= 32'd0;
            ex_mem_wdata        <= 32'd0;

            mem_wb_valid        <= 1'b0;
            mem_wb_reg_write    <= 1'b0;
            mem_wb_rd           <= 5'd0;
            mem_wb_wdata        <= 32'd0;
        end else if (!mem_stall) begin
            // IF & IF/ID
            if (ex_redirect) begin
                pc_reg      <= ex_redirect_pc;
                if_id_valid <= 1'b0;
            end else if (!stall_if) begin
                pc_reg      <= pc_reg + 32'd4;
                if_id_pc    <= pc_reg;
                if_id_valid <= 1'b1;
            end

            // ID/EX
            if (ex_redirect || load_use_stall) begin
                id_ex_valid         <= 1'b0;
                id_ex_reg_write     <= 1'b0;
                id_ex_mem_read      <= 1'b0;
                id_ex_mem_write     <= 1'b0;
                id_ex_is_branch     <= 1'b0;
                id_ex_is_jal        <= 1'b0;
                id_ex_is_jalr       <= 1'b0;
                id_ex_csr_op        <= `CSR_OP_NONE;
                id_ex_is_ecall      <= 1'b0;
                id_ex_is_ebreak     <= 1'b0;
                id_ex_is_mret       <= 1'b0;
                id_ex_illegal_inst  <= 1'b0;
            end else begin
                id_ex_valid         <= if_id_valid;
                id_ex_pc            <= if_id_pc;
                id_ex_inst          <= id_inst;
                id_ex_rs1           <= id_rs1;
                id_ex_rs2           <= id_rs2;
                id_ex_rd            <= id_rd;
                id_ex_rs1_data      <= id_rs1_data;
                id_ex_rs2_data      <= id_rs2_data;
                id_ex_imm           <= id_imm;
                id_ex_alu_op        <= id_alu_op;
                id_ex_alu_src_a_pc  <= id_alu_src_a_pc;
                id_ex_alu_src_b_imm <= id_alu_src_b_imm;
                id_ex_reg_write     <= id_reg_write;
                id_ex_mem_read      <= id_mem_read;
                id_ex_mem_write     <= id_mem_write;
                id_ex_mem_funct3    <= id_mem_funct3;
                id_ex_is_branch     <= id_is_branch;
                id_ex_branch_funct3 <= id_branch_funct3;
                id_ex_is_jal        <= id_is_jal;
                id_ex_is_jalr       <= id_is_jalr;
                id_ex_csr_op        <= id_csr_op;
                id_ex_csr_use_imm   <= id_csr_use_imm;
                id_ex_csr_addr      <= id_inst[31:20];
                id_ex_is_ecall      <= id_is_ecall;
                id_ex_is_ebreak     <= id_is_ebreak;
                id_ex_is_mret       <= id_is_mret;
                id_ex_illegal_inst  <= id_illegal_inst;
            end

            // EX/MEM
            if (ex_squash || ex_is_mret_valid) begin
                ex_mem_valid     <= 1'b0;
                ex_mem_reg_write <= 1'b0;
                ex_mem_mem_read  <= 1'b0;
                ex_mem_mem_write <= 1'b0;
            end else begin
                ex_mem_valid      <= id_ex_valid;
                ex_mem_reg_write  <= id_ex_reg_write;
                ex_mem_mem_read   <= id_ex_mem_read;
                ex_mem_mem_write  <= id_ex_mem_write;
                ex_mem_mem_funct3 <= id_ex_mem_funct3;
                ex_mem_rd         <= id_ex_rd;
                ex_mem_alu_res    <= ex_result;
                ex_mem_wdata      <= ex_rs2_fwd;
            end

            // MEM/WB
            mem_wb_valid     <= ex_mem_valid;
            mem_wb_reg_write <= ex_mem_reg_write;
            mem_wb_rd        <= ex_mem_rd;
            mem_wb_wdata     <= ex_mem_mem_read ? mem_load_formatted : ex_mem_alu_res;
        end
    end

endmodule
