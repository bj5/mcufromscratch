INCLUDE memory.x

ENTRY(_start)

SECTIONS
{
    .text : ALIGN(4)
    {
        KEEP(*(.text.init));
        *(.text .text.*);
        . = ALIGN(4);
    } > ROM

    .rodata : ALIGN(4)
    {
        *(.rodata .rodata.*);
        *(.srodata .srodata.*);
        . = ALIGN(4);
    } > ROM

    .data : ALIGN(4)
    {
        _sdata = .;
        *(.data .data.*);
        *(.sdata .sdata.*);
        . = ALIGN(4);
        _edata = .;
    } > RAM AT > ROM

    PROVIDE(__global_pointer$ = _sdata + 0x800);

    .bss (NOLOAD) : ALIGN(4)
    {
        _sbss = .;
        *(.bss .bss.*);
        *(.sbss .sbss.*);
        *(COMMON);
        . = ALIGN(4);
        _ebss = .;
    } > RAM

    _stack_top = (ORIGIN(RAM) + LENGTH(RAM)) & ~0xF;

    /DISCARD/ :
    {
        *(.eh_frame);
        *(.eh_frame_hdr);
        *(.riscv.attributes);
    }
}
