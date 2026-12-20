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

#include "VSimTop.h"
#include "verilated.h"
#include "verilated_fst_c.h"

#include "difftest_host.hpp"
#include "mem_device.hpp"
#include "sim_state.hpp"
#include "trace_sdb.hpp"
#include "sdb.hpp"

// Global pointer solely for DPI-C bridge callbacks (single simulation instance).
static MemAndDevices *g_mem = nullptr;
static uint64_t g_dpi_write_calls = 0;

extern "C" int npc_imem_read(int addr, int *fault) {
  if (g_mem == nullptr) {
    *fault = 1;
    return 0;
  }
  return (int)g_mem->imem_read((uint32_t)addr, *fault);
}

extern "C" int npc_dmem_read(int addr, char mask, unsigned long long cycle_id, int *fault) {
  if (g_mem == nullptr) {
    *fault = 1;
    return 0;
  }
  return (int)g_mem->dmem_read((uint32_t)addr, (uint8_t)mask & 0xfu, (uint64_t)cycle_id, *fault);
}

extern "C" int npc_dmem_check_write(int addr, int wdata, char mask, unsigned long long cycle_id) {
  if (g_mem == nullptr) return 1;
  return g_mem->dmem_check_write((uint32_t)addr, (uint32_t)wdata, (uint8_t)mask & 0xfu, (uint64_t)cycle_id);
}

extern "C" void npc_dmem_write(int addr, int wdata, char mask, unsigned long long cycle_id) {
  if (g_mem == nullptr) return;
  g_dpi_write_calls++;
  g_mem->dmem_write((uint32_t)addr, (uint32_t)wdata, (uint8_t)mask & 0xfu, (uint64_t)cycle_id);
}

static void fnv1a_u32(uint64_t &h, uint32_t v) {
  for (int i = 0; i < 4; i++) {
    h ^= (uint64_t)((v >> (i * 8)) & 0xffu);
    h *= 1099511628211ULL;
  }
}

static void read_gpr(const VSimTop *top, uint32_t gpr[16]) {
  gpr[0]  = top->dbgGpr_0;
  gpr[1]  = top->dbgGpr_1;
  gpr[2]  = top->dbgGpr_2;
  gpr[3]  = top->dbgGpr_3;
  gpr[4]  = top->dbgGpr_4;
  gpr[5]  = top->dbgGpr_5;
  gpr[6]  = top->dbgGpr_6;
  gpr[7]  = top->dbgGpr_7;
  gpr[8]  = top->dbgGpr_8;
  gpr[9]  = top->dbgGpr_9;
  gpr[10] = top->dbgGpr_10;
  gpr[11] = top->dbgGpr_11;
  gpr[12] = top->dbgGpr_12;
  gpr[13] = top->dbgGpr_13;
  gpr[14] = top->dbgGpr_14;
  gpr[15] = top->dbgGpr_15;
}

static CommitSnap read_commit(const VSimTop *top) {
  CommitSnap s;
  s.valid       = top->commit_valid != 0;
  s.trap        = top->commit_trap != 0;
  s.fault       = top->commit_fault != 0;
  s.pc          = top->commit_pc;
  s.inst        = top->commit_inst;
  s.next_pc     = top->commit_nextPc;
  s.rd_write    = top->commit_rdWrite != 0;
  s.rd_addr     = top->commit_rdAddr;
  s.rd_data     = top->commit_rdData;
  s.mem_valid   = top->commit_memValid != 0;
  s.mem_write   = top->commit_memWrite != 0;
  s.mem_size    = top->commit_memSize;
  s.mem_addr    = top->commit_memAddr;
  s.mem_wmask   = top->commit_memWmask;
  s.mem_wdata   = top->commit_memWdata;
  s.mem_rdata   = top->commit_memRdata;
  s.trap_code   = top->commit_trapCode;
  s.fault_cause = top->commit_faultCause;
  s.fault_addr  = top->commit_faultAddr;
  return s;
}

