#include "trace.h"
#include "elf_sym.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

TraceConfig g_trace_cfg = {
  .mtrace = false,
  .mtrace_start = 0,
  .mtrace_end = 0xffffffffu,
  .ftrace = false,
  .iringbuf = false,
  .iringbuf_dump = false,
  .itrace_log = true,
  .detect_loop = false,
  .elf_path = NULL,
};

#ifndef CONFIG_TARGET_SHARE
extern FILE *log_fp;
extern uint64_t g_nr_guest_inst;

static vaddr_t g_cur_pc = 0;

/* Last guest store tracking for DiffTest per-store memory readback */
static bool g_last_store_valid = false;
static paddr_t g_last_store_addr = 0;
static int g_last_store_len = 0;
static word_t g_last_store_data = 0;

/* 16-entry circular buffer for recent instructions */
#define IRING_CAP 16
typedef struct {
  uint64_t seq;
  vaddr_t pc;
  uint32_t inst;
  char disasm[96];
} IringEntry;

static IringEntry g_iring[IRING_CAP];
static size_t g_iring_head = 0;
static size_t g_iring_count = 0;

/* ftrace state */
#define FTRACE_STACK_CAP 1024
static ElfSymTable g_syms = {0};
static bool g_syms_loaded = false;
static struct {
  const char *name;
  vaddr_t return_pc;
} g_call_stack[FTRACE_STACK_CAP];
static size_t g_call_depth = 0;

static uint64_t g_cnt_mtrace = 0;
static uint64_t g_cnt_ftrace_calls = 0;
static uint64_t g_cnt_ftrace_rets = 0;
static uint64_t g_cnt_ftrace_tails = 0;
static uint64_t g_cnt_ftrace_mismatches = 0;

static FILE *trace_fp(void) {
  return log_fp != NULL ? log_fp : stdout;
}

void trace_set_current_pc(vaddr_t pc) {
  g_cur_pc = pc;
}

void trace_clear_last_store(void) {
  g_last_store_valid = false;
}

void trace_record_last_store(paddr_t addr, int len, word_t data) {
  g_last_store_valid = true;
  g_last_store_addr = addr;
  g_last_store_len = len;
  g_last_store_data = data;
}

bool trace_take_last_store(paddr_t *addr, int *len, word_t *data) {
  if (!g_last_store_valid) return false;
  *addr = g_last_store_addr;
  *len = g_last_store_len;
  *data = g_last_store_data;
  g_last_store_valid = false;
  return true;
}

int trace_ftrace_init(const char *elf_path) {
  if (elf_path == NULL || elf_path[0] == '\0') {
    fprintf(stderr, "ftrace error: --ftrace requires --elf=FILE\n");
    return -1;
  }
  char err[256] = {0};
  if (elf_sym_load(&g_syms, elf_path, err, sizeof(err)) != 0) {
    fprintf(stderr, "ftrace error: failed to load ELF '%s': %s\n", elf_path, err);
    return -1;
  }
  g_syms_loaded = true;
  g_call_depth = 0;
  return 0;
}

void trace_ftrace_free(void) {
  if (g_syms_loaded) {
    elf_sym_free(&g_syms);
    g_syms_loaded = false;
  }
  g_call_depth = 0;
}

static const char *sym_name_or_unknown(uint32_t addr, char *tmp, size_t len) {
  const ElfFuncSym *f = elf_sym_find(&g_syms, addr);
  if (f != NULL && f->name != NULL) return f->name;
  snprintf(tmp, len, "<unknown@0x%08x>", addr);
  return tmp;
}

void trace_mtrace_record(bool is_write, paddr_t addr, int len, word_t data) {
  if (!g_trace_cfg.mtrace) return;
  uint64_t end = (uint64_t)addr + (uint64_t)(len > 0 ? len - 1 : 0);
  if (end < (uint64_t)g_trace_cfg.mtrace_start || (uint64_t)addr > (uint64_t)g_trace_cfg.mtrace_end) {
    return;
  }
  FILE *fp = trace_fp();
  fprintf(fp, "[mtrace] #%" PRIu64 " pc=" FMT_WORD " %c addr=" FMT_PADDR " len=%d data=" FMT_WORD "\n",
          g_nr_guest_inst + 1, g_cur_pc, is_write ? 'W' : 'R', addr, len, data);
  g_cnt_mtrace++;
}

