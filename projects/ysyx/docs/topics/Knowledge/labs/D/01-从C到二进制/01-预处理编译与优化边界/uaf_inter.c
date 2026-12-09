#include <stdlib.h>

__attribute__((noinline))
static void release_buf(int *q) {
  free(q);
}

int main(void) {
  int *p = malloc(sizeof(*p) * 10);
  if (!p) {
    return 1;
  }
  release_buf(p);
  *p = 42;
  return 0;
}
