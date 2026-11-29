use core::fmt;
use super::{reg_read, reg_write, SYS_CLK_HZ, UART_BASE};

const REG_DATA: usize = UART_BASE + 0x00;
const REG_STATUS: usize = UART_BASE + 0x04;
const REG_CTRL: usize = UART_BASE + 0x08;
const REG_BAUD_DIV: usize = UART_BASE + 0x0C;
const REG_FIFO_COUNT: usize = UART_BASE + 0x10;

pub const STATUS_TX_FULL: u32 = 1 << 0;
pub const STATUS_TX_EMPTY: u32 = 1 << 1;
pub const STATUS_RX_FULL: u32 = 1 << 2;
pub const STATUS_RX_EMPTY: u32 = 1 << 3;
pub const STATUS_TX_BUSY: u32 = 1 << 4;
pub const STATUS_RX_OVERRUN: u32 = 1 << 5;

pub const CTRL_TX_EN: u32 = 1 << 0;
pub const CTRL_RX_EN: u32 = 1 << 1;
pub const CTRL_RX_IRQ_EN: u32 = 1 << 2;
pub const CTRL_TX_IRQ_EN: u32 = 1 << 3;
pub const CTRL_LOOPBACK: u32 = 1 << 4;

pub struct Uart;

impl Uart {
    pub fn init(baud: u32) {
        let div = (SYS_CLK_HZ + (baud / 2)) / baud;
        unsafe {
            reg_write(REG_BAUD_DIV, div);
            reg_write(REG_CTRL, CTRL_TX_EN | CTRL_RX_EN);
            reg_write(REG_STATUS, STATUS_RX_OVERRUN); // Clear sticky overrun
        }
    }

    pub fn set_rx_irq(enable: bool) {
        unsafe {
            let mut ctrl = reg_read(REG_CTRL);
            if enable {
                ctrl |= CTRL_RX_IRQ_EN;
            } else {
                ctrl &= !CTRL_RX_IRQ_EN;
            }
            reg_write(REG_CTRL, ctrl);
        }
    }

    pub fn status() -> u32 {
        unsafe { reg_read(REG_STATUS) }
    }

    pub fn rx_count() -> u32 {
        unsafe { reg_read(REG_FIFO_COUNT) & 0x1F }
    }

    pub fn write_byte(byte: u8) {
        unsafe {
            while (reg_read(REG_STATUS) & STATUS_TX_FULL) != 0 {}
            reg_write(REG_DATA, byte as u32);
        }
    }

    pub fn try_read_byte() -> Option<u8> {
        unsafe {
            if (reg_read(REG_STATUS) & STATUS_RX_EMPTY) != 0 {
                None
            } else {
                Some((reg_read(REG_DATA) & 0xFF) as u8)
            }
        }
    }

    pub fn read_byte_blocking() -> u8 {
        loop {
            if let Some(b) = Self::try_read_byte() {
                return b;
            }
        }
    }

    pub fn write_str_raw(s: &str) {
        for &b in s.as_bytes() {
            if b == b'\n' {
                Self::write_byte(b'\r');
            }
            Self::write_byte(b);
        }
    }

    pub fn flush() {
        unsafe {
            while (reg_read(REG_STATUS) & (STATUS_TX_EMPTY | STATUS_TX_BUSY)) != STATUS_TX_EMPTY {}
        }
    }
}

impl fmt::Write for Uart {
    fn write_str(&mut self, s: &str) -> fmt::Result {
        Uart::write_str_raw(s);
        Ok(())
    }
}

#[macro_export]
macro_rules! uprint {
    ($($arg:tt)*) => {{
        use core::fmt::Write;
        let _ = write!($crate::hal::uart::Uart, $($arg)*);
    }};
}

#[macro_export]
macro_rules! uprintln {
    () => ($crate::uprint!("\n"));
    ($($arg:tt)*) => {{
        use core::fmt::Write;
        let _ = writeln!($crate::hal::uart::Uart, $($arg)*);
    }};
}
