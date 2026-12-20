#include <cerrno>
#include <chrono>
#include <cinttypes>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>

#include "sim_state.hpp"

static bool parse_u32(const char *s, uint32_t &out) {
  errno = 0;
  char *end = nullptr;
  unsigned long v = std::strtoul(s, &end, 0);
  if (errno != 0 || end == s || *end != '\0' || v > 0xfffffffful) return false;
  out = (uint32_t)v;
  return true;
}

static bool parse_u64(const char *s, uint64_t &out) {
  errno = 0;
  char *end = nullptr;
  unsigned long long v = std::strtoull(s, &end, 0);
  if (errno != 0 || end == s || *end != '\0') return false;
  out = (uint64_t)v;
  return true;
}

static void print_usage(const char *prog) {
  fprintf(stderr,
      "Usage: %s [OPTIONS] [IMAGE]\n"
      "  --profile=<e5-minirv|minirv-npc|riscv32e-npc>\n"
      "  --img=<bin>  --elf=<elf>  --base=<addr>  --reset-pc=<addr>  --mem-size=<bytes>\n"
      "  --max-cycles=<N>  --seed=<u32>  --fst=<path>  --log=<path>\n"
      "  --mmio | --no-mmio  --uart-always-ready  --uart-stderr  --uart-seq=<0,1,...>  --uart-out=<path>\n"
      "  --clock-mode=<host|cycle>  --freq-hz=<Hz>  --timer-offset=<us>\n"
      "  --itrace  --no-iringbuf  --mtrace[=START,END]  --ftrace  --watchpoint  --capstone=<so>\n"
      "  --ref-mode=<none|minirv|nemu>  --ref-so=<so>\n"
      "  --batch | --sdb  --print-digest  --check-word=ADDR:VAL\n", prog);
}

