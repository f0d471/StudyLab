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
#include "local-include/reg.h"

#define NR_GPR MUXDEF(CONFIG_RVE, 16, 32)
#define FMT_REG_DEC MUXDEF(CONFIG_ISA64, "%" PRIu64, "%" PRIu32)

const char *regs[] = {
  "$0", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
  "s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5",
  "a6", "a7", "s2", "s3", "s4", "s5", "s6", "s7",
  "s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6"
};

void isa_reg_display() {
  for (int i = 0; i < NR_GPR; i++) {
    printf("%-4s  " FMT_WORD "  " FMT_REG_DEC "\n", reg_name(i), gpr(i), gpr(i));
  }
  printf("%-4s  " FMT_WORD "  " FMT_REG_DEC "\n", "pc", cpu.pc, cpu.pc);
}

word_t isa_reg_str2val(const char *s, bool *success) {
  if (s == NULL) {
    *success = false;
    return 0;
  }

  const char *name = (s[0] == '$') ? s + 1 : s;

  if (strcmp(name, "pc") == 0) {
    *success = true;
    return cpu.pc;
  }

  if (strcmp(name, "0") == 0 || strcmp(name, "$0") == 0 || strcmp(name, "zero") == 0) {
    *success = true;
    return gpr(0);
  }

  for (int i = 1; i < NR_GPR; i++) {
    if (strcmp(name, regs[i]) == 0) {
      *success = true;
      return gpr(i);
    }
  }

  *success = false;
  return 0;
}
