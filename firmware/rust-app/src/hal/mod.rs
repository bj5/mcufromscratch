#![allow(dead_code)]

pub mod csr;
pub mod gpio;
pub mod i2c;
pub mod timer;
pub mod uart;

pub const SYS_CLK_HZ: u32 = 50_000_000;

pub const BRAM_BASE: usize = 0x0000_0000;
pub const BOOTROM_BASE: usize = 0x0001_0000;
pub const UART_BASE: usize = 0x1000_0000;
pub const GPIO_BASE: usize = 0x1000_1000;
pub const TIMER_BASE: usize = 0x1000_2000;
pub const I2C_BASE: usize = 0x1000_3000;

#[inline(always)]
pub unsafe fn reg_read(addr: usize) -> u32 {
    core::ptr::read_volatile(addr as *const u32)
}

#[inline(always)]
pub unsafe fn reg_write(addr: usize, val: u32) {
    core::ptr::write_volatile(addr as *mut u32, val);
}
