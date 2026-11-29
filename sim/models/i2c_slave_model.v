`timescale 1ns/1ps

// Behavioral Open-Drain I2C Slave (7-bit address 0x50, 1-byte register)
module i2c_slave_model #(
    parameter [6:0] SLAVE_ADDR = 7'h50
)(
    inout wire scl,
    inout wire sda
);
    reg sda_drive_low;
    assign sda = sda_drive_low ? 1'b0 : 1'bz;

    reg [7:0] mem_byte;
    reg [7:0] shift;
    reg [3:0] bit_cnt;
    reg       rw_mode;
    reg [1:0] state;
    localparam ST_IDLE = 2'd0, ST_ADDR = 2'd1, ST_WR = 2'd2, ST_RD = 2'd3;

    initial begin
        sda_drive_low = 1'b0;
        mem_byte      = 8'h00;
        state         = ST_IDLE;
        bit_cnt       = 0;
    end

    // Detect START and STOP
    always @(negedge sda) begin
        if (scl !== 1'b0) begin
            state         = ST_ADDR;
            bit_cnt       = 0;
            sda_drive_low = 1'b0;
        end
    end

    always @(posedge sda) begin
        if (scl !== 1'b0) begin
            state         = ST_IDLE;
            sda_drive_low = 1'b0;
        end
    end

    always @(posedge scl) begin
        case (state)
            ST_ADDR: begin
                if (bit_cnt < 8) begin
                    shift[7 - bit_cnt] = (sda !== 1'b0) ? 1'b1 : 1'b0;
                    bit_cnt = bit_cnt + 1;
                end
            end
            ST_WR: begin
                if (bit_cnt < 8) begin
                    shift[7 - bit_cnt] = (sda !== 1'b0) ? 1'b1 : 1'b0;
                    bit_cnt = bit_cnt + 1;
                end
            end
            ST_RD: begin
                if (bit_cnt == 8) begin
                    // Master ACK (0 = continue, 1 = NACK stop)
                    if (sda !== 1'b0) state = ST_IDLE;
                    bit_cnt = 0;
                end else begin
                    bit_cnt = bit_cnt + 1;
                end
            end
            default: ;
        endcase
    end

    always @(negedge scl) begin
        case (state)
            ST_ADDR: begin
                if (bit_cnt == 8) begin
                    if (shift[7:1] == SLAVE_ADDR) begin
                        sda_drive_low = 1'b1; // Drive ACK
                        rw_mode       = shift[0];
                        bit_cnt       = 9;
                    end else begin
                        sda_drive_low = 1'b0; // NACK
                        state         = ST_IDLE;
                    end
                end else if (bit_cnt == 9) begin
                    bit_cnt = 0;
                    if (rw_mode) begin
                        state         = ST_RD;
                        shift         = mem_byte;
                        sda_drive_low = ~shift[7];
                    end else begin
                        sda_drive_low = 1'b0;
                        state         = ST_WR;
                    end
                end
            end

            ST_WR: begin
                if (bit_cnt == 8) begin
                    mem_byte      = shift;
                    sda_drive_low = 1'b1; // Drive ACK
                    bit_cnt       = 9;
                end else if (bit_cnt == 9) begin
                    sda_drive_low = 1'b0;
                    bit_cnt       = 0;
                end
            end

            ST_RD: begin
                if (bit_cnt < 8) begin
                    sda_drive_low = ~shift[7 - bit_cnt];
                end else begin
                    sda_drive_low = 1'b0; // Release SDA for master ACK/NACK
                end
            end

            default: sda_drive_low = 1'b0;
        endcase
    end
endmodule
