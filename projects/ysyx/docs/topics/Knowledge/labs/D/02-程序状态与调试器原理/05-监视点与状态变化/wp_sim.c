#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define PMEM_BASE 0x80000000U
#define PMEM_SIZE 0x100U

enum { SIM_RUNNING = 0, SIM_STOP = 1, SIM_END = 2 };

enum { OP_LI = 1, OP_SB = 2, OP_EBREAK = 3 };

typedef struct {
  int op;
  int rd;
  int rs1;
  uint32_t imm;
} Inst;

typedef struct {
  uint32_t pc;
  uint32_t gpr[32];
  uint8_t pmem[PMEM_SIZE];
  int state;
} MiniCPU;

typedef struct {
  int active;
  uint32_t watch_addr;
  uint32_t last_val;
} Watchpoint;

static uint32_t pmem_read32(const MiniCPU *cpu, uint32_t paddr) {
  uint32_t off = paddr - PMEM_BASE;
  return (uint32_t)cpu->pmem[off] |
         ((uint32_t)cpu->pmem[off + 1] << 8) |
         ((uint32_t)cpu->pmem[off + 2] << 16) |
         ((uint32_t)cpu->pmem[off + 3] << 24);
}

static void pmem_write32(MiniCPU *cpu, uint32_t paddr, uint32_t val) {
  uint32_t off = paddr - PMEM_BASE;
  cpu->pmem[off] = (uint8_t)(val & 0xffU);
  cpu->pmem[off + 1] = (uint8_t)((val >> 8) & 0xffU);
  cpu->pmem[off + 2] = (uint8_t)((val >> 16) & 0xffU);
  cpu->pmem[off + 3] = (uint8_t)((val >> 24) & 0xffU);
}

static void pmem_write8(MiniCPU *cpu, uint32_t paddr, uint8_t val) {
  cpu->pmem[paddr - PMEM_BASE] = val;
}

static void exec_one(MiniCPU *cpu, const Inst *inst) {
  switch (inst->op) {
    case OP_LI:
      if (inst->rd != 0) cpu->gpr[inst->rd] = inst->imm;
      cpu->pc += 4;
      break;
    case OP_SB: {
      uint32_t addr = cpu->gpr[inst->rs1] + inst->imm;
      uint8_t byte_val = (uint8_t)(cpu->gpr[inst->rd] & 0xffU);
      pmem_write8(cpu, addr, byte_val);
      cpu->pc += 4;
      break;
    }
    case OP_EBREAK:
      cpu->state = SIM_END;
      cpu->pc += 4;
      break;
    default:
      cpu->state = SIM_STOP;
      break;
  }
}

static void check_watchpoint(MiniCPU *cpu, Watchpoint *wp) {
  if (!wp->active) return;
  uint32_t cur = pmem_read32(cpu, wp->watch_addr);
  if (cur != wp->last_val) {
    printf("wp_trigger addr=0x%08x old=0x%08x new=0x%08x stopped_pc=0x%08x\n",
           wp->watch_addr, wp->last_val, cur, cpu->pc);
    wp->last_val = cur;
    /* Preserve terminal state: never overwrite SIM_END with SIM_STOP */
    if (cpu->state == SIM_RUNNING) {
      cpu->state = SIM_STOP;
    }
  }
}

static void dump_le_bytes(const MiniCPU *cpu, const char *tag, uint32_t paddr) {
  uint32_t off = paddr - PMEM_BASE;
  printf("%s bytes=[%02x %02x %02x %02x] word=0x%08x\n",
         tag, cpu->pmem[off], cpu->pmem[off + 1], cpu->pmem[off + 2],
         cpu->pmem[off + 3], pmem_read32(cpu, paddr));
}

int main(void) {
  /* Program:
   * 0x80000000: li t0(x5), 0x80000000
   * 0x80000004: sb zero(x0), 0x10(t0)
   * 0x80000008: ebreak
   */
  const Inst prog[3] = {
    {OP_LI, 5, 0, 0x80000000U},
    {OP_SB, 0, 5, 0x10U},
    {OP_EBREAK, 0, 0, 0},
  };

  MiniCPU cpu;
  memset(&cpu, 0, sizeof(cpu));
  cpu.pc = PMEM_BASE;
  cpu.state = SIM_RUNNING;
  pmem_write32(&cpu, 0x80000010U, 0xdeadbeefU);

  Watchpoint wp = {1, 0x80000010U, pmem_read32(&cpu, 0x80000010U)};
  dump_le_bytes(&cpu, "before", 0x80000010U);

  /* Run until first stop */
  while (cpu.state == SIM_RUNNING) {
    uint32_t idx = (cpu.pc - PMEM_BASE) / 4;
    exec_one(&cpu, &prog[idx]);
    check_watchpoint(&cpu, &wp);
  }
  printf("after_stop1 state=%d pc=0x%08x\n", cpu.state, cpu.pc);
  dump_le_bytes(&cpu, "after_sb", 0x80000010U);

  /* Resume execution to ebreak; also verify guard when state==SIM_END */
  cpu.state = SIM_RUNNING;
  /* Simulate edge case: modify watched word right as ebreak executes */
  while (cpu.state == SIM_RUNNING) {
    uint32_t idx = (cpu.pc - PMEM_BASE) / 4;
    exec_one(&cpu, &prog[idx]);
    if (prog[idx].op == OP_EBREAK) {
      pmem_write8(&cpu, 0x80000010U, 0x55U);
    }
    check_watchpoint(&cpu, &wp);
  }
  printf("after_ebreak state=%d pc=0x%08x\n", cpu.state, cpu.pc);
  return 0;
}
