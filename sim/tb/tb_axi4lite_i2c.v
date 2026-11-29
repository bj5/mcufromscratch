`timescale 1ns/1ps

module tb_axi4lite_i2c;
    reg         clk;
    reg         rst_n;
    reg  [31:0] awaddr, wdata, araddr;
    reg  [3:0]  wstrb;
    reg         awvalid, wvalid, bready, arvalid, rready;
    wire        awready, wready, bvalid, arready, rvalid, irq;
    wire [1:0]  bresp, rresp;
    wire [31:0] rdata;

    wire scl_i, scl_o, scl_oe;
    wire sda_i, sda_o, sda_oe;

    tri1 scl_bus;
    tri1 sda_bus;

    assign scl_bus = scl_oe ? scl_o : 1'bz;
    assign sda_bus = sda_oe ? sda_o : 1'bz;
    assign scl_i   = scl_bus;
    assign sda_i   = sda_bus;

    axi4lite_i2c #(
        .DEFAULT_PRESCALE (16'd4)
    ) dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .s_axi_awaddr  (awaddr),
        .s_axi_awprot  (3'b000),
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
        .s_axi_arprot  (3'b000),
        .s_axi_arvalid (arvalid),
        .s_axi_arready (arready),
        .s_axi_rdata   (rdata),
        .s_axi_rresp   (rresp),
        .s_axi_rvalid  (rvalid),
        .s_axi_rready  (rready),
        .scl_i         (scl_i),
        .scl_o         (scl_o),
        .scl_oe        (scl_oe),
        .sda_i         (sda_i),
        .sda_o         (sda_o),
        .sda_oe        (sda_oe),
        .irq           (irq)
    );

    i2c_slave_model #(.SLAVE_ADDR(7'h50)) u_slave (
        .scl (scl_bus),
        .sda (sda_bus)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk;

    task axi_write;
        input [31:0] addr, data;
        begin
            @(posedge clk);
            awaddr <= addr; awvalid <= 1; wdata <= data; wstrb <= 4'hF; wvalid <= 1; bready <= 1;
            @(posedge clk);
            awvalid <= 0; wvalid <= 0;
            while (!bvalid) @(posedge clk);
            @(posedge clk);
            bready <= 0;
        end
    endtask

    task axi_read;
        input  [31:0] addr;
        output [31:0] val;
        begin
            @(posedge clk);
            araddr <= addr; arvalid <= 1; rready <= 1;
            @(posedge clk);
            arvalid <= 0;
            while (!rvalid) @(posedge clk);
            val = rdata;
            @(posedge clk);
            rready <= 0;
        end
    endtask

    task wait_i2c;
        output [31:0] status;
        begin
            status = 32'h02;
            while ((status & 32'h02) != 0) begin
                axi_read(32'h1000_3014, status);
            end
            axi_write(32'h1000_3010, 32'h01); // IACK
        end
    endtask

    reg [31:0] st, rx;

    initial begin
        rst_n = 0;
        awaddr = 0; wdata = 0; wstrb = 0; awvalid = 0; wvalid = 0; bready = 0;
        araddr = 0; arvalid = 0; rready = 0;
        repeat (5) @(posedge clk);
        rst_n = 1;

        // Enable core + IRQ
        axi_write(32'h1000_3004, 32'h03);

        // Write 0x5A to slave 0x50
        axi_write(32'h1000_3008, 32'hA0); // 0x50 << 1 | W
        axi_write(32'h1000_3010, 32'h90); // STA | WR
        wait_i2c(st);
        if (st[7]) begin $display("ERROR: Expected ACK on slave address write"); $finish; end

        axi_write(32'h1000_3008, 32'h5A);
        axi_write(32'h1000_3010, 32'h50); // WR | STO
        wait_i2c(st);
        if (st[7]) begin $display("ERROR: Expected ACK on data write"); $finish; end

        // Read back from slave 0x50
        axi_write(32'h1000_3008, 32'hA1); // 0x50 << 1 | R
        axi_write(32'h1000_3010, 32'h90); // STA | WR
        wait_i2c(st);
        if (st[7]) begin $display("ERROR: Expected ACK on slave address read"); $finish; end

        axi_write(32'h1000_3010, 32'h68); // RD | NACK | STO
        wait_i2c(st);
        axi_read(32'h1000_300C, rx);
        if (rx[7:0] !== 8'h5A) begin
            $display("ERROR: I2C readback mismatch: got 0x%02X exp 0x5A", rx[7:0]);
            $finish;
        end

        $display("tb_axi4lite_i2c: ALL TESTS PASSED");
        $finish;
    end
endmodule
