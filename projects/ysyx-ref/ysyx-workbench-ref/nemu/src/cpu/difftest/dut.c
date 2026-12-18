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

#include <dlfcn.h>

#include <isa.h>
#include <cpu/cpu.h>
#include <memory/paddr.h>
#include <utils.h>
#include <difftest-def.h>
#include "../../utils/trace.h"

void (*ref_difftest_memcpy)(paddr_t addr, void *buf, size_t n, bool direction) = NULL;
void (*ref_difftest_regcpy)(void *dut, bool direction) = NULL;
void (*ref_difftest_exec)(uint64_t n) = NULL;
void (*ref_difftest_raise_intr)(uint64_t NO) = NULL;

#ifdef CONFIG_DIFFTEST

static bool is_skip_ref = false;
static int skip_dut_nr_inst = 0;
static bool difftest_enabled = false;
static uint64_t g_difftest_compared_insts = 0;
static uint64_t g_difftest_skipped_insts = 0;

void difftest_skip_ref() {
  is_skip_ref = true;
  skip_dut_nr_inst = 0;
}

void difftest_skip_dut(int nr_ref, int nr_dut) {
  skip_dut_nr_inst += nr_dut;

  while (nr_ref -- > 0) {
    ref_difftest_exec(1);
  }
}

void init_difftest(char *ref_so_file, long img_size, int port) {
  if (ref_so_file == NULL) {
    panic("CONFIG_DIFFTEST is enabled but no --diff=REF_SO was provided");
  }

  void *handle = dlopen(ref_so_file, RTLD_LAZY);
  if (handle == NULL) {
    panic("dlopen failed for REF SO '%s': %s", ref_so_file, dlerror());
  }

  ref_difftest_memcpy = dlsym(handle, "difftest_memcpy");
  Assert(ref_difftest_memcpy, "missing symbol difftest_memcpy in %s", ref_so_file);

  ref_difftest_regcpy = dlsym(handle, "difftest_regcpy");
  Assert(ref_difftest_regcpy, "missing symbol difftest_regcpy in %s", ref_so_file);

  ref_difftest_exec = dlsym(handle, "difftest_exec");
  Assert(ref_difftest_exec, "missing symbol difftest_exec in %s", ref_so_file);

  ref_difftest_raise_intr = dlsym(handle, "difftest_raise_intr");
  Assert(ref_difftest_raise_intr, "missing symbol difftest_raise_intr in %s", ref_so_file);

  void (*ref_difftest_init)(int) = dlsym(handle, "difftest_init");
  Assert(ref_difftest_init, "missing symbol difftest_init in %s", ref_so_file);

  Log("Differential testing: %s", ANSI_FMT("ON", ANSI_FG_GREEN));
  Log("REF = %s", ref_so_file);

  ref_difftest_init(port);
  ref_difftest_memcpy(RESET_VECTOR, guest_to_host(RESET_VECTOR), (size_t)img_size, DIFFTEST_TO_REF);
  ref_difftest_regcpy(&cpu, DIFFTEST_TO_REF);

  /* Mandatory read-back spot check for both memory and PC */
  uint32_t dut_w0 = 0, ref_w0 = 0;
  Assert(paddr_peek(RESET_VECTOR, 4, &dut_w0), "cannot peek RESET_VECTOR");
  ref_difftest_memcpy(RESET_VECTOR, &ref_w0, 4, DIFFTEST_TO_DUT);
  Assert(dut_w0 == ref_w0,
      "DiffTest init memcpy read-back mismatch at " FMT_PADDR ": DUT=0x%08x REF=0x%08x",
      RESET_VECTOR, dut_w0, ref_w0);

  CPU_state rb = {0};
  ref_difftest_regcpy(&rb, DIFFTEST_TO_DUT);
  Assert(rb.pc == cpu.pc,
      "DiffTest init regcpy read-back PC mismatch: DUT=" FMT_WORD " REF=" FMT_WORD,
      cpu.pc, rb.pc);

  difftest_enabled = true;
  g_difftest_compared_insts = 0;
  g_difftest_skipped_insts = 0;
}

static void checkregs(CPU_state *ref, vaddr_t pc) {
  if (!isa_difftest_checkregs(ref, pc)) {
    nemu_state.state = NEMU_ABORT;
    nemu_state.halt_pc = pc;
    isa_reg_display();
  }
}

