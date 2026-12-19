#include "mem_device.hpp"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <sys/time.h>

static uint64_t host_now_us() {
  struct timeval tv{};
  gettimeofday(&tv, nullptr);
  return (uint64_t)tv.tv_sec * 1000000ULL + (uint64_t)tv.tv_usec;
}

static uint32_t read_le32(const uint8_t *p) {
  return (uint32_t)p[0] |
         ((uint32_t)p[1] << 8) |
         ((uint32_t)p[2] << 16) |
         ((uint32_t)p[3] << 24);
}

bool MemAndDevices::init(const NpcOptions &opts, std::string &err) {
  if (opts.mem_size == 0 || (opts.mem_size & 3u) != 0) {
    err = "PMEM size must be positive and 4-byte aligned";
    return false;
  }
  if ((uint64_t)opts.base_addr + (uint64_t)opts.mem_size > 0x100000000ULL) {
    err = "PMEM address range overflows 32-bit address space";
    return false;
  }
  base_addr_ = opts.base_addr;
  mem_.assign(opts.mem_size, 0);
  mmio_enabled_ = opts.mmio_enabled;
  uart_always_ready_ = opts.uart_always_ready;
  uart_stderr_ = opts.uart_stderr;
  clock_mode_ = opts.clock_mode;
  freq_hz_ = opts.freq_hz > 0 ? opts.freq_hz : 100000000ULL;
  timer_offset_us_ = opts.timer_offset_us;
  start_host_us_ = host_now_us();
  rng_state_ = opts.seed != 0 ? opts.seed : 1u;
  uart_first_poll_ = true;
  latched_uart_status_ = 1;

  uart_seq_.clear();
  uart_seq_pos_ = 0;
  if (!opts.uart_seq.empty()) {
    std::stringstream ss(opts.uart_seq);
    std::string tok;
    while (std::getline(ss, tok, ',')) {
      if (tok == "0") uart_seq_.push_back(0);
      else if (tok == "1") uart_seq_.push_back(1);
      else {
        err = "invalid --uart-seq token (expected comma-separated 0/1): " + tok;
        return false;
      }
    }
  }
  reset_cycle_state();
  return true;
}

bool MemAndDevices::load_image(const std::string &path, uint32_t addr, size_t &loaded_len, std::string &err) {
  std::ifstream ifs(path, std::ios::binary | std::ios::ate);
  if (!ifs.is_open()) {
    err = "cannot open image file: " + path;
    return false;
  }
  std::streamsize sz = ifs.tellg();
  if (sz <= 0) {
    err = "image file is empty or unreadable: " + path;
    return false;
  }
  if ((uint64_t)sz > UINT32_MAX || !in_pmem(addr, (uint32_t)sz)) {
    err = "image exceeds PMEM bounds";
    return false;
  }
  ifs.seekg(0, std::ios::beg);
  uint32_t off = addr - base_addr_;
  if (!ifs.read(reinterpret_cast<char *>(mem_.data() + off), sz)) {
    err = "short read while loading image: " + path;
    return false;
  }
  loaded_len = (size_t)sz;
  return true;
}

void MemAndDevices::reset_cycle_state() {
  side_effect_eval_ = false;
  latched_uart_cycle_ = UINT64_MAX;
  latched_timer_cycle_ = UINT64_MAX;
  last_mmio_ = MmioEvent{};
}

void MemAndDevices::begin_cycle(uint64_t cycle_id, uint64_t non_reset_cycles) {
  (void)cycle_id;
  non_reset_cycles_ = non_reset_cycles;
  last_mmio_ = MmioEvent{};
}

bool MemAndDevices::in_pmem(uint32_t addr, uint32_t len) const {
  if (addr < base_addr_) return false;
  uint32_t off = addr - base_addr_;
  if ((uint64_t)off > (uint64_t)mem_.size()) return false;
  if ((uint64_t)len > (uint64_t)mem_.size() - (uint64_t)off) return false;
  return true;
}

bool MemAndDevices::is_mmio_addr(uint32_t word_addr) {
  return word_addr == kUartDataAddr ||
         word_addr == kUartStatusAddr ||
         word_addr == kTimerLoAddr ||
         word_addr == kTimerHiAddr;
}

bool MemAndDevices::peek_word(uint32_t addr, uint32_t &out_word) const {
  uint32_t aligned = addr & ~3u;
  if (!in_pmem(aligned, 4)) return false;
  out_word = read_le32(mem_.data() + (aligned - base_addr_));
  return true;
}

bool MemAndDevices::peek_bytes(uint32_t addr, void *dst, size_t n) const {
  if (n > UINT32_MAX || !in_pmem(addr, (uint32_t)n)) return false;
  std::memcpy(dst, mem_.data() + (addr - base_addr_), n);
  return true;
}

const uint8_t *MemAndDevices::host_ptr(uint32_t addr) const {
  return mem_.data() + (addr - base_addr_);
}

uint8_t *MemAndDevices::host_ptr_mut(uint32_t addr) {
  return mem_.data() + (addr - base_addr_);
}

uint32_t MemAndDevices::imem_read(uint32_t addr, int &fault) const {
  if ((addr & 3u) != 0 || !in_pmem(addr, 4)) {
    fault = 1;
    return 0;
  }
  fault = 0;
  return read_le32(mem_.data() + (addr - base_addr_));
}

