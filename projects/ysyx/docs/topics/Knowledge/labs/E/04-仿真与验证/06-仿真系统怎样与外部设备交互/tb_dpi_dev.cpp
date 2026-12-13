#include <cstdio>
#include "Vdpi_dev.h"
#include "Vdpi_dev__Dpi.h"

static const int kRom[4] = {0x11110000, 0x22220001, 0x33330002, 0x44440003};

extern "C" int dev_read(int addr) {
  int idx = (addr >> 2) & 3;
  return kRom[idx];
}

int main() {
  Vdpi_dev top;
  for (int i = 0; i < 4; i++) {
    top.addr = i * 4;
    top.clk = 0; top.eval();
    top.clk = 1; top.eval();
    printf("addr=0x%x rdata=0x%08x\n", top.addr, top.rdata);
  }
  return 0;
}
