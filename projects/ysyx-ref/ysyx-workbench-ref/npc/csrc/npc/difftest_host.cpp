#include "difftest_host.hpp"

#include <cstdio>
#include <cstring>
#include <dlfcn.h>
#include <sstream>

static constexpr bool kDiffToDut = false;
static constexpr bool kDiffToRef = true;
static constexpr uint8_t kGuardByte = 0xa5u;

DiffTestHost::~DiffTestHost() {
  if (minirv_active_) {
    minirv_free(&minirv_);
    minirv_active_ = false;
  }
  if (dl_handle_ != nullptr) {
    dlclose(dl_handle_);
    dl_handle_ = nullptr;
  }
}

int DiffTestHost::minirv_mmio_read_cb(void *ctx, uint32_t word_addr, uint8_t mask, uint32_t *out_word) {
  DiffTestHost *self = static_cast<DiffTestHost *>(ctx);
  if (!self->cur_mmio_.valid || self->cur_mmio_.is_write) return -1;
  if (self->cur_mmio_.word_addr != word_addr || self->cur_mmio_.mask != mask) return -1;
  *out_word = self->cur_mmio_.data;
  self->mmio_req_matched_ = true;
  return 0;
}

int DiffTestHost::minirv_mmio_write_cb(void *ctx, uint32_t word_addr, uint32_t wdata, uint8_t mask) {
  DiffTestHost *self = static_cast<DiffTestHost *>(ctx);
  if (!self->cur_mmio_.valid || !self->cur_mmio_.is_write) return -1;
  if (self->cur_mmio_.word_addr != word_addr || self->cur_mmio_.mask != mask) return -1;
  if ((self->cur_mmio_.data & 0xffu) != (wdata & 0xffu)) return -1;
  self->mmio_req_matched_ = true;
  return 0;
}

bool DiffTestHost::check_nemu_guards(std::string &diag) const {
  for (int i = 0; i < 64; i++) {
    if (nemu_ctx_.head_guard[i] != kGuardByte || nemu_ctx_.tail_guard[i] != kGuardByte) {
      std::ostringstream oss;
      oss << "NEMU REF context guard canary corrupted at byte " << i;
      diag = oss.str();
      return false;
    }
  }
  return true;
}

