#include <stdio.h>
#include "demo_math.h"
#include "demo_math.h"

int main(void) {
  int bad = MUL_BAD(1 + 2, 3);
  int good = MUL_GOOD(1 + 2, 3);
  int next = add_one(BASE_VAL);
  /* comment removed during preprocessing */
  printf("bad=%d good=%d next=%d\n", bad, good, next);
  return 0;
}
