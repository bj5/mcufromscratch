//==============================================================================
// RV32I MCU SoC Top-Level (Verilog-2001)
// Integrates:
//   - rv32i_core (5-stage pipeline, RV32I + Zicsr + Machine Interrupts)
//   - axi4lite_interconnect (1-to-6)
//   - axi4lite_bram (64 KB @ 0x0000_0000)
//   - axi4lite_bootrom (4 KB @ 0x0001_0000)
//   - axi4lite_uart (@ 0x1000_0000)
//   - axi4lite_gpio (@ 0x1000_1000)
//   - axi4lite_timer (@ 0x1000_2000)
//   - axi4lite_i2c (@ 0x1000_3000)
//==============================================================================
module rv32i_soc #(
    parameter integer SYS_CLK_HZ       = 50000000,
    parameter integer UART_BAUD        = 115200,
    parameter         BRAM_INIT_FILE   = "firmware/prebuilt/hello_uart.mem",
    parameter         BOOTROM_INIT_FILE = "firmware/prebuilt/bootloader.mem"
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        boot_mode,      // 0: Boot from BRAM, 1: Boot from BootROM

    // UART
    input  wire        uart_rx,
    output wire        uart_tx,

    // GPIO (32-bit)
    input  wire [31:0] gpio_i,
    output wire [31:0] gpio_o,
    output wire [31:0] gpio_oe,

    // I2C Open-Drain
    input  wire        i2c_scl_i,
    output wire        i2c_scl_o,
    output wire        i2c_scl_oe,
    input  wire        i2c_sda_i,
    output wire        i2c_sda_o,
    output wire        i2c_sda_oe
);

    localparam integer NUM_SLAVES = 6;
    localparam [15:0] UART_DIV = (SYS_CLK_HZ + (UART_BAUD / 2)) / UART_BAUD;
    localparam [15:0] I2C_DIV  = (SYS_CLK_HZ / (4 * 100000)) - 1; // 100 kHz standard mode

    //--------------------------------------------------------------------------
    // CPU Instruction Memory Routing (BRAM vs BootROM)
    //--------------------------------------------------------------------------
    wire        imem_en;
    wire [31:0] imem_addr;
    wire [31:0] imem_rdata;

    wire        imem_sel_bootrom = (imem_addr[31:12] == 20'h00010);
    wire        bram_imem_en     = imem_en && !imem_sel_bootrom;
    wire        bootrom_imem_en  = imem_en &&  imem_sel_bootrom;
    wire [31:0] bram_imem_rdata;
    wire [31:0] bootrom_imem_rdata;

    reg if_id_is_bootrom;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            if_id_is_bootrom <= 1'b0;
        end else if (imem_en) begin
            if_id_is_bootrom <= imem_sel_bootrom;
        end
    end

    assign imem_rdata = if_id_is_bootrom ? bootrom_imem_rdata : bram_imem_rdata;

    //--------------------------------------------------------------------------
    // Interrupt Aggregation
    //--------------------------------------------------------------------------
    wire timer_irq;
    wire uart_irq;
    wire gpio_irq;
    wire i2c_irq;
    wire ext_irq = uart_irq | gpio_irq | i2c_irq;

    //--------------------------------------------------------------------------
    // AXI4-Lite Wires (Master -> Interconnect)
    //--------------------------------------------------------------------------
    wire [31:0] m_axi_awaddr;
    wire [2:0]  m_axi_awprot;
    wire        m_axi_awvalid;
    wire        m_axi_awready;
    wire [31:0] m_axi_wdata;
    wire [3:0]  m_axi_wstrb;
    wire        m_axi_wvalid;
    wire        m_axi_wready;
    wire [1:0]  m_axi_bresp;
    wire        m_axi_bvalid;
    wire        m_axi_bready;
    wire [31:0] m_axi_araddr;
    wire [2:0]  m_axi_arprot;
    wire        m_axi_arvalid;
    wire        m_axi_arready;
    wire [31:0] m_axi_rdata;
    wire [1:0]  m_axi_rresp;
    wire        m_axi_rvalid;
    wire        m_axi_rready;

    //--------------------------------------------------------------------------
    // AXI4-Lite Wires (Interconnect -> 6 Slaves)
    //--------------------------------------------------------------------------
    wire [NUM_SLAVES*32-1:0] s_axi_awaddr;
    wire [NUM_SLAVES*3-1:0]  s_axi_awprot;
    wire [NUM_SLAVES-1:0]    s_axi_awvalid;
    wire [NUM_SLAVES-1:0]    s_axi_awready;
    wire [NUM_SLAVES*32-1:0] s_axi_wdata;
    wire [NUM_SLAVES*4-1:0]  s_axi_wstrb;
    wire [NUM_SLAVES-1:0]    s_axi_wvalid;
    wire [NUM_SLAVES-1:0]    s_axi_wready;
    wire [NUM_SLAVES*2-1:0]  s_axi_bresp;
    wire [NUM_SLAVES-1:0]    s_axi_bvalid;
    wire [NUM_SLAVES-1:0]    s_axi_bready;
    wire [NUM_SLAVES*32-1:0] s_axi_araddr;
    wire [NUM_SLAVES*3-1:0]  s_axi_arprot;
    wire [NUM_SLAVES-1:0]    s_axi_arvalid;
    wire [NUM_SLAVES-1:0]    s_axi_arready;
    wire [NUM_SLAVES*32-1:0] s_axi_rdata;
    wire [NUM_SLAVES*2-1:0]  s_axi_rresp;
    wire [NUM_SLAVES-1:0]    s_axi_rvalid;
    wire [NUM_SLAVES-1:0]    s_axi_rready;

    //--------------------------------------------------------------------------
    // CPU Core
    //--------------------------------------------------------------------------
    rv32i_core #(
        .MAIN_RESET_PC    (32'h0000_0000),
        .BOOTROM_RESET_PC (32'h0001_0000)
    ) u_core (
        .clk           (clk),
        .rst_n         (rst_n),
        .boot_mode     (boot_mode),
        .imem_en       (imem_en),
        .imem_addr     (imem_addr),
        .imem_rdata    (imem_rdata),
        .m_axi_awaddr  (m_axi_awaddr),
        .m_axi_awprot  (m_axi_awprot),
        .m_axi_awvalid (m_axi_awvalid),
        .m_axi_awready (m_axi_awready),
        .m_axi_wdata   (m_axi_wdata),
        .m_axi_wstrb   (m_axi_wstrb),
        .m_axi_wvalid  (m_axi_wvalid),
        .m_axi_wready  (m_axi_wready),
        .m_axi_bresp   (m_axi_bresp),
        .m_axi_bvalid  (m_axi_bvalid),
        .m_axi_bready  (m_axi_bready),
        .m_axi_araddr  (m_axi_araddr),
        .m_axi_arprot  (m_axi_arprot),
        .m_axi_arvalid (m_axi_arvalid),
        .m_axi_arready (m_axi_arready),
        .m_axi_rdata   (m_axi_rdata),
        .m_axi_rresp   (m_axi_rresp),
        .m_axi_rvalid  (m_axi_rvalid),
        .m_axi_rready  (m_axi_rready),
        .timer_irq     (timer_irq),
        .ext_irq       (ext_irq)
    );

    //--------------------------------------------------------------------------
    // AXI4-Lite Interconnect
    //--------------------------------------------------------------------------
    axi4lite_interconnect #(
        .NUM_SLAVES (NUM_SLAVES)
    ) u_interconnect (
        .clk           (clk),
        .rst_n         (rst_n),
        .s_axi_awaddr  (m_axi_awaddr),
        .s_axi_awprot  (m_axi_awprot),
        .s_axi_awvalid (m_axi_awvalid),
        .s_axi_awready (m_axi_awready),
        .s_axi_wdata   (m_axi_wdata),
        .s_axi_wstrb   (m_axi_wstrb),
        .s_axi_wvalid  (m_axi_wvalid),
        .s_axi_wready  (m_axi_wready),
        .s_axi_bresp   (m_axi_bresp),
        .s_axi_bvalid  (m_axi_bvalid),
        .s_axi_bready  (m_axi_bready),
        .s_axi_araddr  (m_axi_araddr),
        .s_axi_arprot  (m_axi_arprot),
        .s_axi_arvalid (m_axi_arvalid),
        .s_axi_arready (m_axi_arready),
        .s_axi_rdata   (m_axi_rdata),
        .s_axi_rresp   (m_axi_rresp),
        .s_axi_rvalid  (m_axi_rvalid),
        .s_axi_rready  (m_axi_rready),
        .m_axi_awaddr  (s_axi_awaddr),
        .m_axi_awprot  (s_axi_awprot),
        .m_axi_awvalid (s_axi_awvalid),
        .m_axi_awready (s_axi_awready),
        .m_axi_wdata   (s_axi_wdata),
        .m_axi_wstrb   (s_axi_wstrb),
        .m_axi_wvalid  (s_axi_wvalid),
        .m_axi_wready  (s_axi_wready),
        .m_axi_bresp   (s_axi_bresp),
        .m_axi_bvalid  (s_axi_bvalid),
        .m_axi_bready  (s_axi_bready),
        .m_axi_araddr  (s_axi_araddr),
        .m_axi_arprot  (s_axi_arprot),
        .m_axi_arvalid (s_axi_arvalid),
        .m_axi_arready (s_axi_arready),
        .m_axi_rdata   (s_axi_rdata),
        .m_axi_rresp   (s_axi_rresp),
        .m_axi_rvalid  (s_axi_rvalid),
        .m_axi_rready  (s_axi_rready)
    );

    //--------------------------------------------------------------------------
    // Slave 0: 64 KB Main BRAM (0x0000_0000 - 0x0000_FFFF)
    //--------------------------------------------------------------------------
    axi4lite_bram #(
        .ADDR_WIDTH (14),
        .INIT_FILE  (BRAM_INIT_FILE)
    ) u_bram (
        .clk           (clk),
        .rst_n         (rst_n),
        .imem_en       (bram_imem_en),
        .imem_addr     (imem_addr),
        .imem_rdata    (bram_imem_rdata),
        .s_axi_awaddr  (s_axi_awaddr[0*32 +: 32]),
        .s_axi_awprot  (s_axi_awprot[0*3  +: 3]),
        .s_axi_awvalid (s_axi_awvalid[0]),
        .s_axi_awready (s_axi_awready[0]),
        .s_axi_wdata   (s_axi_wdata[0*32 +: 32]),
        .s_axi_wstrb   (s_axi_wstrb[0*4  +: 4]),
        .s_axi_wvalid  (s_axi_wvalid[0]),
        .s_axi_wready  (s_axi_wready[0]),
        .s_axi_bresp   (s_axi_bresp[0*2  +: 2]),
        .s_axi_bvalid  (s_axi_bvalid[0]),
        .s_axi_bready  (s_axi_bready[0]),
        .s_axi_araddr  (s_axi_araddr[0*32 +: 32]),
        .s_axi_arprot  (s_axi_arprot[0*3  +: 3]),
        .s_axi_arvalid (s_axi_arvalid[0]),
        .s_axi_arready (s_axi_arready[0]),
        .s_axi_rdata   (s_axi_rdata[0*32 +: 32]),
        .s_axi_rresp   (s_axi_rresp[0*2  +: 2]),
        .s_axi_rvalid  (s_axi_rvalid[0]),
        .s_axi_rready  (s_axi_rready[0])
    );

    //--------------------------------------------------------------------------
    // Slave 1: 4 KB BootROM (0x0001_0000 - 0x0001_0FFF)
    //--------------------------------------------------------------------------
    axi4lite_bootrom #(
        .ADDR_WIDTH (10),
        .INIT_FILE  (BOOTROM_INIT_FILE)
    ) u_bootrom (
        .clk           (clk),
        .rst_n         (rst_n),
        .imem_en       (bootrom_imem_en),
        .imem_addr     (imem_addr),
        .imem_rdata    (bootrom_imem_rdata),
        .s_axi_awaddr  (s_axi_awaddr[1*32 +: 32]),
        .s_axi_awprot  (s_axi_awprot[1*3  +: 3]),
        .s_axi_awvalid (s_axi_awvalid[1]),
        .s_axi_awready (s_axi_awready[1]),
        .s_axi_wdata   (s_axi_wdata[1*32 +: 32]),
        .s_axi_wstrb   (s_axi_wstrb[1*4  +: 4]),
        .s_axi_wvalid  (s_axi_wvalid[1]),
        .s_axi_wready  (s_axi_wready[1]),
        .s_axi_bresp   (s_axi_bresp[1*2  +: 2]),
        .s_axi_bvalid  (s_axi_bvalid[1]),
        .s_axi_bready  (s_axi_bready[1]),
        .s_axi_araddr  (s_axi_araddr[1*32 +: 32]),
        .s_axi_arprot  (s_axi_arprot[1*3  +: 3]),
        .s_axi_arvalid (s_axi_arvalid[1]),
        .s_axi_arready (s_axi_arready[1]),
        .s_axi_rdata   (s_axi_rdata[1*32 +: 32]),
        .s_axi_rresp   (s_axi_rresp[1*2  +: 2]),
        .s_axi_rvalid  (s_axi_rvalid[1]),
        .s_axi_rready  (s_axi_rready[1])
    );

    //--------------------------------------------------------------------------
    // Slave 2: UART (0x1000_0000 - 0x1000_0FFF)
    //--------------------------------------------------------------------------
    axi4lite_uart #(
        .DEFAULT_BAUD_DIV (UART_DIV)
    ) u_uart (
        .clk           (clk),
        .rst_n         (rst_n),
        .s_axi_awaddr  (s_axi_awaddr[2*32 +: 32]),
        .s_axi_awprot  (s_axi_awprot[2*3  +: 3]),
        .s_axi_awvalid (s_axi_awvalid[2]),
        .s_axi_awready (s_axi_awready[2]),
        .s_axi_wdata   (s_axi_wdata[2*32 +: 32]),
        .s_axi_wstrb   (s_axi_wstrb[2*4  +: 4]),
        .s_axi_wvalid  (s_axi_wvalid[2]),
        .s_axi_wready  (s_axi_wready[2]),
        .s_axi_bresp   (s_axi_bresp[2*2  +: 2]),
        .s_axi_bvalid  (s_axi_bvalid[2]),
        .s_axi_bready  (s_axi_bready[2]),
        .s_axi_araddr  (s_axi_araddr[2*32 +: 32]),
        .s_axi_arprot  (s_axi_arprot[2*3  +: 3]),
        .s_axi_arvalid (s_axi_arvalid[2]),
        .s_axi_arready (s_axi_arready[2]),
        .s_axi_rdata   (s_axi_rdata[2*32 +: 32]),
        .s_axi_rresp   (s_axi_rresp[2*2  +: 2]),
        .s_axi_rvalid  (s_axi_rvalid[2]),
        .s_axi_rready  (s_axi_rready[2]),
        .uart_rx       (uart_rx),
        .uart_tx       (uart_tx),
        .irq           (uart_irq)
    );

    //--------------------------------------------------------------------------
    // Slave 3: GPIO (0x1000_1000 - 0x1000_1FFF)
    //--------------------------------------------------------------------------
    axi4lite_gpio u_gpio (
        .clk           (clk),
        .rst_n         (rst_n),
        .s_axi_awaddr  (s_axi_awaddr[3*32 +: 32]),
        .s_axi_awprot  (s_axi_awprot[3*3  +: 3]),
        .s_axi_awvalid (s_axi_awvalid[3]),
        .s_axi_awready (s_axi_awready[3]),
        .s_axi_wdata   (s_axi_wdata[3*32 +: 32]),
        .s_axi_wstrb   (s_axi_wstrb[3*4  +: 4]),
        .s_axi_wvalid  (s_axi_wvalid[3]),
        .s_axi_wready  (s_axi_wready[3]),
        .s_axi_bresp   (s_axi_bresp[3*2  +: 2]),
        .s_axi_bvalid  (s_axi_bvalid[3]),
        .s_axi_bready  (s_axi_bready[3]),
        .s_axi_araddr  (s_axi_araddr[3*32 +: 32]),
        .s_axi_arprot  (s_axi_arprot[3*3  +: 3]),
        .s_axi_arvalid (s_axi_arvalid[3]),
        .s_axi_arready (s_axi_arready[3]),
        .s_axi_rdata   (s_axi_rdata[3*32 +: 32]),
        .s_axi_rresp   (s_axi_rresp[3*2  +: 2]),
        .s_axi_rvalid  (s_axi_rvalid[3]),
        .s_axi_rready  (s_axi_rready[3]),
        .gpio_i        (gpio_i),
        .gpio_o        (gpio_o),
        .gpio_oe       (gpio_oe),
        .irq           (gpio_irq)
    );

    //--------------------------------------------------------------------------
    // Slave 4: Timer (0x1000_2000 - 0x1000_2FFF)
    //--------------------------------------------------------------------------
    axi4lite_timer u_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        .s_axi_awaddr  (s_axi_awaddr[4*32 +: 32]),
        .s_axi_awprot  (s_axi_awprot[4*3  +: 3]),
        .s_axi_awvalid (s_axi_awvalid[4]),
        .s_axi_awready (s_axi_awready[4]),
        .s_axi_wdata   (s_axi_wdata[4*32 +: 32]),
        .s_axi_wstrb   (s_axi_wstrb[4*4  +: 4]),
        .s_axi_wvalid  (s_axi_wvalid[4]),
        .s_axi_wready  (s_axi_wready[4]),
        .s_axi_bresp   (s_axi_bresp[4*2  +: 2]),
        .s_axi_bvalid  (s_axi_bvalid[4]),
        .s_axi_bready  (s_axi_bready[4]),
        .s_axi_araddr  (s_axi_araddr[4*32 +: 32]),
        .s_axi_arprot  (s_axi_arprot[4*3  +: 3]),
        .s_axi_arvalid (s_axi_arvalid[4]),
        .s_axi_arready (s_axi_arready[4]),
        .s_axi_rdata   (s_axi_rdata[4*32 +: 32]),
        .s_axi_rresp   (s_axi_rresp[4*2  +: 2]),
        .s_axi_rvalid  (s_axi_rvalid[4]),
        .s_axi_rready  (s_axi_rready[4]),
        .timer_irq     (timer_irq)
    );

    //--------------------------------------------------------------------------
    // Slave 5: I2C Master (0x1000_3000 - 0x1000_3FFF)
    //--------------------------------------------------------------------------
    axi4lite_i2c #(
        .DEFAULT_PRESCALE (I2C_DIV)
    ) u_i2c (
        .clk           (clk),
        .rst_n         (rst_n),
        .s_axi_awaddr  (s_axi_awaddr[5*32 +: 32]),
        .s_axi_awprot  (s_axi_awprot[5*3  +: 3]),
        .s_axi_awvalid (s_axi_awvalid[5]),
        .s_axi_awready (s_axi_awready[5]),
        .s_axi_wdata   (s_axi_wdata[5*32 +: 32]),
        .s_axi_wstrb   (s_axi_wstrb[5*4  +: 4]),
        .s_axi_wvalid  (s_axi_wvalid[5]),
        .s_axi_wready  (s_axi_wready[5]),
        .s_axi_bresp   (s_axi_bresp[5*2  +: 2]),
        .s_axi_bvalid  (s_axi_bvalid[5]),
        .s_axi_bready  (s_axi_bready[5]),
        .s_axi_araddr  (s_axi_araddr[5*32 +: 32]),
        .s_axi_arprot  (s_axi_arprot[5*3  +: 3]),
        .s_axi_arvalid (s_axi_arvalid[5]),
        .s_axi_arready (s_axi_arready[5]),
        .s_axi_rdata   (s_axi_rdata[5*32 +: 32]),
        .s_axi_rresp   (s_axi_rresp[5*2  +: 2]),
        .s_axi_rvalid  (s_axi_rvalid[5]),
        .s_axi_rready  (s_axi_rready[5]),
        .scl_i         (i2c_scl_i),
        .scl_o         (i2c_scl_o),
        .scl_oe        (i2c_scl_oe),
        .sda_i         (i2c_sda_i),
        .sda_o         (i2c_sda_o),
        .sda_oe        (i2c_sda_oe),
        .irq           (i2c_irq)
    );

endmodule
