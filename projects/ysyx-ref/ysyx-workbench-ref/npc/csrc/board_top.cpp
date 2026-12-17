#include <cstdio>
#include <cstring>
#include <nvboard.h>
#include <SDL.h>

#include "Vtop.h"

void nvboard_bind_all_pins(Vtop* top);

static bool check_switch(Vtop& top) {
  for (unsigned input = 0; input < 4; ++input) {
    top.a = input >> 1;
    top.b = input & 1;
    top.eval();
    nvboard_update();
    const unsigned expected = (input == 1 || input == 2);
    if (top.f != expected) {
      std::fprintf(stderr, "FAIL: switch input %u produced %u, expected %u\n",
                   input, unsigned(top.f), expected);
      return false;
    }
  }
  std::puts("PASS: all four switch combinations match XOR");
  return true;
}

int main(int argc, char** argv) {
  Vtop top;
  nvboard_bind_all_pins(&top);
  nvboard_init();

  if (argc == 2 && std::strcmp(argv[1], "--check") == 0) {
    const bool passed = check_switch(top);
    top.final();
    nvboard_quit();
    return passed ? 0 : 1;
  }

  std::puts("NVBoard switch ready: SW0/SW1 -> a/b, f -> LD0");
  unsigned previous = 4;
  for (;;) {
    nvboard_update();
    top.eval();
    const unsigned input = (top.a << 1) | top.b;
    if (input != previous) {
      std::printf("SW0=%u SW1=%u LD0=%u\n",
                  unsigned(top.a), unsigned(top.b), unsigned(top.f));
      std::fflush(stdout);
      previous = input;
    }
    SDL_Delay(2);
  }
}
