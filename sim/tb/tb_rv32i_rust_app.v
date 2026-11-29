`timescale 1ns/1ps

module tb_rv32i_rust_app;
    localparam integer CLK_HZ   = 50000000;
    localparam integer BAUD     = 115200;
    localparam integer BIT_CLKS = (CLK_HZ + (BAUD / 2)) / BAUD; // 434

    reg         clk;
    reg         rst_n;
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
        .BRAM_INIT_FILE    ("firmware/prebuilt/rust_app.mem"),
        .BOOTROM_INIT_FILE ("firmware/prebuilt/bootloader.mem")
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .boot_mode  (1'b0),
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

    initial clk = 1'b0;
    always #10 clk = ~clk; // 50 MHz

    //--------------------------------------------------------------------------
    // UART RX Monitor with Sliding 7-Byte Pattern Matchers
    //--------------------------------------------------------------------------
    reg [55:0] window;
    integer    prompt_count;
    reg        seen_uptime;
    reg        seen_mcycle;

    initial begin
        window       = 56'd0;
        prompt_count = 0;
        seen_uptime  = 1'b0;
        seen_mcycle  = 1'b0;
        forever begin : uart_mon
            integer b;
            reg [7:0] ch;
            @(negedge uart_tx_dut);
            repeat (BIT_CLKS / 2) @(posedge clk);
            if (uart_tx_dut === 1'b0) begin
                for (b = 0; b < 8; b = b + 1) begin
                    repeat (BIT_CLKS) @(posedge clk);
                    ch[b] = uart_tx_dut;
                end
                repeat (BIT_CLKS) @(posedge clk);
                $write("%c", ch);
                window = {window[47:0], ch};
                if (window == "riscv> ") prompt_count = prompt_count + 1;
                if (window == "uptime=") seen_uptime  = 1'b1;
                if (window == "mcycle=") seen_mcycle  = 1'b1;
            end
        end
    end

    task uart_send_byte;
        input [7:0] b;
        integer k;
        begin
            uart_rx_tb = 1'b0;
            repeat (BIT_CLKS) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                uart_rx_tb = b[k];
                repeat (BIT_CLKS) @(posedge clk);
            end
            uart_rx_tb = 1'b1;
            repeat (BIT_CLKS) @(posedge clk);
        end
    endtask

    integer timeout;

    initial begin
        rst_n      = 1'b0;
        uart_rx_tb = 1'b1;
        gpio_i     = 32'd0;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;

        $display("=== Booting compiled Rust firmware (rust_app.mem) ===");
        timeout = 0;
        while ((prompt_count < 1) && (timeout < 5000000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (prompt_count < 1) begin
            $display("\nERROR: Timed out waiting for Rust firmware banner/prompt");
            $finish;
        end
        if (gpio_o[3:0] !== 4'h5) begin
            $display("\nERROR: Expected initial LEDs 0x5 from rust_main, got 0x%X", gpio_o[3:0]);
            $finish;
        end

        // Send "led 10\r"
        repeat (BIT_CLKS * 20) @(posedge clk);
        uart_send_byte("l");
        uart_send_byte("e");
        uart_send_byte("d");
        uart_send_byte(" ");
        uart_send_byte("1");
        uart_send_byte("0");
        uart_send_byte(8'h0D);

        timeout = 0;
        while ((prompt_count < 2) && (timeout < 1000000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if ((prompt_count < 2) || (gpio_o[3:0] !== 4'hA)) begin
            $display("\nERROR: 'led 10' command failed (prompt=%0d, gpio_o=0x%X)", prompt_count, gpio_o[3:0]);
            $finish;
        end

        // Send "info\r"
        repeat (BIT_CLKS * 20) @(posedge clk);
        uart_send_byte("i");
        uart_send_byte("n");
        uart_send_byte("f");
        uart_send_byte("o");
        uart_send_byte(8'h0D);

        timeout = 0;
        while ((prompt_count < 3) && (timeout < 1000000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if ((prompt_count < 3) || !seen_uptime || !seen_mcycle) begin
            $display("\nERROR: 'info' command failed (prompt=%0d, uptime=%0b, mcycle=%0b)",
                     prompt_count, seen_uptime, seen_mcycle);
            $finish;
        end

        $display("\ntb_rv32i_rust_app: ALL TESTS PASSED");
        $finish;
    end
endmodule
