//==============================================================================
// AXI4-Lite I2C Master Controller (Open-Drain, Clock Stretching) (Verilog-2001)
// Register Map (Base 0x1000_3000):
//   0x00 PRESCALE [RW] : [15:0] Quarter-SCL divider: SCL = CLK / (4*(PRESCALE+1))
//                        Default 124 -> 50MHz / (4*125) = 100 kHz
//   0x04 CTRL     [RW] : [0] CORE_EN (default 1), [1] IRQ_EN (default 0)
//   0x08 TX_DATA  [RW] : [7:0] Byte to transmit
//   0x0C RX_DATA  [RO] : [7:0] Last received byte
//   0x10 CMD      [RW] : [7] STA, [6] STO, [5] RD, [4] WR, [3] ACK (0=ACK,1=NACK), [0] IACK
//   0x14 STATUS   [RO] : [7] RX_ACK, [6] BUSY, [5] ARB_LOST, [1] TIP, [0] IRQ_FLAG
//==============================================================================
module axi4lite_i2c #(
    parameter [15:0] DEFAULT_PRESCALE = 16'd124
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

    // Open-Drain I2C Physical Interface (oe=1 pulls line low, oe=0 releases to Hi-Z)
    input  wire        scl_i,
    output wire        scl_o,
    output reg         scl_oe,
    input  wire        sda_i,
    output wire        sda_o,
    output reg         sda_oe,

    // Interrupt
    output wire        irq
);

    assign scl_o = 1'b0;
    assign sda_o = 1'b0;

    // 2-stage input synchronizers
    reg scl_sync1, scl_sync2;
    reg sda_sync1, sda_sync2;

    // Registers
    reg [15:0] prescale;
    reg        ctrl_en;
    reg        ctrl_irq_en;
    reg [7:0]  tx_data;
    reg [7:0]  rx_data;

    // Latched command bits for current transfer
    reg        cmd_sta;
    reg        cmd_sto;
    reg        cmd_rd;
    reg        cmd_wr;
    reg        cmd_ack;

    // Status flags
    reg        status_rx_ack;
    reg        status_busy;
    reg        status_arb_lost;
    reg        status_tip;
    reg        status_irq;

    assign irq = ctrl_irq_en && status_irq;

    // FSM
    localparam [2:0] ST_IDLE  = 3'd0;
    localparam [2:0] ST_START = 3'd1;
    localparam [2:0] ST_WRITE = 3'd2;
    localparam [2:0] ST_READ  = 3'd3;
    localparam [2:0] ST_STOP  = 3'd4;

    reg [2:0]  state;
    reg [1:0]  phase;
    reg [3:0]  bit_cnt;
    reg [7:0]  shift_reg;
    reg [15:0] clk_cnt;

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

    wire [15:0] eff_prescale = (prescale < 16'd3) ? 16'd3 : prescale;

    // Clock stretching check: when releasing SCL (scl_oe==0) in phase 1, wait until scl_sync2==1
    wire scl_wait_stretch = (!scl_oe) && (!scl_sync2) && (phase == 2'd1);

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

            scl_sync1       <= 1'b1;
            scl_sync2       <= 1'b1;
            sda_sync1       <= 1'b1;
            sda_sync2       <= 1'b1;
            scl_oe          <= 1'b0;
            sda_oe          <= 1'b0;

            prescale        <= DEFAULT_PRESCALE;
            ctrl_en         <= 1'b1;
            ctrl_irq_en     <= 1'b0;
            tx_data         <= 8'd0;
            rx_data         <= 8'd0;

            cmd_sta         <= 1'b0;
            cmd_sto         <= 1'b0;
            cmd_rd          <= 1'b0;
            cmd_wr          <= 1'b0;
            cmd_ack         <= 1'b0;

            status_rx_ack   <= 1'b0;
            status_busy     <= 1'b0;
            status_arb_lost <= 1'b0;
            status_tip      <= 1'b0;
            status_irq      <= 1'b0;

            state           <= ST_IDLE;
            phase           <= 2'd0;
            bit_cnt         <= 4'd0;
            shift_reg       <= 8'd0;
            clk_cnt         <= 16'd0;
        end else begin
            // Synchronize external I2C lines
            scl_sync1 <= scl_i;
            scl_sync2 <= scl_sync1;
            sda_sync1 <= sda_i;
            sda_sync2 <= sda_sync1;

            //------------------------------------------------------------------
            // AXI4-Lite Write Handling
            //------------------------------------------------------------------
            if (do_write) begin
                aw_seen      <= 1'b0;
                w_seen       <= 1'b0;
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00;

                case (wr_reg)
                    4'h0: begin // PRESCALE
                        if (wr_strb[0]) prescale[7:0]  <= wr_data[7:0];
                        if (wr_strb[1]) prescale[15:8] <= wr_data[15:8];
                    end
                    4'h1: begin // CTRL
                        if (wr_strb[0]) begin
                            ctrl_en     <= wr_data[0];
                            ctrl_irq_en <= wr_data[1];
                        end
                    end
                    4'h2: begin // TX_DATA
                        if (wr_strb[0]) tx_data <= wr_data[7:0];
                    end
                    4'h4: begin // CMD
                        if (wr_strb[0]) begin
                            if (wr_data[0]) begin
                                status_irq <= 1'b0;
                            end
                            if (ctrl_en && !status_tip && (|wr_data[7:4])) begin
                                cmd_sta         <= wr_data[7];
                                cmd_sto         <= wr_data[6];
                                cmd_rd          <= wr_data[5];
                                cmd_wr          <= wr_data[4];
                                cmd_ack         <= wr_data[3];
                                status_tip      <= 1'b1;
                                status_arb_lost <= 1'b0;
                                clk_cnt         <= eff_prescale;
                                phase           <= 2'd0;
                                bit_cnt         <= 4'd0;
                                shift_reg       <= tx_data;
                                if (wr_data[7])
                                    state <= ST_START;
                                else if (wr_data[4])
                                    state <= ST_WRITE;
                                else if (wr_data[5])
                                    state <= ST_READ;
                                else if (wr_data[6])
                                    state <= ST_STOP;
                            end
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

            //------------------------------------------------------------------
            // AXI4-Lite Read Handling
            //------------------------------------------------------------------
            if (ar_hs) begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp  <= 2'b00;
                case (rd_reg)
                    4'h0: s_axi_rdata <= {16'd0, prescale};
                    4'h1: s_axi_rdata <= {30'd0, ctrl_irq_en, ctrl_en};
                    4'h2: s_axi_rdata <= {24'd0, tx_data};
                    4'h3: s_axi_rdata <= {24'd0, rx_data};
                    4'h4: s_axi_rdata <= {24'd0, cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack, 3'b000};
                    4'h5: s_axi_rdata <= {24'd0, status_rx_ack, status_busy, status_arb_lost, 3'b000, status_tip, status_irq};
                    default: s_axi_rdata <= 32'd0;
                endcase
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end

            //------------------------------------------------------------------
            // I2C 4-Phase Master Engine
            //------------------------------------------------------------------
            if (!ctrl_en) begin
                state       <= ST_IDLE;
                scl_oe      <= 1'b0;
                sda_oe      <= 1'b0;
                status_tip  <= 1'b0;
                status_busy <= 1'b0;
            end else if (state != ST_IDLE) begin
                if (scl_wait_stretch) begin
                    // Hold clk_cnt while slave holds SCL low
                    clk_cnt <= eff_prescale;
                end else if (clk_cnt != 16'd0) begin
                    clk_cnt <= clk_cnt - 16'd1;
                end else begin
                    clk_cnt <= eff_prescale;
                    phase   <= phase + 2'd1;

                    case (state)
                        ST_START: begin
                            case (phase)
                                2'd0: begin
                                    scl_oe <= status_busy ? 1'b1 : 1'b0;
                                    sda_oe <= 1'b0;
                                end
                                2'd1: begin
                                    scl_oe <= 1'b0;
                                    sda_oe <= 1'b0;
                                end
                                2'd2: begin
                                    scl_oe <= 1'b0;
                                    sda_oe <= 1'b1; // START falling edge on SDA
                                end
                                2'd3: begin
                                    scl_oe      <= 1'b1;
                                    sda_oe      <= 1'b1;
                                    status_busy <= 1'b1;
                                    bit_cnt     <= 4'd0;
                                    shift_reg   <= tx_data;
                                    if (cmd_wr)
                                        state <= ST_WRITE;
                                    else if (cmd_rd)
                                        state <= ST_READ;
                                    else if (cmd_sto)
                                        state <= ST_STOP;
                                    else begin
                                        state      <= ST_IDLE;
                                        status_tip <= 1'b0;
                                        status_irq <= 1'b1;
                                    end
                                end
                            endcase
                        end

                        ST_WRITE: begin
                            case (phase)
                                2'd0: begin
                                    scl_oe <= 1'b1;
                                    sda_oe <= (bit_cnt < 4'd8) ? (~shift_reg[7]) : 1'b0;
                                end
                                2'd1: begin
                                    scl_oe <= 1'b0;
                                end
                                2'd2: begin
                                    scl_oe <= 1'b0;
                                    if (bit_cnt == 4'd8) begin
                                        status_rx_ack <= sda_sync2;
                                    end else if (!sda_oe && !sda_sync2) begin
                                        // Arbitration lost: released SDA high but sensed low
                                        status_arb_lost <= 1'b1;
                                        status_busy     <= 1'b0;
                                        status_tip      <= 1'b0;
                                        status_irq      <= 1'b1;
                                        scl_oe          <= 1'b0;
                                        sda_oe          <= 1'b0;
                                        state           <= ST_IDLE;
                                    end
                                end
                                2'd3: begin
                                    scl_oe <= 1'b1;
                                    if (bit_cnt < 4'd8) begin
                                        shift_reg <= {shift_reg[6:0], 1'b0};
                                        bit_cnt   <= bit_cnt + 4'd1;
                                    end else begin
                                        bit_cnt <= 4'd0;
                                        if (cmd_sto)
                                            state <= ST_STOP;
                                        else begin
                                            state      <= ST_IDLE;
                                            status_tip <= 1'b0;
                                            status_irq <= 1'b1;
                                        end
                                    end
                                end
                            endcase
                        end

                        ST_READ: begin
                            case (phase)
                                2'd0: begin
                                    scl_oe <= 1'b1;
                                    sda_oe <= (bit_cnt < 4'd8) ? 1'b0 : (~cmd_ack);
                                end
                                2'd1: begin
                                    scl_oe <= 1'b0;
                                end
                                2'd2: begin
                                    scl_oe <= 1'b0;
                                    if (bit_cnt < 4'd8) begin
                                        shift_reg <= {shift_reg[6:0], sda_sync2};
                                    end
                                end
                                2'd3: begin
                                    scl_oe <= 1'b1;
                                    if (bit_cnt < 4'd8) begin
                                        bit_cnt <= bit_cnt + 4'd1;
                                    end else begin
                                        rx_data <= shift_reg;
                                        bit_cnt <= 4'd0;
                                        if (cmd_sto)
                                            state <= ST_STOP;
                                        else begin
                                            state      <= ST_IDLE;
                                            status_tip <= 1'b0;
                                            status_irq <= 1'b1;
                                        end
                                    end
                                end
                            endcase
                        end

                        ST_STOP: begin
                            case (phase)
                                2'd0: begin
                                    scl_oe <= 1'b1;
                                    sda_oe <= 1'b1;
                                end
                                2'd1: begin
                                    scl_oe <= 1'b0;
                                    sda_oe <= 1'b1;
                                end
                                2'd2: begin
                                    scl_oe <= 1'b0;
                                    sda_oe <= 1'b0; // STOP rising edge on SDA
                                end
                                2'd3: begin
                                    scl_oe      <= 1'b0;
                                    sda_oe      <= 1'b0;
                                    status_busy <= 1'b0;
                                    status_tip  <= 1'b0;
                                    status_irq  <= 1'b1;
                                    state       <= ST_IDLE;
                                end
                            endcase
                        end

                        default: state <= ST_IDLE;
                    endcase
                end
            end
        end
    end

endmodule
