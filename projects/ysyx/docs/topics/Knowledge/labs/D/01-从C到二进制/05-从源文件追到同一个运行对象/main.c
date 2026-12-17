#include <stdio.h>
#include "contract.h"
int main(void) {
  int before = total;
  int value = mix_step(4, 5);
  printf("%d %d %d\n", before, value, total);
  printf("%d %d\n", mix_step(1, 2), before);
}
