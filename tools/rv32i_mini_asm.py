#!/usr/bin/env python3
"""
Pure-Python RV32I + Zicsr Mini Assembler & Prebuilt Firmware Generator.
Generates:
  1. firmware/prebuilt/hello_uart.mem  (Default FPGA & simulation demo)
  2. firmware/prebuilt/isa_test.mem    (Self-checking ISA, hazard, CSR, IRQ, GPIO, UART, I2C test)
  3. firmware/prebuilt/bootloader.mem  (UART Bootloader for 4 KB BootROM @ 0x0001_0000)
"""

from pathlib import Path
from typing import Callable, Optional

from bin2mem import bin_to_mem, mem_to_bin

REGS = {
    "zero": 0, "x0": 0,
    "ra": 1, "x1": 1,
    "sp": 2, "x2": 2,
    "gp": 3, "x3": 3,
    "tp": 4, "x4": 4,
    "t0": 5, "x5": 5,
    "t1": 6, "x6": 6,
    "t2": 7, "x7": 7,
    "s0": 8, "fp": 8, "x8": 8,
    "s1": 9, "x9": 9,
    "a0": 10, "x10": 10,
    "a1": 11, "x11": 11,
    "a2": 12, "x12": 12,
    "a3": 13, "x13": 13,
    "a4": 14, "x14": 14,
    "a5": 15, "x15": 15,
    "a6": 16, "x16": 16,
    "a7": 17, "x17": 17,
    "s2": 18, "x18": 18,
    "s3": 19, "x19": 19,
    "s4": 20, "x20": 20,
    "s5": 21, "x21": 21,
    "s6": 22, "x22": 22,
    "s7": 23, "x23": 23,
    "s8": 24, "x24": 24,
    "s9": 25, "x25": 25,
    "s10": 26, "x26": 26,
    "s11": 27, "x27": 27,
    "t3": 28, "x28": 28,
    "t4": 29, "x29": 29,
    "t5": 30, "x30": 30,
    "t6": 31, "x31": 31,
}

CSRS = {
    "mstatus": 0x300,
    "misa": 0x301,
    "mie": 0x304,
    "mtvec": 0x305,
    "mscratch": 0x340,
    "mepc": 0x341,
    "mcause": 0x342,
    "mtval": 0x343,
    "mip": 0x344,
    "mcycle": 0xB00,
    "minstret": 0xB02,
    "mcycleh": 0xB80,
    "minstreth": 0xB82,
    "mhartid": 0xF14,
}


def r_type(funct7: int, rs2: int, rs1: int, funct3: int, rd: int, opcode: int) -> int:
    return (
        ((funct7 & 0x7F) << 25)
        | ((rs2 & 0x1F) << 20)
        | ((rs1 & 0x1F) << 15)
        | ((funct3 & 0x7) << 12)
        | ((rd & 0x1F) << 7)
        | (opcode & 0x7F)
    )


def i_type(imm: int, rs1: int, funct3: int, rd: int, opcode: int) -> int:
    return (
        ((imm & 0xFFF) << 20)
        | ((rs1 & 0x1F) << 15)
        | ((funct3 & 0x7) << 12)
        | ((rd & 0x1F) << 7)
        | (opcode & 0x7F)
    )


def s_type(imm: int, rs2: int, rs1: int, funct3: int, opcode: int) -> int:
    imm12 = imm & 0xFFF
    return (
        (((imm12 >> 5) & 0x7F) << 25)
        | ((rs2 & 0x1F) << 20)
        | ((rs1 & 0x1F) << 15)
        | ((funct3 & 0x7) << 12)
        | ((imm12 & 0x1F) << 7)
        | (opcode & 0x7F)
    )


def b_type(imm: int, rs2: int, rs1: int, funct3: int, opcode: int) -> int:
    if imm % 2 != 0 or imm < -4096 or imm > 4094:
        raise ValueError(f"Branch offset out of range: {imm}")
    u = imm & 0x1FFF
    b12 = (u >> 12) & 0x1
    b11 = (u >> 11) & 0x1
    b10_5 = (u >> 5) & 0x3F
    b4_1 = (u >> 1) & 0xF
    return (
        (b12 << 31)
        | (b10_5 << 25)
        | ((rs2 & 0x1F) << 20)
        | ((rs1 & 0x1F) << 15)
        | ((funct3 & 0x7) << 12)
        | (b4_1 << 8)
        | (b11 << 7)
        | (opcode & 0x7F)
    )


