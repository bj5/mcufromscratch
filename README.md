# RV32I MCU From Scratch (Arty A7-35T + AXI4-Lite + Rust Toolchain)

从零构建的 **RISC-V RV32I + Zicsr 5 级流水线 MCU SoC**，采用纯 **Verilog-2001** 编写，面向 **Digilent Arty A7-35T (`xc7a35ticsg324-1L`)** FPGA 开发板，内置 **AXI4-Lite 总线互联**、**UART / GPIO / 64-bit Timer / I2C Master 外设**、**64 KB BRAM + 4 KB BootROM UART Bootloader**，以及完整的 **Rust (`riscv32i-unknown-none-elf`) 裸机工程与 HAL 驱动**。

---

## 1. 系统架构与目录结构

```text
mcufromscratch/
├── rtl/
│   ├── core/       # RV32I + Zicsr 5级流水线处理器核 (IF/ID/EX/MEM/WB)
│   ├── bus/        # 1-to-6 AXI4-Lite 总线互联 (含未映射地址 DECERR 应答)
│   ├── mem/        # 64 KB 真双口 Main BRAM & 4 KB 只读 BootROM
│   ├── periph/     # AXI4-Lite UART / GPIO / 64-bit Timer / I2C Master
│   └── soc/        # rv32i_soc.v 与 Arty A7-35T 板级顶层 arty_a7_top.v
├── fpga/
│   ├── constraints/arty_a7_35t.xdc   # Arty A7-35T 完整引脚与时钟约束
│   └── scripts/                      # Vivado 一键综合/实现/烧录 Tcl 脚本
├── firmware/
│   ├── rust-app/     # Rust no_std 裸机工程 + HAL 驱动 + UART 交互终端
│   ├── bootloader/   # Rust no_std UART Bootloader (驻留 4 KB BootROM)
│   ├── prebuilt/     # 预编译 .mem 镜像 (hello_uart / isa_test / bootloader)
│   └── build_firmware.ps1
├── sim/
│   ├── tb/           # ALU / UART / Timer+GPIO / I2C / 全芯片 SoC Testbench
│   ├── models/       # 行为级开漏 I2C 从机模型
│   ├── run_sim.ps1   # PowerShell 一键仿真脚本 (支持 iverilog / Vivado xsim)
│   └── Makefile
└── tools/
    ├── rv32i_mini_asm.py  # 纯 Python RV32I+Zicsr 汇编器 & 测试固件生成器
    ├── bin2mem.py         # .bin 转 Verilog $readmemh (.mem) 工具
    ├── uart_flasher.py    # UART Bootloader 上位机烧录脚本
    └── verify_project.py  # 工程静态一致性检查工具
```

---

## 2. 处理器核心特性 (`rtl/core/`)

