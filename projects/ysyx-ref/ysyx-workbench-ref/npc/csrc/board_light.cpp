#include <cstdio>
#include <cstring>
#include <nvboard.h>
#include <SDL.h>

#include "Vlight.h"

void nvboard_bind_all_pins(Vlight* top);

static void tick(Vlight& top) {
  top.clk = 0;
  top.eval();
  top.clk = 1;
  top.eval();
}

static void reset(Vlight& top) {
  top.rst = 1;
  tick(top);
  top.rst = 0;
}

static bool check_light(Vlight& top) {
  for (unsigned cycle = 0; cycle <= 166; ++cycle) {
    const unsigned expected = 1u << ((cycle / 10) % 16);
    if (top.led != expected) {
      std::fprintf(stderr, "FAIL: light cycle %u produced %04x, expected %04x\n",
                   cycle, unsigned(top.led), expected);
      return false;
    }
    if (cycle < 166) tick(top);
  }
  reset(top);
  for (unsigned cycle = 0; cycle < 10; ++cycle) {
    if (top.led != 1) {
      std::fprintf(stderr, "FAIL: light reset dwell at cycle %u\n", cycle);
      return false;
    }
    tick(top);
  }
  if (top.led != 2) {
    std::fputs("FAIL: light did not advance after reset dwell\n", stderr);
    return false;
  }
  std::puts("PASS: light reset, dwell, 16 positions and wraparound");
  return true;
}

int main(int argc, char** argv) {
  Vlight top;
  nvboard_bind_all_pins(&top);
  nvboard_init();
  reset(top);

  if (argc == 2 && std::strcmp(argv[1], "--check") == 0) {
    nvboard_update();
    const bool passed = check_light(top);
    top.final();
    nvboard_quit();
    return passed ? 0 : 1;
  }

  std::puts("NVBoard light ready: LD0 -> LD15 -> LD0");
  std::fflush(stdout);
  for (;;) {
    tick(top);
    nvboard_update();
    // The host paces the virtual clock so each RTL step remains visible.
    SDL_Delay(20);
  }
}
