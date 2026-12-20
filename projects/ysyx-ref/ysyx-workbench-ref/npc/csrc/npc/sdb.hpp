#pragma once
#include "mem_device.hpp"

inline constexpr const char *kRegNames[16] = {
  "zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
  "s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5"
};

struct Watchpoint {
  int no = 0;
  bool used = false;
  std::string expr;
  uint32_t last_val = 0;
};

class Sdb {
public:
  explicit Sdb(bool enabled) : watchpoint_enabled_(enabled) {
    for (int i = 0; i < kWpCap; i++) wps_[i].no = i;
  }
  bool check_watchpoints(const uint32_t gpr[16], uint32_t pc, const MemAndDevices &mem, std::string &hit_msg);

  // SDB expression evaluator (uses side-effect-free mem.peek_word)
  bool eval_expr(const std::string &expr, const uint32_t gpr[16], uint32_t pc, const MemAndDevices &mem, uint32_t &out, std::string &err) const;

  // Interactive SDB command handler.
  // Returns: 0 = keep waiting for commands, 1 = run N steps (out_steps), -1 = quit
  int run_sdb_command(
      const std::string &line,
      const uint32_t gpr[16],
      uint32_t pc,
      const MemAndDevices &mem,
      uint64_t &out_steps,
      bool &out_run_all);

private:
  bool watchpoint_enabled_;
  // 32-slot watchpoint pool
  static constexpr int kWpCap = 32;
  Watchpoint wps_[kWpCap]{};
};
