//==============================================================================
// AXI4-Lite 64-bit CLINT-Style Timer Peripheral (Verilog-2001)
// Register Map (Base 0x1000_2000):
//   0x00 MTIME_LO    [RW] : Lower 32 bits of 64-bit mtime
//   0x04 MTIME_HI    [RW] : Upper 32 bits of 64-bit mtime
//   0x08 MTIMECMP_LO [RW] : Lower 32 bits of 64-bit mtimecmp
//   0x0C MTIMECMP_HI [RW] : Upper 32 bits of 64-bit mtimecmp
//   0x10 PRESCALER   [RW] : [15:0] Clock divider N (tick every N+1 cycles)
//   0x14 CTRL        [RW] : [0] EN (default 1), [1] IRQ_EN (default 1)
//==============================================================================
module axi4lite_timer (
    input  wire        clk,
    input  wire        rst_n,

    // AXI4-Lite Slave
    input  wire [31:0] s_axi_awaddr,
    input  wire [2:0]  s_axi_awprot,
    input  wire        s_axi_awvalid,
    output wire        s_axi_awready,

    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output wire        s_axi_wready,

    output reg  [1:0]  s_axi_bresp,
    output reg         s_axi_bvalid,
    input  wire        s_axi_bready,

    input  wire [31:0] s_axi_araddr,
    input  wire [2:0]  s_axi_arprot,
    input  wire        s_axi_arvalid,
    output wire        s_axi_arready,

    output reg  [31:0] s_axi_rdata,
    output reg  [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready,

    // Interrupt Output
    output wire        timer_irq
);

    reg [63:0] mtime;
    reg [63:0] mtimecmp;
    reg [15:0] prescaler;
    reg [15:0] prescale_cnt;
    reg        ctrl_en;
    reg        ctrl_irq_en;

    assign timer_irq = ctrl_irq_en && (mtime >= mtimecmp);

    // AXI4-Lite Handshake
    reg        aw_seen;
    reg        w_seen;
    reg [31:0] aw_addr_latched;
    reg [31:0] w_data_latched;
    reg [3:0]  w_strb_latched;

    wire aw_hs = s_axi_awvalid && s_axi_awready;
    wire w_hs  = s_axi_wvalid  && s_axi_wready;

    assign s_axi_awready = !aw_seen && !s_axi_bvalid;
    assign s_axi_wready  = !w_seen  && !s_axi_bvalid;

    wire do_write = (aw_seen || aw_hs) && (w_seen || w_hs) && !s_axi_bvalid;
    wire [3:0]  wr_reg  = aw_seen ? aw_addr_latched[5:2] : s_axi_awaddr[5:2];
    wire [31:0] wr_data = w_seen  ? w_data_latched       : s_axi_wdata;
    wire [3:0]  wr_strb = w_seen  ? w_strb_latched       : s_axi_wstrb;

    assign s_axi_arready = !s_axi_rvalid;
    wire ar_hs = s_axi_arvalid && s_axi_arready;
    wire [3:0] rd_reg = s_axi_araddr[5:2];

    wire [31:0] wmask = {
        {8{wr_strb[3]}},
        {8{wr_strb[2]}},
        {8{wr_strb[1]}},
        {8{wr_strb[0]}}
    };

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_seen         <= 1'b0;
            w_seen          <= 1'b0;
            aw_addr_latched <= 32'd0;
            w_data_latched  <= 32'd0;
            w_strb_latched  <= 4'd0;
            s_axi_bvalid    <= 1'b0;
            s_axi_bresp     <= 2'b00;
            s_axi_rvalid    <= 1'b0;
            s_axi_rresp     <= 2'b00;
            s_axi_rdata     <= 32'd0;

            mtime           <= 64'd0;
            mtimecmp        <= 64'hFFFF_FFFF_FFFF_FFFF;
            prescaler       <= 16'd0;
            prescale_cnt    <= 16'd0;
            ctrl_en         <= 1'b1;
            ctrl_irq_en     <= 1'b1;
        end else begin
            // Prescaler & mtime increment (overridden if software writes mtime directly)
            if (ctrl_en) begin
                if (prescale_cnt >= prescaler) begin
                    prescale_cnt <= 16'd0;
                    mtime        <= mtime + 64'd1;
                end else begin
                    prescale_cnt <= prescale_cnt + 16'd1;
                end
            end

            // Write handling
            if (do_write) begin
                aw_seen      <= 1'b0;
                w_seen       <= 1'b0;
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00;

                case (wr_reg)
                    4'h0: mtime[31:0]     <= (mtime[31:0]     & ~wmask) | (wr_data & wmask);
                    4'h1: mtime[63:32]    <= (mtime[63:32]    & ~wmask) | (wr_data & wmask);
                    4'h2: mtimecmp[31:0]  <= (mtimecmp[31:0]  & ~wmask) | (wr_data & wmask);
                    4'h3: mtimecmp[63:32] <= (mtimecmp[63:32] & ~wmask) | (wr_data & wmask);
                    4'h4: begin
                        if (wr_strb[0]) prescaler[7:0]  <= wr_data[7:0];
                        if (wr_strb[1]) prescaler[15:8] <= wr_data[15:8];
                        prescale_cnt <= 16'd0;
                    end
                    4'h5: begin
                        if (wr_strb[0]) begin
                            ctrl_en     <= wr_data[0];
                            ctrl_irq_en <= wr_data[1];
                        end
                    end
                    default: ;
                endcase
            end else begin
                if (aw_hs) begin
                    aw_seen         <= 1'b1;
                    aw_addr_latched <= s_axi_awaddr;
                end
                if (w_hs) begin
                    w_seen         <= 1'b1;
                    w_data_latched <= s_axi_wdata;
                    w_strb_latched <= s_axi_wstrb;
                end
                if (s_axi_bvalid && s_axi_bready) begin
                    s_axi_bvalid <= 1'b0;
                end
            end

            // Read handling
            if (ar_hs) begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp  <= 2'b00;
                case (rd_reg)
                    4'h0: s_axi_rdata <= mtime[31:0];
                    4'h1: s_axi_rdata <= mtime[63:32];
                    4'h2: s_axi_rdata <= mtimecmp[31:0];
                    4'h3: s_axi_rdata <= mtimecmp[63:32];
                    4'h4: s_axi_rdata <= {16'd0, prescaler};
                    4'h5: s_axi_rdata <= {30'd0, ctrl_irq_en, ctrl_en};
                    default: s_axi_rdata <= 32'd0;
                endcase
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end
        end
    end

endmodule
