#include <cstdio>
#include <cstring>
#include "Vcnt.h"
#include "verilated.h"
#ifdef USE_FST
#include "verilated_fst_c.h"
using TraceType = VerilatedFstC;
#else
#include "verilated_vcd_c.h"
using TraceType = VerilatedVcdC;
#endif

int main(int argc, char **argv) {
  const char *out_path = argc > 1 ? argv[1] : "build/wave.vcd";
  bool pre_dump = (argc > 2 && strcmp(argv[2], "pre") == 0);
  int cycles = argc > 3 ? atoi(argv[3]) : 200;

  VerilatedContext ctx;
  ctx.traceEverOn(true);
  Vcnt top(&ctx);
  TraceType tfp;
  top.trace(&tfp, 99);
  tfp.open(out_path);

  auto step = [&](int rst, int clk) {
    top.rst = rst;
    top.clk = clk;
    if (pre_dump) {
      tfp.dump(ctx.time());
      top.eval();
    } else {
      top.eval();
      tfp.dump(ctx.time());
    }
    ctx.timeInc(1);
  };

  step(1, 0); /* t=0 */
  step(1, 1); /* t=1: reset q=0 */
  for (int i = 0; i < cycles; i++) {
    step(0, 0);
    step(0, 1);
  }

  tfp.close();
  top.final();
  printf("done cycles=%d final_q=%u mode=%s\n", cycles, top.q, pre_dump ? "pre" : "post");
  return 0;
}