bool DiffTestHost::init(const NpcOptions &opts, const MemAndDevices &mem, uint32_t init_pc, std::string &err) {
  mode_ = opts.ref_mode;
  inject_skip_ = opts.inject_diff_skip;
  base_addr_ = mem.base_addr();
  mem_size_ = mem.mem_size();
  compared_insts_ = 0;
  skipped_mmio_ = 0;
  store_checks_ = 0;

  if (mode_ == RefMode::NONE) {
    return true;
  }

  if (mode_ == RefMode::MINIRV) {
    if (minirv_init(&minirv_, base_addr_, mem_size_, init_pc) != 0) {
      err = "failed to initialize minirvEMU REF";
      return false;
    }
    minirv_active_ = true;
    std::memcpy(minirv_.mem, mem.host_ptr(base_addr_), mem_size_);
    minirv_.pc = init_pc;
    minirv_.mmio_read = minirv_mmio_read_cb;
    minirv_.mmio_write = minirv_mmio_write_cb;
    minirv_.mmio_ctx = this;
    return true;
  }

  if (opts.ref_so_path.empty()) {
    err = "--ref-mode=nemu requires --ref-so=<path>";
    return false;
  }
  dl_handle_ = dlopen(opts.ref_so_path.c_str(), RTLD_LAZY);
  if (dl_handle_ == nullptr) {
    err = std::string("dlopen failed for REF SO '") + opts.ref_so_path + "': " + dlerror();
    return false;
  }

  ref_init_       = reinterpret_cast<decltype(ref_init_)>(dlsym(dl_handle_, "difftest_init"));
  ref_memcpy_     = reinterpret_cast<decltype(ref_memcpy_)>(dlsym(dl_handle_, "difftest_memcpy"));
  ref_regcpy_     = reinterpret_cast<decltype(ref_regcpy_)>(dlsym(dl_handle_, "difftest_regcpy"));
  ref_exec_       = reinterpret_cast<decltype(ref_exec_)>(dlsym(dl_handle_, "difftest_exec"));
  ref_raise_intr_ = reinterpret_cast<decltype(ref_raise_intr_)>(dlsym(dl_handle_, "difftest_raise_intr"));
  if (!ref_init_ || !ref_memcpy_ || !ref_regcpy_ || !ref_exec_ || !ref_raise_intr_) {
    err = "missing required difftest_* symbol in REF SO: " + opts.ref_so_path;
    return false;
  }

  // Initialize guarded 32-GPR + PC buffer
  std::memset(nemu_ctx_.head_guard, kGuardByte, sizeof(nemu_ctx_.head_guard));
  std::memset(nemu_ctx_.tail_guard, kGuardByte, sizeof(nemu_ctx_.tail_guard));
  for (int i = 0; i < 16; i++) nemu_ctx_.gpr[i] = 0;
  for (int i = 0; i < 16; i++) {
    high_sentinels_[i] = 0xdead0010u + (uint32_t)i;
    nemu_ctx_.gpr[16 + i] = high_sentinels_[i];
  }
  nemu_ctx_.pc = init_pc;

  ref_init_(0);

  // Copy the entire PMEM so initial BSS/heap zeros match identically too.
  ref_memcpy_(base_addr_, const_cast<uint8_t *>(mem.host_ptr(base_addr_)), mem_size_, kDiffToRef);
  ref_regcpy_(&nemu_ctx_.gpr[0], kDiffToRef);

  // Mandatory read-back spot checks (both memory and registers)
  uint32_t dut_w0 = 0, ref_w0 = 0;
  if (!mem.peek_word(init_pc, dut_w0)) {
    err = "cannot peek init_pc in DUT PMEM";
    return false;
  }
  ref_memcpy_(init_pc, &ref_w0, 4, kDiffToDut);
  if (dut_w0 != ref_w0) {
    std::ostringstream oss;
    oss << std::hex << "REF memcpy round-trip mismatch at 0x" << init_pc
        << ": DUT=0x" << dut_w0 << " REF=0x" << ref_w0;
    err = oss.str();
    return false;
  }

  GuardedNemuCtx rb{};
  std::memset(rb.head_guard, kGuardByte, sizeof(rb.head_guard));
  std::memset(rb.tail_guard, kGuardByte, sizeof(rb.tail_guard));
  ref_regcpy_(&rb.gpr[0], kDiffToDut);
  if (rb.pc != init_pc) {
    std::ostringstream oss;
    oss << std::hex << "REF regcpy round-trip PC mismatch: expected 0x" << init_pc
        << " got 0x" << rb.pc;
    err = oss.str();
    return false;
  }
  for (int i = 0; i < 64; i++) {
    if (rb.head_guard[i] != kGuardByte || rb.tail_guard[i] != kGuardByte) {
      err = "REF regcpy round-trip corrupted guard canary";
      return false;
    }
  }
  for (int i = 0; i < 16; i++) {
    if (rb.gpr[16 + i] != high_sentinels_[i]) {
      err = "REF regcpy round-trip corrupted RV32E high-register sentinel";
      return false;
    }
  }
  return true;
}

