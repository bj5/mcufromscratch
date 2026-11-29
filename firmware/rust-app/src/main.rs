#![no_std]
#![no_main]

mod hal;
mod startup;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use hal::csr::{self, MCAUSE_IRQ_MEI, MCAUSE_IRQ_MTI};
use hal::gpio::{Gpio, LED_MASK, RGB_MASK};
use hal::i2c::I2c;
use hal::timer::Timer;
use hal::uart::Uart;

/// Single-core RV32I has no 'A' (Atomic) extension; use volatile memory cell for IRQ-shared state.
struct VolatileCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for VolatileCell<T> {}

impl<T: Copy> VolatileCell<T> {
    const fn new(val: T) -> Self {
        Self(UnsafeCell::new(val))
    }

    #[inline(always)]
    fn get(&self) -> T {
        unsafe { core::ptr::read_volatile(self.0.get()) }
    }

    #[inline(always)]
    fn set(&self, val: T) {
        unsafe { core::ptr::write_volatile(self.0.get(), val) }
    }
}

static TICK_COUNT: VolatileCell<u32> = VolatileCell::new(0);
static IRQ_LED_STATE: VolatileCell<bool> = VolatileCell::new(false);

const HEARTBEAT_PERIOD_US: u64 = 500_000; // 500 ms

#[no_mangle]
pub extern "C" fn rust_trap_handler(mcause: u32, mepc: u32, mtval: u32) {
    if mcause == MCAUSE_IRQ_MTI {
        let count = TICK_COUNT.get().wrapping_add(1);
        TICK_COUNT.set(count);
        let next_on = !IRQ_LED_STATE.get();
        IRQ_LED_STATE.set(next_on);
        // Toggle LD0 green as timer heartbeat
        Gpio::set_rgb(0, false, next_on, false);
        // Schedule next compare interrupt
        Timer::schedule_after_ticks(HEARTBEAT_PERIOD_US);
    } else if mcause == MCAUSE_IRQ_MEI {
        // Clear pending GPIO edge interrupts if any
        let pending = Gpio::irq_status();
        if pending != 0 {
            Gpio::clear_irq(pending);
        }
    } else {
        // Synchronous exception: advance mepc past 4-byte faulting instruction if ECALL (11) or EBREAK (3)
        uprintln!(
            "\n[TRAP] mcause=0x{:08X} mepc=0x{:08X} mtval=0x{:08X}",
            mcause,
            mepc,
            mtval
        );
        if mcause == 11 || mcause == 3 {
            unsafe { csr::write_mepc(mepc.wrapping_add(4)) };
        } else {
            loop {}
        }
    }
}

fn print_help() {
    uprintln!("Available commands:");
    uprintln!("  help        - Show this help");
    uprintln!("  info        - Show cycle/instret/timer stats");
    uprintln!("  led <0..15> - Set monochrome LEDs LD4..LD7");
    uprintln!("  rgb <r><g><b> - Set RGB LED1 (e.g. rgb 101)");
    uprintln!("  io          - Read switches & buttons");
    uprintln!("  i2c         - Scan I2C bus (0x08..0x77)");
}

fn exec_command(line: &[u8]) {
    let s = match core::str::from_utf8(line) {
        Ok(v) => v.trim(),
        Err(_) => return,
    };
    if s.is_empty() {
        return;
    }

    if s == "help" {
        print_help();
    } else if s == "info" {
        let cyc = csr::read_mcycle();
        let inst = csr::read_minstret();
        let us = Timer::now_ticks();
        let ticks = TICK_COUNT.get();
        uprintln!(
            "uptime={} us | ticks={} | mcycle={} | minstret={}",
            us,
            ticks,
            cyc,
            inst
        );
    } else if s == "io" {
        let sw = Gpio::read_switches();
        let btn = Gpio::read_buttons();
        uprintln!("SW=0x{:X} (bin {:04b}), BTN=0x{:X} (bin {:04b})", sw, sw, btn, btn);
    } else if s == "i2c" {
        uprintln!("Scanning I2C bus (100 kHz)...");
        let mut found = 0u32;
        for addr in 0x08u8..=0x77u8 {
            if I2c::probe(addr) {
                uprintln!("  Found device at 0x{:02X}", addr);
                found += 1;
            }
        }
        if found == 0 {
            uprintln!("  No I2C devices responded.");
        }
    } else if let Some(arg) = s.strip_prefix("led ") {
        if let Ok(val) = arg.trim().parse::<u8>() {
            Gpio::set_leds(val & 0x0F);
            uprintln!("LEDs set to 0x{:X}", val & 0x0F);
        } else {
            uprintln!("Usage: led <0..15>");
        }
    } else if let Some(arg) = s.strip_prefix("rgb ") {
        let bytes = arg.trim().as_bytes();
        if bytes.len() == 3 {
            let r = bytes[0] != b'0';
            let g = bytes[1] != b'0';
            let b = bytes[2] != b'0';
            Gpio::set_rgb(1, r, g, b);
            uprintln!("RGB1 set to R={} G={} B={}", r as u8, g as u8, b as u8);
        } else {
            uprintln!("Usage: rgb <r><g><b> (e.g. rgb 101)");
        }
    } else {
        uprintln!("Unknown command: '{}'. Type 'help'.", s);
    }
}

#[no_mangle]
pub extern "C" fn rust_main() -> ! {
    // Configure outputs for LEDs & RGB LEDs
    Gpio::set_dir(LED_MASK | RGB_MASK);
    Gpio::set_leds(0x5);
    Gpio::set_rgb(0, false, true, false);

    // Initialize peripherals
    Uart::init(115200);
    Timer::init_us_tick();
    I2c::init(100_000);

    uprintln!("\n==================================================");
    uprintln!("  RV32I + Zicsr AXI4-Lite MCU on Digilent Arty A7");
    uprintln!("  SysClk: 50 MHz | UART: 115200 8N1 | Rust no_std");
    uprintln!("==================================================");
    print_help();

    // Arm periodic timer interrupt (500 ms) and enable global interrupts
    Timer::schedule_after_ticks(HEARTBEAT_PERIOD_US);
    unsafe {
        csr::enable_timer_irq();
        csr::enable_global_irq();
    }

    let mut buf = [0u8; 64];
    let mut len = 0usize;
    uprint!("\nriscv> ");

    loop {
        if let Some(ch) = Uart::try_read_byte() {
            match ch {
                b'\r' | b'\n' => {
                    Uart::write_str_raw("\n");
                    exec_command(&buf[..len]);
                    len = 0;
                    uprint!("riscv> ");
                }
                0x08 | 0x7F => {
                    if len > 0 {
                        len -= 1;
                        Uart::write_str_raw("\x08 \x08");
                    }
                }
                b if b.is_ascii_graphic() || b == b' ' => {
                    if len < buf.len() {
                        buf[len] = b;
                        len += 1;
                        Uart::write_byte(b);
                    }
                }
                _ => {}
            }
        }
    }
}

#[panic_handler]
fn panic(info: &PanicInfo) -> ! {
    unsafe { csr::disable_global_irq() };
    uprintln!("\n[PANIC] {}", info);
    Gpio::set_rgb(0, true, false, false);
    loop {}
}