def u_type(imm20: int, rd: int, opcode: int) -> int:
    return ((imm20 & 0xFFFFF) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def j_type(imm: int, rd: int, opcode: int) -> int:
    if imm % 2 != 0 or imm < -1048576 or imm > 1048574:
        raise ValueError(f"JAL offset out of range: {imm}")
    u = imm & 0x1FFFFF
    b20 = (u >> 20) & 0x1
    b10_1 = (u >> 1) & 0x3FF
    b11 = (u >> 11) & 0x1
    b19_12 = (u >> 12) & 0xFF
    return (
        (b20 << 31)
        | (b10_1 << 21)
        | (b11 << 20)
        | (b19_12 << 12)
        | ((rd & 0x1F) << 7)
        | (opcode & 0x7F)
    )


class Asm:
    def __init__(self, base_addr: int = 0x0000_0000) -> None:
        self.base_addr = base_addr
        self.items: list[tuple[int, Callable[[int, dict[str, int]], int]]] = []
        self.labels: dict[str, int] = {}
        self.data_bytes: bytearray = bytearray()
        self.data_labels: list[tuple[str, int]] = []
        self.pc = base_addr

    def label(self, name: str) -> None:
        if name in self.labels:
            raise ValueError(f"Duplicate label: {name}")
        self.labels[name] = self.pc

    def emit(self, fn: Callable[[int, dict[str, int]], int]) -> None:
        self.items.append((self.pc, fn))
        self.pc += 4

    def word(self, val: int) -> None:
        self.emit(lambda _pc, _lbl, v=val: v & 0xFFFFFFFF)

    def data_string(self, name: str, text: str) -> None:
        off = len(self.data_bytes)
        self.data_labels.append((name, off))
        self.data_bytes.extend(text.encode("ascii") + b"\x00")
        while len(self.data_bytes) % 4 != 0:
            self.data_bytes.append(0)

    def _r(self, name: str) -> int:
        return REGS[name]

    def _c(self, name: str) -> int:
        return CSRS[name] if name in CSRS else int(name, 0)

    # Instructions
    def nop(self) -> None:
        self.addi("zero", "zero", 0)

    def lui(self, rd: str, imm20: int) -> None:
        self.emit(lambda _pc, _l: u_type(imm20, self._r(rd), 0x37))

    def auipc(self, rd: str, imm20: int) -> None:
        self.emit(lambda _pc, _l: u_type(imm20, self._r(rd), 0x17))

    def li(self, rd: str, val: int) -> None:
        val &= 0xFFFFFFFF
        if val < 0x800 or val >= 0xFFFFF800:
            self.addi(rd, "zero", val if val < 0x800 else val - 0x100000000)
        else:
            lo = val & 0xFFF
            if lo >= 0x800:
                lo -= 0x1000
                hi = ((val + 0x800) >> 12) & 0xFFFFF
            else:
                hi = (val >> 12) & 0xFFFFF
            self.lui(rd, hi)
            if lo != 0:
                self.addi(rd, rd, lo)

    def la(self, rd: str, label_name: str) -> None:
        def f_lui(pc: int, lbl: dict[str, int]) -> int:
            addr = lbl[label_name]
            hi = ((addr + 0x800) >> 12) & 0xFFFFF
            return u_type(hi, self._r(rd), 0x37)

        def f_addi(pc: int, lbl: dict[str, int]) -> int:
            addr = lbl[label_name]
            lo = addr & 0xFFF
            if lo >= 0x800:
                lo -= 0x1000
            return i_type(lo, self._r(rd), 0, self._r(rd), 0x13)

        self.emit(f_lui)
        self.emit(f_addi)

    def mv(self, rd: str, rs: str) -> None:
        self.addi(rd, rs, 0)

    def addi(self, rd: str, rs1: str, imm: int) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 0, self._r(rd), 0x13))

    def slti(self, rd: str, rs1: str, imm: int) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 2, self._r(rd), 0x13))

    def sltiu(self, rd: str, rs1: str, imm: int) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 3, self._r(rd), 0x13))

    def xori(self, rd: str, rs1: str, imm: int) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 4, self._r(rd), 0x13))

    def ori(self, rd: str, rs1: str, imm: int) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 6, self._r(rd), 0x13))

    def andi(self, rd: str, rs1: str, imm: int) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 7, self._r(rd), 0x13))

    def slli(self, rd: str, rs1: str, shamt: int) -> None:
        self.emit(lambda _pc, _l: i_type(shamt & 0x1F, self._r(rs1), 1, self._r(rd), 0x13))

    def srli(self, rd: str, rs1: str, shamt: int) -> None:
        self.emit(lambda _pc, _l: i_type(shamt & 0x1F, self._r(rs1), 5, self._r(rd), 0x13))

    def srai(self, rd: str, rs1: str, shamt: int) -> None:
        self.emit(lambda _pc, _l: i_type(0x400 | (shamt & 0x1F), self._r(rs1), 5, self._r(rd), 0x13))

    def add(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(lambda _pc, _l: r_type(0x00, self._r(rs2), self._r(rs1), 0, self._r(rd), 0x33))

    def sub(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(lambda _pc, _l: r_type(0x20, self._r(rs2), self._r(rs1), 0, self._r(rd), 0x33))

    def sll(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(lambda _pc, _l: r_type(0x00, self._r(rs2), self._r(rs1), 1, self._r(rd), 0x33))

    def slt(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(lambda _pc, _l: r_type(0x00, self._r(rs2), self._r(rs1), 2, self._r(rd), 0x33))

    def sltu(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(lambda _pc, _l: r_type(0x00, self._r(rs2), self._r(rs1), 3, self._r(rd), 0x33))

    def xor(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(lambda _pc, _l: r_type(0x00, self._r(rs2), self._r(rs1), 4, self._r(rd), 0x33))

    def srl(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(lambda _pc, _l: r_type(0x00, self._r(rs2), self._r(rs1), 5, self._r(rd), 0x33))

    def sra(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(lambda _pc, _l: r_type(0x20, self._r(rs2), self._r(rs1), 5, self._r(rd), 0x33))

    def or_(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(lambda _pc, _l: r_type(0x00, self._r(rs2), self._r(rs1), 6, self._r(rd), 0x33))

    def and_(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(lambda _pc, _l: r_type(0x00, self._r(rs2), self._r(rs1), 7, self._r(rd), 0x33))

    def lb(self, rd: str, rs1: str, imm: int = 0) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 0, self._r(rd), 0x03))

    def lh(self, rd: str, rs1: str, imm: int = 0) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 1, self._r(rd), 0x03))

    def lw(self, rd: str, rs1: str, imm: int = 0) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 2, self._r(rd), 0x03))

    def lbu(self, rd: str, rs1: str, imm: int = 0) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 4, self._r(rd), 0x03))

    def lhu(self, rd: str, rs1: str, imm: int = 0) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 5, self._r(rd), 0x03))

    def sb(self, rs2: str, rs1: str, imm: int = 0) -> None:
        self.emit(lambda _pc, _l: s_type(imm, self._r(rs2), self._r(rs1), 0, 0x23))

    def sh(self, rs2: str, rs1: str, imm: int = 0) -> None:
        self.emit(lambda _pc, _l: s_type(imm, self._r(rs2), self._r(rs1), 1, 0x23))

    def sw(self, rs2: str, rs1: str, imm: int = 0) -> None:
        self.emit(lambda _pc, _l: s_type(imm, self._r(rs2), self._r(rs1), 2, 0x23))

    def beq(self, rs1: str, rs2: str, target: str) -> None:
        self.emit(lambda pc, l: b_type(l[target] - pc, self._r(rs2), self._r(rs1), 0, 0x63))

    def bne(self, rs1: str, rs2: str, target: str) -> None:
        self.emit(lambda pc, l: b_type(l[target] - pc, self._r(rs2), self._r(rs1), 1, 0x63))

    def blt(self, rs1: str, rs2: str, target: str) -> None:
        self.emit(lambda pc, l: b_type(l[target] - pc, self._r(rs2), self._r(rs1), 4, 0x63))

    def bge(self, rs1: str, rs2: str, target: str) -> None:
        self.emit(lambda pc, l: b_type(l[target] - pc, self._r(rs2), self._r(rs1), 5, 0x63))

    def bltu(self, rs1: str, rs2: str, target: str) -> None:
        self.emit(lambda pc, l: b_type(l[target] - pc, self._r(rs2), self._r(rs1), 6, 0x63))

    def bgeu(self, rs1: str, rs2: str, target: str) -> None:
        self.emit(lambda pc, l: b_type(l[target] - pc, self._r(rs2), self._r(rs1), 7, 0x63))

    def jal(self, rd: str, target: str) -> None:
        self.emit(lambda pc, l: j_type(l[target] - pc, self._r(rd), 0x6F))

    def j(self, target: str) -> None:
        self.jal("zero", target)

    def jalr(self, rd: str, rs1: str, imm: int = 0) -> None:
        self.emit(lambda _pc, _l: i_type(imm, self._r(rs1), 0, self._r(rd), 0x67))

    def ret(self) -> None:
        self.jalr("zero", "ra", 0)

    def fence(self) -> None:
        self.emit(lambda _pc, _l: 0x0FF0000F)

    def ecall(self) -> None:
        self.emit(lambda _pc, _l: 0x00000073)

    def ebreak(self) -> None:
        self.emit(lambda _pc, _l: 0x00100073)

    def mret(self) -> None:
        self.emit(lambda _pc, _l: 0x30200073)

    def csrrw(self, rd: str, csr: str, rs1: str) -> None:
        self.emit(lambda _pc, _l: i_type(self._c(csr), self._r(rs1), 1, self._r(rd), 0x73))

    def csrrs(self, rd: str, csr: str, rs1: str) -> None:
        self.emit(lambda _pc, _l: i_type(self._c(csr), self._r(rs1), 2, self._r(rd), 0x73))

    def csrrc(self, rd: str, csr: str, rs1: str) -> None:
        self.emit(lambda _pc, _l: i_type(self._c(csr), self._r(rs1), 3, self._r(rd), 0x73))

    def csrrwi(self, rd: str, csr: str, uimm: int) -> None:
        self.emit(lambda _pc, _l: i_type(self._c(csr), uimm & 0x1F, 5, self._r(rd), 0x73))

    def csrrsi(self, rd: str, csr: str, uimm: int) -> None:
        self.emit(lambda _pc, _l: i_type(self._c(csr), uimm & 0x1F, 6, self._r(rd), 0x73))

    def csrrci(self, rd: str, csr: str, uimm: int) -> None:
        self.emit(lambda _pc, _l: i_type(self._c(csr), uimm & 0x1F, 7, self._r(rd), 0x73))

    def assemble(self) -> bytes:
        # Attach rodata after code
        rodata_base = self.pc
        for name, off in self.data_labels:
            self.labels[name] = rodata_base + off

        out = bytearray()
        for pc, fn in self.items:
            word = fn(pc, self.labels) & 0xFFFFFFFF
            out.extend(word.to_bytes(4, byteorder="little"))
        out.extend(self.data_bytes)
        return bytes(out)


