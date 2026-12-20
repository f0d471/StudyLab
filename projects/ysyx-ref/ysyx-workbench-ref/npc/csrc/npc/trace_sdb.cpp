#include "trace_sdb.hpp"

#include <cctype>
#include <cerrno>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <sstream>

Trace::~Trace() {
  if (syms_loaded_) {
    elf_sym_free(&syms_);
    syms_loaded_ = false;
  }
  if (cs_dl_ != nullptr) {
    dlclose(cs_dl_);
    cs_dl_ = nullptr;
  }
  if (owns_log_ && log_fp_ != nullptr) {
    fclose(log_fp_);
    log_fp_ = nullptr;
  }
}

bool Trace::init(const NpcOptions &opts, std::string &err) {
  itrace_ = opts.itrace;
  iringbuf_ = opts.iringbuf;
  mtrace_ = opts.mtrace;
  mtrace_start_ = opts.mtrace_start;
  mtrace_end_ = opts.mtrace_end;
  ftrace_ = opts.ftrace;


  if (!opts.log_path.empty()) {
    log_fp_ = fopen(opts.log_path.c_str(), "w");
    if (log_fp_ == nullptr) {
      err = "cannot open log file: " + opts.log_path;
      return false;
    }
    owns_log_ = true;
  } else {
    log_fp_ = stdout;
  }

  if ((itrace_ || iringbuf_) && !opts.capstone_path.empty()) {
    cs_dl_ = dlopen(opts.capstone_path.c_str(), RTLD_LAZY);
    if (cs_dl_ != nullptr) {
      using CsOpenFn = cs_err (*)(cs_arch, cs_mode, csh *);
      auto cs_open = reinterpret_cast<CsOpenFn>(dlsym(cs_dl_, "cs_open"));
      cs_disasm_ = reinterpret_cast<decltype(cs_disasm_)>(dlsym(cs_dl_, "cs_disasm"));
      cs_free_ = reinterpret_cast<decltype(cs_free_)>(dlsym(cs_dl_, "cs_free"));
      if (cs_open && cs_disasm_ && cs_free_) {
        if (cs_open(CS_ARCH_RISCV, CS_MODE_RISCV32, &cs_handle_) != CS_ERR_OK) {
          cs_disasm_ = nullptr;
          cs_free_ = nullptr;
        }
      } else {
        cs_disasm_ = nullptr;
        cs_free_ = nullptr;
      }
    }
  }

  if (ftrace_) {
    if (opts.elf_path.empty()) {
      err = "--ftrace requires --elf=<path>";
      return false;
    }
    char ebuf[256]{};
    if (elf_sym_load(&syms_, opts.elf_path.c_str(), ebuf, sizeof(ebuf)) != 0) {
      err = std::string("ELF load failed: ") + ebuf;
      return false;
    }
    syms_loaded_ = true;
  }
  return true;
}

void Trace::disasm_one(uint32_t pc, uint32_t inst, char *buf, size_t len) const {
  if (cs_disasm_ != nullptr && cs_free_ != nullptr) {
    uint8_t bytes[4] = {
      (uint8_t)(inst & 0xffu),
      (uint8_t)((inst >> 8) & 0xffu),
      (uint8_t)((inst >> 16) & 0xffu),
      (uint8_t)((inst >> 24) & 0xffu)
    };
    cs_insn *insn_ptr = nullptr;
    size_t cnt = cs_disasm_(cs_handle_, bytes, 4, pc, 1, &insn_ptr);
    if (cnt == 1 && insn_ptr != nullptr) {
      if (insn_ptr->op_str[0] != '\0') {
        snprintf(buf, len, "%s %s", insn_ptr->mnemonic, insn_ptr->op_str);
      } else {
        snprintf(buf, len, "%s", insn_ptr->mnemonic);
      }
      cs_free_(insn_ptr, cnt);
      return;
    }
  }
  snprintf(buf, len, ".word 0x%08x", inst);
}

