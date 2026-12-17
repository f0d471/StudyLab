#include "contract.h"
int mix_step(int a, int b) {
  int p = a * b;
  int value = p > 10 ? p + FACTOR : a + b;
  total += value;
  return value;
}