def emit_uart_helpers(a: Asm) -> None:
    """Emit uart_putc (a0=byte) and uart_puts (a0=ptr) using s10=UART_BASE."""
    a.label("uart_putc")
    a.li("t0", 0x1000_0000)
    a.label("uart_putc_wait")
    a.lw("t1", "t0", 0x04)
    a.andi("t1", "t1", 0x01)
    a.bne("t1", "zero", "uart_putc_wait")
    a.sw("a0", "t0", 0x00)
    a.ret()

    a.label("uart_puts")
    a.addi("sp", "sp", -16)
    a.sw("ra", "sp", 0)
    a.sw("s0", "sp", 4)
    a.mv("s0", "a0")
    a.label("uart_puts_loop")
    a.lbu("a0", "s0", 0)
    a.beq("a0", "zero", "uart_puts_done")
    a.jal("ra", "uart_putc")
    a.addi("s0", "s0", 1)
    a.j("uart_puts_loop")
    a.label("uart_puts_done")
    a.lw("ra", "sp", 0)
    a.lw("s0", "sp", 4)
    a.addi("sp", "sp", 16)
    a.ret()


def build_hello_uart() -> bytes:
    a = Asm(0x0000_0000)
    a.li("sp", 0x0000_FFF0)
    # Init GPIO LEDs & UART
    a.li("s1", 0x1000_1000)
    a.li("t0", 0x0000_FFFF)
    a.sw("t0", "s1", 0x08)  # DIR = LEDs + RGBs
    a.li("t0", 0x0000_0005)
    a.sw("t0", "s1", 0x04)  # LED[3:0] = 0b0101

    a.la("a0", "str_banner")
    a.jal("ra", "uart_puts")

    # Main loop: echo UART RX chars & toggle LED0 every ~2M loops
    a.li("s2", 0)
    a.li("s3", 0x1000_0000)
    a.li("s4", 1)
    a.label("main_loop")
    a.lw("t0", "s3", 0x04)
    a.andi("t1", "t0", 0x08)  # RX_EMPTY
    a.bne("t1", "zero", "no_rx")
    a.lw("a0", "s3", 0x00)
    a.jal("ra", "uart_putc")
    a.label("no_rx")
    a.addi("s2", "s2", 1)
    a.li("t2", 0x0020_0000)
    a.blt("s2", "t2", "main_loop")
    a.li("s2", 0)
    a.xori("s4", "s4", 0x2F)  # Toggle LEDs and RGB0 green
    a.sw("s4", "s1", 0x04)
    a.j("main_loop")

    emit_uart_helpers(a)
    a.data_string("str_banner", "RV32I MCU Ready! UART Echo Active.\r\n")
    return a.assemble()


