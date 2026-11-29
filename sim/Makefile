IVERILOG ?= iverilog -g2001 -Wall -I rtl/core
VVP      ?= vvp
BUILD    := sim/build

CORE_SRCS := rtl/core/rv32i_alu.v rtl/core/rv32i_regfile.v rtl/core/rv32i_decoder.v \
             rtl/core/rv32i_csr.v rtl/core/rv32i_hazard.v rtl/core/rv32i_core.v
BUS_SRCS  := rtl/bus/axi4lite_interconnect.v rtl/mem/axi4lite_bram.v rtl/mem/axi4lite_bootrom.v
PERIPH_SRCS := rtl/periph/axi4lite_uart.v rtl/periph/axi4lite_gpio.v \
               rtl/periph/axi4lite_timer.v rtl/periph/axi4lite_i2c.v

.PHONY: all alu uart timer_gpio i2c soc clean

all: alu uart timer_gpio i2c soc

$(BUILD):
	mkdir -p $(BUILD)

alu: $(BUILD)
	$(IVERILOG) -o $(BUILD)/tb_alu.vvp rtl/core/rv32i_alu.v sim/tb/tb_rv32i_alu.v
	$(VVP) $(BUILD)/tb_alu.vvp

uart: $(BUILD)
	$(IVERILOG) -o $(BUILD)/tb_uart.vvp rtl/periph/axi4lite_uart.v sim/tb/tb_axi4lite_uart.v
	$(VVP) $(BUILD)/tb_uart.vvp

timer_gpio: $(BUILD)
	$(IVERILOG) -o $(BUILD)/tb_tg.vvp rtl/periph/axi4lite_timer.v rtl/periph/axi4lite_gpio.v sim/tb/tb_axi4lite_timer_gpio.v
	$(VVP) $(BUILD)/tb_tg.vvp

i2c: $(BUILD)
	$(IVERILOG) -o $(BUILD)/tb_i2c.vvp rtl/periph/axi4lite_i2c.v sim/models/i2c_slave_model.v sim/tb/tb_axi4lite_i2c.v
	$(VVP) $(BUILD)/tb_i2c.vvp

soc: $(BUILD)
	$(IVERILOG) -o $(BUILD)/tb_soc.vvp $(CORE_SRCS) $(BUS_SRCS) $(PERIPH_SRCS) rtl/soc/rv32i_soc.v sim/models/i2c_slave_model.v sim/tb/tb_rv32i_soc.v
	$(VVP) $(BUILD)/tb_soc.vvp

clean:
	rm -rf $(BUILD)
