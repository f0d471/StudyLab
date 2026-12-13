#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

/* 客户机内存映射：客户地址 0x80000000 起的一段，映射到宿主数组。
 * 对应 NEMU 的 CONFIG_MBASE 约定与 guest_to_host() 的机制，
 * 用独立的最小例子演示同一件事：地址换算与越界保护。
 */

#define MBASE 0x80000000u
#define MSIZE 128u /* 缩小到 128 字节，便于演示越界 */

static uint8_t pmem[MSIZE];

static inline uint8_t *guest_to_host(uint32_t addr) {
  /* 客户地址 -> 宿主指针：减基址得到数组下标 */
  return pmem + (addr - MBASE);
}

static inline int in_pmem(uint32_t addr) {
  return addr >= MBASE && addr < MBASE + MSIZE;
}

int main(int argc, char **argv) {
  (void)argc;
  /* 把一段字节当作"客户程序"放进客户地址 0x80000000 */
  uint8_t guest_prog[8] = {0x13, 0x05, 0x00, 0x00, 0x73, 0x00, 0x10, 0x00};
  for (int i = 0; i < 8; i++) {
    *guest_to_host(MBASE + i) = guest_prog[i];
  }

  /* 从客户地址读回，应与写入一致 */
  int bad = 0;
  for (int i = 0; i < 8; i++) {
    if (*guest_to_host(MBASE + i) != guest_prog[i]) {
      bad = 1;
    }
  }
  printf("first 4 bytes at 0x80000000: %02x %02x %02x %02x\n",
         *guest_to_host(MBASE), *guest_to_host(MBASE + 1),
         *guest_to_host(MBASE + 2), *guest_to_host(MBASE + 3));
  printf("roundtrip: %s\n", bad ? "MISMATCH" : "ok");

  /* 越界访问必须被拦下：给一个不在 [MBASE, MBASE+MSIZE) 内的地址 */
  uint32_t bad_addr = (uint32_t)strtoul(argv[1], NULL, 0);
  printf("addr 0x%08x in_pmem: %s\n", bad_addr, in_pmem(bad_addr) ? "yes" : "no");
  if (!in_pmem(bad_addr)) {
    printf("out of range, refuse to access\n");
    return 0;
  }
  printf("read: %02x\n", *guest_to_host(bad_addr));
  return 0;
}
