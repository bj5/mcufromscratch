//==============================================================================
// 4 KB Read-Only Dual-Port BootROM with AXI4-Lite Slave Port (Verilog-2001)
// Port A: CPU Instruction Fetch (Read-Only)
// Port B: AXI4-Lite Read-Only (Writes return SLVERR 2'b10)
//==============================================================================
module axi4lite_bootrom #(
    parameter ADDR_WIDTH = 10,          // 2^10 = 1024 words = 4 KB
    parameter INIT_FILE  = ""
)(
    input  wire        clk,
    input  wire        rst_n,

    // Port A: Synchronous Instruction Fetch
    input  wire        imem_en,
    input  wire [31:0] imem_addr,
    output reg  [31:0] imem_rdata,

    // Port B: AXI4-Lite Read-Only Slave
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
    reg [31:0] rom [0:DEPTH-1];

    integer init_i;
    initial begin
        for (init_i = 0; init_i < DEPTH; init_i = init_i + 1) begin
            rom[init_i] = 32'h0000_0013;
        end
        if (INIT_FILE != "") begin
            $readmemh(INIT_FILE, rom);
        end
    end

    // Port A: Instruction Fetch
    wire [ADDR_WIDTH-1:0] port_a_addr = imem_addr[ADDR_WIDTH+1:2];
    always @(posedge clk) begin
        if (imem_en) begin
            imem_rdata <= rom[port_a_addr];
        end
    end

    // Port B: AXI4-Lite Read-Only
    reg aw_seen;
    reg w_seen;
    wire aw_hs = s_axi_awvalid && s_axi_awready;
    wire w_hs  = s_axi_wvalid  && s_axi_wready;

    assign s_axi_awready = !aw_seen && !s_axi_bvalid;
    assign s_axi_wready  = !w_seen  && !s_axi_bvalid;
    wire do_write_err    = (aw_seen || aw_hs) && (w_seen || w_hs) && !s_axi_bvalid;

    assign s_axi_arready = !s_axi_rvalid;
    wire ar_hs = s_axi_arvalid && s_axi_arready;
    wire [ADDR_WIDTH-1:0] rd_word_addr = s_axi_araddr[ADDR_WIDTH+1:2];

    reg [31:0] port_b_dout;
    assign s_axi_rdata = port_b_dout;

    always @(posedge clk) begin
        if (ar_hs) begin
            port_b_dout <= rom[rd_word_addr];
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_seen      <= 1'b0;
            w_seen       <= 1'b0;
            s_axi_bvalid <= 1'b0;
            s_axi_bresp  <= 2'b00;
            s_axi_rvalid <= 1'b0;
            s_axi_rresp  <= 2'b00;
        end else begin
            if (do_write_err) begin
                aw_seen      <= 1'b0;
                w_seen       <= 1'b0;
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b10; // SLVERR for write to BootROM
            end else begin
                if (aw_hs) aw_seen <= 1'b1;
                if (w_hs)  w_seen  <= 1'b1;
                if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;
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
