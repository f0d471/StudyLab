/***************************************************************************************
* Copyright (c) 2014-2024 Zihao Yu, Nanjing University
*
* NEMU is licensed under Mulan PSL v2.
* You can use this software according to the terms and conditions of the Mulan PSL v2.
* You may obtain a copy of Mulan PSL v2 at:
*          http://license.coscl.org.cn/MulanPSL2
*
* THIS SOFTWARE IS PROVIDED ON AN "AS IS" BASIS, WITHOUT WARRANTIES OF ANY KIND,
* EITHER EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO NON-INFRINGEMENT,
* MERCHANTABILITY OR FIT FOR A PARTICULAR PURPOSE.
*
* See the Mulan PSL v2 for more details.
***************************************************************************************/

#include <isa.h>
#include <cpu/cpu.h>
#include <difftest-def.h>
#include <memory/paddr.h>
#include <string.h>

static bool range_in_pmem(paddr_t addr, size_t n) {
  if (n == 0) return true;
  if (!in_pmem(addr)) return false;
  if (n > (size_t)CONFIG_MSIZE) return false;
  return (size_t)(addr - CONFIG_MBASE) <= (size_t)CONFIG_MSIZE - n;
}

__EXPORT void difftest_memcpy(paddr_t addr, void *buf, size_t n, bool direction) {
  Assert(buf != NULL || n == 0, "difftest_memcpy got NULL buf with n=%zu", n);
  Assert(range_in_pmem(addr, n),
      "difftest_memcpy out of PMEM bounds: addr=" FMT_PADDR " n=%zu [" FMT_PADDR ", " FMT_PADDR "]",
      addr, n, PMEM_LEFT, PMEM_RIGHT);
  if (n == 0) return;
  if (direction == DIFFTEST_TO_REF) {
    memcpy(guest_to_host(addr), buf, n);
  } else {
    memcpy(buf, guest_to_host(addr), n);
  }
}

__EXPORT void difftest_regcpy(void *dut, bool direction) {
  Assert(dut != NULL, "difftest_regcpy got NULL buffer");
  if (direction == DIFFTEST_TO_REF) {
    memcpy(&cpu, dut, DIFFTEST_REG_SIZE);
    cpu.gpr[0] = 0;
  } else {
    memcpy(dut, &cpu, DIFFTEST_REG_SIZE);
  }
}

__EXPORT void difftest_exec(uint64_t n) {
  cpu_exec(n);
}

__EXPORT void difftest_raise_intr(word_t NO) {
  panic("difftest_raise_intr(%u) is not enabled in unprivileged PA2/D8 NEMU REF", (unsigned)NO);
}

__EXPORT void difftest_init(int port) {
  (void)port;
  void init_mem();
  init_mem();
  /* Perform ISA dependent initialization. */
  init_isa();
}
