use super::{reg_read, reg_write, SYS_CLK_HZ, TIMER_BASE};

const REG_MTIME_LO: usize = TIMER_BASE + 0x00;
const REG_MTIME_HI: usize = TIMER_BASE + 0x04;
const REG_MTIMECMP_LO: usize = TIMER_BASE + 0x08;
const REG_MTIMECMP_HI: usize = TIMER_BASE + 0x0C;
const REG_PRESCALER: usize = TIMER_BASE + 0x10;
const REG_CTRL: usize = TIMER_BASE + 0x14;

pub const CTRL_EN: u32 = 1 << 0;
pub const CTRL_IRQ_EN: u32 = 1 << 1;

pub struct Timer;

impl Timer {
    /// Configure timer prescaler so 1 tick = 1 microsecond (SYS_CLK_HZ = 50 MHz -> prescaler = 49).
    pub fn init_us_tick() {
        let presc = (SYS_CLK_HZ / 1_000_000).saturating_sub(1);
        unsafe {
            reg_write(REG_CTRL, 0);
            reg_write(REG_PRESCALER, presc);
            reg_write(REG_MTIME_LO, 0);
            reg_write(REG_MTIME_HI, 0);
            reg_write(REG_MTIMECMP_LO, 0xFFFF_FFFF);
            reg_write(REG_MTIMECMP_HI, 0xFFFF_FFFF);
            reg_write(REG_CTRL, CTRL_EN | CTRL_IRQ_EN);
        }
    }

    pub fn now_ticks() -> u64 {
        loop {
            unsafe {
                let hi1 = reg_read(REG_MTIME_HI);
                let lo = reg_read(REG_MTIME_LO);
                let hi2 = reg_read(REG_MTIME_HI);
                if hi1 == hi2 {
                    return ((hi1 as u64) << 32) | (lo as u64);
                }
            }
        }
    }

    pub fn set_cmp(cmp: u64) {
        unsafe {
            // Write HI to max first to avoid spurious intermediate match
            reg_write(REG_MTIMECMP_HI, 0xFFFF_FFFF);
            reg_write(REG_MTIMECMP_LO, cmp as u32);
            reg_write(REG_MTIMECMP_HI, (cmp >> 32) as u32);
        }
    }

    pub fn schedule_after_ticks(delta_ticks: u64) {
        let target = Self::now_ticks().wrapping_add(delta_ticks);
        Self::set_cmp(target);
    }

    pub fn delay_us(us: u64) {
        let start = Self::now_ticks();
        while Self::now_ticks().wrapping_sub(start) < us {}
    }

    pub fn delay_ms(ms: u32) {
        Self::delay_us((ms as u64) * 1000);
    }
}
