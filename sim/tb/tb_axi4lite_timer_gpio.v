`timescale 1ns/1ps

module tb_axi4lite_timer_gpio;
    reg         clk;
    reg         rst_n;

    // Timer AXI
    reg  [31:0] t_awaddr, t_wdata, t_araddr;
    reg  [3:0]  t_wstrb;
    reg         t_awvalid, t_wvalid, t_bready, t_arvalid, t_rready;
    wire        t_awready, t_wready, t_bvalid, t_arready, t_rvalid, timer_irq;
    wire [1:0]  t_bresp, t_rresp;
    wire [31:0] t_rdata;

    // GPIO AXI
    reg  [31:0] g_awaddr, g_wdata, g_araddr;
    reg  [3:0]  g_wstrb;
    reg         g_awvalid, g_wvalid, g_bready, g_arvalid, g_rready;
    wire        g_awready, g_wready, g_bvalid, g_arready, g_rvalid, gpio_irq;
    wire [1:0]  g_bresp, g_rresp;
    wire [31:0] g_rdata;
    reg  [31:0] gpio_i;
    wire [31:0] gpio_o, gpio_oe;

    axi4lite_timer u_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        .s_axi_awaddr  (t_awaddr),
        .s_axi_awprot  (3'b000),
        .s_axi_awvalid (t_awvalid),
        .s_axi_awready (t_awready),
        .s_axi_wdata   (t_wdata),
        .s_axi_wstrb   (t_wstrb),
        .s_axi_wvalid  (t_wvalid),
        .s_axi_wready  (t_wready),
        .s_axi_bresp   (t_bresp),
        .s_axi_bvalid  (t_bvalid),
        .s_axi_bready  (t_bready),
        .s_axi_araddr  (t_araddr),
        .s_axi_arprot  (3'b000),
        .s_axi_arvalid (t_arvalid),
        .s_axi_arready (t_arready),
        .s_axi_rdata   (t_rdata),
        .s_axi_rresp   (t_rresp),
        .s_axi_rvalid  (t_rvalid),
        .s_axi_rready  (t_rready),
        .timer_irq     (timer_irq)
    );

    axi4lite_gpio u_gpio (
        .clk           (clk),
        .rst_n         (rst_n),
        .s_axi_awaddr  (g_awaddr),
        .s_axi_awprot  (3'b000),
        .s_axi_awvalid (g_awvalid),
        .s_axi_awready (g_awready),
        .s_axi_wdata   (g_wdata),
        .s_axi_wstrb   (g_wstrb),
        .s_axi_wvalid  (g_wvalid),
        .s_axi_wready  (g_wready),
        .s_axi_bresp   (g_bresp),
        .s_axi_bvalid  (g_bvalid),
        .s_axi_bready  (g_bready),
        .s_axi_araddr  (g_araddr),
        .s_axi_arprot  (3'b000),
        .s_axi_arvalid (g_arvalid),
        .s_axi_arready (g_arready),
        .s_axi_rdata   (g_rdata),
        .s_axi_rresp   (g_rresp),
        .s_axi_rvalid  (g_rvalid),
        .s_axi_rready  (g_rready),
        .gpio_i        (gpio_i),
        .gpio_o        (gpio_o),
        .gpio_oe       (gpio_oe),
        .irq           (gpio_irq)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk;

    task timer_write;
        input [31:0] addr, data;
        begin
            @(posedge clk);
            t_awaddr <= addr; t_awvalid <= 1; t_wdata <= data; t_wstrb <= 4'hF; t_wvalid <= 1; t_bready <= 1;
            @(posedge clk);
            t_awvalid <= 0; t_wvalid <= 0;
            while (!t_bvalid) @(posedge clk);
            @(posedge clk);
            t_bready <= 0;
        end
    endtask

    task timer_read;
        input [31:0] addr;
        output [31:0] val;
        begin
            @(posedge clk);
            t_araddr <= addr; t_arvalid <= 1; t_rready <= 1;
            @(posedge clk);
            t_arvalid <= 0;
            while (!t_rvalid) @(posedge clk);
            val = t_rdata;
            @(posedge clk);
            t_rready <= 0;
        end
    endtask

    task gpio_write;
        input [31:0] addr, data;
        begin
            @(posedge clk);
            g_awaddr <= addr; g_awvalid <= 1; g_wdata <= data; g_wstrb <= 4'hF; g_wvalid <= 1; g_bready <= 1;
            @(posedge clk);
            g_awvalid <= 0; g_wvalid <= 0;
            while (!g_bvalid) @(posedge clk);
            @(posedge clk);
            g_bready <= 0;
        end
    endtask

    task gpio_read;
        input [31:0] addr;
        output [31:0] val;
        begin
            @(posedge clk);
            g_araddr <= addr; g_arvalid <= 1; g_rready <= 1;
            @(posedge clk);
            g_arvalid <= 0;
            while (!g_rvalid) @(posedge clk);
            val = g_rdata;
            @(posedge clk);
            g_rready <= 0;
        end
    endtask

    reg [31:0] rval;

    initial begin
        rst_n = 0; gpio_i = 0;
        t_awaddr = 0; t_wdata = 0; t_wstrb = 0; t_awvalid = 0; t_wvalid = 0; t_bready = 0;
        t_araddr = 0; t_arvalid = 0; t_rready = 0;
        g_awaddr = 0; g_wdata = 0; g_wstrb = 0; g_awvalid = 0; g_wvalid = 0; g_bready = 0;
        g_araddr = 0; g_arvalid = 0; g_rready = 0;
        repeat (5) @(posedge clk);
        rst_n = 1;

        // 1. Timer test: prescaler = 1 (tick every 2 cycles), mtimecmp = 25
        timer_write(32'h1000_2014, 32'h0000_0000); // disable
        timer_write(32'h1000_2010, 32'h0000_0001); // prescaler = 1
        timer_write(32'h1000_2000, 32'h0000_0000); // mtime_lo = 0
        timer_write(32'h1000_2008, 32'd25);        // mtimecmp_lo = 25
        timer_write(32'h1000_200C, 32'd0);         // mtimecmp_hi = 0
        timer_write(32'h1000_2014, 32'h0000_0003); // enable + irq_en

        if (timer_irq) begin $display("ERROR: Timer IRQ asserted prematurely"); $finish; end
        repeat (60) @(posedge clk);
        if (!timer_irq) begin $display("ERROR: Timer IRQ did not assert after mtime >= mtimecmp"); $finish; end

        // Clear by moving mtimecmp ahead
        timer_write(32'h1000_2008, 32'd1000);
        @(posedge clk);
        if (timer_irq) begin $display("ERROR: Timer IRQ did not deassert"); $finish; end

        // 2. GPIO test: DIR, OUT_SET, OUT_CLR, Input sync, Rising-Edge IRQ
        gpio_write(32'h1000_1008, 32'h0000_00FF); // DIR = lower 8 bits out
        gpio_write(32'h1000_1004, 32'h0000_00A5);
        gpio_write(32'h1000_100C, 32'h0000_0010); // SET bit 4 -> 0xB5
        gpio_write(32'h1000_1010, 32'h0000_0001); // CLR bit 0 -> 0xB4
        if (gpio_o !== 32'h0000_00B4 || gpio_oe !== 32'h0000_00FF) begin
            $display("ERROR: GPIO output/dir mismatch: o=0x%08X oe=0x%08X", gpio_o, gpio_oe);
            $finish;
        end

        gpio_write(32'h1000_1014, 32'h0001_0000); // IRQ_EN bit 16
        @(posedge clk);
        gpio_i = 32'h0001_0000;
        repeat (5) @(posedge clk);
        if (!gpio_irq) begin $display("ERROR: GPIO rising-edge IRQ did not assert"); $finish; end
        gpio_read(32'h1000_1000, rval);
        if (rval !== 32'h0001_0000) begin $display("ERROR: GPIO DATA_IN mismatch: 0x%08X", rval); $finish; end
        gpio_write(32'h1000_1018, 32'h0001_0000); // RW1C clear
        @(posedge clk);
        if (gpio_irq) begin $display("ERROR: GPIO IRQ did not clear on RW1C"); $finish; end

        $display("tb_axi4lite_timer_gpio: ALL TESTS PASSED");
        $finish;
    end
endmodule