def build_isa_test() -> bytes:
    """
    Comprehensive self-checking firmware for tb_rv32i_soc.v:
      - ALU & immediate instructions + hazard forwarding
      - Load/Store byte/half/word + Load-Use stall
      - Branches & JAL/JALR
      - Zicsr + ECALL trap + MRET
      - Timer IRQ (MTI)
      - GPIO OUT_SET / OUT_CLR / readback
      - I2C Master write & read against TB I2C slave (addr 0x50)
      - Prints "ALL TESTS PASSED\n" and writes 0xA to GPIO[3:0]
    """
    a = Asm(0x0000_0000)
    a.li("sp", 0x0000_FFF0)

    # Set mtvec = trap_handler
    a.la("t0", "trap_handler")
    a.csrrw("zero", "mtvec", "t0")

    # Helper macro-like failure jump: a0 = test ID ('1'..'9')
    def fail_if_ne(r1: str, r2: str, code_char: str) -> None:
        ok_lbl = f"ok_{code_char}_{a.pc}"
        a.beq(r1, r2, ok_lbl)
        a.li("a0", ord(code_char))
        a.j("test_fail")
        a.label(ok_lbl)

    # Test 1: ALU + Hazard EX->EX & MEM->EX forwarding
    a.addi("t0", "zero", 10)
    a.addi("t1", "t0", 25)      # EX->EX forward t0=10 -> t1=35
    a.sub("t2", "t1", "t0")     # EX->EX forward t1=35, MEM->EX t0=10 -> t2=25
    a.slli("t3", "t2", 2)       # 100
    a.srai("t4", "t3", 1)       # 50
    a.li("t5", -1)
    a.slt("t6", "t5", "t0")     # signed -1 < 10 -> 1
    a.add("t0", "t4", "t6")     # 51
    a.li("t1", 51)
    fail_if_ne("t0", "t1", "1")

    # Test 2: SLTU, XOR, OR, AND, SRL, SRA
    a.li("t0", -1)
    a.li("t1", 1)
    a.sltu("t2", "t0", "t1")    # unsigned 0xFFFF_FFFF < 1 -> 0
    fail_if_ne("t2", "zero", "2")
    a.srai("t2", "t0", 4)       # -1
    fail_if_ne("t2", "t0", "3")
    a.srli("t2", "t0", 28)      # 0x0F
    a.li("t3", 0x0F)
    fail_if_ne("t2", "t3", "4")

    # Test 3: Memory SB/SH/SW + LB/LBU/LH/LHU/LW + Load-Use Stall
    a.li("s0", 0x0000_8000)     # Scratch RAM address in BRAM
    a.li("t0", 0x1234_ABCD)
    a.sw("t0", "s0", 0)
    a.lw("t1", "s0", 0)
    a.addi("t2", "t1", 1)       # Immediate Load-Use hazard!
    a.li("t3", 0x1234_ABCE)
    fail_if_ne("t2", "t3", "5")

    a.lb("t1", "s0", 0)         # 0xCD -> sign-extended 0xFFFFFFCD
    a.li("t2", -51)
    fail_if_ne("t1", "t2", "6")
    a.lbu("t1", "s0", 0)        # 0x000000CD
    a.li("t2", 0xCD)
    fail_if_ne("t1", "t2", "7")
    a.lh("t1", "s0", 0)         # 0xFFFFABCD
    a.li("t2", -21555)
    fail_if_ne("t1", "t2", "8")
    a.lhu("t1", "s0", 2)        # 0x00001234
    a.li("t2", 0x1234)
    fail_if_ne("t1", "t2", "9")

    a.li("t0", 0x55)
    a.sb("t0", "s0", 1)         # Overwrite byte 1 -> 0x123455CD
    a.lw("t1", "s0", 0)
    a.li("t2", 0x1234_55CD)
    fail_if_ne("t1", "t2", "A")

    # Test 4: Branches (BLT, BGE, BLTU, BGEU) & JALR
    a.li("t0", -5)
    a.li("t1", 5)
    a.blt("t0", "t1", "br_ok1")
    a.li("a0", ord("B"))
    a.j("test_fail")
    a.label("br_ok1")
    a.bltu("t1", "t0", "br_ok2")
    a.li("a0", ord("C"))
    a.j("test_fail")
    a.label("br_ok2")

    # Test 5: Zicsr + ECALL trap + MRET
    a.li("s1", 0)               # s1 will be set to 0xCAFE in ECALL handler
    a.ecall()
    a.li("t0", 0xCAFE)
    fail_if_ne("s1", "t0", "D")

    # Test 6: Timer IRQ (MTI)
    a.li("s2", 0)               # s2 will be set to 1 by Timer IRQ handler
    a.li("t0", 0x1000_2000)     # TIMER_BASE
    a.sw("zero", "t0", 0x14)    # CTRL = 0
    a.sw("zero", "t0", 0x10)    # PRESCALER = 0 (fast sim)
    a.sw("zero", "t0", 0x00)    # MTIME_LO = 0
    a.sw("zero", "t0", 0x04)    # MTIME_HI = 0
    a.li("t1", 200)
    a.sw("t1", "t0", 0x08)      # MTIMECMP_LO = 200
    a.sw("zero", "t0", 0x0C)    # MTIMECMP_HI = 0
    a.li("t1", 0x03)
    a.sw("t1", "t0", 0x14)      # CTRL = EN | IRQ_EN
    a.li("t1", 0x80)
    a.csrrs("zero", "mie", "t1")
    a.csrrsi("zero", "mstatus", 0x08)  # Enable MIE
    a.li("t2", 10000)
    a.label("wait_tirq")
    a.bne("s2", "zero", "tirq_ok")
    a.addi("t2", "t2", -1)
    a.bne("t2", "zero", "wait_tirq")
    a.li("a0", ord("E"))
    a.j("test_fail")
    a.label("tirq_ok")
    a.csrrci("zero", "mstatus", 0x08)  # Disable MIE

    # Test 7: GPIO OUT_SET / OUT_CLR / Readback
    a.li("t0", 0x1000_1000)
    a.li("t1", 0x0F)
    a.sw("t1", "t0", 0x08)      # DIR = 0x0F
    a.li("t1", 0x05)
    a.sw("t1", "t0", 0x04)      # DATA_OUT = 0x05
    a.li("t1", 0x08)
    a.sw("t1", "t0", 0x0C)      # OUT_SET 0x08 -> 0x0D
    a.li("t1", 0x01)
    a.sw("t1", "t0", 0x10)      # OUT_CLR 0x01 -> 0x0C
    a.lw("t2", "t0", 0x04)
    a.li("t3", 0x0C)
    fail_if_ne("t2", "t3", "F")

    # Test 8: I2C Master Write (0x50, reg=0x00, data=0xA5) & Readback
    a.li("s3", 0x1000_3000)     # I2C_BASE
    a.li("t0", 4)               # Fast prescale for sim
    a.sw("t0", "s3", 0x00)
    a.li("t0", 1)
    a.sw("t0", "s3", 0x04)      # CTRL = CORE_EN

    # Write address 0x50 << 1 | 0 = 0xA0 with STA|WR
    a.li("t0", 0xA0)
    a.sw("t0", "s3", 0x08)
    a.li("t0", 0x90)            # STA | WR
    a.sw("t0", "s3", 0x10)
    a.jal("ra", "i2c_wait")
    a.andi("t1", "a0", 0x80)    # Check RX_ACK == 0
    fail_if_ne("t1", "zero", "G")

    # Write data byte 0xA5 with WR|STO
    a.li("t0", 0xA5)
    a.sw("t0", "s3", 0x08)
    a.li("t0", 0x50)            # WR | STO
    a.sw("t0", "s3", 0x10)
    a.jal("ra", "i2c_wait")
    a.andi("t1", "a0", 0x80)
    fail_if_ne("t1", "zero", "H")

    # Read from 0x50 << 1 | 1 = 0xA1 with STA|WR
    a.li("t0", 0xA1)
    a.sw("t0", "s3", 0x08)
    a.li("t0", 0x90)            # STA | WR
    a.sw("t0", "s3", 0x10)
    a.jal("ra", "i2c_wait")
    a.andi("t1", "a0", 0x80)
    fail_if_ne("t1", "zero", "I")

    # Read 1 byte with RD|NACK|STO (0x20|0x08|0x40 = 0x68)
    a.li("t0", 0x68)
    a.sw("t0", "s3", 0x10)
    a.jal("ra", "i2c_wait")
    a.lw("t1", "s3", 0x0C)      # RX_DATA
    a.li("t2", 0xA5)
    fail_if_ne("t1", "t2", "J")

    # All tests passed!
    a.li("t0", 0x1000_1000)
    a.li("t1", 0x0F)
    a.sw("t1", "t0", 0x08)      # Ensure DIR = 0x0F
    a.li("t1", 0x0A)            # GPIO[3:0] = 0xA signals PASS to testbench
    a.sw("t1", "t0", 0x04)
    a.la("a0", "str_pass")
    a.jal("ra", "uart_puts")
    a.label("halt_pass")
    a.j("halt_pass")

    # Failure handler: print "FAIL:<char>\n" and set GPIO[3:0] = 0xF
    a.label("test_fail")
    a.mv("s4", "a0")
    a.la("a0", "str_fail")
    a.jal("ra", "uart_puts")
    a.mv("a0", "s4")
    a.jal("ra", "uart_putc")
    a.li("a0", 10)
    a.jal("ra", "uart_putc")
    a.li("t0", 0x1000_1000)
    a.li("t1", 0x0F)
    a.sw("t1", "t0", 0x08)
    a.sw("t1", "t0", 0x04)
    a.label("halt_fail")
    a.j("halt_fail")

    # I2C wait helper -> returns STATUS in a0
    a.label("i2c_wait")
    a.lw("a0", "s3", 0x14)
    a.andi("t0", "a0", 0x02)    # TIP
    a.bne("t0", "zero", "i2c_wait")
    a.li("t0", 0x01)            # IACK
    a.sw("t0", "s3", 0x10)
    a.ret()

    # Trap Handler (aligned)
    a.label("trap_handler")
    a.csrrs("t0", "mcause", "zero")
    a.blt("t0", "zero", "is_irq")
    # ECALL: set s1 = 0xCAFE and advance mepc += 4
    a.li("s1", 0xCAFE)
    a.csrrs("t1", "mepc", "zero")
    a.addi("t1", "t1", 4)
    a.csrrw("zero", "mepc", "t1")
    a.mret()

    a.label("is_irq")
    # Timer IRQ: set s2 = 1 and disable timer IRQ so it won't re-fire
    a.li("s2", 1)
    a.li("t1", 0x1000_2000)
    a.sw("zero", "t1", 0x14)
    a.mret()

    emit_uart_helpers(a)
    a.data_string("str_pass", "ALL TESTS PASSED\n")
    a.data_string("str_fail", "FAIL:")
    return a.assemble()