void trace_iringbuf_push(uint64_t seq, vaddr_t pc, uint32_t inst, const char *disasm) {
  if (!g_trace_cfg.iringbuf) return;
  IringEntry *e = &g_iring[g_iring_head];
  e->seq = seq;
  e->pc = pc;
  e->inst = inst;
  if (disasm != NULL) {
    snprintf(e->disasm, sizeof(e->disasm), "%s", disasm);
  } else {
    snprintf(e->disasm, sizeof(e->disasm), ".word 0x%08x", inst);
  }
  g_iring_head = (g_iring_head + 1) % IRING_CAP;
  if (g_iring_count < IRING_CAP) g_iring_count++;
}

void trace_iringbuf_dump(vaddr_t highlight_pc, bool has_highlight) {
  if (!g_trace_cfg.iringbuf || g_iring_count == 0) return;
  FILE *fp = trace_fp();
  fprintf(fp, "--- iringbuf (last %zu instructions) ---\n", g_iring_count);
  printf("--- iringbuf (last %zu instructions) ---\n", g_iring_count);
  size_t start = (g_iring_count == IRING_CAP) ? g_iring_head : 0;
  for (size_t i = 0; i < g_iring_count; i++) {
    const IringEntry *e = &g_iring[(start + i) % IRING_CAP];
    bool mark = has_highlight && (e->pc == highlight_pc) && (i + 1 == g_iring_count);
    fprintf(fp, "  %s #%" PRIu64 " " FMT_WORD ": %08x  %s\n",
            mark ? "-->" : "   ", e->seq, e->pc, e->inst, e->disasm);
    printf("  %s #%" PRIu64 " " FMT_WORD ": %08x  %s\n",
           mark ? "-->" : "   ", e->seq, e->pc, e->inst, e->disasm);
  }
}

static bool is_link_reg(uint32_t r) {
  return r == 1 || r == 5;
}

