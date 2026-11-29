use super::{reg_read, reg_write, GPIO_BASE};

const REG_DATA_IN: usize = GPIO_BASE + 0x00;
const REG_DATA_OUT: usize = GPIO_BASE + 0x04;
const REG_DIR: usize = GPIO_BASE + 0x08;
const REG_OUT_SET: usize = GPIO_BASE + 0x0C;
const REG_OUT_CLR: usize = GPIO_BASE + 0x10;
const REG_IRQ_EN: usize = GPIO_BASE + 0x14;
const REG_IRQ_STATUS: usize = GPIO_BASE + 0x18;

// Arty A7-35T GPIO Pin Bitmasks (matches arty_a7_top.v)
pub const LED_MASK: u32 = 0x0000_000F;       // [3:0]
pub const RGB_MASK: u32 = 0x0000_FFF0;       // [15:4]
pub const SW_SHIFT: u32 = 16;                // [19:16]
pub const BTN_SHIFT: u32 = 20;               // [23:20]
pub const PMOD_JA_SHIFT: u32 = 24;           // [31:24]

pub struct Gpio;

impl Gpio {
    pub fn set_dir(dir_mask: u32) {
        unsafe { reg_write(REG_DIR, dir_mask) };
    }

    pub fn dir() -> u32 {
        unsafe { reg_read(REG_DIR) }
    }

    pub fn write(val: u32) {
        unsafe { reg_write(REG_DATA_OUT, val) };
    }

    pub fn read() -> u32 {
        unsafe { reg_read(REG_DATA_IN) }
    }

    pub fn set_bits(mask: u32) {
        unsafe { reg_write(REG_OUT_SET, mask) };
    }

    pub fn clear_bits(mask: u32) {
        unsafe { reg_write(REG_OUT_CLR, mask) };
    }

    pub fn toggle_bits(mask: u32) {
        unsafe {
            let cur = reg_read(REG_DATA_OUT);
            reg_write(REG_DATA_OUT, cur ^ mask);
        }
    }

    pub fn set_leds(val: u8) {
        Self::clear_bits(LED_MASK);
        Self::set_bits((val as u32) & LED_MASK);
    }

    pub fn set_rgb(idx: u8, r: bool, g: bool, b: bool) {
        if idx > 3 {
            return;
        }
        let shift = 4 + (idx as u32) * 3;
        let mask = 0x7 << shift;
        let val = ((b as u32) | ((g as u32) << 1) | ((r as u32) << 2)) << shift;
        Self::clear_bits(mask);
        Self::set_bits(val);
    }

    pub fn read_switches() -> u8 {
        ((Self::read() >> SW_SHIFT) & 0x0F) as u8
    }

    pub fn read_buttons() -> u8 {
        ((Self::read() >> BTN_SHIFT) & 0x0F) as u8
    }

    pub fn enable_irq(mask: u32) {
        unsafe { reg_write(REG_IRQ_EN, mask) };
    }

    pub fn irq_status() -> u32 {
        unsafe { reg_read(REG_IRQ_STATUS) }
    }

    pub fn clear_irq(mask: u32) {
        unsafe { reg_write(REG_IRQ_STATUS, mask) };
    }
}
