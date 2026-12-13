#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define MEM_BASE 0x80000000U
#define MEM_WORDS 16

typedef struct {
  uint32_t pc;
  uint32_t gpr[4];
  uint32_t mem[MEM_WORDS];
  int halted;
} SimCore;

/* Clean debug interface exposed by a simulator core */
static void sim_init(SimCore *s) {
  memset(s, 0, sizeof(*s));
  s->pc = MEM_BASE;
  s->gpr[1] = 10;
  s->gpr[2] = 20;
  s->mem[4] = 0x11223344U;
}

static int sim_step(SimCore *s) {
  if (s->halted) return 0;
  if (s->pc == MEM_BASE) {
    s->gpr[3] = s->gpr[1] + s->gpr[2];
    s->pc += 4;
    return 1;
  }
  if (s->pc == MEM_BASE + 4) {
    s->mem[4] = s->gpr[3];
    s->pc += 4;
    return 1;
  }
  s->halted = 1;
  return 0;
}

static uint32_t sim_read_reg(const SimCore *s, int idx) {
  return (idx >= 0 && idx < 4) ? s->gpr[idx] : 0;
}

static int sim_read_mem(const SimCore *s, uint32_t addr, uint32_t *out) {
  if (addr < MEM_BASE || addr >= MEM_BASE + MEM_WORDS * 4 || (addr & 3U)) return 0;
  *out = s->mem[(addr - MEM_BASE) / 4];
  return 1;
}

static int sim_is_halted(const SimCore *s) {
  return s->halted;
}

int main(void) {
  SimCore core;
  sim_init(&core);

  uint32_t v = 0;
  sim_read_mem(&core, 0x80000010U, &v);
  printf("step0 pc=0x%08x r3=%u mem10=0x%08x\n", core.pc, sim_read_reg(&core, 3), v);

  sim_step(&core);
  sim_read_mem(&core, 0x80000010U, &v);
  printf("step1 pc=0x%08x r3=%u mem10=0x%08x\n", core.pc, sim_read_reg(&core, 3), v);

  sim_step(&core);
  sim_read_mem(&core, 0x80000010U, &v);
  printf("step2 pc=0x%08x r3=%u mem10=0x%08x\n", core.pc, sim_read_reg(&core, 3), v);

  /* Boundary check: out-of-bounds read must fail cleanly */
  printf("oob_read_ok=%d\n", sim_read_mem(&core, 0x04c4b400U, &v));

  sim_step(&core);
  printf("halted=%d\n", sim_is_halted(&core));
  return 0;
}
