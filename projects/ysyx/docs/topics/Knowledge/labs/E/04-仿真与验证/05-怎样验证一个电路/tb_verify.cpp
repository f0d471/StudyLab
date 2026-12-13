#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include "Valu4.h"
#include "verilated.h"
#if VM_COVERAGE
#include "verilated_cov.h"
#endif

struct RefOut {
  uint8_t y;
  uint8_t carry;
  uint8_t zero;
};

static RefOut ref_alu4(uint8_t op, uint8_t a, uint8_t b) {
  uint8_t tmp = 0;
  switch (op & 3) {
    case 0: tmp = (uint8_t)(a + b) & 0x1f; break;
    case 1: tmp = (uint8_t)(a - b) & 0x1f; break;
    case 2: tmp = (uint8_t)(a ^ b) & 0x0f; break;
    case 3: tmp = (uint8_t)(a & b) & 0x0f; break;
  }
  uint8_t y = tmp & 0x0f;
  uint8_t carry = (tmp >> 4) & 1;
  uint8_t zero = (y == 0) ? 1 : 0;
  return {y, carry, zero};
}

static void check_one(Valu4 &top, uint8_t op, uint8_t a, uint8_t b) {
  top.op = op;
  top.a = a;
  top.b = b;
  top.eval();
  RefOut exp = ref_alu4(op, a, b);
  if (top.y != exp.y || top.carry != exp.carry || top.zero != exp.zero) {
    printf("MISMATCH op=%u a=%u b=%u got=(y=%u c=%u z=%u) exp=(y=%u c=%u z=%u)\n",
           op, a, b, top.y, top.carry, top.zero, exp.y, exp.carry, exp.zero);
    fflush(stdout);
    assert(false && "DUT output diverged from golden reference model");
  }
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "exhaustive";
  const char *cov_out = argc > 2 ? argv[2] : nullptr;

  VerilatedContext ctx;
  Valu4 top(&ctx);

  int count = 0;
  if (strcmp(mode, "exhaustive") == 0) {
    for (uint8_t op = 0; op < 4; op++) {
      for (uint8_t a = 0; a < 16; a++) {
        for (uint8_t b = 0; b < 16; b++) {
          check_one(top, op, a, b);
          count++;
        }
      }
    }
  } else if (strcmp(mode, "random") == 0) {
    unsigned seed = argc > 3 ? (unsigned)strtoul(argv[3], nullptr, 10) : 12345U;
    int trials = argc > 4 ? atoi(argv[4]) : 500;
    srand(seed);
    for (int i = 0; i < trials; i++) {
      check_one(top, rand() & 3, rand() & 15, rand() & 15);
      count++;
    }
  } else if (strcmp(mode, "add_only") == 0) {
    for (uint8_t a = 0; a < 16; a++) {
      for (uint8_t b = 0; b < 16; b++) {
        check_one(top, 0, a, b);
        count++;
      }
    }
  }

  printf("verify_ok mode=%s vectors=%d\n", mode, count);
  fflush(stdout);
#if VM_COVERAGE
  if (cov_out) ctx.coveragep()->write(cov_out);
#endif
  top.final();
  return 0;
}
