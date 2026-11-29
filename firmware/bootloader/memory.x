/* BootROM is 4 KB read-only @ 0x0001_0000; stack uses top 4 KB of Main BRAM */
MEMORY
{
    ROM (rx)  : ORIGIN = 0x00010000, LENGTH = 4K
    RAM (rwx) : ORIGIN = 0x0000F000, LENGTH = 4K
}
