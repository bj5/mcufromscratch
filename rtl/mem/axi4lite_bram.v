//==============================================================================
// 64 KB True Dual-Port BRAM with AXI4-Lite Slave Port (Verilog-2001)
// Follows Xilinx UG901 Byte-Write-Enable True Dual-Port BRAM inference template.
// Port A: CPU Instruction Fetch (Read-Only)
// Port B: AXI4-Lite Data Read/Write
//==============================================================================
module axi4lite_bram #(
    parameter ADDR_WIDTH = 14,          // 2^14 = 16384 words = 64 KB
    parameter INIT_FILE  = ""
)(
    input  wire        clk,
    input  wire        rst_n,

    // Port A: Synchronous Instruction Fetch
    input  wire        imem_en,
    input  wire [31:0] imem_addr,
    output reg  [31:0] imem_rdata,

    // Port B: AXI4-Lite Slave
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

    output wire [31:0] s_axi_rdata,
    output reg  [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready
);

    localparam DEPTH = (1 << ADDR_WIDTH);

    (* ram_style = "block" *)
    reg [31:0] mem [0:DEPTH-1];

    integer init_i;
    initial begin
        for (init_i = 0; init_i < DEPTH; init_i = init_i + 1) begin
            mem[init_i] = 32'h0000_0013; // NOP fill
        end
        if (INIT_FILE != "") begin
            $readmemh(INIT_FILE, mem);
        end
    end

    //--------------------------------------------------------------------------
    // Port A: Instruction Fetch (Synchronous Read)
    //--------------------------------------------------------------------------
    wire [ADDR_WIDTH-1:0] port_a_addr = imem_addr[ADDR_WIDTH+1:2];
    always @(posedge clk) begin
        if (imem_en) begin
            imem_rdata <= mem[port_a_addr];
        end
    end

    //--------------------------------------------------------------------------
    // Port B: AXI4-Lite Control & Data Access
    //--------------------------------------------------------------------------
    reg                   aw_seen;
    reg                   w_seen;
    reg  [ADDR_WIDTH-1:0] aw_addr_latched;
    reg  [31:0]           w_data_latched;
    reg  [3:0]            w_strb_latched;

    wire aw_hs = s_axi_awvalid && s_axi_awready;
    wire w_hs  = s_axi_wvalid  && s_axi_wready;

    assign s_axi_awready = !aw_seen && !s_axi_bvalid;
    assign s_axi_wready  = !w_seen  && !s_axi_bvalid;

    wire do_write = (aw_seen || aw_hs) && (w_seen || w_hs) && !s_axi_bvalid;
    wire [ADDR_WIDTH-1:0] wr_word_addr = aw_seen ? aw_addr_latched : s_axi_awaddr[ADDR_WIDTH+1:2];
    wire [31:0]           wr_data      = w_seen  ? w_data_latched  : s_axi_wdata;
    wire [3:0]            wr_strb      = w_seen  ? w_strb_latched  : s_axi_wstrb;

    // Read channel
    assign s_axi_arready = !s_axi_rvalid;
    wire ar_hs = s_axi_arvalid && s_axi_arready;
    wire [ADDR_WIDTH-1:0] rd_word_addr = s_axi_araddr[ADDR_WIDTH+1:2];

    // Port B Synchronous BRAM Read/Write (UG901 template)
    reg [31:0] port_b_dout;
    assign s_axi_rdata = port_b_dout;

    always @(posedge clk) begin
        if (do_write) begin
            if (wr_strb[0]) mem[wr_word_addr][7:0]   <= wr_data[7:0];
            if (wr_strb[1]) mem[wr_word_addr][15:8]  <= wr_data[15:8];
            if (wr_strb[2]) mem[wr_word_addr][23:16] <= wr_data[23:16];
            if (wr_strb[3]) mem[wr_word_addr][31:24] <= wr_data[31:24];
        end
        if (ar_hs) begin
            port_b_dout <= mem[rd_word_addr];
        end
    end

    // AXI4-Lite Handshake Registers
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_seen         <= 1'b0;
            w_seen          <= 1'b0;
            aw_addr_latched <= {ADDR_WIDTH{1'b0}};
            w_data_latched  <= 32'd0;
            w_strb_latched  <= 4'b0000;
            s_axi_bvalid    <= 1'b0;
            s_axi_bresp     <= 2'b00;
            s_axi_rvalid    <= 1'b0;
            s_axi_rresp     <= 2'b00;
        end else begin
            if (do_write) begin
                aw_seen      <= 1'b0;
                w_seen       <= 1'b0;
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00;
            end else begin
                if (aw_hs) begin
                    aw_seen         <= 1'b1;
                    aw_addr_latched <= s_axi_awaddr[ADDR_WIDTH+1:2];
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

            if (ar_hs) begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp  <= 2'b00;
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end
        end
    end

endmodule
