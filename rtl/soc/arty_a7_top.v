//==============================================================================
// Digilent Arty A7-35T Top-Level Wrapper for RV32I MCU SoC (Verilog-2001)
//
// GPIO 32-bit Board Mapping:
//   [3:0]   : Monochrome LEDs led[3:0] (Output)
//   [6:4]   : RGB LED0 {R, G, B} (Output)
//   [9:7]   : RGB LED1 {R, G, B} (Output)
//   [12:10] : RGB LED2 {R, G, B} (Output)
//   [15:13] : RGB LED3 {R, G, B} (Output)
//   [19:16] : Slide Switches sw[3:0] (Input; sw[3] also selects boot_mode)
//   [23:20] : Push Buttons btn[3:0] (Input)
//   [31:24] : Pmod JA ja[7:0] (Bidirectional via IOBUF)
//==============================================================================
module arty_a7_top #(
    parameter BRAM_INIT_FILE    = "hello_uart.mem",
    parameter BOOTROM_INIT_FILE = "bootloader.mem"
)(
    input  wire       clk_100mhz,
    input  wire       ck_rst,        // Active-low board reset button

    // Monochrome LEDs
    output wire [3:0] led,

    // RGB LEDs
    output wire       led0_r,
    output wire       led0_g,
    output wire       led0_b,
    output wire       led1_r,
    output wire       led1_g,
    output wire       led1_b,
    output wire       led2_r,
    output wire       led2_g,
    output wire       led2_b,
    output wire       led3_r,
    output wire       led3_g,
    output wire       led3_b,

    // Switches & Buttons
    input  wire [3:0] sw,
    input  wire [3:0] btn,

    // USB-UART (Digilent naming: uart_txd_in = PC TX -> FPGA RX, uart_rxd_out = FPGA TX -> PC RX)
    input  wire       uart_txd_in,
    output wire       uart_rxd_out,

    // ChipKit I2C
    inout  wire       ck_scl,
    inout  wire       ck_sda,

    // Pmod JA Bidirectional GPIO
    inout  wire [7:0] ja
);

    //--------------------------------------------------------------------------
    // Clock Generation: 100 MHz -> 50 MHz via Xilinx MMCME2_BASE
    //--------------------------------------------------------------------------
    wire clk_ibuf;
    wire clk_fb_out;
    wire clk_fb_buf;
    wire clk_50_unbuf;
    wire clk_50mhz;
    wire mmcm_locked;

    IBUF u_clk_ibuf (
        .I (clk_100mhz),
        .O (clk_ibuf)
    );

    MMCME2_BASE #(
        .BANDWIDTH          ("OPTIMIZED"),
        .CLKFBOUT_MULT_F    (10.0),       // VCO = 100 MHz * 10 = 1000 MHz
        .CLKFBOUT_PHASE     (0.0),
        .CLKIN1_PERIOD      (10.0),       // 100 MHz input
        .CLKOUT0_DIVIDE_F   (20.0),       // 1000 MHz / 20 = 50 MHz
        .CLKOUT0_DUTY_CYCLE (0.5),
        .CLKOUT0_PHASE      (0.0),
        .DIVCLK_DIVIDE      (1),
        .REF_JITTER1        (0.010),
        .STARTUP_WAIT       ("FALSE")
    ) u_mmcm (
        .CLKOUT0  (clk_50_unbuf),
        .CLKOUT0B (),
        .CLKOUT1  (),
        .CLKOUT1B (),
        .CLKOUT2  (),
        .CLKOUT2B (),
        .CLKOUT3  (),
        .CLKOUT3B (),
        .CLKOUT4  (),
        .CLKOUT5  (),
        .CLKOUT6  (),
        .CLKFBOUT (clk_fb_out),
        .CLKFBOUTB(),
        .LOCKED   (mmcm_locked),
        .CLKIN1   (clk_ibuf),
        .PWRDWN   (1'b0),
        .RST      (!ck_rst),
        .CLKFBIN  (clk_fb_buf)
    );

    BUFG u_clkfb_bufg (
        .I (clk_fb_out),
        .O (clk_fb_buf)
    );

    BUFG u_clk50_bufg (
        .I (clk_50_unbuf),
        .O (clk_50mhz)
    );

    //--------------------------------------------------------------------------
    // Synchronous Reset Release (active-low)
    //--------------------------------------------------------------------------
    reg [3:0] rst_sync_sr;
    wire async_rst_n = ck_rst && mmcm_locked;

    always @(posedge clk_50mhz or negedge async_rst_n) begin
        if (!async_rst_n) begin
            rst_sync_sr <= 4'b0000;
        end else begin
            rst_sync_sr <= {rst_sync_sr[2:0], 1'b1};
        end
    end

    wire sys_rst_n = rst_sync_sr[3];

    //--------------------------------------------------------------------------
    // GPIO Mapping & Pmod JA IOBUF
    //--------------------------------------------------------------------------
    wire [31:0] gpio_i;
    wire [31:0] gpio_o;
    wire [31:0] gpio_oe;
    wire [7:0]  ja_in;

    assign led = gpio_o[3:0] & gpio_oe[3:0];

    assign led0_b = gpio_o[4]  & gpio_oe[4];
    assign led0_g = gpio_o[5]  & gpio_oe[5];
    assign led0_r = gpio_o[6]  & gpio_oe[6];

    assign led1_b = gpio_o[7]  & gpio_oe[7];
    assign led1_g = gpio_o[8]  & gpio_oe[8];
    assign led1_r = gpio_o[9]  & gpio_oe[9];

    assign led2_b = gpio_o[10] & gpio_oe[10];
    assign led2_g = gpio_o[11] & gpio_oe[11];
    assign led2_r = gpio_o[12] & gpio_oe[12];

    assign led3_b = gpio_o[13] & gpio_oe[13];
    assign led3_g = gpio_o[14] & gpio_oe[14];
    assign led3_r = gpio_o[15] & gpio_oe[15];

    assign gpio_i[3:0]   = led;
    assign gpio_i[15:4]  = gpio_o[15:4] & gpio_oe[15:4];
    assign gpio_i[19:16] = sw;
    assign gpio_i[23:20] = btn;
    assign gpio_i[31:24] = ja_in;

    genvar j;
    generate
        for (j = 0; j < 8; j = j + 1) begin : gen_ja_iobuf
            IOBUF u_ja_iobuf (
                .I  (gpio_o[24 + j]),
                .O  (ja_in[j]),
                .T  (!gpio_oe[24 + j]), // T=1 is Hi-Z input, T=0 is output
                .IO (ja[j])
            );
        end
    endgenerate

    //--------------------------------------------------------------------------
    // I2C Open-Drain IOBUFs
    //--------------------------------------------------------------------------
    wire i2c_scl_i, i2c_scl_o, i2c_scl_oe;
    wire i2c_sda_i, i2c_sda_o, i2c_sda_oe;

    IOBUF u_scl_iobuf (
        .I  (i2c_scl_o),
        .O  (i2c_scl_i),
        .T  (!i2c_scl_oe), // oe=1 -> drive low (T=0); oe=0 -> Hi-Z (T=1)
        .IO (ck_scl)
    );

    IOBUF u_sda_iobuf (
        .I  (i2c_sda_o),
        .O  (i2c_sda_i),
        .T  (!i2c_sda_oe),
        .IO (ck_sda)
    );

    //--------------------------------------------------------------------------
    // RV32I MCU SoC Instance
    //--------------------------------------------------------------------------
    rv32i_soc #(
        .SYS_CLK_HZ        (50000000),
        .UART_BAUD         (115200),
        .BRAM_INIT_FILE    (BRAM_INIT_FILE),
        .BOOTROM_INIT_FILE (BOOTROM_INIT_FILE)
    ) u_soc (
        .clk        (clk_50mhz),
        .rst_n      (sys_rst_n),
        .boot_mode  (sw[3]),
        .uart_rx    (uart_txd_in),
        .uart_tx    (uart_rxd_out),
        .gpio_i     (gpio_i),
        .gpio_o     (gpio_o),
        .gpio_oe    (gpio_oe),
        .i2c_scl_i  (i2c_scl_i),
        .i2c_scl_o  (i2c_scl_o),
        .i2c_scl_oe (i2c_scl_oe),
        .i2c_sda_i  (i2c_sda_i),
        .i2c_sda_o  (i2c_sda_o),
        .i2c_sda_oe (i2c_sda_oe)
    );

endmodule
