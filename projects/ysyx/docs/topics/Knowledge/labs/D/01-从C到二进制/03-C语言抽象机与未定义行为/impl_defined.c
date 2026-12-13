#include <stdio.h>
#include <limits.h>
int main(void) {
  char c = (char)0xff;
  signed char sc = (signed char)200;
  int neg = -8;
  printf("CHAR_BIT=%d CHAR_MIN=%d CHAR_MAX=%d\n", CHAR_BIT, CHAR_MIN, CHAR_MAX);
  printf("SCHAR_MIN=%d INT_MIN=%d LONG_MAX=%ld\n", SCHAR_MIN, INT_MIN, LONG_MAX);
  printf("sizeof: short=%zu int=%zu long=%zu llong=%zu ptr=%zu\n",
         sizeof(short), sizeof(int), sizeof(long), sizeof(long long), sizeof(void *));
  printf("(char)0xff=%d\n", c);
  printf("(signed char)200=%d\n", sc);
  printf("-8>>1=%d\n", neg >> 1);
  printf("-7/2=%d -7%%2=%d\n", -7 / 2, -7 % 2);
  return 0;
}
