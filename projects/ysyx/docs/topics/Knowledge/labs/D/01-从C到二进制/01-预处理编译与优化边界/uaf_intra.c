#include <stdlib.h>

int main(void) {
  int *p = malloc(sizeof(*p) * 10);
  if (!p) {
    return 1;
  }
  free(p);
  *p = 0;
  return 0;
}
