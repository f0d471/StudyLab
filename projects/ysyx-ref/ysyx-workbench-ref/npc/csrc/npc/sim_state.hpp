#ifndef NPC_SIM_STATE_HPP
#define NPC_SIM_STATE_HPP

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

struct CommitSnap {
  bool valid = false;
  bool trap = false;
  bool fault = false;
  uint32_t pc = 0;
  uint32_t inst = 0;
  uint32_t next_pc = 0;
  bool rd_write = false;
  uint8_t rd_addr = 0;
  uint32_t rd_data = 0;
  bool mem_valid = false;
  bool mem_write = false;
  uint8_t mem_size = 0;
  uint32_t mem_addr = 0;
  uint8_t mem_wmask = 0;
  uint32_t mem_wdata = 0;
  uint32_t mem_rdata = 0;
  uint32_t trap_code = 0;
  uint8_t fault_cause = 0;
  uint32_t fault_addr = 0;
};

enum class StopState {
  RUNNING = 0,
  GOOD_TRAP = 1,
  BAD_TRAP = 2,
  FAULT = 3,
  DIFFTEST_FAIL = 4,
  TIMEOUT = 5,
  USER_QUIT = 6,
  WATCHPOINT = 7,
  HOST_ERROR = 8,
  DEADLOCK = 9
};

enum class ClockMode {
  HOST = 0,
  CYCLE = 1
};

enum class RefMode {
  NONE = 0,
  MINIRV = 1,
  NEMU = 2
};

struct NpcOptions {
  std::string profile = "e5-minirv";
  std::string img_path;
  std::string elf_path;
  std::string fst_path;
  std::string log_path;
  std::string uart_out_path;
  std::string uart_seq;
  std::string ref_so_path;
  std::string capstone_path;
  uint32_t base_addr = 0;
  uint32_t reset_pc = 0;
  uint32_t mem_size = 128u * 1024u * 1024u;
  uint64_t max_cycles = 50000000ULL;
  uint32_t seed = 1;
  bool batch = true;
  bool mmio_enabled = false;
  bool uart_always_ready = false;
  bool uart_stderr = false;
  bool itrace = false;
  bool iringbuf = true;
  bool mtrace = false;
  uint32_t mtrace_start = 0;
  uint32_t mtrace_end = 0xffffffffu;
  bool ftrace = false;
  bool watchpoint = false;
  bool print_digest = false;
  bool test_mid_reset = false;
  uint64_t test_mid_reset_at = 0;
  bool inject_diff_skip = false;
  ClockMode clock_mode = ClockMode::HOST;
  uint64_t freq_hz = 100000000ULL;
  uint64_t timer_offset_us = 0;
  RefMode ref_mode = RefMode::NONE;
  std::vector<std::pair<uint32_t, uint32_t>> check_words;
};

static inline const char *fault_cause_name(uint8_t c) {
  switch (c) {
    case 0: return "none";
    case 1: return "ifetch_fault";
    case 2: return "illegal_or_ecall";
    case 3: return "target_misalign";
    case 4: return "data_misalign";
    case 5: return "load_fault";
    case 6: return "store_fault";
    default: return "unknown";
  }
}

bool parse_args(int argc, char **argv, NpcOptions &opts, std::string &err);

#endif
