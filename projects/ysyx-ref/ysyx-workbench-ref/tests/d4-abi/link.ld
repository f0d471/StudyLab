ENTRY(_start)
SECTIONS {
  . = 0x80000000;
  .text : {
    *(.entry)
    *(.text*)
  }
  .rodata : {
    *(.rodata*)
  }
  .data : {
    *(.data*)
    *(.sdata*)
  }
  .bss : {
    . = ALIGN(4);
    __bss_start = .;
    *(.bss*)
    *(.sbss*)
    *(COMMON)
    . = ALIGN(4);
    __bss_end = .;
  }
  . = ALIGN(16);
  . = . + 0x4000;
  _stack_pointer = .;
}
