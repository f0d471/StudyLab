#include "sdb.hpp"

#include <cctype>
#include <cerrno>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <sstream>

bool Sdb::check_watchpoints(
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

int Sdb::run_sdb_command(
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
