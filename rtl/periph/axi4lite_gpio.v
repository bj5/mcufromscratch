//==============================================================================
// AXI4-Lite 32-bit GPIO Controller with Edge Interrupts (Verilog-2001)
// Register Map (Base 0x1000_1000):
//   0x00 DATA_IN    [RO]   : Synchronized external input pins
//   0x04 DATA_OUT   [RW]   : Output data register
//   0x08 DIR        [RW]   : Direction (1 = Output, 0 = Input)
//   0x0C OUT_SET    [WO]   : Atomic bit set on DATA_OUT
//   0x10 OUT_CLR    [WO]   : Atomic bit clear on DATA_OUT
//   0x14 IRQ_EN     [RW]   : Rising-edge interrupt enable mask
//   0x18 IRQ_STATUS [RW1C] : Rising-edge interrupt pending status
//==============================================================================
module axi4lite_gpio (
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

    // GPIO Pins
    input  wire [31:0] gpio_i,
    output reg  [31:0] gpio_o,
    output reg  [31:0] gpio_oe,

    // Interrupt
    output wire        irq
);

    reg [31:0] gpio_sync1;
    reg [31:0] gpio_sync2;
    reg [31:0] gpio_prev;
    reg [31:0] irq_en;
    reg [31:0] irq_status;

    assign irq = |(irq_status & irq_en);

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

    wire [31:0] rising_edges = (~gpio_prev) & gpio_sync2;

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

            gpio_sync1      <= 32'd0;
            gpio_sync2      <= 32'd0;
            gpio_prev       <= 32'd0;
            gpio_o          <= 32'd0;
            gpio_oe         <= 32'd0;
            irq_en          <= 32'd0;
            irq_status      <= 32'd0;
        end else begin
            // 2-stage input synchronizer & edge detector
            gpio_sync1 <= gpio_i;
            gpio_sync2 <= gpio_sync1;
            gpio_prev  <= gpio_sync2;

            // Accumulate rising-edge interrupts, apply RW1C if written
            if (do_write && (wr_reg == 4'h6)) begin
                irq_status <= (irq_status & ~(wr_data & wmask)) | rising_edges;
            end else begin
                irq_status <= irq_status | rising_edges;
            end

            // Write handling
            if (do_write) begin
                aw_seen      <= 1'b0;
                w_seen       <= 1'b0;
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00;

                case (wr_reg)
                    4'h1: gpio_o  <= (gpio_o  & ~wmask) | (wr_data & wmask);
                    4'h2: gpio_oe <= (gpio_oe & ~wmask) | (wr_data & wmask);
                    4'h3: gpio_o  <= gpio_o |  (wr_data & wmask); // OUT_SET
                    4'h4: gpio_o  <= gpio_o & ~(wr_data & wmask); // OUT_CLR
                    4'h5: irq_en  <= (irq_en  & ~wmask) | (wr_data & wmask);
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
                    4'h0: s_axi_rdata <= gpio_sync2;
                    4'h1: s_axi_rdata <= gpio_o;
                    4'h2: s_axi_rdata <= gpio_oe;
                    4'h5: s_axi_rdata <= irq_en;
                    4'h6: s_axi_rdata <= irq_status;
                    default: s_axi_rdata <= 32'd0;
                endcase
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end
        end
    end

endmodule
