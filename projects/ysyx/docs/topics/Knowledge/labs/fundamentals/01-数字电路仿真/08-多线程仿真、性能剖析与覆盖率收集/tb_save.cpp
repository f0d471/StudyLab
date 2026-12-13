#include <cstdio>
#include "Vcov_cnt.h"
#include "verilated.h"
#include "verilated_save.h"

int main() {
  VerilatedContext ctx;
  Vcov_cnt top(&ctx);

  top.rst = 1; top.en = 0; top.clk = 0; top.eval();
  top.clk = 1; top.eval();
  top.rst = 0; top.en = 1;

  for (int i = 0; i < 3; i++) {
    top.clk = 0; top.eval();
    top.clk = 1; top.eval();
  }
  printf("before_save=%u\n", top.cnt);
  {
    VerilatedSave os;
    os.open("build/snap.bin");
    os << top;
  }

  for (int i = 0; i < 4; i++) {
    top.clk = 0; top.eval();
    top.clk = 1; top.eval();
  }
  printf("after_advance=%u\n", top.cnt);

  {
    VerilatedRestore is;
    is.open("build/snap.bin");
    is >> top;
  }
  printf("after_restore=%u\n", top.cnt);
  return 0;
}
