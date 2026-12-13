#include <stdio.h>

volatile int watched_var = 0x10;

__attribute__((noinline)) int add1(int x) {
  return x + 1;
}

__attribute__((noinline)) void mutate_var(void) {
  watched_var = 0x20;
  watched_var = 0x30;
}

int main(void) {
  int r = add1(41);
  mutate_var();
  printf("target_res=%d watched=0x%x\n", r, watched_var);
  return 0;
}