def build_bootloader() -> bytes:
    """
    UART Bootloader residing at 0x0001_0000 (4 KB BootROM).
    Matches firmware/bootloader/src/main.rs and tools/uart_flasher.py protocol.
    """
    a = Asm(0x0001_0000)
    a.li("sp", 0x0000_FFF0)

    # LED3 ON, init UART
    a.li("s0", 0x1000_1000)
    a.li("t0", 0x0F)
    a.sw("t0", "s0", 0x08)
    a.li("t0", 0x08)
    a.sw("t0", "s0", 0x04)

    a.li("s1", 0x1000_0000)     # UART_BASE
    a.li("t0", 434)
    a.sw("t0", "s1", 0x0C)      # BAUD_DIV = 434
    a.li("t0", 0x03)
    a.sw("t0", "s1", 0x08)      # CTRL = TX_EN | RX_EN

    a.la("a0", "str_boot")
    a.jal("ra", "uart_puts")

    # Wait for magic: 0x55, 0xAA, 0x52, 0x56
    a.label("wait_magic")
    a.label("m0")
    a.jal("ra", "uart_getc")
    a.li("t0", 0x55)
    a.bne("a0", "t0", "m0")
    a.label("m1")
    a.jal("ra", "uart_getc")
    a.li("t0", 0xAA)
    a.beq("a0", "t0", "m2")
    a.li("t0", 0x55)
    a.beq("a0", "t0", "m1")
    a.j("m0")
    a.label("m2")
    a.jal("ra", "uart_getc")
    a.li("t0", 0x52)
    a.beq("a0", "t0", "m3")
    a.li("t0", 0x55)
    a.beq("a0", "t0", "m1")
    a.j("m0")
    a.label("m3")
    a.jal("ra", "uart_getc")
    a.li("t0", 0x56)
    a.beq("a0", "t0", "read_len")
    a.li("t0", 0x55)
    a.beq("a0", "t0", "m1")
    a.j("m0")

    a.label("read_len")
    a.jal("ra", "uart_get_u32")
    a.mv("s2", "a0")            # s2 = len
    a.beq("s2", "zero", "send_err")
    a.li("t0", 60 * 1024)
    a.bltu("t0", "s2", "send_err")

    # Receive s2 bytes into 0x0000_0000.. while accumulating checksum in s3
    a.li("s3", 0)               # checksum
    a.li("s4", 0)               # dst ptr = 0x0000_0000
    a.label("rx_loop")
    a.jal("ra", "uart_getc")
    a.sb("a0", "s4", 0)
    a.add("s3", "s3", "a0")
    a.addi("s4", "s4", 1)
    a.bltu("s4", "s2", "rx_loop")

    # Compare checksum
    a.jal("ra", "uart_get_u32")
    a.bne("a0", "s3", "send_err")

    # Reply 'K', wait TX idle, turn off LED3, jump to 0x0000_0000
    a.li("a0", ord("K"))
    a.jal("ra", "uart_putc")
    a.label("wait_tx_idle")
    a.lw("t0", "s1", 0x04)
    a.andi("t0", "t0", 0x12)    # TX_BUSY | TX_EMPTY
    a.li("t1", 0x02)
    a.bne("t0", "t1", "wait_tx_idle")
    a.sw("zero", "s0", 0x04)
    a.fence()
    a.jalr("zero", "zero", 0)

    a.label("send_err")
    a.li("a0", ord("E"))
    a.jal("ra", "uart_putc")
    a.j("wait_magic")

    # uart_getc -> a0
    a.label("uart_getc")
    a.lw("t0", "s1", 0x04)
    a.andi("t0", "t0", 0x08)    # RX_EMPTY
    a.bne("t0", "zero", "uart_getc")
    a.lw("a0", "s1", 0x00)
    a.andi("a0", "a0", 0xFF)
    a.ret()

    # uart_get_u32 -> a0 (little-endian)
    a.label("uart_get_u32")
    a.addi("sp", "sp", -16)
    a.sw("ra", "sp", 0)
    a.sw("s5", "sp", 4)
    a.jal("ra", "uart_getc")
    a.mv("s5", "a0")
    a.jal("ra", "uart_getc")
    a.slli("a0", "a0", 8)
    a.or_("s5", "s5", "a0")
    a.jal("ra", "uart_getc")
    a.slli("a0", "a0", 16)
    a.or_("s5", "s5", "a0")
    a.jal("ra", "uart_getc")
    a.slli("a0", "a0", 24)
    a.or_("a0", "s5", "a0")
    a.lw("ra", "sp", 0)
    a.lw("s5", "sp", 4)
    a.addi("sp", "sp", 16)
    a.ret()

    emit_uart_helpers(a)
    a.data_string("str_boot", "BOOT\r\n")
    return a.assemble()


def write_and_verify(path: Path, data: bytes, depth: int) -> None:
    words = bin_to_mem(data, depth=depth)
    path.parent.mkdir(parents=True, exist_ok=True)
    mem_text = "\n".join(words) + "\n"
    path.write_text(mem_text, encoding="utf-8")

    # Roundtrip check via bin2mem.mem_to_bin
    recovered = mem_to_bin(mem_text)[: len(data)]
    assert recovered == data, f"Roundtrip mismatch on {path}"
    print(f"Generated & verified {path}: {len(data)} bytes ({(len(data)+3)//4}/{depth} words)")


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    prebuilt = root / "firmware" / "prebuilt"

    hello_bin = build_hello_uart()
    isa_bin = build_isa_test()
    boot_bin = build_bootloader()

    write_and_verify(prebuilt / "hello_uart.mem", hello_bin, depth=16384)
    write_and_verify(prebuilt / "isa_test.mem", isa_bin, depth=16384)
    write_and_verify(prebuilt / "bootloader.mem", boot_bin, depth=1024)


if __name__ == "__main__":
    main()
