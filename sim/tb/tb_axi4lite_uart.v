`timescale 1ns/1ps

module tb_axi4lite_uart;
    reg         clk;
    reg         rst_n;
    reg  [31:0] awaddr;
    reg  [2:0]  awprot;
    reg         awvalid;
    wire        awready;
    reg  [31:0] wdata;
    reg  [3:0]  wstrb;
    reg         wvalid;
    wire        wready;
    wire [1:0]  bresp;
    wire        bvalid;
    reg         bready;
    reg  [31:0] araddr;
    reg  [2:0]  arprot;
    reg         arvalid;
    wire        arready;
    wire [31:0] rdata;
    wire [1:0]  rresp;
    wire        rvalid;
    reg         rready;

    wire        uart_line;
    wire        irq;

    axi4lite_uart #(
        .DEFAULT_BAUD_DIV (16'd8) // Fast baud for unit test
    ) dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .s_axi_awaddr  (awaddr),
        .s_axi_awprot  (awprot),
        .s_axi_awvalid (awvalid),
        .s_axi_awready (awready),
        .s_axi_wdata   (wdata),
        .s_axi_wstrb   (wstrb),
        .s_axi_wvalid  (wvalid),
        .s_axi_wready  (wready),
        .s_axi_bresp   (bresp),
        .s_axi_bvalid  (bvalid),
        .s_axi_bready  (bready),
        .s_axi_araddr  (araddr),
        .s_axi_arprot  (arprot),
        .s_axi_arvalid (arvalid),
        .s_axi_arready (arready),
        .s_axi_rdata   (rdata),
        .s_axi_rresp   (rresp),
        .s_axi_rvalid  (rvalid),
        .s_axi_rready  (rready),
        .uart_rx       (uart_line), // Physical TX -> RX loopback
        .uart_tx       (uart_line),
        .irq           (irq)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk;

    task axi_write;
        input [31:0] addr;
        input [31:0] data;
        input        w_first;
        reg          aw_done;
        reg          w_done;
        begin
            aw_done = 1'b0;
            w_done  = 1'b0;
            @(posedge clk);
            bready <= 1'b1;
            if (!w_first) begin
                awaddr  <= addr;
                awvalid <= 1'b1;
                wdata   <= data;
                wstrb   <= 4'hF;
                wvalid  <= 1'b1;
            end else begin
                wdata   <= data;
                wstrb   <= 4'hF;
                wvalid  <= 1'b1;
                @(posedge clk);
                if (wvalid && wready) begin
                    w_done = 1'b1;
                    wvalid <= 1'b0;
                end
                awaddr  <= addr;
                awvalid <= 1'b1;
            end

            while (!(aw_done && w_done)) begin
                @(posedge clk);
                if (awvalid && awready) begin
                    aw_done = 1'b1;
                    awvalid <= 1'b0;
                end
                if (wvalid && wready) begin
                    w_done = 1'b1;
                    wvalid <= 1'b0;
                end
            end

            while (!bvalid) @(posedge clk);
            @(posedge clk);
            bready <= 1'b0;
        end
    endtask

    task axi_read;
        input  [31:0] addr;
        output [31:0] data_out;
        begin
            @(posedge clk);
            araddr  <= addr;
            arvalid <= 1'b1;
            rready  <= 1'b1;
            @(posedge clk);
            while (!arready) @(posedge clk);
            arvalid <= 1'b0;
            while (!rvalid) @(posedge clk);
            data_out = rdata;
            @(posedge clk);
            rready <= 1'b0;
        end
    endtask

    reg [31:0] rd_val;
    integer i;
    reg [7:0] expected;

    initial begin
        rst_n   = 1'b0;
        awaddr  = 0; awprot = 0; awvalid = 0;
        wdata   = 0; wstrb  = 0; wvalid  = 0; bready = 0;
        araddr  = 0; arprot = 0; arvalid = 0; rready = 0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        // Enable RX IRQ
        axi_write(32'h1000_0008, 32'h0000_0007, 1'b0);

        // Transmit 4 bytes (testing split W-first on byte 1)
        axi_write(32'h1000_0000, 32'h0000_0041, 1'b0); // 'A'
        axi_write(32'h1000_0000, 32'h0000_0042, 1'b1); // 'B'
        axi_write(32'h1000_0000, 32'h0000_0043, 1'b0); // 'C'
        axi_write(32'h1000_0000, 32'h0000_0044, 1'b0); // 'D'

        // Wait for all 4 bytes to loop back
        repeat (600) @(posedge clk);

        if (!irq) begin
            $display("ERROR: Expected UART RX IRQ to be asserted");
            $finish;
        end

        axi_read(32'h1000_0010, rd_val);
        if ((rd_val & 32'h1F) !== 32'd4) begin
            $display("ERROR: Expected 4 bytes in RX FIFO, got %0d", rd_val & 32'h1F);
            $finish;
        end

        for (i = 0; i < 4; i = i + 1) begin
            expected = 8'h41 + i[7:0];
            axi_read(32'h1000_0000, rd_val);
            if (rd_val[7:0] !== expected) begin
                $display("ERROR: RX byte %0d mismatch: got 0x%02X exp 0x%02X", i, rd_val[7:0], expected);
                $finish;
            end
        end

        @(posedge clk);
        if (irq) begin
            $display("ERROR: Expected UART RX IRQ to clear after FIFO drained");
            $finish;
        end

        $display("tb_axi4lite_uart: ALL TESTS PASSED");
        $finish;
    end
endmodule
