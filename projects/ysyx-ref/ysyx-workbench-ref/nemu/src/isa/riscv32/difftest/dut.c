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
#include <cpu/difftest.h>
#include "../local-include/reg.h"

bool isa_difftest_checkregs(CPU_state *ref_r, vaddr_t pc) {
  bool ok = true;
  if (ref_r->pc != cpu.pc) {
    Log("DiffTest PC mismatch at inst pc = " FMT_WORD ": REF next = " FMT_WORD ", DUT next = " FMT_WORD,
        pc, ref_r->pc, cpu.pc);
    ok = false;
  }
  const int nr_gpr = MUXDEF(CONFIG_RVE, 16, 32);
  for (int i = 0; i < nr_gpr; i++) {
    if (ref_r->gpr[i] != cpu.gpr[i]) {
      Log("DiffTest GPR %s (x%d) mismatch at inst pc = " FMT_WORD ": REF = " FMT_WORD ", DUT = " FMT_WORD ", diff = " FMT_WORD,
          reg_name(i), i, pc, ref_r->gpr[i], cpu.gpr[i], ref_r->gpr[i] ^ cpu.gpr[i]);
      ok = false;
      break;
    }
  }
  return ok;
}

void isa_difftest_attach() {
}
