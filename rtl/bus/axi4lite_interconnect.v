//==============================================================================
// 1-to-6 AXI4-Lite Interconnect with Default Decode Error Slave (Verilog-2001)
// Address Map:
//   Slave 0: 0x0000_0000 - 0x0000_FFFF (64 KB Main BRAM)
//   Slave 1: 0x0001_0000 - 0x0001_0FFF (4 KB BootROM)
//   Slave 2: 0x1000_0000 - 0x1000_0FFF (4 KB UART)
//   Slave 3: 0x1000_1000 - 0x1000_1FFF (4 KB GPIO)
//   Slave 4: 0x1000_2000 - 0x1000_2FFF (4 KB Timer)
//   Slave 5: 0x1000_3000 - 0x1000_3FFF (4 KB I2C)
//   Unmapped: Default DECERR (2'b11), read data = 32'hDEAD_BEEF
//==============================================================================
module axi4lite_interconnect #(
    parameter NUM_SLAVES = 6
)(
    input  wire                        clk,
    input  wire                        rst_n,

    // Master Port (from CPU)
    input  wire [31:0]                 s_axi_awaddr,
    input  wire [2:0]                  s_axi_awprot,
    input  wire                        s_axi_awvalid,
    output wire                        s_axi_awready,

    input  wire [31:0]                 s_axi_wdata,
    input  wire [3:0]                  s_axi_wstrb,
    input  wire                        s_axi_wvalid,
    output wire                        s_axi_wready,

    output wire [1:0]                  s_axi_bresp,
    output wire                        s_axi_bvalid,
    input  wire                        s_axi_bready,

    input  wire [31:0]                 s_axi_araddr,
    input  wire [2:0]                  s_axi_arprot,
    input  wire                        s_axi_arvalid,
    output wire                        s_axi_arready,

    output wire [31:0]                 s_axi_rdata,
    output wire [1:0]                  s_axi_rresp,
    output wire                        s_axi_rvalid,
    input  wire                        s_axi_rready,

    // Flattened Slave Ports (NUM_SLAVES wide)
    output wire [NUM_SLAVES*32-1:0]    m_axi_awaddr,
    output wire [NUM_SLAVES*3-1:0]     m_axi_awprot,
    output wire [NUM_SLAVES-1:0]       m_axi_awvalid,
    input  wire [NUM_SLAVES-1:0]       m_axi_awready,

    output wire [NUM_SLAVES*32-1:0]    m_axi_wdata,
    output wire [NUM_SLAVES*4-1:0]     m_axi_wstrb,
    output wire [NUM_SLAVES-1:0]       m_axi_wvalid,
    input  wire [NUM_SLAVES-1:0]       m_axi_wready,

    input  wire [NUM_SLAVES*2-1:0]     m_axi_bresp,
    input  wire [NUM_SLAVES-1:0]       m_axi_bvalid,
    output wire [NUM_SLAVES-1:0]       m_axi_bready,

    output wire [NUM_SLAVES*32-1:0]    m_axi_araddr,
    output wire [NUM_SLAVES*3-1:0]     m_axi_arprot,
    output wire [NUM_SLAVES-1:0]       m_axi_arvalid,
    input  wire [NUM_SLAVES-1:0]       m_axi_arready,

    input  wire [NUM_SLAVES*32-1:0]    m_axi_rdata,
    input  wire [NUM_SLAVES*2-1:0]     m_axi_rresp,
    input  wire [NUM_SLAVES-1:0]       m_axi_rvalid,
    output wire [NUM_SLAVES-1:0]       m_axi_rready
);

    localparam [2:0] SLV_BRAM    = 3'd0;
    localparam [2:0] SLV_BOOTROM = 3'd1;
    localparam [2:0] SLV_UART    = 3'd2;
    localparam [2:0] SLV_GPIO    = 3'd3;
    localparam [2:0] SLV_TIMER   = 3'd4;
    localparam [2:0] SLV_I2C     = 3'd5;
    localparam [2:0] SLV_ERR     = 3'd6;

    function [2:0] decode_addr;
        input [31:0] addr;
        begin
            if (addr[31:16] == 16'h0000)
                decode_addr = SLV_BRAM;
            else if (addr[31:12] == 20'h00010)
                decode_addr = SLV_BOOTROM;
            else if (addr[31:12] == 20'h10000)
                decode_addr = SLV_UART;
            else if (addr[31:12] == 20'h10001)
                decode_addr = SLV_GPIO;
            else if (addr[31:12] == 20'h10002)
                decode_addr = SLV_TIMER;
            else if (addr[31:12] == 20'h10003)
                decode_addr = SLV_I2C;
            else
                decode_addr = SLV_ERR;
        end
    endfunction

    //--------------------------------------------------------------------------
    // Write Transaction Routing FSM
    //--------------------------------------------------------------------------
    localparam [1:0] WR_IDLE   = 2'd0;
    localparam [1:0] WR_ACTIVE = 2'd1;
    localparam [1:0] WR_ERR_B  = 2'd2;

    reg [1:0] wr_state;
    reg [2:0] wr_sel;
    reg       wr_aw_done;
    reg       wr_w_done;
    reg       wr_err_aw_done;
    reg       wr_err_w_done;

    wire [2:0] wr_addr_dec = decode_addr(s_axi_awaddr);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_state       <= WR_IDLE;
            wr_sel         <= 3'd0;
            wr_aw_done     <= 1'b0;
            wr_w_done      <= 1'b0;
            wr_err_aw_done <= 1'b0;
            wr_err_w_done  <= 1'b0;
        end else begin
            case (wr_state)
                WR_IDLE: begin
                    if (s_axi_awvalid) begin
                        wr_sel <= wr_addr_dec;
                        if (wr_addr_dec == SLV_ERR) begin
                            wr_err_aw_done <= 1'b1; // accepted on this cycle
                            wr_err_w_done  <= s_axi_wvalid;
                            if (s_axi_wvalid)
                                wr_state <= WR_ERR_B;
                            else
                                wr_state <= WR_ACTIVE;
                        end else begin
                            wr_aw_done <= m_axi_awready[wr_addr_dec];
                            wr_w_done  <= s_axi_wvalid && m_axi_wready[wr_addr_dec];
                            wr_state   <= WR_ACTIVE;
                        end
                    end
                end

                WR_ACTIVE: begin
                    if (wr_sel == SLV_ERR) begin
                        if (s_axi_wvalid && !wr_err_w_done) begin
                            wr_err_w_done <= 1'b1;
                            wr_state      <= WR_ERR_B;
                        end
                    end else begin
                        if (s_axi_awvalid && !wr_aw_done && m_axi_awready[wr_sel])
                            wr_aw_done <= 1'b1;
                        if (s_axi_wvalid && !wr_w_done && m_axi_wready[wr_sel])
                            wr_w_done <= 1'b1;
                        if (m_axi_bvalid[wr_sel] && s_axi_bready) begin
                            wr_state   <= WR_IDLE;
                            wr_aw_done <= 1'b0;
                            wr_w_done  <= 1'b0;
                        end
                    end
                end

                WR_ERR_B: begin
                    if (s_axi_bready) begin
                        wr_state       <= WR_IDLE;
                        wr_err_aw_done <= 1'b0;
                        wr_err_w_done  <= 1'b0;
                    end
                end

                default: wr_state <= WR_IDLE;
            endcase
        end
    end

    wire [2:0] active_wr_sel = (wr_state == WR_IDLE) ? wr_addr_dec : wr_sel;
    wire       wr_is_err     = (active_wr_sel == SLV_ERR);

    genvar g;
    generate
        for (g = 0; g < NUM_SLAVES; g = g + 1) begin : gen_wr_slaves
            localparam [2:0] SLV_ID = g;
            assign m_axi_awaddr[g*32 +: 32] = s_axi_awaddr;
            assign m_axi_awprot[g*3  +: 3]  = s_axi_awprot;
            assign m_axi_wdata[g*32 +: 32]  = s_axi_wdata;
            assign m_axi_wstrb[g*4  +: 4]   = s_axi_wstrb;

            assign m_axi_awvalid[g] = (active_wr_sel == SLV_ID) && !wr_is_err &&
                                      ((wr_state == WR_IDLE) ? s_axi_awvalid : (s_axi_awvalid && !wr_aw_done));
            assign m_axi_wvalid[g]  = (active_wr_sel == SLV_ID) && !wr_is_err &&
                                      ((wr_state == WR_IDLE) ? (s_axi_awvalid && s_axi_wvalid) : (s_axi_wvalid && !wr_w_done));
            assign m_axi_bready[g]  = (wr_state == WR_ACTIVE) && (wr_sel == SLV_ID) && s_axi_bready;
        end
    endgenerate

    assign s_axi_awready = (wr_state == WR_IDLE)   ? (wr_is_err ? 1'b1 : (s_axi_awvalid && m_axi_awready[wr_addr_dec])) :
                           (wr_state == WR_ACTIVE) ? (wr_is_err ? 1'b0 : (!wr_aw_done && m_axi_awready[wr_sel])) :
                           1'b0;

    assign s_axi_wready  = (wr_state == WR_IDLE)   ? (wr_is_err ? s_axi_awvalid : (s_axi_awvalid && m_axi_wready[wr_addr_dec])) :
                           (wr_state == WR_ACTIVE) ? (wr_is_err ? !wr_err_w_done : (!wr_w_done && m_axi_wready[wr_sel])) :
                           1'b0;

    assign s_axi_bvalid  = (wr_state == WR_ERR_B)  ? 1'b1 :
                           (wr_state == WR_ACTIVE && !wr_is_err) ? m_axi_bvalid[wr_sel] :
                           1'b0;

    assign s_axi_bresp   = (wr_state == WR_ERR_B)  ? 2'b11 :
                           (wr_state == WR_ACTIVE && !wr_is_err) ? m_axi_bresp[wr_sel*2 +: 2] :
                           2'b00;

    //--------------------------------------------------------------------------
    // Read Transaction Routing FSM
    //--------------------------------------------------------------------------
    localparam [1:0] RD_IDLE   = 2'd0;
    localparam [1:0] RD_ACTIVE = 2'd1;
    localparam [1:0] RD_ERR_R  = 2'd2;

    reg [1:0] rd_state;
    reg [2:0] rd_sel;
    reg       rd_ar_done;

    wire [2:0] rd_addr_dec = decode_addr(s_axi_araddr);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_state   <= RD_IDLE;
            rd_sel     <= 3'd0;
            rd_ar_done <= 1'b0;
        end else begin
            case (rd_state)
                RD_IDLE: begin
                    if (s_axi_arvalid) begin
                        rd_sel <= rd_addr_dec;
                        if (rd_addr_dec == SLV_ERR) begin
                            rd_state <= RD_ERR_R;
                        end else begin
                            rd_ar_done <= m_axi_arready[rd_addr_dec];
                            rd_state   <= RD_ACTIVE;
                        end
                    end
                end

                RD_ACTIVE: begin
                    if (s_axi_arvalid && !rd_ar_done && m_axi_arready[rd_sel])
                        rd_ar_done <= 1'b1;
                    if (m_axi_rvalid[rd_sel] && s_axi_rready) begin
                        rd_state   <= RD_IDLE;
                        rd_ar_done <= 1'b0;
                    end
                end

                RD_ERR_R: begin
                    if (s_axi_rready) begin
                        rd_state <= RD_IDLE;
                    end
                end

                default: rd_state <= RD_IDLE;
            endcase
        end
    end

    wire [2:0] active_rd_sel = (rd_state == RD_IDLE) ? rd_addr_dec : rd_sel;
    wire       rd_is_err     = (active_rd_sel == SLV_ERR);

    generate
        for (g = 0; g < NUM_SLAVES; g = g + 1) begin : gen_rd_slaves
            localparam [2:0] SLV_ID = g;
            assign m_axi_araddr[g*32 +: 32] = s_axi_araddr;
            assign m_axi_arprot[g*3  +: 3]  = s_axi_arprot;

            assign m_axi_arvalid[g] = (active_rd_sel == SLV_ID) && !rd_is_err &&
                                      ((rd_state == RD_IDLE) ? s_axi_arvalid : (s_axi_arvalid && !rd_ar_done));
            assign m_axi_rready[g]  = (rd_state == RD_ACTIVE) && (rd_sel == SLV_ID) && s_axi_rready;
        end
    endgenerate

    assign s_axi_arready = (rd_state == RD_IDLE)   ? (rd_is_err ? 1'b1 : (s_axi_arvalid && m_axi_arready[rd_addr_dec])) :
                           (rd_state == RD_ACTIVE) ? (!rd_ar_done && m_axi_arready[rd_sel]) :
                           1'b0;

    assign s_axi_rvalid  = (rd_state == RD_ERR_R)  ? 1'b1 :
                           (rd_state == RD_ACTIVE && !rd_is_err) ? m_axi_rvalid[rd_sel] :
                           1'b0;

    assign s_axi_rdata   = (rd_state == RD_ERR_R)  ? 32'hDEAD_BEEF :
                           (rd_state == RD_ACTIVE && !rd_is_err) ? m_axi_rdata[rd_sel*32 +: 32] :
                           32'd0;

    assign s_axi_rresp   = (rd_state == RD_ERR_R)  ? 2'b11 :
                           (rd_state == RD_ACTIVE && !rd_is_err) ? m_axi_rresp[rd_sel*2 +: 2] :
                           2'b00;

endmodule
