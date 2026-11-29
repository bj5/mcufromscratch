use core::arch::asm;

pub const MSTATUS_MIE: u32 = 1 << 3;
pub const MSTATUS_MPIE: u32 = 1 << 7;
pub const MIE_MTIE: u32 = 1 << 7;
pub const MIE_MEIE: u32 = 1 << 11;

pub const MCAUSE_IRQ_BIT: u32 = 1 << 31;
pub const MCAUSE_IRQ_MTI: u32 = MCAUSE_IRQ_BIT | 7;
pub const MCAUSE_IRQ_MEI: u32 = MCAUSE_IRQ_BIT | 11;

#[inline(always)]
pub unsafe fn enable_global_irq() {
    asm!("csrs mstatus, {0}", in(reg) MSTATUS_MIE, options(nomem, nostack));
}

#[inline(always)]
pub unsafe fn disable_global_irq() {
    asm!("csrc mstatus, {0}", in(reg) MSTATUS_MIE, options(nomem, nostack));
}

#[inline(always)]
pub unsafe fn enable_timer_irq() {
    asm!("csrs mie, {0}", in(reg) MIE_MTIE, options(nomem, nostack));
}

#[inline(always)]
pub unsafe fn enable_ext_irq() {
    asm!("csrs mie, {0}", in(reg) MIE_MEIE, options(nomem, nostack));
}

#[inline(always)]
pub fn read_mepc() -> u32 {
    let val: u32;
    unsafe { asm!("csrr {0}, mepc", out(reg) val, options(nomem, nostack)) };
    val
}

#[inline(always)]
pub unsafe fn write_mepc(val: u32) {
    asm!("csrw mepc, {0}", in(reg) val, options(nomem, nostack));
}

#[inline(always)]
pub fn read_mcycle() -> u64 {
    loop {
        let hi1: u32;
        let lo: u32;
        let hi2: u32;
        unsafe {
            asm!("csrr {0}, mcycleh", out(reg) hi1, options(nomem, nostack));
            asm!("csrr {0}, mcycle", out(reg) lo, options(nomem, nostack));
            asm!("csrr {0}, mcycleh", out(reg) hi2, options(nomem, nostack));
        }
        if hi1 == hi2 {
            return ((hi1 as u64) << 32) | (lo as u64);
        }
    }
}

#[inline(always)]
pub fn read_minstret() -> u64 {
    loop {
        let hi1: u32;
        let lo: u32;
        let hi2: u32;
        unsafe {
            asm!("csrr {0}, minstreth", out(reg) hi1, options(nomem, nostack));
            asm!("csrr {0}, minstret", out(reg) lo, options(nomem, nostack));
            asm!("csrr {0}, minstreth", out(reg) hi2, options(nomem, nostack));
        }
        if hi1 == hi2 {
            return ((hi1 as u64) << 32) | (lo as u64);
        }
    }
}