uint32_t MemAndDevices::next_uart_ready() {
  if (uart_always_ready_) return 1;
  if (!uart_seq_.empty()) {
    uint32_t v = uart_seq_[uart_seq_pos_ % uart_seq_.size()];
    uart_seq_pos_++;
    return v;
  }
  if (uart_first_poll_) {
    uart_first_poll_ = false;
    return 1;
  }
  // Deterministic xorshift32 PRNG: ready with probability 1/8.
  uint32_t x = rng_state_;
  x ^= x << 13;
  x ^= x >> 17;
  x ^= x << 5;
  rng_state_ = x;
  return (x & 0x7u) == 0 ? 1u : 0u;
}

uint32_t MemAndDevices::read_uart_status_latched(uint64_t cycle_id) {
  if (latched_uart_cycle_ != cycle_id) {
    latched_uart_cycle_ = cycle_id;
    latched_uart_status_ = next_uart_ready();
    uart_polls_++;
  }
  return latched_uart_status_;
}

uint64_t MemAndDevices::compute_time_us() const {
  if (clock_mode_ == ClockMode::CYCLE) {
    __uint128_t num = (__uint128_t)non_reset_cycles_ * (__uint128_t)1000000ULL;
    return (uint64_t)(num / (__uint128_t)freq_hz_) + timer_offset_us_;
  }
  uint64_t now = host_now_us();
  uint64_t diff = (now >= start_host_us_) ? (now - start_host_us_) : 0;
  return diff + timer_offset_us_;
}

uint64_t MemAndDevices::uart_time_us() const {
  return compute_time_us();
}

uint64_t MemAndDevices::read_timer_latched(uint64_t cycle_id) {
  if (latched_timer_cycle_ != cycle_id) {
    latched_timer_cycle_ = cycle_id;
    latched_timer_us_ = compute_time_us();
  }
  return latched_timer_us_;
}

uint32_t MemAndDevices::dmem_read(uint32_t word_addr, uint8_t mask, uint64_t cycle_id, int &fault) {
  if (in_pmem(word_addr, 4)) {
    fault = 0;
    return read_le32(mem_.data() + (word_addr - base_addr_));
  }
  if (!mmio_enabled_) {
    fault = 1;
    return 0;
  }
  if (word_addr == kUartStatusAddr) {
    if (mask != 0x1u && mask != 0xfu) {
      fault = 1;
      return 0;
    }
    fault = 0;
    if (!side_effect_eval_) {
      return 0;
    }
    uint32_t v = read_uart_status_latched(cycle_id);
    last_mmio_ = MmioEvent{true, false, word_addr, mask, v, cycle_id};
    return v;
  }
  if (word_addr == kTimerLoAddr || word_addr == kTimerHiAddr) {
    if (mask != 0xfu) {
      fault = 1;
      return 0;
    }
    fault = 0;
    if (!side_effect_eval_) {
      return 0;
    }
    uint64_t t = read_timer_latched(cycle_id);
    uint32_t v = (word_addr == kTimerLoAddr) ? (uint32_t)(t & 0xffffffffULL) : (uint32_t)(t >> 32);
    last_mmio_ = MmioEvent{true, false, word_addr, mask, v, cycle_id};
    return v;
  }
  fault = 1;
  return 0;
}

int MemAndDevices::dmem_check_write(uint32_t word_addr, uint32_t wdata, uint8_t mask, uint64_t cycle_id) {
  (void)wdata;
  if (in_pmem(word_addr, 4)) {
    return 0;
  }
  if (!mmio_enabled_) {
    return 1;
  }
  if (word_addr == kUartDataAddr) {
    // UART TX accepts SB low byte (mask=0x1) only when ready.
    if (mask != 0x1u) return 1;
    // Busy check rejects writes whenever UART status is not ready (0),
    // including consecutive unpolled writes after a TX clears ready.
    if (!uart_always_ready_ && latched_uart_status_ == 0) {
      return 1;
    }
    (void)cycle_id;
    return 0;
  }
  // Timer and UART status are read-only; unmapped addresses fault.
  return 1;
}

void MemAndDevices::dmem_write(uint32_t word_addr, uint32_t wdata, uint8_t mask, uint64_t cycle_id) {
  if (in_pmem(word_addr, 4)) {
    uint8_t *dst = mem_.data() + (word_addr - base_addr_);
    for (int lane = 0; lane < 4; lane++) {
      if ((mask >> lane) & 1u) {
        dst[lane] = (uint8_t)((wdata >> (lane * 8)) & 0xffu);
      }
    }
    pmem_writes_++;
    return;
  }
  if (mmio_enabled_ && word_addr == kUartDataAddr && mask == 0x1u) {
    uint8_t ch = (uint8_t)(wdata & 0xffu);
    uart_bytes_.push_back(ch);
    uart_writes_++;
    last_mmio_ = MmioEvent{true, true, word_addr, mask, wdata & 0xffu, cycle_id};
    if (uart_stderr_) {
      fputc(ch, stderr);
      fflush(stderr);
    }
    // Reset latched ready so next TX must poll again if not always-ready.
    if (!uart_always_ready_) {
      latched_uart_status_ = 0;
    }
  }
}

uint64_t MemAndDevices::uart_bytes_hash() const {
  uint64_t h = 14695981039346656037ULL;
  for (uint8_t b : uart_bytes_) {
    h ^= b;
    h *= 1099511628211ULL;
  }
  return h;
}