- **指令集**：完整 **RV32I**（37 条基础指令）+ **Zicsr**（`CSRRW/S/C`, `CSRRWI/SI/CI`）+ `MRET` / `ECALL` / `EBREAK` / `FENCE`。
- **5 级经典流水线**（`IF` → `ID` → `EX` → `MEM` → `WB`）：
  - **数据前递**：EX/MEM → EX、MEM/WB → EX、WB → ID 透明寄存器旁路。
  - **冒险检测**：Load-Use 冒险自动插气泡停顿 1 周期；AXI4-Lite 访存期间冻结全流水线与同步指令 BRAM 使能 (`imem_en = !stall_if`)。
  - **精确异常与中断**：支持机器模式 `mstatus`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mip`, `mcycle/h`, `minstret/h`；支持外部中断 (`MEI`) 与定时器中断 (`MTI`)。
- **双启动模式**（由板载开关 `SW3` 控制）：
  - `SW3 = 0`：复位 PC = `0x0000_0000`，直接运行 Main BRAM 中随比特流预加载的固件。
  - `SW3 = 1`：复位 PC = `0x0001_0000`，运行 BootROM 中的 UART Bootloader，免重新综合更新固件。

---

## 3. 统一地址映射与外设寄存器手册

系统主时钟：**50 MHz**（Arty A7 板载 100 MHz 经 `MMCME2_BASE` 分频）。

| 从机 | 地址范围 | 大小 | 模块 |
| :--- | :--- | :--- | :--- |
| Slave 0 | `0x0000_0000 - 0x0000_FFFF` | 64 KB | `axi4lite_bram` (Port A 取指 / Port B AXI4-Lite 读写) |
| Slave 1 | `0x0001_0000 - 0x0001_0FFF` | 4 KB | `axi4lite_bootrom` (只读 BootROM，写返回 `SLVERR`) |
| Slave 2 | `0x1000_0000 - 0x1000_0FFF` | 4 KB | `axi4lite_uart` (115200 8N1, 16B TX/RX FIFO) |
| Slave 3 | `0x1000_1000 - 0x1000_1FFF` | 4 KB | `axi4lite_gpio` (32-bit, 支持边沿中断与原子置位/清零) |
| Slave 4 | `0x1000_2000 - 0x1000_2FFF` | 4 KB | `axi4lite_timer` (64-bit `mtime`/`mtimecmp` + 16-bit 分频) |
| Slave 5 | `0x1000_3000 - 0x1000_3FFF` | 4 KB | `axi4lite_i2c` (开漏 I2C Master, 支持时钟延展) |
| 未映射 | 其余地址 | - | 返回 `DECERR (2'b11)`，读返回 `0xDEAD_BEEF` |

### 3.1 UART (`0x1000_0000`)

| 偏移 | 名称 | 权限 | 位域说明 |
| :--- | :--- | :--- | :--- |
| `0x00` | `DATA` | RW | `[7:0]` 写推入 TX FIFO，读弹出 RX FIFO |
| `0x04` | `STATUS` | RO/RW1C | `[0]` TX_FULL, `[1]` TX_EMPTY, `[2]` RX_FULL, `[3]` RX_EMPTY, `[4]` TX_BUSY, `[5]` RX_OVERRUN (RW1C) |
| `0x08` | `CTRL` | RW | `[0]` TX_EN, `[1]` RX_EN, `[2]` RX_IRQ_EN, `[3]` TX_IRQ_EN, `[4]` LOOPBACK |
| `0x0C` | `BAUD_DIV` | RW | `[15:0]` 分频系数 `SYS_CLK_HZ / BAUD` (默认 `434` = 115200 bps) |
| `0x10` | `FIFO_COUNT` | RO | `[4:0]` RX FIFO 字节数, `[12:8]` TX FIFO 字节数 |

### 3.2 GPIO (`0x1000_1000`)

Arty A7-35T 板级位映射：`[3:0]` = `led[3:0]`，`[15:4]` = `led0..led3` (RGB)，`[19:16]` = `sw[3:0]`，`[23:20]` = `btn[3:0]`，`[31:24]` = `Pmod JA[7:0]`。

| 偏移 | 名称 | 权限 | 说明 |
| :--- | :--- | :--- | :--- |
| `0x00` | `DATA_IN` | RO | 两级同步后的输入电平 |
| `0x04` | `DATA_OUT` | RW | 输出电平寄存器 |
| `0x08` | `DIR` | RW | 方向控制 (`1` 输出, `0` 输入) |
| `0x0C` | `OUT_SET` | WO | 写 1 置位 `DATA_OUT` 对应位 |
| `0x10` | `OUT_CLR` | WO | 写 1 清零 `DATA_OUT` 对应位 |
| `0x14` | `IRQ_EN` | RW | 上升沿中断使能掩码 |
| `0x18` | `IRQ_STATUS` | RW1C | 上升沿中断标志（写 1 清除） |

### 3.3 Timer (`0x1000_2000`)

| 偏移 | 名称 | 权限 | 说明 |
| :--- | :--- | :--- | :--- |
| `0x00` / `0x04` | `MTIME_LO` / `HI` | RW | 64-bit 递增计数器 |
| `0x08` / `0x0C` | `MTIMECMP_LO` / `HI` | RW | 64-bit 比较阈值 (`mtime >= mtimecmp` 触发 `MTI`) |
| `0x10` | `PRESCALER` | RW | `[15:0]` 每 `N+1` 个系统时钟计 1 次（设为 `49` 即 1 us/tick） |
| `0x14` | `CTRL` | RW | `[0]` EN, `[1]` IRQ_EN |

### 3.4 I2C Master (`0x1000_3000`)

Arty A7 引脚：`ck_scl` = `L18`，`ck_sda` = `M18`（已启用 `IOBUF` 开漏与内部上拉，外接器件建议配 2.2k~4.7kΩ 外部上拉电阻）。

| 偏移 | 名称 | 权限 | 说明 |
| :--- | :--- | :--- | :--- |
| `0x00` | `PRESCALE` | RW | `[15:0]` 四分相分频：`SCL = CLK / (4 * (PRESCALE + 1))`（默认 `124` = 100 kHz） |
| `0x04` | `CTRL` | RW | `[0]` CORE_EN, `[1]` IRQ_EN |
| `0x08` | `TX_DATA` | RW | `[7:0]` 待发送字节 |
| `0x0C` | `RX_DATA` | RO | `[7:0]` 最近接收字节 |
| `0x10` | `CMD` | RW | `[7]` STA, `[6]` STO, `[5]` RD, `[4]` WR, `[3]` ACK (`0`=ACK, `1`=NACK), `[0]` IACK |
| `0x14` | `STATUS` | RO | `[7]` RX_ACK, `[6]` BUSY, `[5]` ARB_LOST, `[1]` TIP, `[0]` IRQ_FLAG |

---

## 4. 使用指南

### 4.1 运行 RTL 仿真（自动探测 Icarus Verilog 或 Vivado xsim）

```powershell
# 运行全部单元测试 + 全芯片 SoC 仿真（自动探测 PATH / AMDDesignTools / Xilinx 中的仿真器）
.\sim\run_sim.ps1

# 运行编译后的 Rust 裸机固件端到端 UART 交互仿真
.\sim\run_sim.ps1 -Test rust
```

### 4.2 安装 Rust 裸机工具链并编译固件

```powershell
# 1. 安装 Rust 目标与二进制转换工具
rustup target add riscv32i-unknown-none-elf
rustup component add llvm-tools-preview

# 2. 编译 Rust 裸机应用并生成 firmware/prebuilt/rust_app.mem（脚本会自动定位 ~/.rustup 工具链中的 rust-objcopy.exe）
.\firmware\build_firmware.ps1 -Target app

# （可选）重新编译 Rust Bootloader 并生成 firmware/prebuilt/bootloader.mem
.\firmware\build_firmware.ps1 -Target bootloader
```

### 4.3 Vivado 综合、生成比特流与烧录 Arty A7-35T

```powershell
# 使用预置演示固件或刚编译的 Rust 固件进行综合与布局布线
vivado -mode batch -source fpga/scripts/build_arty_a7.tcl -tclargs firmware/prebuilt/rust_app.mem firmware/prebuilt/bootloader.mem

# JTAG 烧录到 Arty A7-35T
vivado -mode batch -source fpga/scripts/program_arty_a7.tcl
```

### 4.4 使用 UART Bootloader 免综合更新固件

1. 将板载拨码开关 **`SW3` 拨至 ON（高电平）**，按下 **`RESET` (`C2`)** 按钮，此时 `LD7` 亮起，串口输出 `BOOT`。
2. 运行上位机脚本上传 Rust 编译得到的 `.bin`（需安装 `pip install pyserial`）：
   ```powershell
   python tools/uart_flasher.py COM4 firmware/rust-app/target/riscv32i-unknown-none-elf/release/rv32i-mcu-app.bin --terminal
   ```
3. Bootloader 校验通过后回复 `'K'` 并自动跳转到 `0x0000_0000` 运行，即可在串口终端看到 Rust 应用输出：
   - 500 ms Timer 中断驱动 RGB LED0 绿色心跳闪烁
   - 支持交互命令：`help`、`info`、`led <0..15>`、`rgb <r><g><b>`、`io`、`i2c`

---

## 5. 实测验证结果 (Vivado 2026.2 + Rust 1.96.0)

### 5.1 仿真验证 (`xsim`, Vivado Simulator v2026.2)

| Testbench | 验证范围 | 结果 |
| :--- | :--- | :--- |
| `tb_rv32i_alu` | 全 11 种 ALU 运算与有符号/无符号边界 | `ALL TESTS PASSED` |
| `tb_axi4lite_uart` | AXI4-Lite 乱序写握手、环回、FIFO 与 RX 中断 | `ALL TESTS PASSED` |
| `tb_axi4lite_timer_gpio` | 64-bit Timer 分频/比较中断、GPIO 原子置清/边沿中断 | `ALL TESTS PASSED` |
| `tb_axi4lite_i2c` | I2C Master 与行为级开漏从机 (`0x50`) 读写与 ACK/NACK | `ALL TESTS PASSED` |
| `tb_rv32i_soc` | Phase 1: ISA/冒险/CSR/Trap/Timer中断/GPIO/I2C 自检<br>Phase 2: Rust Bootloader (`bootloader.mem`) 串口下载与跳转 | `ALL TESTS PASSED` |
| `tb_rv32i_rust_app` | Rust 裸机固件 (`rust_app.mem`) 端到端启动、UART 命令交互 (`led 10`, `info`) | `ALL TESTS PASSED` |

### 5.2 Rust 裸机固件编译产物 (`riscv32i-unknown-none-elf`, release)

| 工程 | ELF/BIN 大小 | 目标存储器占用 | 输出镜像 |
| :--- | :--- | :--- | :--- |
| `rv32i-mcu-app` | `14,296` 字节 | `3,574 / 16,384` words (64 KB BRAM) | `firmware/prebuilt/rust_app.mem` |
| `rv32i-bootloader` | `576` 字节 | `144 / 1,024` words (4 KB BootROM) | `firmware/prebuilt/bootloader.mem` |

### 5.3 Arty A7-35T (`xc7a35ticsg324-1L`) Vivado 2026.2 实现结果

- **输出比特流**：`fpga/build/arty_a7_rv32i_mcu.bit`（`1,026,850` 字节，DRC 0 Errors）
- **资源利用率**（来自 `fpga/build/utilization_impl.rpt`）：
  - Slice LUTs：`3,575 / 20,800`（`17.19%`）
  - Slice Registers：`2,934 / 41,600`（`7.05%`）
  - Block RAM Tile：`33 / 50`（`66.00%`，33 个 `RAMB36E1`，0 LUTRAM）
  - DSP：`0 / 90`（`0.00%`）
  - MMCME2_ADV：`1 / 5`（100 MHz → 50 MHz）
- **时序总结**（来自 `fpga/build/timing_summary.rpt`，50 MHz 系统时钟周期 20.000 ns）：
  - `WNS = +2.681 ns`（`TNS = 0.000 ns`，0 failing endpoints）
  - `WHS = +0.069 ns`（`THS = 0.000 ns`，0 failing endpoints）
  - `WPWS = +3.000 ns`（`TPWS = 0.000 ns`）

### 5.4 Digilent Arty A7-35T 实板验证结果

- **JTAG 烧录**：通过 `program_arty_a7.tcl` 成功烧录目标器件 `xc7a35t_0`（`Digilent/210319789606A`）。
- **BootROM UART Bootloader 实板下载**：在 `SW3 = ON` 模式下经 USB-UART（`COM6`，115200 8N1）上电输出 `BOOT`，成功接收 `14,296` 字节 `rv32i-mcu-app.bin`（累加校验和 `0x000F55B3`）、回复 `'K'` 并自动跳转至 `0x0000_0000` 执行。
- **Rust 裸机固件实板串口输出片段**：
  ```text
  ==================================================
    RV32I + Zicsr AXI4-Lite MCU on Digilent Arty A7
    SysClk: 50 MHz | UART: 115200 8N1 | Rust no_std
  ==================================================
  Available commands:
    help        - Show this help
    info        - Show cycle/instret/timer stats
    led <0..15> - Set monochrome LEDs LD4..LD7
    rgb <r><g><b> - Set RGB LED1 (e.g. rgb 101)
    io          - Read switches & buttons
    i2c         - Scan I2C bus (0x08..0x77)

  riscv> io
  SW=0xF (bin 1111), BTN=0x0 (bin 0000)
  riscv> led 10
  LEDs set to 0xA
  riscv> info
  uptime=1264343 us | ticks=2 | mcycle=459330679 | minstret=153149939
  riscv> i2c
  Scanning I2C bus (100 kHz)...
    No I2C devices responded.
  riscv>
  ```

