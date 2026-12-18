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

#include <cpu/cpu.h>
#include <cpu/decode.h>
#include <cpu/difftest.h>
#include <locale.h>
#include "../utils/trace.h"
#ifdef CONFIG_WATCHPOINT
#include "../monitor/sdb/sdb.h"
#endif

/* The assembly code of instructions executed is only output to the screen
 * when the number of instructions executed is less than this value.
 * This is useful when you use the `si' command.
 * You can modify this value as you want.
 */
#define MAX_INST_TO_PRINT 10

CPU_state cpu = {};
uint64_t g_nr_guest_inst = 0;
static uint64_t g_timer = 0; // unit: us
static bool g_print_step = false;
static uint64_t g_same_pc_count = 0;
static vaddr_t g_last_pc = 0xffffffffu;

void device_update();

static void trace_and_difftest(Decode *_this, vaddr_t dnpc) {
#ifdef CONFIG_ITRACE_COND
  if (g_trace_cfg.itrace_log && ITRACE_COND) { log_write("%s\n", _this->logbuf); }
#endif
  if (g_print_step) { IFDEF(CONFIG_ITRACE, puts(_this->logbuf)); }

#ifdef CONFIG_ITRACE
  if (g_trace_cfg.iringbuf) {
    trace_iringbuf_push(g_nr_guest_inst, _this->pc, _this->isa.inst, _this->logbuf);
  }
#else
  if (g_trace_cfg.iringbuf) {
    trace_iringbuf_push(g_nr_guest_inst, _this->pc, _this->isa.inst, NULL);
  }
#endif

  if (g_trace_cfg.ftrace && nemu_state.state == NEMU_RUNNING) {
    trace_ftrace_step(_this->pc, dnpc, _this->isa.inst);
  }

  /* When guest executed ebreak (NEMU_END), verify pre-trap registers with REF
   * instead of stepping Spike into its 0x0 trap vector.
   */
  if (nemu_state.state == NEMU_END) {
    IFDEF(CONFIG_DIFFTEST, difftest_check_ebreak(_this->pc));
  } else if (nemu_state.state == NEMU_RUNNING) {
    IFDEF(CONFIG_DIFFTEST, difftest_step(_this->pc, dnpc));
  }

  if (g_trace_cfg.detect_loop && nemu_state.state == NEMU_RUNNING) {
    if (dnpc == _this->pc || dnpc == g_last_pc) {
      g_same_pc_count++;
      if (g_same_pc_count >= 100000) {
        extern FILE *log_fp;
        printf("Loop heuristic triggered at pc = " FMT_WORD " (repeated %" PRIu64 " times)\n",
            dnpc, g_same_pc_count);
        if (log_fp != NULL && log_fp != stdout) {
          fprintf(log_fp, "Loop heuristic triggered at pc = " FMT_WORD " (repeated %" PRIu64 " times)\n",
              dnpc, g_same_pc_count);
          fflush(log_fp);
        }
        nemu_state.state = NEMU_ABORT;
        nemu_state.halt_pc = _this->pc;
      }
    } else {
      g_same_pc_count = 0;
    }
    g_last_pc = _this->pc;
  }

#ifdef CONFIG_WATCHPOINT
  if (wp_difftest_check(dnpc) && nemu_state.state == NEMU_RUNNING) {
    nemu_state.state = NEMU_STOP;
  }
#endif
}

static void exec_once(Decode *s, vaddr_t pc) {
  s->pc = pc;
  s->snpc = pc;
  trace_set_current_pc(pc);
  trace_clear_last_store();
  isa_exec_once(s);
  cpu.pc = s->dnpc;
#ifdef CONFIG_ITRACE
  if (g_trace_cfg.itrace_log || g_trace_cfg.iringbuf || g_print_step) {
    char *p = s->logbuf;
    p += snprintf(p, sizeof(s->logbuf), FMT_WORD ":", s->pc);
    int ilen = s->snpc - s->pc;
    int i;
    uint8_t *inst = (uint8_t *)&s->isa.inst;
#ifdef CONFIG_ISA_x86
    for (i = 0; i < ilen; i ++) {
#else
    for (i = ilen - 1; i >= 0; i --) {
#endif
      p += snprintf(p, 4, " %02x", inst[i]);
    }
    int ilen_max = MUXDEF(CONFIG_ISA_x86, 8, 4);
    int space_len = ilen_max - ilen;
    if (space_len < 0) space_len = 0;
    space_len = space_len * 3 + 1;
    memset(p, ' ', space_len);
    p += space_len;

    void disassemble(char *str, int size, uint64_t pc, uint8_t *code, int nbyte);
    disassemble(p, s->logbuf + sizeof(s->logbuf) - p,
        MUXDEF(CONFIG_ISA_x86, s->snpc, s->pc), (uint8_t *)&s->isa.inst, ilen);
  } else {
    s->logbuf[0] = '\0';
  }
#endif
}

static void execute(uint64_t n) {
  Decode s;
  for (;n > 0; n --) {
    exec_once(&s, cpu.pc);
    g_nr_guest_inst ++;
    trace_and_difftest(&s, cpu.pc);
    if (nemu_state.state != NEMU_RUNNING) break;
    IFDEF(CONFIG_DEVICE, device_update());
  }
}

static void statistic() {
  IFNDEF(CONFIG_TARGET_AM, setlocale(LC_NUMERIC, ""));
#define NUMBERIC_FMT MUXDEF(CONFIG_TARGET_AM, "%", "%'") PRIu64
  Log("host time spent = " NUMBERIC_FMT " us", g_timer);
  Log("total guest instructions = " NUMBERIC_FMT, g_nr_guest_inst);
  if (g_timer > 0) Log("simulation frequency = " NUMBERIC_FMT " inst/s", g_nr_guest_inst * 1000000 / g_timer);
  else Log("Finish running in less than 1 us and can not calculate the simulation frequency");
}

void assert_fail_msg() {
  isa_reg_display();
  statistic();
}

/* Simulate how the CPU works. */
void cpu_exec(uint64_t n) {
  g_print_step = (n < MAX_INST_TO_PRINT);
  switch (nemu_state.state) {
    case NEMU_END: case NEMU_ABORT: case NEMU_QUIT:
      printf("Program execution has ended. To restart the program, exit NEMU and run again.\n");
      return;
    default: nemu_state.state = NEMU_RUNNING;
  }

  uint64_t timer_start = get_time();

  execute(n);

  uint64_t timer_end = get_time();
  g_timer += timer_end - timer_start;

  switch (nemu_state.state) {
    case NEMU_RUNNING: nemu_state.state = NEMU_STOP; break;

    case NEMU_END: case NEMU_ABORT:
      IFDEF(CONFIG_DIFFTEST, difftest_finalize());
      if (nemu_state.state == NEMU_ABORT || nemu_state.halt_ret != 0 || g_trace_cfg.iringbuf_dump) {
        trace_iringbuf_dump(nemu_state.halt_pc, nemu_state.state == NEMU_ABORT || nemu_state.halt_ret != 0);
      }
      Log("nemu: %s at pc = " FMT_WORD,
          (nemu_state.state == NEMU_ABORT ? ANSI_FMT("ABORT", ANSI_FG_RED) :
           (nemu_state.halt_ret == 0 ? ANSI_FMT("HIT GOOD TRAP", ANSI_FG_GREEN) :
            ANSI_FMT("HIT BAD TRAP", ANSI_FG_RED))),
          nemu_state.halt_pc);
      trace_print_summary();
      // fall through
    case NEMU_QUIT: statistic();
  }
}
