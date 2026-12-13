#include <cstdio>
#include <cstring>
#include "Vcov_cnt.h"
#include "verilated.h"
#include "verilated_cov.h"

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "en1";
  const char *out  = argc > 2 ? argv[2] : "build/cov.dat";
  VerilatedContext ctx;
  Vcov_cnt top(&ctx);

  top.rst = 1; top.en = 0; top.clk = 0; top.eval();
  top.clk = 1; top.eval();

  top.rst = 0;
  top.en = (strcmp(mode, "en1") == 0) ? 1 : 0;
  for (int i = 0; i < 4; i++) {
    top.clk = 0; top.eval();
    top.clk = 1; top.eval();
  }
  printf("mode=%s cnt=%u\n", mode, top.cnt);
  ctx.coveragep()->write(out);
  return 0;
}
