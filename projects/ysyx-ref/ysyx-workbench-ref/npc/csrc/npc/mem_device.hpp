#ifndef NPC_MEM_DEVICE_HPP
#define NPC_MEM_DEVICE_HPP

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>
#include "sim_state.hpp"

static constexpr uint32_t kUartDataAddr   = 0x10000000u;
static constexpr uint32_t kUartStatusAddr = 0x10000004u;
static constexpr uint32_t kTimerLoAddr    = 0x20000000u;
static constexpr uint32_t kTimerHiAddr    = 0x20000004u;

struct MmioEvent {
  bool valid = false;
  bool is_write = false;
  uint32_t word_addr = 0;
  uint8_t mask = 0;
  uint32_t data = 0;
  uint64_t cycle_id = 0;
};

class MemAndDevices {
public:
  bool init(const NpcOptions &opts, std::string &err);
  bool load_image(const std::string &path, uint32_t addr, size_t &loaded_len, std::string &err);

  void reset_cycle_state();
  void begin_cycle(uint64_t cycle_id, uint64_t non_reset_cycles);
  void set_side_effect_eval(bool en) { side_effect_eval_ = en; }

  bool in_pmem(uint32_t addr, uint32_t len) const;
  static bool is_mmio_addr(uint32_t word_addr);

  // Side-effect-free host read (for SDB x, expr *, watchpoint, DiffTest).
  bool peek_word(uint32_t addr, uint32_t &out_word) const;
  bool peek_bytes(uint32_t addr, void *dst, size_t n) const;
  const uint8_t *host_ptr(uint32_t addr) const;
  uint8_t *host_ptr_mut(uint32_t addr);

  // Combinational DPI-C handlers (never mutate PMEM or device state!).
  uint32_t imem_read(uint32_t addr, int &fault) const;
  uint32_t dmem_read(uint32_t word_addr, uint8_t mask, uint64_t cycle_id, int &fault);
  int dmem_check_write(uint32_t word_addr, uint32_t wdata, uint8_t mask, uint64_t cycle_id);

  // Rising-edge sole writer.
  void dmem_write(uint32_t word_addr, uint32_t wdata, uint8_t mask, uint64_t cycle_id);

  uint64_t uart_time_us() const;
  uint64_t pmem_write_count() const { return pmem_writes_; }
  uint64_t uart_write_count() const { return uart_writes_; }
  uint64_t uart_poll_count() const { return uart_polls_; }
  const std::vector<uint8_t> &uart_bytes() const { return uart_bytes_; }
  const MmioEvent &last_mmio() const { return last_mmio_; }
  void clear_last_mmio() { last_mmio_ = MmioEvent{}; }

  uint64_t uart_bytes_hash() const;
  uint32_t base_addr() const { return base_addr_; }
  size_t mem_size() const { return mem_.size(); }

private:
  uint32_t next_uart_ready();
  uint32_t read_uart_status_latched(uint64_t cycle_id);
  uint64_t read_timer_latched(uint64_t cycle_id);
  uint64_t compute_time_us() const;

  uint32_t base_addr_ = 0;
  std::vector<uint8_t> mem_;
  bool mmio_enabled_ = false;
  bool side_effect_eval_ = false;
  bool uart_always_ready_ = false;
  bool uart_stderr_ = false;
  ClockMode clock_mode_ = ClockMode::HOST;
  uint64_t freq_hz_ = 100000000ULL;
  uint64_t timer_offset_us_ = 0;
  uint64_t start_host_us_ = 0;
  uint64_t non_reset_cycles_ = 0;

  uint32_t rng_state_ = 1;
  bool uart_first_poll_ = true;
  std::vector<uint8_t> uart_seq_;
  size_t uart_seq_pos_ = 0;

  uint64_t latched_uart_cycle_ = UINT64_MAX;
  uint32_t latched_uart_status_ = 1;

  uint64_t latched_timer_cycle_ = UINT64_MAX;
  uint64_t latched_timer_us_ = 0;

  uint64_t pmem_writes_ = 0;
  uint64_t uart_writes_ = 0;
  uint64_t uart_polls_ = 0;
  std::vector<uint8_t> uart_bytes_;
  MmioEvent last_mmio_{};
};

#endif