bool DiffTestHost::step_and_check(
    const CommitSnap &snap,
    const MmioEvent &mmio,
    const uint32_t post_gpr[16],
    uint32_t post_pc,
    const MemAndDevices &mem,
    std::string &diag) {
  if (mode_ == RefMode::NONE || !snap.valid) {
    return true;
  }
  if (inject_skip_) {
    // Deliberate test-only mutation hook for V10 (zero comparison rejection)
    return true;
  }

  if (mode_ == RefMode::MINIRV) {
    cur_mmio_ = mmio;
    mmio_req_matched_ = false;
    MinirvCommit rc{};
    int st = minirv_step(&minirv_, &rc);
    if (st != MINIRV_RUNNING) {
      std::ostringstream oss;
      oss << "minirvEMU REF stopped unexpectedly (stop=" << st
          << " cause=" << (int)rc.fault_cause << " pc=0x" << std::hex << snap.pc << ")";
      diag = oss.str();
      return false;
    }
    if (mmio.valid && !mmio_req_matched_) {
      std::ostringstream oss;
      oss << std::hex << "MMIO request mismatch vs minirvEMU at pc=0x" << snap.pc
          << " addr=0x" << mmio.word_addr;
      diag = oss.str();
      return false;
    }
    if (rc.pc != snap.pc || rc.inst != snap.inst || rc.next_pc != snap.next_pc || post_pc != minirv_.pc) {
      std::ostringstream oss;
      oss << std::hex << "PC/inst mismatch at pc=0x" << snap.pc
          << " inst=0x" << snap.inst
          << " DUT_next=0x" << post_pc << " REF_next=0x" << minirv_.pc;
      diag = oss.str();
      return false;
    }
    for (int i = 0; i < 16; i++) {
      if (post_gpr[i] != minirv_.gpr[i]) {
        std::ostringstream oss;
        oss << std::hex << "GPR x" << std::dec << i << " mismatch at pc=0x" << std::hex << snap.pc
            << " inst=0x" << snap.inst
            << " DUT=0x" << post_gpr[i] << " REF=0x" << minirv_.gpr[i];
        diag = oss.str();
        return false;
      }
    }
    if (snap.mem_valid && snap.mem_write && !mmio.valid) {
      uint32_t waddr = snap.mem_addr & ~3u;
      uint32_t dut_w = 0, ref_w = 0;
      if (mem.peek_word(waddr, dut_w) && minirv_peek_word(&minirv_, waddr, &ref_w) == 0) {
        if (dut_w != ref_w) {
          std::ostringstream oss;
          oss << std::hex << "Store RAM mismatch at pc=0x" << snap.pc
              << " addr=0x" << waddr << " DUT=0x" << dut_w << " REF=0x" << ref_w;
          diag = oss.str();
          return false;
        }
        store_checks_++;
      }
    }
    compared_insts_++;
    return true;
  }

  // NEMU shared-object REF backend
  if (mmio.valid) {
    // Explicit MMIO whitelist sync: do NOT step REF on device instructions.
    // Sync ONLY pc = next_pc and (for MMIO load) the single destination register.
    if (!MemAndDevices::is_mmio_addr(mmio.word_addr)) {
      diag = "unexpected non-whitelisted MMIO address in DiffTest";
      return false;
    }
    if (snap.mem_write) {
      // Only UART TX byte write allowed
      if (mmio.word_addr != kUartDataAddr || snap.mem_wmask != 0x1u) {
        diag = "invalid MMIO write in DiffTest whitelist";
        return false;
      }
    }
    // Check that non-destination registers match BEFORE syncing
    ref_regcpy_(&nemu_ctx_.gpr[0], kDiffToDut);
    if (!check_nemu_guards(diag)) return false;
    // Decode from REF memory and pre-state, independently of DUT commit fields.
    uint32_t inst = 0;
    if (nemu_ctx_.pc != snap.pc || !mem.in_pmem(snap.pc, 4)) {
      diag = "MMIO pre-PC mismatch";
      return false;
    }
    ref_memcpy_(snap.pc, &inst, 4, kDiffToDut);
    const bool store = (inst & 127) == 0x23;
    const unsigned f3 = (inst >> 12) & 7;
    const unsigned rs1 = (inst >> 15) & 31;
    const unsigned rs2 = (inst >> 20) & 31;
    const unsigned rd = (inst >> 7) & 31;
    const unsigned imm = store ? ((inst >> 25) << 5) | rd : inst >> 20;
    const uint32_t addr = nemu_ctx_.gpr[rs1] + ((imm ^ 2048u) - 2048u);
    const bool uart = addr == kUartStatusAddr;
    const bool timer = addr == kTimerLoAddr || addr == kTimerHiAddr;
    const bool allowed = store ? addr == kUartDataAddr && f3 == 0 :
        (inst & 127) == 3 && ((uart && (f3 == 0 || f3 == 4 || f3 == 2)) ||
                             (timer && f3 == 2));
    const unsigned mask = f3 == 2 ? 15 : 1;
    if (!allowed || inst != snap.inst || rs1 >= 16 || (store ? rs2 : rd) >= 16 ||
        !snap.mem_valid || snap.mem_write != store || mmio.is_write != store ||
        snap.mem_addr != addr || mmio.word_addr != addr || mmio.mask != mask ||
        snap.mem_wmask != mask || snap.mem_size != (f3 & 3) ||
        post_pc != snap.pc + 4 || snap.rd_write != (!store && rd != 0) ||
        (store && (mmio.data != (nemu_ctx_.gpr[rs2] & 255) || snap.mem_wdata != mmio.data)) ||
        (!store && (snap.mem_rdata != mmio.data || (uart && mmio.data > 1) ||
          (rd && (snap.rd_addr != rd || post_gpr[rd] != mmio.data))))) {
      diag = "MMIO request or writeback differs from REF decode";
      return false;
    }
    for (int i = 0; i < 16; i++) {
      if (nemu_ctx_.gpr[16 + i] != high_sentinels_[i]) {
        diag = "RV32E violation: REF high GPR changed across MMIO skip";
        return false;
      }
    }
    for (int i = 0; i < 16; i++) {
      if (snap.rd_write && i == (int)snap.rd_addr) continue;
      if (post_gpr[i] != nemu_ctx_.gpr[i]) {
        std::ostringstream oss;
        oss << std::hex << "MMIO side-effect mismatch on GPR x" << std::dec << i
            << " at pc=0x" << std::hex << snap.pc
            << " DUT=0x" << post_gpr[i] << " REF=0x" << nemu_ctx_.gpr[i];
        diag = oss.str();
        return false;
      }
    }
    if (snap.rd_write && snap.rd_addr != 0 && snap.rd_addr < 16) {
      nemu_ctx_.gpr[rd] = mmio.data;
    }
    nemu_ctx_.pc += 4;
    ref_regcpy_(&nemu_ctx_.gpr[0], kDiffToRef);
    skipped_mmio_++;
    return true;
  }

  // Normal RAM / ALU / control instruction: step NEMU REF once and verify full state.
  ref_exec_(1);
  ref_regcpy_(&nemu_ctx_.gpr[0], kDiffToDut);
  if (!check_nemu_guards(diag)) return false;

  if (nemu_ctx_.pc != post_pc) {
    std::ostringstream oss;
    oss << std::hex << "PC mismatch at pc=0x" << snap.pc << " inst=0x" << snap.inst
        << " DUT_next=0x" << post_pc << " REF_next=0x" << nemu_ctx_.pc;
    diag = oss.str();
    return false;
  }
  for (int i = 0; i < 16; i++) {
    if (post_gpr[i] != nemu_ctx_.gpr[i]) {
      std::ostringstream oss;
      oss << std::hex << "GPR x" << std::dec << i << " mismatch at pc=0x" << std::hex << snap.pc
          << " inst=0x" << snap.inst
          << " DUT=0x" << post_gpr[i] << " REF=0x" << nemu_ctx_.gpr[i];
      diag = oss.str();
      return false;
    }
  }
  for (int i = 0; i < 16; i++) {
    if (nemu_ctx_.gpr[16 + i] != high_sentinels_[i]) {
      std::ostringstream oss;
      oss << std::hex << "RV32E violation: REF high GPR x" << std::dec << (16 + i)
          << " changed at pc=0x" << std::hex << snap.pc
          << " expected=0x" << high_sentinels_[i] << " got=0x" << nemu_ctx_.gpr[16 + i];
      diag = oss.str();
      return false;
    }
  }

  // Store memory verification: read back aligned word + neighbor guard word(s)
  if (snap.mem_valid && snap.mem_write) {
    uint32_t waddr = snap.mem_addr & ~3u;
    uint32_t dut_w = 0, ref_w = 0;
    if (mem.peek_word(waddr, dut_w)) {
      ref_memcpy_(waddr, &ref_w, 4, kDiffToDut);
      if (dut_w != ref_w) {
        std::ostringstream oss;
        oss << std::hex << "Store RAM mismatch at pc=0x" << snap.pc
            << " addr=0x" << waddr << " mask=0x" << (int)snap.mem_wmask
            << " DUT=0x" << dut_w << " REF=0x" << ref_w;
        diag = oss.str();
        return false;
      }
      store_checks_++;
    }
    if (waddr >= base_addr_ + 4u) {
      uint32_t p_dut = 0, p_ref = 0;
      if (mem.peek_word(waddr - 4u, p_dut)) {
        ref_memcpy_(waddr - 4u, &p_ref, 4, kDiffToDut);
        if (p_dut != p_ref) {
          std::ostringstream oss;
          oss << std::hex << "Store neighbor(-4) corruption at pc=0x" << snap.pc
              << " addr=0x" << (waddr - 4u) << " DUT=0x" << p_dut << " REF=0x" << p_ref;
          diag = oss.str();
          return false;
        }
      }
    }
    if (mem.in_pmem(waddr + 4u, 4)) {
      uint32_t n_dut = 0, n_ref = 0;
      if (mem.peek_word(waddr + 4u, n_dut)) {
        ref_memcpy_(waddr + 4u, &n_ref, 4, kDiffToDut);
        if (n_dut != n_ref) {
          std::ostringstream oss;
          oss << std::hex << "Store neighbor(+4) corruption at pc=0x" << snap.pc
              << " addr=0x" << (waddr + 4u) << " DUT=0x" << n_dut << " REF=0x" << n_ref;
          diag = oss.str();
          return false;
        }
      }
    }
  }

  compared_insts_++;
  return true;
}

bool DiffTestHost::finalize_check(std::string &diag) const {
  if (mode_ == RefMode::NONE) return true;
  if (compared_insts_ == 0) {
    diag = "DiffTest enabled but compared_insts == 0 (refusing false pass)";
    return false;
  }
  return true;
}
