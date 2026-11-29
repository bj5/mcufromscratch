`timescale 1ns/1ps

module tb_rv32i_soc;
    localparam integer CLK_HZ   = 50000000;
    localparam integer BAUD     = 115200;
    localparam integer BIT_CLKS = (CLK_HZ + (BAUD / 2)) / BAUD; // 434

    reg         clk;
    reg         rst_n;
    reg         boot_mode;
    reg         uart_rx_tb;
    wire        uart_tx_dut;
    reg  [31:0] gpio_i;
    wire [31:0] gpio_o;
    wire [31:0] gpio_oe;

    wire i2c_scl_i, i2c_scl_o, i2c_scl_oe;
    wire i2c_sda_i, i2c_sda_o, i2c_sda_oe;

    tri1 scl_bus;
    tri1 sda_bus;
    assign scl_bus   = i2c_scl_oe ? i2c_scl_o : 1'bz;
    assign sda_bus   = i2c_sda_oe ? i2c_sda_o : 1'bz;
    assign i2c_scl_i = scl_bus;
    assign i2c_sda_i = sda_bus;

    rv32i_soc #(
        .SYS_CLK_HZ        (CLK_HZ),
        .UART_BAUD         (BAUD),
        .BRAM_INIT_FILE    ("firmware/prebuilt/isa_test.mem"),
        .BOOTROM_INIT_FILE ("firmware/prebuilt/bootloader.mem")
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .boot_mode  (boot_mode),
        .uart_rx    (uart_rx_tb),
        .uart_tx    (uart_tx_dut),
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

    // Behavioral I2C slave at 0x50 for SoC test
    i2c_slave_model #(.SLAVE_ADDR(7'h50)) u_i2c_slave (
        .scl (scl_bus),
        .sda (sda_bus)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk; // 50 MHz

    //--------------------------------------------------------------------------
    // Behavioral UART Receiver Monitor (captures DUT TX bytes)
    //--------------------------------------------------------------------------
    reg [7:0] rx_buf [0:127];
    integer   rx_len;
    reg       rx_monitor_en;

    initial begin
        rx_len        = 0;
        rx_monitor_en = 1'b1;
        forever begin : uart_rx_loop
            integer b;
            reg [7:0] ch;
            @(negedge uart_tx_dut);
            if (!rx_monitor_en) begin
                disable uart_rx_loop;
            end
            // Wait half bit to center of start bit
            repeat (BIT_CLKS / 2) @(posedge clk);
            if (uart_tx_dut === 1'b0) begin
                for (b = 0; b < 8; b = b + 1) begin
                    repeat (BIT_CLKS) @(posedge clk);
                    ch[b] = uart_tx_dut;
                end
                repeat (BIT_CLKS) @(posedge clk); // Stop bit
                $write("%c", ch);
                if (rx_len < 128) begin
                    rx_buf[rx_len] = ch;
                    rx_len = rx_len + 1;
                end
            end
        end
    end

    // Task to send 1 byte into DUT uart_rx
    task uart_send_byte;
        input [7:0] b;
        integer k;
        begin
            uart_rx_tb = 1'b0; // Start bit
            repeat (BIT_CLKS) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                uart_rx_tb = b[k];
                repeat (BIT_CLKS) @(posedge clk);
            end
            uart_rx_tb = 1'b1; // Stop bit
            repeat (BIT_CLKS) @(posedge clk);
        end
    endtask

    // Tiny test payload downloaded via Bootloader:
    //   lui  t0, 0x10001   (0x100012B7)
    //   addi t1, x0, 0x0F  (0x00F00313)
    //   sw   t1, 8(t0)     (0x0062A423) -> DIR = 0xF
    //   addi t1, x0, 0x09  (0x00900313)
    //   sw   t1, 4(t0)     (0x0062A223) -> DATA_OUT = 0x9
    //   jal  x0, 0         (0x0000006F) -> loop forever
    reg [31:0] boot_prog [0:5];
    reg [31:0] checksum;
    integer    w, b_idx, timeout;
    reg [7:0]  byte_val;

    initial begin
        boot_prog[0] = 32'h100012B7;
        boot_prog[1] = 32'h00F00313;
        boot_prog[2] = 32'h0062A423;
        boot_prog[3] = 32'h00900313;
        boot_prog[4] = 32'h0062A223;
        boot_prog[5] = 32'h0000006F;

        rst_n      = 1'b0;
        boot_mode  = 1'b0;
        uart_rx_tb = 1'b1;
        gpio_i     = 32'd0;

        repeat (10) @(posedge clk);
        rst_n = 1'b1;

        $display("=== Phase 1: Running isa_test.mem from BRAM (boot_mode=0) ===");
        timeout = 0;
        while ((gpio_o[3:0] !== 4'hA) && (gpio_o[3:0] !== 4'hF) && (timeout < 200000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end

        if (gpio_o[3:0] !== 4'hA) begin
            repeat (BIT_CLKS * 200) @(posedge clk);
            $display("\nERROR: Phase 1 FAILED: gpio_o[3:0]=0x%X after %0d cycles", gpio_o[3:0], timeout);
            $finish;
        end
        // Let UART finish transmitting "ALL TESTS PASSED\n"
        repeat (BIT_CLKS * 200) @(posedge clk);
        $display("\nPhase 1 PASSED (gpio_o[3:0]=0xA).");

        //----------------------------------------------------------------------
        // Phase 2: BootROM UART Bootloader Test (boot_mode=1)
        //----------------------------------------------------------------------
        $display("=== Phase 2: Testing BootROM UART Bootloader (boot_mode=1) ===");
        rx_len    = 0;
        boot_mode = 1'b1;
        rst_n     = 1'b0;
        repeat (10) @(posedge clk);
        rst_n     = 1'b1;

        // Wait for "BOOT\r\n" (6 bytes)
        timeout = 0;
        while ((rx_len < 6) && (timeout < 100000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (rx_len < 6) begin
            $display("ERROR: Phase 2 FAILED: Did not receive BOOT banner");
            $finish;
        end
        repeat (BIT_CLKS * 4) @(posedge clk);

        // Compute 32-bit byte sum checksum of 24-byte payload
        checksum = 0;
        for (w = 0; w < 6; w = w + 1) begin
            checksum = checksum + boot_prog[w][7:0] + boot_prog[w][15:8] +
                       boot_prog[w][23:16] + boot_prog[w][31:24];
        end

        // Send magic 0x55 0xAA 0x52 0x56
        uart_send_byte(8'h55);
        uart_send_byte(8'hAA);
        uart_send_byte(8'h52);
        uart_send_byte(8'h56);

        // Send length = 24 (little-endian)
        uart_send_byte(8'd24);
        uart_send_byte(8'd0);
        uart_send_byte(8'd0);
        uart_send_byte(8'd0);

        // Send 24 payload bytes
        for (w = 0; w < 6; w = w + 1) begin
            for (b_idx = 0; b_idx < 4; b_idx = b_idx + 1) begin
                byte_val = (boot_prog[w] >> (b_idx * 8)) & 8'hFF;
                uart_send_byte(byte_val);
            end
        end

        // Send checksum (little-endian)
        uart_send_byte(checksum[7:0]);
        uart_send_byte(checksum[15:8]);
        uart_send_byte(checksum[23:16]);
        uart_send_byte(checksum[31:24]);

        // Wait for downloaded firmware to jump to 0x0000_0000 and set gpio_o[3:0] = 4'h9
        timeout = 0;
        while ((gpio_o[3:0] !== 4'h9) && (timeout < 50000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (gpio_o[3:0] !== 4'h9) begin
            $display("ERROR: Phase 2 FAILED: Downloaded firmware did not set gpio_o[3:0]=0x9 (got 0x%X)", gpio_o[3:0]);
            $finish;
        end

        $display("\nPhase 2 PASSED: Bootloader flashed & executed payload (gpio_o[3:0]=0x9).");
        $display("tb_rv32i_soc: ALL TESTS PASSED");
        $finish;
    end
endmodule
