#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <stddef.h>
struct pair { unsigned char tag; uint32_t n; };
static int *slot(void) { static int n = 40; return &n; }
int main(void) {
  struct pair p = {7,0x12345678};
  unsigned char b[sizeof p.n];
  memcpy(b, &p.n, sizeof b);
  uint32_t mirror;
  memcpy(&mirror, b, sizeof mirror);
  int *q = slot();
  *q += 2;
  printf("layout %zu %zu %zu\n", sizeof p, _Alignof(struct pair), offsetof(struct pair,n));
  printf("bytes %02x %02x %02x %02x\n",(unsigned)b[0],(unsigned)b[1],(unsigned)b[2],(unsigned)b[3]);
  printf("value %x %d\n", (unsigned)mirror,*slot());
}