void trace_ftrace_step(vaddr_t pc, vaddr_t dnpc, uint32_t inst) {
  if (!g_trace_cfg.ftrace || !g_syms_loaded) return;
  uint32_t opcode = inst & 0x7fu;
  uint32_t rd     = (inst >> 7) & 0x1fu;
  uint32_t funct3 = (inst >> 12) & 0x7u;
  uint32_t rs1    = (inst >> 15) & 0x1fu;

  char src_buf[32], dst_buf[32];
  FILE *fp = trace_fp();

  if (opcode == 0x6fu) { /* JAL */
    if (is_link_reg(rd)) {
      const char *dst = sym_name_or_unknown(dnpc, dst_buf, sizeof(dst_buf));
      int indent = (int)(g_call_depth < 32 ? g_call_depth * 2 : 64);
      fprintf(fp, "[ftrace] " FMT_WORD ": %*scall [%s@" FMT_WORD "]\n", pc, indent, "", dst, dnpc);
      if (g_call_depth < FTRACE_STACK_CAP) {
        const ElfFuncSym *f = elf_sym_find(&g_syms, dnpc);
        g_call_stack[g_call_depth].name = f ? f->name : NULL;
        g_call_stack[g_call_depth].return_pc = pc + 4;
        g_call_depth++;
      }
      g_cnt_ftrace_calls++;
    } else if (rd == 0) {
      const ElfFuncSym *sf = elf_sym_find(&g_syms, pc);
      const ElfFuncSym *df = elf_sym_find(&g_syms, dnpc);
      if (sf != df) {
        const char *src = sym_name_or_unknown(pc, src_buf, sizeof(src_buf));
        const char *dst = sym_name_or_unknown(dnpc, dst_buf, sizeof(dst_buf));
        int indent = (int)(g_call_depth < 32 ? g_call_depth * 2 : 64);
        fprintf(fp, "[ftrace] " FMT_WORD ": %*stail [%s -> %s@" FMT_WORD "]\n",
                pc, indent, "", src, dst, dnpc);
        // A tail jump inherits the caller's return address.
        if (g_call_depth) g_call_stack[g_call_depth - 1].name = df ? df->name : NULL;
        g_cnt_ftrace_tails++;
      }
    }
  } else if (opcode == 0x67u && funct3 == 0) { /* JALR */
    bool rd_link = is_link_reg(rd);
    bool rs1_link = is_link_reg(rs1);
    if (!rd_link && rs1_link) {
      const ElfFuncSym *sf = elf_sym_find(&g_syms, pc);
      const char *from = sym_name_or_unknown(pc, src_buf, sizeof(src_buf));
      if (g_call_depth == 0) {
        g_cnt_ftrace_mismatches++;
        fprintf(fp, "[ftrace] " FMT_WORD ": ret [%s] (stack underflow)\n", pc, from);
      } else {
        g_call_depth--;
        const char *exp = g_call_stack[g_call_depth].name;
        vaddr_t expected_pc = g_call_stack[g_call_depth].return_pc;
        int indent = (int)(g_call_depth < 32 ? g_call_depth * 2 : 64);
        bool match = (exp == NULL && sf == NULL) ||
                     (exp != NULL && sf != NULL && sf->name != NULL && strcmp(exp, sf->name) == 0);
        if (!match || expected_pc != dnpc) {
          g_cnt_ftrace_mismatches++;
          fprintf(fp, "[ftrace] " FMT_WORD ": %*sret [%s] (mismatch: expected %s@" FMT_WORD ", got " FMT_WORD ")\n",
                  pc, indent, "", from, exp != NULL ? exp : "<unknown>", expected_pc, dnpc);
        } else {
          fprintf(fp, "[ftrace] " FMT_WORD ": %*sret [%s]\n", pc, indent, "", from);
        }
      }
      g_cnt_ftrace_rets++;
    } else if (rd_link) {
      const char *dst = sym_name_or_unknown(dnpc, dst_buf, sizeof(dst_buf));
      int indent = (int)(g_call_depth < 32 ? g_call_depth * 2 : 64);
      fprintf(fp, "[ftrace] " FMT_WORD ": %*scall_ind [%s@" FMT_WORD "]\n", pc, indent, "", dst, dnpc);
      if (g_call_depth < FTRACE_STACK_CAP) {
        const ElfFuncSym *f = elf_sym_find(&g_syms, dnpc);
        g_call_stack[g_call_depth].name = f ? f->name : NULL;
        g_call_stack[g_call_depth].return_pc = pc + 4;
        g_call_depth++;
      }
      g_cnt_ftrace_calls++;
    }
  }
}

void trace_print_summary(void) {
  if (g_trace_cfg.mtrace || g_trace_cfg.ftrace) {
    printf("TRACE: mtrace=%" PRIu64 " ftrace_calls=%" PRIu64 " ftrace_rets=%" PRIu64
           " ftrace_tails=%" PRIu64 " ftrace_mismatches=%" PRIu64 "\n",
           g_cnt_mtrace, g_cnt_ftrace_calls, g_cnt_ftrace_rets,
           g_cnt_ftrace_tails, g_cnt_ftrace_mismatches);
  }
}

#else /* CONFIG_TARGET_SHARE */
void trace_set_current_pc(vaddr_t pc) { (void)pc; }
int  trace_ftrace_init(const char *elf_path) { (void)elf_path; return 0; }
void trace_ftrace_free(void) {}
void trace_mtrace_record(bool is_write, paddr_t addr, int len, word_t data) {
  (void)is_write; (void)addr; (void)len; (void)data;
}
void trace_iringbuf_push(uint64_t seq, vaddr_t pc, uint32_t inst, const char *disasm) {
  (void)seq; (void)pc; (void)inst; (void)disasm;
}
void trace_iringbuf_dump(vaddr_t highlight_pc, bool has_highlight) {
  (void)highlight_pc; (void)has_highlight;
}
void trace_ftrace_step(vaddr_t pc, vaddr_t dnpc, uint32_t inst) {
  (void)pc; (void)dnpc; (void)inst;
}
void trace_print_summary(void) {}
void trace_clear_last_store(void) {}
void trace_record_last_store(paddr_t addr, int len, word_t data) {
  (void)addr; (void)len; (void)data;
}
bool trace_take_last_store(paddr_t *addr, int *len, word_t *data) {
  (void)addr; (void)len; (void)data; return false;
}
#endif
