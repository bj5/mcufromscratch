#![no_std]
#![no_main]

use core::arch::{asm, global_asm};
use core::panic::PanicInfo;

const UART_DATA: usize = 0x1000_0000;
const UART_STATUS: usize = 0x1000_0004;
const UART_CTRL: usize = 0x1000_0008;
const UART_BAUD_DIV: usize = 0x1000_000C;

const GPIO_OUT: usize = 0x1000_1004;
const GPIO_DIR: usize = 0x1000_1008;

const MAIN_BRAM_BASE: usize = 0x0000_0000;
const MAX_FW_SIZE: u32 = 60 * 1024; // Reserve top 4 KB for bootloader stack

global_asm!(
    r#"
    .section .text.init
    .global _start
_start:
    .option push
    .option norelax
    la   gp, __global_pointer$
    .option pop
    la   sp, _stack_top
    la   t0, _sbss
    la   t1, _ebss
1:
    bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:
    jal  ra, bootloader_main
3:
    j    3b
    "#
);

#[inline(always)]
unsafe fn reg_read(addr: usize) -> u32 {
    core::ptr::read_volatile(addr as *const u32)
}

#[inline(always)]
unsafe fn reg_write(addr: usize, val: u32) {
    core::ptr::write_volatile(addr as *mut u32, val);
}

fn uart_putc(b: u8) {
    unsafe {
        while (reg_read(UART_STATUS) & 0x01) != 0 {}
        reg_write(UART_DATA, b as u32);
    }
}

fn uart_puts(s: &[u8]) {
    for &b in s {
        uart_putc(b);
    }
}

fn uart_getc() -> u8 {
    unsafe {
        while (reg_read(UART_STATUS) & 0x08) != 0 {}
        (reg_read(UART_DATA) & 0xFF) as u8
    }
}

fn uart_read_u32_le() -> u32 {
    let b0 = uart_getc() as u32;
    let b1 = uart_getc() as u32;
    let b2 = uart_getc() as u32;
    let b3 = uart_getc() as u32;
    b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

#[no_mangle]
pub extern "C" fn bootloader_main() -> ! {
    unsafe {
        reg_write(GPIO_DIR, 0x0000_000F);
        reg_write(GPIO_OUT, 0x0000_0008); // LED3 ON = Bootloader active
        reg_write(UART_BAUD_DIV, 434);    // 50 MHz / 115200
        reg_write(UART_CTRL, 0x03);       // TX_EN | RX_EN
    }

    uart_puts(b"BOOT\r\n");

    const MAGIC: [u8; 4] = [0x55, 0xAA, 0x52, 0x56]; // "U\xAARV"

    loop {
        // Wait for 4-byte sync magic
        let mut matched = 0usize;
        while matched < 4 {
            let b = uart_getc();
            if b == MAGIC[matched] {
                matched += 1;
            } else if b == MAGIC[0] {
                matched = 1;
            } else {
                matched = 0;
            }
        }

        let len = uart_read_u32_le();
        if len == 0 || len > MAX_FW_SIZE {
            uart_putc(b'E');
            continue;
        }

        let mut sum: u32 = 0;
        let dst = MAIN_BRAM_BASE as *mut u8;
        for i in 0..(len as usize) {
            let byte = uart_getc();
            sum = sum.wrapping_add(byte as u32);
            unsafe { core::ptr::write_volatile(dst.add(i), byte) };
        }

        let expected_sum = uart_read_u32_le();
        if sum == expected_sum {
            uart_putc(b'K');
            // Wait for TX FIFO & transmitter idle before jumping
            unsafe {
                while (reg_read(UART_STATUS) & 0x12) != 0x02 {}
                reg_write(GPIO_OUT, 0x0000_0000);
                asm!("fence", options(nomem, nostack));
                let entry: extern "C" fn() -> ! = core::mem::transmute(MAIN_BRAM_BASE);
                entry();
            }
        } else {
            uart_putc(b'E');
        }
    }
}

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}
