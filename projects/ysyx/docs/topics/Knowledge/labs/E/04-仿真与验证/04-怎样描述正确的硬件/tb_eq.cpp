#include <cstdio>
#include <cstdlib>
#include "Veq_top.h"
#include "verilated.h"

int main() {
  VerilatedContext ctx;
  Veq_top top(&ctx);

  int mux_checks = 0;
  for (int s = 0; s <= 1; s++) {
    for (int a = 0; a <= 1; a++) {
      for (int b = 0; b <= 1; b++) {
        top.s = s; top.a = a; top.b = b;
        top.eval();
        if (top.ym_a != top.ym_t) {
          printf("MISMATCH mux s=%d a=%d b=%d a=%d t=%d\n", s, a, b, top.ym_a, top.ym_t);
          return 1;
        }
        mux_checks++;
      }
    }
  }

  auto tick = [&](int rst, int en) {
    top.rst = rst; top.en = en;
    top.clk = 0; top.eval();
    top.clk = 1; top.eval();
  };

  tick(1, 0);
  int cnt_checks = 0;
  for (int i = 0; i < 16; i++) {
    tick(0, (i % 3) != 0);
    if (top.qc_a != top.qc_t) {
      printf("MISMATCH cnt step=%d a=%u t=%u\n", i, top.qc_a, top.qc_t);
      return 1;
    }
    cnt_checks++;
  }
  printf("eq_ok mux_checks=%d cnt_checks=%d final_q=%u\n", mux_checks, cnt_checks, top.qc_t);
  return 0;
}
