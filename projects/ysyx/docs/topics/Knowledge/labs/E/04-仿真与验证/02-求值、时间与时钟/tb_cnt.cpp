#include <cstdio>
#include "Vcnt.h"
#include "verilated.h"

int main() {
  VerilatedContext ctx;
  Vcnt top(&ctx);

  top.rst = 1;
  top.clk = 0; top.eval(); ctx.timeInc(1);
  top.clk = 1; top.eval(); ctx.timeInc(1);
  printf("t=%llu after_reset q=%u\n", (unsigned long long)ctx.time(), top.q);

  top.rst = 0;
  /* Hold clk=1: no rising edge, q must not increment */
  top.clk = 1; top.eval(); ctx.timeInc(1);
  printf("t=%llu hold_high q=%u\n", (unsigned long long)ctx.time(), top.q);

  /* Falling edge 1->0: no posedge, q must not increment */
  top.clk = 0; top.eval(); ctx.timeInc(1);
  printf("t=%llu falling_edge q=%u\n", (unsigned long long)ctx.time(), top.q);

  /* Rising edge 0->1: q increments to 1 */
  top.clk = 1; top.eval(); ctx.timeInc(1);
  printf("t=%llu rising_edge1 q=%u\n", (unsigned long long)ctx.time(), top.q);

  /* Second full cycle: q increments to 2 */
  top.clk = 0; top.eval(); ctx.timeInc(1);
  top.clk = 1; top.eval(); ctx.timeInc(1);
  printf("t=%llu rising_edge2 q=%u\n", (unsigned long long)ctx.time(), top.q);

  top.final();
  return 0;
}