bool difftest_check_ebreak(vaddr_t pc) {
  if (!difftest_enabled) return true;
  CPU_state ref_r = {0};
  ref_difftest_regcpy(&ref_r, DIFFTEST_TO_DUT);
  if (ref_r.pc != pc) {
    Log("DiffTest pre-ebreak PC mismatch: REF=" FMT_WORD " DUT=" FMT_WORD, ref_r.pc, pc);
    nemu_state.state = NEMU_ABORT;
    nemu_state.halt_pc = pc;
    return false;
  }
  const int nr_gpr = MUXDEF(CONFIG_RVE, 16, 32);
  for (int i = 0; i < nr_gpr; i++) {
    if (ref_r.gpr[i] != cpu.gpr[i]) {
      Log("DiffTest pre-ebreak GPR x%d mismatch at pc=" FMT_WORD ": REF=" FMT_WORD " DUT=" FMT_WORD,
          i, pc, ref_r.gpr[i], cpu.gpr[i]);
      nemu_state.state = NEMU_ABORT;
      nemu_state.halt_pc = pc;
      return false;
    }
  }
  return true;
}

void difftest_finalize(void) {
  if (!difftest_enabled) return;
  extern FILE *log_fp;
  printf("DIFFTEST: compared=%" PRIu64 " skipped=%" PRIu64 "\n",
      g_difftest_compared_insts, g_difftest_skipped_insts);
  if (log_fp != NULL && log_fp != stdout) {
    fprintf(log_fp, "DIFFTEST: compared=%" PRIu64 " skipped=%" PRIu64 "\n",
        g_difftest_compared_insts, g_difftest_skipped_insts);
    fflush(log_fp);
  }
  if (g_difftest_compared_insts == 0 && nemu_state.state == NEMU_END) {
    Log("DiffTest FAILED: zero instructions compared");
    nemu_state.state = NEMU_ABORT;
  }
}

void difftest_step(vaddr_t pc, vaddr_t npc) {
  if (!difftest_enabled) return;
  CPU_state ref_r = {0};

  paddr_t st_addr = 0;
  int st_len = 0;
  word_t st_data = 0;
  bool had_store = trace_take_last_store(&st_addr, &st_len, &st_data);

  if (skip_dut_nr_inst > 0) {
    ref_difftest_regcpy(&ref_r, DIFFTEST_TO_DUT);
    if (ref_r.pc == npc) {
      skip_dut_nr_inst = 0;
      checkregs(&ref_r, npc);
      return;
    }
    skip_dut_nr_inst --;
    if (skip_dut_nr_inst == 0)
      panic("can not catch up with ref.pc = " FMT_WORD " at pc = " FMT_WORD, ref_r.pc, pc);
    return;
  }

  if (is_skip_ref) {
    ref_difftest_regcpy(&cpu, DIFFTEST_TO_REF);
    is_skip_ref = false;
    g_difftest_skipped_insts++;
    return;
  }

  ref_difftest_exec(1);
  ref_difftest_regcpy(&ref_r, DIFFTEST_TO_DUT);

  checkregs(&ref_r, pc);
  if (nemu_state.state == NEMU_ABORT) return;

  if (had_store && in_pmem(st_addr) && st_len > 0 && st_len <= 8) {
    uint8_t dut_buf[8] = {0};
    uint8_t ref_buf[8] = {0};
    word_t dut_word = 0;
    if (paddr_peek(st_addr, st_len, &dut_word)) {
      memcpy(dut_buf, &dut_word, (size_t)st_len);
      ref_difftest_memcpy(st_addr, ref_buf, (size_t)st_len, DIFFTEST_TO_DUT);
      if (memcmp(dut_buf, ref_buf, (size_t)st_len) != 0) {
        word_t ref_word = 0;
        memcpy(&ref_word, ref_buf, (size_t)st_len);
        Log("DiffTest STORE mismatch at inst pc = " FMT_WORD " addr = " FMT_PADDR
            " len = %d: REF = " FMT_WORD ", DUT = " FMT_WORD,
            pc, st_addr, st_len, ref_word, dut_word);
        nemu_state.state = NEMU_ABORT;
        nemu_state.halt_pc = pc;
        return;
      }
    }
  }

  g_difftest_compared_insts++;
}
#else
void init_difftest(char *ref_so_file, long img_size, int port) { (void)ref_so_file; (void)img_size; (void)port; }
#endif
