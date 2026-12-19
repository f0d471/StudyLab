ifeq ($(origin CROSS_COMPILE), undefined)
  ifneq ($(shell command -v riscv64-unknown-elf-gcc 2>/dev/null),)
    CROSS_COMPILE := riscv64-unknown-elf-
  else
    CROSS_COMPILE := riscv64-linux-gnu-
  endif
endif
COMMON_CFLAGS := -fno-pic -march=rv64g -mcmodel=medany -mstrict-align -ffreestanding -isystem $(AM_HOME)/klib/include/freestanding
CFLAGS        += $(COMMON_CFLAGS) -static
ASFLAGS       += $(COMMON_CFLAGS) -O0
LDFLAGS       += -melf64lriscv

# overwrite ARCH_H defined in $(AM_HOME)/Makefile
ARCH_H := arch/riscv.h
