#ifndef __YSYX_TRACE_H__
#define __YSYX_TRACE_H__

#include <common.h>

typedef struct {
  bool mtrace;
  paddr_t mtrace_start;
  paddr_t mtrace_end;
  bool ftrace;
  bool iringbuf;
  bool iringbuf_dump;
  bool itrace_log;
  bool detect_loop;
  const char *elf_path;
} TraceConfig;

extern TraceConfig g_trace_cfg;

void trace_set_current_pc(vaddr_t pc);
int  trace_ftrace_init(const char *elf_path);
void trace_ftrace_free(void);

void trace_mtrace_record(bool is_write, paddr_t addr, int len, word_t data);
void trace_iringbuf_push(uint64_t seq, vaddr_t pc, uint32_t inst, const char *disasm);
void trace_iringbuf_dump(vaddr_t highlight_pc, bool has_highlight);
void trace_ftrace_step(vaddr_t pc, vaddr_t dnpc, uint32_t inst);

void trace_print_summary(void);
void trace_clear_last_store(void);
void trace_record_last_store(paddr_t addr, int len, word_t data);
bool trace_take_last_store(paddr_t *addr, int *len, word_t *data);

#endif
