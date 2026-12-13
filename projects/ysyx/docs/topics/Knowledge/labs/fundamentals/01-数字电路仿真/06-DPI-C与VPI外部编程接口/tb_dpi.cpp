#include <cstdio>
#include "Vdpi_top.h"
#include "Vdpi_top__Dpi.h"
#include "svdpi.h"

static int g_call_count = 0;

extern "C" int c_mem_op(int addr, int delta) {
  g_call_count++;
  return addr + delta;
}

int main() {
  Vdpi_top top;
  svScope scope = svGetScopeFromName("TOP.dpi_top");
  svSetScope(scope);

  top.clk = 0;
  top.din = 32;
  top.eval();
  top.clk = 1;
  top.eval();
  printf("cycle1 dout=%u export=%d calls=%d\n", top.dout, sv_read_dout(), g_call_count);

  top.clk = 0;
  top.din = 90;
  top.eval();
  top.clk = 1;
  top.eval();
  printf("cycle2 dout=%u export=%d calls=%d\n", top.dout, sv_read_dout(), g_call_count);
  return 0;
}
