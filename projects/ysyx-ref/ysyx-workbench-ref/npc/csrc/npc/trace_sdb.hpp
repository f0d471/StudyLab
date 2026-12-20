#ifndef NPC_TRACE_SDB_HPP
#define NPC_TRACE_SDB_HPP

#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>
#include <capstone/capstone.h>
#include "mem_device.hpp"
#include "sim_state.hpp"

extern "C" {
#include "../../../nemu/src/utils/elf_sym.h"
}

struct IringEntry {
  uint64_t seq = 0;
  uint32_t pc = 0;
  uint32_t inst = 0;
  char disasm[96]{};
};

class Trace {
public:
  ~Trace();

  bool init(const NpcOptions &opts, std::string &err);
  void record_commit(uint64_t seq, const CommitSnap &snap);
  void dump_iringbuf(FILE *fp, uint32_t highlight_pc, bool has_highlight) const;
  uint64_t ftrace_calls() const { return ftrace_calls_; }
  uint64_t ftrace_rets() const { return ftrace_rets_; }
  uint64_t ftrace_mismatches() const { return ftrace_mismatches_; }
  uint64_t mtrace_events() const { return mtrace_events_; }
  uint64_t itrace_events() const { return itrace_events_; }

private:
  void disasm_one(uint32_t pc, uint32_t inst, char *buf, size_t len) const;
  void handle_ftrace(const CommitSnap &snap);

  bool itrace_ = false;
  bool iringbuf_ = true;
  bool mtrace_ = false;
  uint32_t mtrace_start_ = 0;
  uint32_t mtrace_end_ = 0xffffffffu;
  bool ftrace_ = false;

  FILE *log_fp_ = nullptr;
  bool owns_log_ = false;

  // Capstone dynamic handles
  void *cs_dl_ = nullptr;
  csh cs_handle_ = 0;
  size_t (*cs_disasm_)(csh, const uint8_t *, size_t, uint64_t, size_t, cs_insn **) = nullptr;
  void (*cs_free_)(cs_insn *, size_t) = nullptr;

  // 16-entry circular buffer
  static constexpr size_t kIringCap = 16;
  IringEntry iring_[kIringCap]{};
  size_t iring_head_ = 0;
  size_t iring_count_ = 0;

  // ftrace state
  ElfSymTable syms_{};
  bool syms_loaded_ = false;
  struct Frame { std::string name; uint32_t return_pc; };
  std::vector<Frame> call_stack_;
  uint64_t ftrace_calls_ = 0;
  uint64_t ftrace_rets_ = 0;
  uint64_t ftrace_mismatches_ = 0;

  uint64_t mtrace_events_ = 0;
  uint64_t itrace_events_ = 0;

};
#endif