void Trace::handle_ftrace(const CommitSnap &snap) {
  if (!syms_loaded_ || !snap.valid) return;
  uint32_t inst = snap.inst;
  uint32_t opcode = inst & 0x7fu;
  uint32_t rd = (inst >> 7) & 0x1fu;
  uint32_t rs1 = (inst >> 15) & 0x1fu;
  uint32_t funct3 = (inst >> 12) & 0x7u;

  auto name_of = [&](uint32_t addr) -> std::string {
    const ElfFuncSym *f = elf_sym_find(&syms_, addr);
    if (f != nullptr) return f->name;
    char tmp[32];
    snprintf(tmp, sizeof(tmp), "<unknown@0x%08x>", addr);
    return tmp;
  };

  auto is_link = [](uint32_t r) { return r == 1 || r == 5; };

  if (opcode == 0x6fu) { // JAL
    if (is_link(rd)) {
      std::string target = name_of(snap.next_pc);
      fprintf(log_fp_, "[ftrace] 0x%08x: %*scall [%s@0x%08x]\n",
              snap.pc, (int)(call_stack_.size() * 2), "", target.c_str(), snap.next_pc);
      call_stack_.push_back({target, snap.pc + 4});
      ftrace_calls_++;
    } else if (rd == 0) {
      std::string src = name_of(snap.pc);
      std::string dst = name_of(snap.next_pc);
      if (src != dst) {
        if (!call_stack_.empty()) call_stack_.back().name = dst;
        fprintf(log_fp_, "[ftrace] 0x%08x: %*stail [%s -> %s@0x%08x]\n",
                snap.pc, (int)(call_stack_.size() * 2), "", src.c_str(), dst.c_str(), snap.next_pc);
      }
    }
  } else if (opcode == 0x67u && funct3 == 0) { // JALR
    bool rd_link = is_link(rd);
    bool rs1_link = is_link(rs1);
    if (!rd_link && rs1_link) {
      std::string from = name_of(snap.pc);
      if (call_stack_.empty()) {
        ftrace_mismatches_++;
        fprintf(log_fp_, "[ftrace] 0x%08x: ret [%s] (stack underflow)\n", snap.pc, from.c_str());
      } else {
        auto top = call_stack_.back();
        call_stack_.pop_back();
        if (top.return_pc != snap.next_pc || (top.name != from && from[0] != '<')) {
          ftrace_mismatches_++;
          fprintf(log_fp_, "[ftrace] 0x%08x: %*sret [%s] (mismatch: expected %s@0x%08x got 0x%08x)\n",
                  snap.pc, (int)(call_stack_.size() * 2), "", from.c_str(), top.name.c_str(), top.return_pc, snap.next_pc);
        } else {
          fprintf(log_fp_, "[ftrace] 0x%08x: %*sret [%s]\n",
                  snap.pc, (int)(call_stack_.size() * 2), "", from.c_str());
        }
      }
      ftrace_rets_++;
    } else if (rd_link) {
      std::string target = name_of(snap.next_pc);
      fprintf(log_fp_, "[ftrace] 0x%08x: %*scall_ind [%s@0x%08x]\n",
              snap.pc, (int)(call_stack_.size() * 2), "", target.c_str(), snap.next_pc);
      call_stack_.push_back({target, snap.pc + 4});
      ftrace_calls_++;
    }
  }
}

void Trace::record_commit(uint64_t seq, const CommitSnap &snap) {
  if (!snap.valid && !snap.trap && !snap.fault) return;

  char dis[96]{};
  if (itrace_ || iringbuf_) {
    if (snap.inst != 0) disasm_one(snap.pc, snap.inst, dis, sizeof(dis));
    else snprintf(dis, sizeof(dis), "<ifetch-fault>");
  }

  if (iringbuf_) {
    IringEntry &e = iring_[iring_head_];
    e.seq = seq;
    e.pc = snap.pc;
    e.inst = snap.inst;
    std::memcpy(e.disasm, dis, sizeof(e.disasm));
    iring_head_ = (iring_head_ + 1) % kIringCap;
    if (iring_count_ < kIringCap) iring_count_++;
  }

  if (itrace_) {
    fprintf(log_fp_, "[itrace] #%llu 0x%08x: %08x  %s -> next=0x%08x\n",
            (unsigned long long)seq, snap.pc, snap.inst, dis, snap.next_pc);
    itrace_events_++;
  }

  if (mtrace_ && snap.valid && snap.mem_valid) {
    uint32_t len = (snap.mem_size == 0) ? 1u : (snap.mem_size == 1 ? 2u : 4u);
    uint64_t end = (uint64_t)snap.mem_addr + len - 1u;
    if (end >= mtrace_start_ && snap.mem_addr <= mtrace_end_) {
      uint32_t data = snap.mem_write ? snap.mem_wdata : snap.mem_rdata;
      fprintf(log_fp_, "[mtrace] #%llu pc=0x%08x %c addr=0x%08x len=%u mask=0x%x data=0x%08x\n",
              (unsigned long long)seq, snap.pc, snap.mem_write ? 'W' : 'R',
              snap.mem_addr, len, (unsigned)snap.mem_wmask, data);
      mtrace_events_++;
    }
  }

  if (ftrace_ && snap.valid) {
    handle_ftrace(snap);
  }
}

void Trace::dump_iringbuf(FILE *fp, uint32_t highlight_pc, bool has_highlight) const {
  if (!iringbuf_ || iring_count_ == 0) return;
  fprintf(fp, "--- iringbuf (last %zu instructions) ---\n", iring_count_);
  size_t start = (iring_count_ == kIringCap) ? iring_head_ : 0;
  for (size_t i = 0; i < iring_count_; i++) {
    const IringEntry &e = iring_[(start + i) % kIringCap];
    const char *mark = (has_highlight && e.pc == highlight_pc && i + 1 == iring_count_) ? "-->" : "   ";
    fprintf(fp, "  %s #%llu 0x%08x: %08x  %s\n",
            mark, (unsigned long long)e.seq, e.pc, e.inst, e.disasm);
  }
}
