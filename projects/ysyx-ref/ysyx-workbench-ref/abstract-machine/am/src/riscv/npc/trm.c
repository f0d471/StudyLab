#include <am.h>
#include <klib-macros.h>

extern char _heap_start;
int main(const char *args);

extern char _pmem_start;
#define PMEM_SIZE (128 * 1024 * 1024)
#define PMEM_END  ((uintptr_t)&_pmem_start + PMEM_SIZE)

#include <stdint.h>

#define SERIAL_PORT   0x10000000u
#define SERIAL_STATUS 0x10000004u

Area heap = RANGE(&_heap_start, PMEM_END);
static const char mainargs[MAINARGS_MAX_LEN] = TOSTRING(MAINARGS_PLACEHOLDER); // defined in CFLAGS

void putch(char ch) {
  while ((*(volatile uint8_t *)SERIAL_STATUS) == 0) {
  }
  *(volatile uint8_t *)SERIAL_PORT = (uint8_t)ch;
}

void halt(int code) {
  __asm__ volatile("mv a0, %0; ebreak" : : "r"(code));
  while (1) {
  }
}

void _trm_init() {
  int ret = main(mainargs);
  halt(ret);
}
