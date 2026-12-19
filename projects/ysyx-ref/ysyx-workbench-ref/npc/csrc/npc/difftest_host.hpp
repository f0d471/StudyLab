#ifndef NPC_DIFFTEST_HOST_HPP
#define NPC_DIFFTEST_HOST_HPP

#include <cstdint>
#include <string>
#include "mem_device.hpp"
#include "sim_state.hpp"

extern "C" {
#include "../../emu/minirv_emu.h"
}

class DiffTestHost {
public:
  ~DiffTestHost();

  bool init(const NpcOptions &opts, const MemAndDevices &mem, uint32_t init_pc, std::string &err);
  bool step_and_check(
      const CommitSnap &snap,
      const MmioEvent &mmio,
      const uint32_t post_gpr[16],
      uint32_t post_pc,
      const MemAndDevices &mem,
      std::string &diag);
  bool finalize_check(std::string &diag) const;

  bool enabled() const { return mode_ != RefMode::NONE; }
  RefMode mode() const { return mode_; }
  uint64_t compared_insts() const { return compared_insts_; }
  uint64_t skipped_mmio() const { return skipped_mmio_; }
  uint64_t store_checks() const { return store_checks_; }

private:
  static int minirv_mmio_read_cb(void *ctx, uint32_t word_addr, uint8_t mask, uint32_t *out_word);
  static int minirv_mmio_write_cb(void *ctx, uint32_t word_addr, uint32_t wdata, uint8_t mask);

  bool check_nemu_guards(std::string &diag) const;

  RefMode mode_ = RefMode::NONE;
  bool inject_skip_ = false;
  uint64_t compared_insts_ = 0;
  uint64_t skipped_mmio_ = 0;
  uint64_t store_checks_ = 0;

  // minirvEMU backend
  MinirvEmu minirv_{};
  bool minirv_active_ = false;
  MmioEvent cur_mmio_{};
  bool mmio_req_matched_ = false;

  // NEMU shared-object backend
  void *dl_handle_ = nullptr;
  void (*ref_init_)(int) = nullptr;
  void (*ref_memcpy_)(uint32_t, void *, size_t, bool) = nullptr;
  void (*ref_regcpy_)(void *, bool) = nullptr;
  void (*ref_exec_)(uint64_t) = nullptr;
  void (*ref_raise_intr_)(uint32_t) = nullptr;

  // Guarded 32-GPR + PC context matching RV32IM NEMU CPU_state layout (132 bytes)
  struct alignas(16) GuardedNemuCtx {
    uint8_t head_guard[64];
    uint32_t gpr[32];
    uint32_t pc;
    uint8_t tail_guard[64];
  };
  static_assert(sizeof(uint32_t) * 33 == 132, "RV32IM NEMU CPU_state must be 132 bytes");
  GuardedNemuCtx nemu_ctx_{};
  uint32_t high_sentinels_[16]{};
  uint32_t base_addr_ = 0;
  size_t mem_size_ = 0;
};

#endif
