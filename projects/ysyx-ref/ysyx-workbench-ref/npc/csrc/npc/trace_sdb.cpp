#include "trace_sdb.hpp"

#include <cctype>
#include <cerrno>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <sstream>

static const char *kRegNames[16] = {
  "zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
  "s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5"
};

TraceAndSdb::~TraceAndSdb() {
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

bool TraceAndSdb::init(const NpcOptions &opts, std::string &err) {
  itrace_ = opts.itrace;
  iringbuf_ = opts.iringbuf;
  mtrace_ = opts.mtrace;
  mtrace_start_ = opts.mtrace_start;
  mtrace_end_ = opts.mtrace_end;
  ftrace_ = opts.ftrace;
  watchpoint_enabled_ = opts.watchpoint;

  for (int i = 0; i < kWpCap; i++) {
    wps_[i].no = i;
    wps_[i].used = false;
  }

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

void TraceAndSdb::disasm_one(uint32_t pc, uint32_t inst, char *buf, size_t len) const {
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

void TraceAndSdb::handle_ftrace(const CommitSnap &snap) {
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
      call_stack_.push_back(target);
      ftrace_calls_++;
    } else if (rd == 0) {
      std::string src = name_of(snap.pc);
      std::string dst = name_of(snap.next_pc);
      if (src != dst) {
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
        std::string top = call_stack_.back();
        call_stack_.pop_back();
        if (top != from) {
          ftrace_mismatches_++;
          fprintf(log_fp_, "[ftrace] 0x%08x: %*sret [%s] (mismatch: expected %s)\n",
                  snap.pc, (int)(call_stack_.size() * 2), "", from.c_str(), top.c_str());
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
      call_stack_.push_back(target);
      ftrace_calls_++;
    }
  }
}

void TraceAndSdb::record_commit(uint64_t seq, const CommitSnap &snap) {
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

void TraceAndSdb::dump_iringbuf(FILE *fp, uint32_t highlight_pc, bool has_highlight) const {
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

// ---------- Expression Evaluator ----------
namespace {
enum TokKind {
  TOK_NUM, TOK_REG, TOK_PLUS, TOK_MINUS, TOK_MUL, TOK_DIV,
  TOK_EQ, TOK_NE, TOK_AND, TOK_LP, TOK_RP, TOK_NEG, TOK_DEREF
};
struct Tok {
  TokKind kind;
  uint32_t val = 0;
};

bool lookup_reg(const std::string &name, const uint32_t gpr[16], uint32_t pc, uint32_t &out) {
  if (name == "pc") { out = pc; return true; }
  if (name == "0" || name == "zero" || name == "x0") { out = 0; return true; }
  for (int i = 1; i < 16; i++) {
    if (name == kRegNames[i]) { out = gpr[i]; return true; }
    if (name == ("x" + std::to_string(i))) { out = gpr[i]; return true; }
  }
  return false;
}

bool tokenize(const std::string &s, const uint32_t gpr[16], uint32_t pc, std::vector<Tok> &out, std::string &err) {
  size_t i = 0;
  while (i < s.size()) {
    if (std::isspace((unsigned char)s[i])) { i++; continue; }
    if (i + 1 < s.size() && s[i] == '=' && s[i + 1] == '=') { out.push_back({TOK_EQ, 0}); i += 2; continue; }
    if (i + 1 < s.size() && s[i] == '!' && s[i + 1] == '=') { out.push_back({TOK_NE, 0}); i += 2; continue; }
    if (i + 1 < s.size() && s[i] == '&' && s[i + 1] == '&') { out.push_back({TOK_AND, 0}); i += 2; continue; }
    if (s[i] == '+') { out.push_back({TOK_PLUS, 0}); i++; continue; }
    if (s[i] == '-') { out.push_back({TOK_MINUS, 0}); i++; continue; }
    if (s[i] == '*') { out.push_back({TOK_MUL, 0}); i++; continue; }
    if (s[i] == '/') { out.push_back({TOK_DIV, 0}); i++; continue; }
    if (s[i] == '(') { out.push_back({TOK_LP, 0}); i++; continue; }
    if (s[i] == ')') { out.push_back({TOK_RP, 0}); i++; continue; }
    if (s[i] == '$') {
      i++;
      size_t st = i;
      while (i < s.size() && (std::isalnum((unsigned char)s[i]) || s[i] == '_')) i++;
      std::string rname = s.substr(st, i - st);
      uint32_t val = 0;
      if (!lookup_reg(rname, gpr, pc, val)) {
        err = "unknown register '$" + rname + "'";
        return false;
      }
      out.push_back({TOK_REG, val});
      continue;
    }
    if (std::isdigit((unsigned char)s[i])) {
      errno = 0;
      char *end = nullptr;
      unsigned long v = std::strtoul(s.c_str() + i, &end, 0);
      if (errno != 0 || end == s.c_str() + i) {
        err = "invalid integer literal";
        return false;
      }
      out.push_back({TOK_NUM, (uint32_t)v});
      i = (size_t)(end - s.c_str());
      continue;
    }
    err = std::string("unexpected character '") + s[i] + "'";
    return false;
  }
  if (out.empty()) {
    err = "empty expression";
    return false;
  }
  // Disambiguate unary '-' and '*'
  for (size_t k = 0; k < out.size(); k++) {
    bool prev_is_val = (k > 0) && (out[k - 1].kind == TOK_NUM || out[k - 1].kind == TOK_REG || out[k - 1].kind == TOK_RP);
    if (!prev_is_val && out[k].kind == TOK_MINUS) out[k].kind = TOK_NEG;
    if (!prev_is_val && out[k].kind == TOK_MUL) out[k].kind = TOK_DEREF;
  }
  return true;
}

struct Parser {
  const std::vector<Tok> &t;
  const MemAndDevices &mem;
  size_t pos = 0;
  std::string err;

  bool parse_primary(uint32_t &v) {
    if (pos >= t.size()) { err = "unexpected end of expression"; return false; }
    if (t[pos].kind == TOK_NUM || t[pos].kind == TOK_REG) {
      v = t[pos++].val;
      return true;
    }
    if (t[pos].kind == TOK_LP) {
      pos++;
      if (!parse_and(v)) return false;
      if (pos >= t.size() || t[pos].kind != TOK_RP) { err = "missing ')'"; return false; }
      pos++;
      return true;
    }
    err = "expected value or '('";
    return false;
  }

  bool parse_unary(uint32_t &v) {
    if (pos < t.size() && t[pos].kind == TOK_NEG) {
      pos++;
      uint32_t inner = 0;
      if (!parse_unary(inner)) return false;
      v = 0u - inner;
      return true;
    }
    if (pos < t.size() && t[pos].kind == TOK_DEREF) {
      pos++;
      uint32_t addr = 0;
      if (!parse_unary(addr)) return false;
      if ((addr & 3u) != 0 || !mem.peek_word(addr, v)) {
        std::ostringstream oss;
        oss << std::hex << "invalid dereference address 0x" << addr;
        err = oss.str();
        return false;
      }
      return true;
    }
    return parse_primary(v);
  }

  bool parse_mul(uint32_t &v) {
    if (!parse_unary(v)) return false;
    while (pos < t.size() && (t[pos].kind == TOK_MUL || t[pos].kind == TOK_DIV)) {
      TokKind op = t[pos++].kind;
      uint32_t rhs = 0;
      if (!parse_unary(rhs)) return false;
      if (op == TOK_MUL) v = v * rhs;
      else {
        if (rhs == 0) { err = "division by zero"; return false; }
        v = v / rhs;
      }
    }
    return true;
  }

  bool parse_add(uint32_t &v) {
    if (!parse_mul(v)) return false;
    while (pos < t.size() && (t[pos].kind == TOK_PLUS || t[pos].kind == TOK_MINUS)) {
      TokKind op = t[pos++].kind;
      uint32_t rhs = 0;
      if (!parse_mul(rhs)) return false;
      v = (op == TOK_PLUS) ? (v + rhs) : (v - rhs);
    }
    return true;
  }

  bool parse_eq(uint32_t &v) {
    if (!parse_add(v)) return false;
    while (pos < t.size() && (t[pos].kind == TOK_EQ || t[pos].kind == TOK_NE)) {
      TokKind op = t[pos++].kind;
      uint32_t rhs = 0;
      if (!parse_add(rhs)) return false;
      v = (op == TOK_EQ) ? (v == rhs ? 1u : 0u) : (v != rhs ? 1u : 0u);
    }
    return true;
  }

  bool parse_and(uint32_t &v) {
    if (!parse_eq(v)) return false;
    while (pos < t.size() && t[pos].kind == TOK_AND) {
      pos++;
      if (v == 0) {
        // Short-circuit: parse syntax without dereferencing side effects
        int depth = 0;
        while (pos < t.size()) {
          if (t[pos].kind == TOK_LP) depth++;
          else if (t[pos].kind == TOK_RP) {
            if (depth == 0) break;
            depth--;
          } else if (depth == 0 && t[pos].kind == TOK_AND) break;
          pos++;
        }
        v = 0;
      } else {
        uint32_t rhs = 0;
        if (!parse_eq(rhs)) return false;
        v = (v != 0 && rhs != 0) ? 1u : 0u;
      }
    }
    return true;
  }
};
} // namespace

bool TraceAndSdb::eval_expr(
    const std::string &expr,
    const uint32_t gpr[16],
    uint32_t pc,
    const MemAndDevices &mem,
    uint32_t &out,
    std::string &err) const {
  std::vector<Tok> toks;
  if (!tokenize(expr, gpr, pc, toks, err)) return false;
  Parser p{toks, mem, 0, {}};
  if (!p.parse_and(out)) { err = p.err; return false; }
  if (p.pos != toks.size()) { err = "trailing tokens in expression"; return false; }
  return true;
}

bool TraceAndSdb::check_watchpoints(
    const uint32_t gpr[16],
    uint32_t pc,
    const MemAndDevices &mem,
    std::string &hit_msg) {
  if (!watchpoint_enabled_) return false;
  for (int i = 0; i < kWpCap; i++) {
    if (!wps_[i].used) continue;
    uint32_t val = 0;
    std::string err;
    if (!eval_expr(wps_[i].expr, gpr, pc, mem, val, err)) continue;
    if (val != wps_[i].last_val) {
      std::ostringstream oss;
      oss << "Watchpoint " << wps_[i].no << ": " << wps_[i].expr
          << std::hex << " changed 0x" << wps_[i].last_val << " -> 0x" << val
          << " at pc=0x" << pc;
      wps_[i].last_val = val;
      hit_msg = oss.str();
      return true;
    }
  }
  return false;
}

int TraceAndSdb::run_sdb_command(
    const std::string &raw,
    const uint32_t gpr[16],
    uint32_t pc,
    const MemAndDevices &mem,
    uint64_t &out_steps,
    bool &out_run_all) {
  out_steps = 0;
  out_run_all = false;
  size_t s = raw.find_first_not_of(" \t\r\n");
  if (s == std::string::npos) return 0;
  size_t e = raw.find_last_not_of(" \t\r\n");
  std::string line = raw.substr(s, e - s + 1);

  std::string cmd, args;
  size_t sp = line.find_first_of(" \t");
  if (sp == std::string::npos) {
    cmd = line;
  } else {
    cmd = line.substr(0, sp);
    size_t as = line.find_first_not_of(" \t", sp);
    if (as != std::string::npos) args = line.substr(as);
  }

  if (cmd == "c") {
    out_run_all = true;
    return 1;
  }
  if (cmd == "q") {
    return -1;
  }
  if (cmd == "si") {
    if (args.empty()) {
      out_steps = 1;
      return 1;
    }
    errno = 0;
    char *end = nullptr;
    unsigned long long n = std::strtoull(args.c_str(), &end, 10);
    while (end && *end == ' ') end++;
    if (errno == ERANGE || end == args.c_str() || *end != '\0' || args[0] == '-' || n == 0) {
      printf("Usage: si [N] (N must be a positive integer)\n");
      return 0;
    }
    out_steps = (uint64_t)n;
    return 1;
  }
  if (cmd == "info") {
    if (args == "r") {
      for (int i = 0; i < 16; i++) {
        printf("%-4s  0x%08x  %u\n", kRegNames[i], gpr[i], gpr[i]);
      }
      printf("%-4s  0x%08x  %u\n", "pc", pc, pc);
    } else if (args == "w") {
      int cnt = 0;
      for (int i = 0; i < kWpCap; i++) {
        if (wps_[i].used) {
          printf("wp %d: %s (val=0x%08x)\n", wps_[i].no, wps_[i].expr.c_str(), wps_[i].last_val);
          cnt++;
        }
      }
      if (cnt == 0) printf("No active watchpoints.\n");
    } else {
      printf("Usage: info r | info w\n");
    }
    return 0;
  }
  if (cmd == "x") {
    size_t asp = args.find_first_of(" \t");
    if (asp == std::string::npos) { printf("Usage: x N EXPR\n"); return 0; }
    std::string n_s = args.substr(0, asp);
    size_t es = args.find_first_not_of(" \t", asp);
    if (es == std::string::npos) { printf("Usage: x N EXPR\n"); return 0; }
    std::string expr = args.substr(es);
    errno = 0;
    char *end = nullptr;
    long n = std::strtol(n_s.c_str(), &end, 10);
    if (errno == ERANGE || end == n_s.c_str() || *end != '\0' || n <= 0 || n > 1024) {
      printf("Invalid word count '%s'\n", n_s.c_str());
      return 0;
    }
    uint32_t addr = 0;
    std::string err;
    if (!eval_expr(expr, gpr, pc, mem, addr, err)) {
      printf("Expression error: %s\n", err.c_str());
      return 0;
    }
    for (long i = 0; i < n; i++) {
      uint32_t a = addr + (uint32_t)(i * 4);
      uint32_t w = 0;
      if (!mem.peek_word(a, w)) {
        printf("0x%08x: <out of bounds>\n", a);
        break;
      }
      printf("0x%08x: 0x%08x\n", a, w);
    }
    return 0;
  }
  if (cmd == "p") {
    uint32_t v = 0;
    std::string err;
    if (!eval_expr(args, gpr, pc, mem, v, err)) {
      printf("Expression error: %s\n", err.c_str());
      return 0;
    }
    printf("0x%08x (%u)\n", v, v);
    return 0;
  }
  if (cmd == "w") {
    if (args.empty()) { printf("Usage: w EXPR\n"); return 0; }
    uint32_t v = 0;
    std::string err;
    if (!eval_expr(args, gpr, pc, mem, v, err)) {
      printf("Expression error: %s\n", err.c_str());
      return 0;
    }
    for (int i = 0; i < kWpCap; i++) {
      if (!wps_[i].used) {
        wps_[i].used = true;
        wps_[i].expr = args;
        wps_[i].last_val = v;
        watchpoint_enabled_ = true;
        printf("Set watchpoint %d: %s = 0x%08x\n", i, args.c_str(), v);
        return 0;
      }
    }
    printf("Watchpoint pool full (max %d)\n", kWpCap);
    return 0;
  }
  if (cmd == "d") {
    errno = 0;
    char *end = nullptr;
    long n = std::strtol(args.c_str(), &end, 10);
    if (errno == ERANGE || end == args.c_str() || *end != '\0' || n < 0 || n >= kWpCap) {
      printf("Usage: d N (0..%d)\n", kWpCap - 1);
      return 0;
    }
    if (!wps_[n].used) {
      printf("Watchpoint %ld not active\n", n);
      return 0;
    }
    wps_[n].used = false;
    wps_[n].expr.clear();
    printf("Deleted watchpoint %ld\n", n);
    return 0;
  }
  printf("Unknown command '%s'\n", cmd.c_str());
  return 0;
}