int main(int argc, char **argv) {
  NpcOptions opts;
  std::string err;
  if (!parse_args(argc, argv, opts, err)) {
    fprintf(stderr, "NPC ERROR: %s\n", err.c_str());
    return 2;
  }

  MemAndDevices mem;
  if (!mem.init(opts, err)) {
    fprintf(stderr, "NPC ERROR: %s\n", err.c_str());
    return 2;
  }
  size_t loaded_len = 0;
  if (!mem.load_image(opts.img_path, opts.base_addr, loaded_len, err)) {
    fprintf(stderr, "NPC ERROR: %s\n", err.c_str());
    return 2;
  }
  g_mem = &mem;
  g_dpi_write_calls = 0;

  Trace tracer;
  Sdb sdb(opts.watchpoint);
  if (!tracer.init(opts, err)) {
    fprintf(stderr, "NPC ERROR: %s\n", err.c_str());
    return 2;
  }

  DiffTestHost difftest;
  if (!difftest.init(opts, mem, opts.reset_pc, err)) {
    fprintf(stderr, "NPC ERROR: %s\n", err.c_str());
    return 2;
  }

  VerilatedContext ctx;
  ctx.debug(0);
  ctx.randReset(0);
  ctx.traceEverOn(!opts.fst_path.empty());

  VSimTop top(&ctx);
  VerilatedFstC *tfp = nullptr;
  if (!opts.fst_path.empty()) {
    tfp = new VerilatedFstC;
    top.trace(tfp, 99);
    tfp->open(opts.fst_path.c_str());
  }

  auto tick_time = [&]() {
    if (tfp != nullptr) {
      tfp->dump(ctx.time());
      ctx.timeInc(1);
    }
  };

  // Two-cycle synchronous high-active reset (preserves loaded PMEM image).
  uint64_t cycle_id = 1;
  uint64_t non_reset_cycles = 0;
  uint64_t retired = 0;
  uint64_t commit_digest = 14695981039346656037ULL;
  uint64_t writes_during_reset = 0;

  auto do_reset = [&]() {
    uint64_t w_before = g_dpi_write_calls;
    mem.reset_cycle_state();
    top.reset = 1;
    for (int r = 0; r < 2; r++) {
      top.cycleId = cycle_id++;
      top.clock = 0;
      top.eval();
      tick_time();
      top.clock = 1;
      top.eval();
      tick_time();
    }
    top.clock = 0;
    top.reset = 0;
    top.eval();
    tick_time();
    writes_during_reset += (g_dpi_write_calls - w_before);
  };

  do_reset();

  if (writes_during_reset != 0) {
    fprintf(stderr, "NPC ERROR: memory write occurred during reset!\n");
    if (tfp) { tfp->close(); delete tfp; }
    return 3;
  }

  // Verify initial PC equals reset_pc
  CommitSnap init_snap = read_commit(&top);
  if (bool(top.rv32e) != (opts.profile == "riscv32e-npc") ||
      (init_snap.pc == 0) != (opts.profile == "e5-minirv")) {
    fprintf(stderr, "NPC ERROR: RTL/profile mismatch for %s\n", opts.profile.c_str());
    if (tfp) { tfp->close(); delete tfp; }
    return 2;
  }
  if (init_snap.pc != opts.reset_pc) {
    fprintf(stderr, "NPC ERROR: post-reset PC=0x%08x != expected reset_pc=0x%08x\n",
            init_snap.pc, opts.reset_pc);
    if (tfp) { tfp->close(); delete tfp; }
    return 3;
  }

  auto t_start = std::chrono::steady_clock::now();
  StopState stop = StopState::RUNNING;
  uint32_t trap_code = 0;
  uint32_t stop_pc = init_snap.pc;
  uint8_t fault_cause = 0;
  uint32_t fault_addr = 0;
  std::string stop_diag;

  uint64_t sdb_steps_left = 0;
  bool sdb_run_all = opts.batch;
  bool sdb_active = !opts.batch;

  auto step_one_cycle = [&]() -> bool {
    if (opts.test_mid_reset && non_reset_cycles == opts.test_mid_reset_at) {
      opts.test_mid_reset = false;
      do_reset();
      if (writes_during_reset != 0) {
        stop = StopState::FAULT;
        stop_diag = "mid-run reset triggered memory write";
        return false;
      }
      if (opts.ref_mode == RefMode::MINIRV || opts.ref_mode == RefMode::NEMU) {
        // Re-sync note: mid-reset test runs with ref=none
      }
    }

    uint64_t cid = cycle_id++;
    mem.begin_cycle(cid, non_reset_cycles);
    mem.set_side_effect_eval(true);
    top.cycleId = cid;

    // 1. Pre-edge settle (clock = 0): cycleId increment forces SimMemBridge combinational re-eval
    top.clock = 0;
    top.eval();
    tick_time();

    // Capture immutable pre-edge Commit v1 candidate snapshot and pre-edge MMIO read event
    uint32_t before[16];
    read_gpr(&top, before);
    CommitSnap snap = read_commit(&top);
    MmioEvent pre_mmio = (snap.valid && snap.mem_valid && !snap.mem_write) ? mem.last_mmio() : MmioEvent{};
    uint64_t w_before = g_dpi_write_calls;
    mem.set_side_effect_eval(false);

    // 2. Single rising clock edge (sole architectural & memory/device update)
    top.clock = 1;
    top.eval();
    tick_time();

    uint64_t w_delta = g_dpi_write_calls - w_before;
    MmioEvent committed_mmio = (snap.valid && snap.mem_valid && snap.mem_write) ? mem.last_mmio() : pre_mmio;

    // 3. Post-edge settle (observe updated PC & GPRs with side_effect_eval_ == false)
    top.clock = 0;
    top.eval();
    tick_time();

    non_reset_cycles++;

    // Sanity check write count vs commit
    if (snap.valid && snap.mem_valid && snap.mem_write && w_delta != 1) {
      stop = StopState::FAULT;
      stop_pc = snap.pc;
      stop_diag = "store commit write count != 1 (got " + std::to_string(w_delta) + ")";
      return false;
    }
    if (!(snap.valid && snap.mem_valid && snap.mem_write) && w_delta != 0) {
      stop = StopState::FAULT;
      stop_pc = snap.pc;
      stop_diag = "non-store cycle executed memory write (count=" + std::to_string(w_delta) + ")";
      return false;
    }

    // Mutually exclusive commit check
    int flags = (snap.valid ? 1 : 0) + (snap.trap ? 1 : 0) + (snap.fault ? 1 : 0);
    if (flags != 1) {
      stop = StopState::FAULT;
      stop_pc = snap.pc;
      stop_diag = "single-cycle commit invariant violated (valid+trap+fault=" + std::to_string(flags) + ")";
      return false;
    }

    uint32_t post_gpr[16]{};
    read_gpr(&top, post_gpr);
    CommitSnap post_view = read_commit(&top);
    uint32_t post_pc = post_view.pc;

    if (!snap.valid && (post_pc != snap.pc || snap.next_pc != snap.pc ||
        snap.rd_write || snap.mem_valid || mem.last_mmio().valid ||
        std::memcmp(before, post_gpr, sizeof(before)) != 0 ||
        (snap.trap && (snap.inst != 0x00100073u || snap.trap_code != before[10])))) {
      stop = StopState::DIFFTEST_FAIL;
      stop_pc = snap.pc;
      stop_diag = "terminal event changed state or disagrees with ebreak/a0";
      return false;
    }
    if (snap.rd_write && (snap.rd_addr == 0 || snap.rd_addr >= 16)) {
      stop = StopState::DIFFTEST_FAIL;
      stop_pc = snap.pc;
      stop_diag = "illegal register write (x0 or high register)";
      return false;
    }
    if (committed_mmio.valid && committed_mmio.cycle_id != cid) {
      stop = StopState::DIFFTEST_FAIL;
      stop_diag = "stale MMIO transaction";
      return false;
    }

    // Cross-check pre-edge snapshot vs post-edge state
    if (snap.valid) {
      if (post_pc != snap.next_pc) {
        std::ostringstream oss;
        oss << std::hex << "post-edge PC mismatch: snap.next=0x" << snap.next_pc << " actual=0x" << post_pc;
        stop = StopState::FAULT;
        stop_pc = snap.pc;
        stop_diag = oss.str();
        return false;
      }
      if (snap.rd_write && snap.rd_addr > 0 && snap.rd_addr < 16) {
        if (post_gpr[snap.rd_addr] != snap.rd_data) {
          std::ostringstream oss;
          oss << std::hex << "post-edge GPR x" << std::dec << (int)snap.rd_addr
              << " mismatch: snap=0x" << std::hex << snap.rd_data
              << " actual=0x" << post_gpr[snap.rd_addr];
          stop = StopState::FAULT;
          stop_pc = snap.pc;
          stop_diag = oss.str();
          return false;
        }
      }
      if (post_gpr[0] != 0) {
        stop = StopState::FAULT;
        stop_pc = snap.pc;
        stop_diag = "x0 became non-zero post-edge";
        return false;
      }
    }

    // Dispatch single committed event ONCE
    tracer.record_commit(retired, snap);

    fnv1a_u32(commit_digest, snap.pc);
    fnv1a_u32(commit_digest, snap.inst);
    fnv1a_u32(commit_digest, snap.next_pc);
    fnv1a_u32(commit_digest, ((uint32_t)snap.valid) | ((uint32_t)snap.trap << 1) | ((uint32_t)snap.fault << 2) |
                             ((uint32_t)snap.rd_write << 3) | ((uint32_t)snap.rd_addr << 8));
    fnv1a_u32(commit_digest, snap.rd_data);
    fnv1a_u32(commit_digest, snap.mem_valid | (snap.mem_write << 1) |
              (snap.mem_size << 2) | (snap.mem_wmask << 4));
    fnv1a_u32(commit_digest, snap.mem_addr);
    fnv1a_u32(commit_digest, snap.mem_wdata);
    fnv1a_u32(commit_digest, snap.mem_rdata);
    fnv1a_u32(commit_digest, snap.trap_code);
    fnv1a_u32(commit_digest, snap.fault_cause);
    fnv1a_u32(commit_digest, snap.fault_addr);

    if (snap.fault) {
      stop = StopState::FAULT;
      stop_pc = snap.pc;
      fault_cause = snap.fault_cause;
      fault_addr = snap.fault_addr;
      std::ostringstream oss;
      oss << fault_cause_name(fault_cause) << " addr=0x" << std::hex << fault_addr
          << " inst=0x" << snap.inst;
      stop_diag = oss.str();
      return false;
    }

    if (snap.trap) {
      stop_pc = snap.pc;
      trap_code = snap.trap_code;
      stop = (trap_code == 0) ? StopState::GOOD_TRAP : StopState::BAD_TRAP;
      return false;
    }

    // Normal valid retirement
    retired++;

    std::string diff_diag;
    if (!difftest.step_and_check(snap, committed_mmio, post_gpr, post_pc, mem, diff_diag)) {
      stop = StopState::DIFFTEST_FAIL;
      stop_pc = snap.pc;
      stop_diag = diff_diag;
      return false;
    }

    std::string wp_msg;
    if (sdb.check_watchpoints(post_gpr, post_pc, mem, wp_msg)) {
      printf("%s\n", wp_msg.c_str());
      if (sdb_active) {
        sdb_steps_left = 0;
        sdb_run_all = false;
      } else {
        stop = StopState::WATCHPOINT;
        stop_pc = post_pc;
        stop_diag = wp_msg;
        return false;
      }
    }

    if (non_reset_cycles >= opts.max_cycles) {
      stop = StopState::TIMEOUT;
      stop_pc = post_pc;
      stop_diag = "exceeded max_cycles=" + std::to_string(opts.max_cycles);
      return false;
    }
    return true;
  };

  while (stop == StopState::RUNNING) {
    if (sdb_active && !sdb_run_all && sdb_steps_left == 0) {
      uint32_t cur_gpr[16]{};
      read_gpr(&top, cur_gpr);
      uint32_t cur_pc = read_commit(&top).pc;
      printf("(npc) ");
      fflush(stdout);
      std::string line;
      if (!std::getline(std::cin, line)) {
        stop = StopState::USER_QUIT;
        break;
      }
      uint64_t n = 0;
      bool run_all = false;
      int rc = sdb.run_sdb_command(line, cur_gpr, cur_pc, mem, n, run_all);
      if (rc < 0) {
        stop = StopState::USER_QUIT;
        break;
      }
      if (rc > 0) {
        if (run_all) sdb_run_all = true;
        else sdb_steps_left = n;
      }
      continue;
    }

    bool keep_going = step_one_cycle();
    if (sdb_active && !sdb_run_all && sdb_steps_left > 0) {
      sdb_steps_left--;
    }
    if (!keep_going) break;
  }

  auto t_end = std::chrono::steady_clock::now();
  double host_sec = std::chrono::duration<double>(t_end - t_start).count();

  // Final DiffTest non-zero comparison check
  if (stop == StopState::GOOD_TRAP || stop == StopState::BAD_TRAP) {
    std::string fdiag;
    if (!difftest.finalize_check(fdiag)) {
      stop = StopState::DIFFTEST_FAIL;
      stop_diag = fdiag;
    }
  }

  // Optional side-effect-free post-run PMEM checkpoint assertions
  if (stop == StopState::GOOD_TRAP && !opts.check_words.empty()) {
    for (const auto &kv : opts.check_words) {
      uint32_t got = 0;
      if (!mem.peek_word(kv.first, got)) {
        std::ostringstream oss;
        oss << std::hex << "check-word OOB at 0x" << kv.first;
        stop = StopState::FAULT;
        stop_diag = oss.str();
        break;
      }
      if (got != kv.second) {
        std::ostringstream oss;
        oss << std::hex << "check-word mismatch at 0x" << kv.first
            << ": expected 0x" << kv.second << " got 0x" << got;
        stop = StopState::FAULT;
        stop_diag = oss.str();
        break;
      }
    }
  }

  if (!opts.uart_out_path.empty()) {
    std::ofstream ufs(opts.uart_out_path, std::ios::binary);
    if (ufs.is_open() && !mem.uart_bytes().empty()) {
      ufs.write(reinterpret_cast<const char *>(mem.uart_bytes().data()), (std::streamsize)mem.uart_bytes().size());
    }
  }

  if (tfp != nullptr) {
    tfp->close();
    delete tfp;
  }

  int exit_code = 0;
  switch (stop) {
    case StopState::GOOD_TRAP:
      printf("NPC: HIT GOOD TRAP at pc = 0x%08x (code = %u)\n", stop_pc, trap_code);
      exit_code = 0;
      break;
    case StopState::BAD_TRAP:
      printf("NPC: HIT BAD TRAP at pc = 0x%08x (code = %u)\n", stop_pc, trap_code);
      exit_code = (int)(trap_code & 0xffu);
      if (exit_code == 0) exit_code = 1; // avoid false-zero on code like 256
      break;
    case StopState::FAULT:
      printf("NPC: FAULT cause=%u (%s) at pc = 0x%08x (%s)\n",
             (unsigned)fault_cause, fault_cause_name(fault_cause), stop_pc, stop_diag.c_str());
      tracer.dump_iringbuf(stdout, stop_pc, true);
      exit_code = 3;
      break;
    case StopState::DIFFTEST_FAIL:
      printf("NPC: DIFFTEST FAIL at pc = 0x%08x (%s)\n", stop_pc, stop_diag.c_str());
      tracer.dump_iringbuf(stdout, stop_pc, true);
      exit_code = 4;
      break;
    case StopState::TIMEOUT:
      printf("NPC: TIMEOUT at pc = 0x%08x (%s)\n", stop_pc, stop_diag.c_str());
      tracer.dump_iringbuf(stdout, stop_pc, true);
      exit_code = 124;
      break;
    case StopState::USER_QUIT:
      printf("NPC: USER QUIT at pc = 0x%08x\n", stop_pc);
      exit_code = 10;
      break;
    case StopState::WATCHPOINT:
      printf("NPC: WATCHPOINT STOP at pc = 0x%08x (%s)\n", stop_pc, stop_diag.c_str());
      exit_code = 6;
      break;
    default:
      printf("NPC: HOST ERROR (%s)\n", stop_diag.c_str());
      exit_code = 2;
      break;
  }

  double cpi = retired > 0 ? (double)non_reset_cycles / (double)retired : 0.0;
  double ips = host_sec > 0.0 ? (double)retired / host_sec : 0.0;
  double model_sec = opts.freq_hz > 0 ? (double)non_reset_cycles / (double)opts.freq_hz : 0.0;
  printf("STATS: profile=%s retired=%" PRIu64 " cycles=%" PRIu64 " host_s=%.6f freq_hz=%" PRIu64
         " cpi=%.4f inst_per_s=%.1f model_s=%.9f pmem_writes=%" PRIu64 " uart_writes=%" PRIu64
         " uart_polls=%" PRIu64 " uart_hash=0x%016" PRIx64 "\n",
         opts.profile.c_str(), retired, non_reset_cycles, host_sec, opts.freq_hz,
         cpi, ips, model_sec, mem.pmem_write_count(), mem.uart_write_count(),
         mem.uart_poll_count(), mem.uart_bytes_hash());
  if (difftest.enabled()) {
    printf("DIFFTEST: mode=%s compared=%" PRIu64 " skipped_mmio=%" PRIu64 " store_checks=%" PRIu64 "\n",
           difftest.mode() == RefMode::MINIRV ? "minirv" : "nemu",
           difftest.compared_insts(), difftest.skipped_mmio(), difftest.store_checks());
  }
  if (opts.mtrace || opts.ftrace || opts.itrace) {
    printf("TRACE: itrace=%" PRIu64 " mtrace=%" PRIu64 " ftrace_calls=%" PRIu64
           " ftrace_rets=%" PRIu64 " ftrace_mismatches=%" PRIu64 "\n",
           tracer.itrace_events(), tracer.mtrace_events(),
           tracer.ftrace_calls(), tracer.ftrace_rets(), tracer.ftrace_mismatches());
  }
  if (opts.print_digest) {
    uint64_t ram = 14695981039346656037ULL;
    const auto *bytes = mem.host_ptr(opts.base_addr);
    for (uint32_t i = 0; i < opts.mem_size; i++)
      ram = (ram ^ bytes[i]) * 1099511628211ULL;
    printf("RAM: hash=0x%016" PRIx64 "\n", ram);
    printf("DIGEST: commit=0x%016" PRIx64 " loaded=%zu\n", commit_digest, loaded_len);
  }
  if (opts.batch == false) {
    // Also dump final state for interactive session auditability
    fflush(stdout);
  }
  return exit_code;
}
