#include <stdint.h>

struct Box {
  int val;
};

int promote_sum(uint8_t a, int16_t b) {
  int sum = a + b;
#ifdef USE_TYPE_ERR
  struct Box box = { sum };
  return box + 1;
#else
  return sum;
#endif
}
