use super::{reg_read, reg_write, I2C_BASE, SYS_CLK_HZ};

const REG_PRESCALE: usize = I2C_BASE + 0x00;
const REG_CTRL: usize = I2C_BASE + 0x04;
const REG_TX_DATA: usize = I2C_BASE + 0x08;
const REG_RX_DATA: usize = I2C_BASE + 0x0C;
const REG_CMD: usize = I2C_BASE + 0x10;
const REG_STATUS: usize = I2C_BASE + 0x14;

const CMD_STA: u32 = 1 << 7;
const CMD_STO: u32 = 1 << 6;
const CMD_RD: u32 = 1 << 5;
const CMD_WR: u32 = 1 << 4;
const CMD_NACK: u32 = 1 << 3;
const CMD_IACK: u32 = 1 << 0;

const STATUS_RX_ACK: u32 = 1 << 7; // 0 = ACK, 1 = NACK
const STATUS_BUSY: u32 = 1 << 6;
const STATUS_ARB_LOST: u32 = 1 << 5;
const STATUS_TIP: u32 = 1 << 1;

#[derive(Copy, Clone, Debug, Eq, PartialEq)]
pub enum I2cError {
    Nack,
    ArbitrationLost,
}

pub struct I2c;

impl I2c {
    pub fn init(scl_hz: u32) {
        let prescale = (SYS_CLK_HZ / (4 * scl_hz)).saturating_sub(1);
        unsafe {
            reg_write(REG_CTRL, 0);
            reg_write(REG_PRESCALE, prescale);
            reg_write(REG_CTRL, 1); // CORE_EN = 1, IRQ_EN = 0
        }
    }

    #[inline(always)]
    fn wait_tip() -> Result<(), I2cError> {
        unsafe {
            while (reg_read(REG_STATUS) & STATUS_TIP) != 0 {}
            let st = reg_read(REG_STATUS);
            reg_write(REG_CMD, CMD_IACK);
            if (st & STATUS_ARB_LOST) != 0 {
                return Err(I2cError::ArbitrationLost);
            }
            Ok(())
        }
    }

    fn send_stop() {
        unsafe {
            reg_write(REG_CMD, CMD_STO);
            let _ = Self::wait_tip();
        }
    }

    pub fn write(addr7: u8, data: &[u8]) -> Result<(), I2cError> {
        unsafe {
            reg_write(REG_TX_DATA, ((addr7 as u32) << 1) | 0);
            let first_cmd = if data.is_empty() { CMD_STA | CMD_WR | CMD_STO } else { CMD_STA | CMD_WR };
            reg_write(REG_CMD, first_cmd);
            Self::wait_tip()?;
            if (reg_read(REG_STATUS) & STATUS_RX_ACK) != 0 {
                if !data.is_empty() {
                    Self::send_stop();
                }
                return Err(I2cError::Nack);
            }

            for (i, &byte) in data.iter().enumerate() {
                reg_write(REG_TX_DATA, byte as u32);
                let cmd = if i + 1 == data.len() { CMD_WR | CMD_STO } else { CMD_WR };
                reg_write(REG_CMD, cmd);
                Self::wait_tip()?;
                if (reg_read(REG_STATUS) & STATUS_RX_ACK) != 0 {
                    if i + 1 != data.len() {
                        Self::send_stop();
                    }
                    return Err(I2cError::Nack);
                }
            }
            Ok(())
        }
    }

    pub fn read(addr7: u8, buf: &mut [u8]) -> Result<(), I2cError> {
        if buf.is_empty() {
            return Ok(());
        }
        unsafe {
            reg_write(REG_TX_DATA, ((addr7 as u32) << 1) | 1);
            reg_write(REG_CMD, CMD_STA | CMD_WR);
            Self::wait_tip()?;
            if (reg_read(REG_STATUS) & STATUS_RX_ACK) != 0 {
                Self::send_stop();
                return Err(I2cError::Nack);
            }

            let len = buf.len();
            for (i, slot) in buf.iter_mut().enumerate() {
                let cmd = if i + 1 == len {
                    CMD_RD | CMD_NACK | CMD_STO
                } else {
                    CMD_RD
                };
                reg_write(REG_CMD, cmd);
                Self::wait_tip()?;
                *slot = (reg_read(REG_RX_DATA) & 0xFF) as u8;
            }
            Ok(())
        }
    }

    pub fn write_read(addr7: u8, wr: &[u8], rd: &mut [u8]) -> Result<(), I2cError> {
        if wr.is_empty() {
            return Self::read(addr7, rd);
        }
        unsafe {
            reg_write(REG_TX_DATA, ((addr7 as u32) << 1) | 0);
            reg_write(REG_CMD, CMD_STA | CMD_WR);
            Self::wait_tip()?;
            if (reg_read(REG_STATUS) & STATUS_RX_ACK) != 0 {
                Self::send_stop();
                return Err(I2cError::Nack);
            }

            for &byte in wr {
                reg_write(REG_TX_DATA, byte as u32);
                reg_write(REG_CMD, CMD_WR);
                Self::wait_tip()?;
                if (reg_read(REG_STATUS) & STATUS_RX_ACK) != 0 {
                    Self::send_stop();
                    return Err(I2cError::Nack);
                }
            }

            if rd.is_empty() {
                Self::send_stop();
                return Ok(());
            }

            // Repeated START for read phase
            reg_write(REG_TX_DATA, ((addr7 as u32) << 1) | 1);
            reg_write(REG_CMD, CMD_STA | CMD_WR);
            Self::wait_tip()?;
            if (reg_read(REG_STATUS) & STATUS_RX_ACK) != 0 {
                Self::send_stop();
                return Err(I2cError::Nack);
            }

            let len = rd.len();
            for (i, slot) in rd.iter_mut().enumerate() {
                let cmd = if i + 1 == len {
                    CMD_RD | CMD_NACK | CMD_STO
                } else {
                    CMD_RD
                };
                reg_write(REG_CMD, cmd);
                Self::wait_tip()?;
                *slot = (reg_read(REG_RX_DATA) & 0xFF) as u8;
            }
            Ok(())
        }
    }

    pub fn probe(addr7: u8) -> bool {
        Self::write(addr7, &[]).is_ok()
    }

    pub fn is_busy() -> bool {
        unsafe { (reg_read(REG_STATUS) & STATUS_BUSY) != 0 }
    }
}