bool parse_args(int argc, char **argv, NpcOptions &opts, std::string &err) {
  bool base_set = false, reset_set = false, mem_set = false, mmio_set = false;
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    auto eq = a.find('=');
    std::string key = (eq == std::string::npos) ? a : a.substr(0, eq);
    std::string val = (eq == std::string::npos) ? "" : a.substr(eq + 1);

    if (key == "--help" || key == "-h") { print_usage(argv[0]); exit(0); }
    else if (key == "--profile" && eq != std::string::npos) opts.profile = val;
    else if (key == "--img" && eq != std::string::npos) opts.img_path = val;
    else if (key == "--elf" && eq != std::string::npos) opts.elf_path = val;
    else if (key == "--fst" && eq != std::string::npos) opts.fst_path = val;
    else if (key == "--log" && eq != std::string::npos) opts.log_path = val;
    else if (key == "--uart-out" && eq != std::string::npos) opts.uart_out_path = val;
    else if (key == "--uart-seq" && eq != std::string::npos) opts.uart_seq = val;
    else if (key == "--ref-so" && eq != std::string::npos) opts.ref_so_path = val;
    else if (key == "--capstone" && eq != std::string::npos) opts.capstone_path = val;
    else if (key == "--base" && eq != std::string::npos) {
      if (!parse_u32(val.c_str(), opts.base_addr)) { err = "bad --base"; return false; }
      base_set = true;
    } else if (key == "--reset-pc" && eq != std::string::npos) {
      if (!parse_u32(val.c_str(), opts.reset_pc)) { err = "bad --reset-pc"; return false; }
      reset_set = true;
    } else if (key == "--mem-size" && eq != std::string::npos) {
      if (!parse_u32(val.c_str(), opts.mem_size)) { err = "bad --mem-size"; return false; }
      mem_set = true;
    } else if (key == "--max-cycles" && eq != std::string::npos) {
      if (!parse_u64(val.c_str(), opts.max_cycles)) { err = "bad --max-cycles"; return false; }
    } else if (key == "--seed" && eq != std::string::npos) {
      if (!parse_u32(val.c_str(), opts.seed)) { err = "bad --seed"; return false; }
    } else if (key == "--freq-hz" && eq != std::string::npos) {
      if (!parse_u64(val.c_str(), opts.freq_hz) || opts.freq_hz == 0) { err = "bad --freq-hz"; return false; }
    } else if (key == "--timer-offset" && eq != std::string::npos) {
      if (!parse_u64(val.c_str(), opts.timer_offset_us)) { err = "bad --timer-offset"; return false; }
    } else if (key == "--clock-mode" && eq != std::string::npos) {
      if (val == "host") opts.clock_mode = ClockMode::HOST;
      else if (val == "cycle") opts.clock_mode = ClockMode::CYCLE;
      else { err = "bad --clock-mode (host|cycle)"; return false; }
    } else if (key == "--ref-mode" && eq != std::string::npos) {
      if (val == "none") opts.ref_mode = RefMode::NONE;
      else if (val == "minirv") opts.ref_mode = RefMode::MINIRV;
      else if (val == "nemu") opts.ref_mode = RefMode::NEMU;
      else { err = "bad --ref-mode (none|minirv|nemu)"; return false; }
    } else if (key == "--mmio") { opts.mmio_enabled = true; mmio_set = true; }
    else if (key == "--no-mmio") { opts.mmio_enabled = false; mmio_set = true; }
    else if (key == "--uart-always-ready") opts.uart_always_ready = true;
    else if (key == "--uart-stderr") opts.uart_stderr = true;
    else if (key == "--itrace") opts.itrace = true;
    else if (key == "--no-iringbuf") opts.iringbuf = false;
    else if (key == "--ftrace") opts.ftrace = true;
    else if (key == "--watchpoint") opts.watchpoint = true;
    else if (key == "--mtrace") {
      opts.mtrace = true;
      if (!val.empty()) {
        auto comma = val.find(',');
        if (comma == std::string::npos ||
            !parse_u32(val.substr(0, comma).c_str(), opts.mtrace_start) ||
            !parse_u32(val.substr(comma + 1).c_str(), opts.mtrace_end)) {
          err = "bad --mtrace=START,END";
          return false;
        }
      }
    }
    else if (key == "--batch") opts.batch = true;
    else if (key == "--sdb") opts.batch = false;
    else if (key == "--print-digest") opts.print_digest = true;
    else if (key == "--test-mid-reset-at" && eq != std::string::npos) {
      opts.test_mid_reset = true;
      if (!parse_u64(val.c_str(), opts.test_mid_reset_at)) { err = "bad --test-mid-reset-at"; return false; }
    }
    else if (key == "--check-word" && eq != std::string::npos) {
      auto colon = val.find(':');
      uint32_t addr = 0, exp = 0;
      if (colon == std::string::npos ||
          !parse_u32(val.substr(0, colon).c_str(), addr) ||
          !parse_u32(val.substr(colon + 1).c_str(), exp)) {
        err = "bad --check-word=ADDR:VAL";
        return false;
      }
      opts.check_words.emplace_back(addr, exp);
    }
    else if (key == "--inject-diff-skip") opts.inject_diff_skip = true;
    else if (!a.empty() && a[0] != '-' && opts.img_path.empty()) opts.img_path = a;
    else { err = "unknown option: " + a; return false; }
  }

  // Profile defaults
  if (opts.profile == "e5-minirv") {
    if (!base_set) opts.base_addr = 0x0u;
    if (!reset_set) opts.reset_pc = 0x0u;
    if (!mem_set) opts.mem_size = 1024u * 1024u;
    if (!mmio_set) opts.mmio_enabled = false;
  } else if (opts.profile == "minirv-npc" || opts.profile == "riscv32e-npc") {
    if (!base_set) opts.base_addr = 0x80000000u;
    if (!reset_set) opts.reset_pc = 0x80000000u;
    if (!mem_set) opts.mem_size = 128u * 1024u * 1024u;
    if (!mmio_set) opts.mmio_enabled = true;
  } else {
    err = "unknown profile: " + opts.profile;
    return false;
  }

  if (opts.img_path.empty()) {
    err = "missing IMAGE path";
    return false;
  }
  return true;
}
