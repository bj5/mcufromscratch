//==============================================================================
// AXI4-Lite Full-Duplex UART with 16-Byte TX/RX FIFOs (Verilog-2001)
// Register Map (Base 0x1000_0000):
//   0x00 DATA       [RW] : Write pushes TX FIFO, Read pops RX FIFO
//   0x04 STATUS     [RO/RW1C]: [0] TX_FULL, [1] TX_EMPTY, [2] RX_FULL, [3] RX_EMPTY,
//                              [4] TX_BUSY, [5] RX_OVERRUN (RW1C)
//   0x08 CTRL       [RW] : [0] TX_EN, [1] RX_EN, [2] RX_IRQ_EN, [3] TX_IRQ_EN, [4] LOOPBACK
//   0x0C BAUD_DIV   [RW] : [15:0] Clock divider (CLK_HZ / BAUD), default 434 (50MHz/115200)
//   0x10 FIFO_COUNT [RO] : [4:0] RX count, [12:8] TX count
//==============================================================================
module axi4lite_uart #(
    parameter [15:0] DEFAULT_BAUD_DIV = 16'd434
)(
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

    // UART Physical Pins
    input  wire        uart_rx,
    output reg         uart_tx,

    // Interrupt
    output wire        irq
);

    // Control & Baud Registers
    reg        ctrl_tx_en;
    reg        ctrl_rx_en;
    reg        ctrl_rx_irq_en;
    reg        ctrl_tx_irq_en;
    reg        ctrl_loopback;
    reg [15:0] baud_div;
    reg        rx_overrun;

    // 16-entry TX FIFO
    reg [7:0]  tx_fifo [0:15];
    reg [3:0]  tx_wptr;
    reg [3:0]  tx_rptr;
    reg [4:0]  tx_count;
    wire       tx_full  = (tx_count == 5'd16);
    wire       tx_empty = (tx_count == 5'd0);

    // 16-entry RX FIFO
    reg [7:0]  rx_fifo [0:15];
    reg [3:0]  rx_wptr;
    reg [3:0]  rx_rptr;
    reg [4:0]  rx_count;
    wire       rx_full  = (rx_count == 5'd16);
    wire       rx_empty = (rx_count == 5'd0);

    // TX Engine Signals
    reg        tx_busy;
    reg [3:0]  tx_bit_idx;
    reg [9:0]  tx_shift; // {stop(1), data[7:0], start(0)}
    reg [15:0] tx_clk_cnt;

    // RX Engine Signals
    reg        rx_sync1;
    reg        rx_sync2;
    reg        rx_prev;
    reg [1:0]  rx_state;
    localparam [1:0] RX_IDLE  = 2'd0;
    localparam [1:0] RX_START = 2'd1;
    localparam [1:0] RX_DATA  = 2'd2;
    localparam [1:0] RX_STOP  = 2'd3;
    reg [15:0] rx_clk_cnt;
    reg [2:0]  rx_bit_idx;
    reg [7:0]  rx_shift;

    wire [15:0] eff_baud_div = (baud_div < 16'd4) ? 16'd4 : baud_div;

    assign irq = (ctrl_rx_irq_en && !rx_empty) || (ctrl_tx_irq_en && tx_empty);

    //--------------------------------------------------------------------------
    // AXI4-Lite Handshake
    //--------------------------------------------------------------------------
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
    wire [3:0]  wr_reg   = aw_seen ? aw_addr_latched[5:2] : s_axi_awaddr[5:2];
    wire [31:0] wr_data  = w_seen  ? w_data_latched       : s_axi_wdata;
    wire [3:0]  wr_strb  = w_seen  ? w_strb_latched       : s_axi_wstrb;

    assign s_axi_arready = !s_axi_rvalid;
    wire ar_hs = s_axi_arvalid && s_axi_arready;
    wire [3:0] rd_reg = s_axi_araddr[5:2];

    wire tx_push = do_write && (wr_reg == 4'h0) && wr_strb[0] && !tx_full;
    wire rx_pop  = ar_hs    && (rd_reg == 4'h0) && !rx_empty;

    wire rx_in_mux = ctrl_loopback ? uart_tx : uart_rx;

    integer idx;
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

            ctrl_tx_en      <= 1'b1;
            ctrl_rx_en      <= 1'b1;
            ctrl_rx_irq_en  <= 1'b0;
            ctrl_tx_irq_en  <= 1'b0;
            ctrl_loopback   <= 1'b0;
            baud_div        <= DEFAULT_BAUD_DIV;
            rx_overrun      <= 1'b0;

            tx_wptr         <= 4'd0;
            tx_rptr         <= 4'd0;
            tx_count        <= 5'd0;
            rx_wptr         <= 4'd0;
            rx_rptr         <= 4'd0;
            rx_count        <= 5'd0;

            for (idx = 0; idx < 16; idx = idx + 1) begin
                tx_fifo[idx] <= 8'd0;
                rx_fifo[idx] <= 8'd0;
            end

            uart_tx         <= 1'b1;
            tx_busy         <= 1'b0;
            tx_bit_idx      <= 4'd0;
            tx_shift        <= 10'h3FF;
            tx_clk_cnt      <= 16'd0;

            rx_sync1        <= 1'b1;
            rx_sync2        <= 1'b1;
            rx_prev         <= 1'b1;
            rx_state        <= RX_IDLE;
            rx_clk_cnt      <= 16'd0;
            rx_bit_idx      <= 3'd0;
            rx_shift        <= 8'd0;
        end else begin
            //------------------------------------------------------------------
            // AXI4-Lite Write Handling
            //------------------------------------------------------------------
            if (do_write) begin
                aw_seen      <= 1'b0;
                w_seen       <= 1'b0;
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00;

                case (wr_reg)
                    4'h1: begin // STATUS (RW1C bit 5: RX_OVERRUN)
                        if (wr_strb[0] && wr_data[5]) begin
                            rx_overrun <= 1'b0;
                        end
                    end
                    4'h2: begin // CTRL
                        if (wr_strb[0]) begin
                            ctrl_tx_en     <= wr_data[0];
                            ctrl_rx_en     <= wr_data[1];
                            ctrl_rx_irq_en <= wr_data[2];
                            ctrl_tx_irq_en <= wr_data[3];
                            ctrl_loopback  <= wr_data[4];
                        end
                    end
                    4'h3: begin // BAUD_DIV
                        if (wr_strb[0]) baud_div[7:0]  <= wr_data[7:0];
                        if (wr_strb[1]) baud_div[15:8] <= wr_data[15:8];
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

            //------------------------------------------------------------------
            // AXI4-Lite Read Handling
            //------------------------------------------------------------------
            if (ar_hs) begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp  <= 2'b00;
                case (rd_reg)
                    4'h0: s_axi_rdata <= rx_empty ? 32'd0 : {24'd0, rx_fifo[rx_rptr]};
                    4'h1: s_axi_rdata <= {26'd0, rx_overrun, tx_busy, rx_empty, rx_full, tx_empty, tx_full};
                    4'h2: s_axi_rdata <= {27'd0, ctrl_loopback, ctrl_tx_irq_en, ctrl_rx_irq_en, ctrl_rx_en, ctrl_tx_en};
                    4'h3: s_axi_rdata <= {16'd0, baud_div};
                    4'h4: s_axi_rdata <= {19'd0, tx_count, 3'd0, rx_count};
                    default: s_axi_rdata <= 32'd0;
                endcase
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end

            //------------------------------------------------------------------
            // TX FIFO & Transmitter FSM
            //------------------------------------------------------------------
            begin : tx_block
                reg tx_pop_now;
                tx_pop_now = 1'b0;

                if (!tx_busy) begin
                    uart_tx <= 1'b1;
                    if (ctrl_tx_en && !tx_empty) begin
                        tx_busy    <= 1'b1;
                        tx_shift   <= {1'b1, tx_fifo[tx_rptr], 1'b0};
                        tx_bit_idx <= 4'd0;
                        tx_clk_cnt <= eff_baud_div - 16'd1;
                        uart_tx    <= 1'b0; // Start bit immediately
                        tx_pop_now = 1'b1;
                    end
                end else begin
                    if (tx_clk_cnt == 16'd0) begin
                        if (tx_bit_idx == 4'd9) begin
                            tx_busy <= 1'b0;
                            uart_tx <= 1'b1;
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 4'd1;
                            tx_shift   <= {1'b1, tx_shift[9:1]};
                            uart_tx    <= tx_shift[1];
                            tx_clk_cnt <= eff_baud_div - 16'd1;
                        end
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt - 16'd1;
                    end
                end

                if (tx_push) begin
                    tx_fifo[tx_wptr] <= wr_data[7:0];
                    tx_wptr          <= tx_wptr + 4'd1;
                end
                if (tx_pop_now) begin
                    tx_rptr <= tx_rptr + 4'd1;
                end
                case ({tx_push, tx_pop_now})
                    2'b10: tx_count <= tx_count + 5'd1;
                    2'b01: tx_count <= tx_count - 5'd1;
                    default: ;
                endcase
            end

            //------------------------------------------------------------------
            // RX Synchronizer, Receiver FSM & RX FIFO
            //------------------------------------------------------------------
            rx_sync1 <= rx_in_mux;
            rx_sync2 <= rx_sync1;
            rx_prev  <= rx_sync2;

            begin : rx_block
                reg rx_push_now;
                rx_push_now = 1'b0;

                if (!ctrl_rx_en) begin
                    rx_state <= RX_IDLE;
                end else begin
                    case (rx_state)
                        RX_IDLE: begin
                            // Falling edge detection for start bit
                            if (rx_prev == 1'b1 && rx_sync2 == 1'b0) begin
                                rx_clk_cnt <= (eff_baud_div >> 1) - 16'd1;
                                rx_state   <= RX_START;
                            end
                        end

                        RX_START: begin
                            if (rx_clk_cnt == 16'd0) begin
                                if (rx_sync2 == 1'b0) begin
                                    rx_clk_cnt <= eff_baud_div - 16'd1;
                                    rx_bit_idx <= 3'd0;
                                    rx_state   <= RX_DATA;
                                end else begin
                                    // False start glitch
                                    rx_state <= RX_IDLE;
                                end
                            end else begin
                                rx_clk_cnt <= rx_clk_cnt - 16'd1;
                            end
                        end

                        RX_DATA: begin
                            if (rx_clk_cnt == 16'd0) begin
                                rx_shift[rx_bit_idx] <= rx_sync2;
                                rx_clk_cnt <= eff_baud_div - 16'd1;
                                if (rx_bit_idx == 3'd7) begin
                                    rx_state <= RX_STOP;
                                end else begin
                                    rx_bit_idx <= rx_bit_idx + 3'd1;
                                end
                            end else begin
                                rx_clk_cnt <= rx_clk_cnt - 16'd1;
                            end
                        end

                        RX_STOP: begin
                            if (rx_clk_cnt == 16'd0) begin
                                if (rx_sync2 == 1'b1) begin
                                    if (!rx_full) begin
                                        rx_push_now = 1'b1;
                                    end else begin
                                        rx_overrun <= 1'b1;
                                    end
                                end
                                rx_state <= RX_IDLE;
                            end else begin
                                rx_clk_cnt <= rx_clk_cnt - 16'd1;
                            end
                        end

                        default: rx_state <= RX_IDLE;
                    endcase
                end

                if (rx_push_now) begin
                    rx_fifo[rx_wptr] <= rx_shift;
                    rx_wptr          <= rx_wptr + 4'd1;
                end
                if (rx_pop) begin
                    rx_rptr <= rx_rptr + 4'd1;
                end
                case ({rx_push_now, rx_pop})
                    2'b10: rx_count <= rx_count + 5'd1;
                    2'b01: rx_count <= rx_count - 5'd1;
                    default: ;
                endcase
            end
        end
    end

endmodule
