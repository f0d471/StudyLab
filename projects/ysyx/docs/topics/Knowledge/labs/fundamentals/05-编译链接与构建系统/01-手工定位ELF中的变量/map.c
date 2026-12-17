#include <stdio.h>
int total = 42;
unsigned char spare[16384];
int main(void) {
  printf("%d %d\n",total,spare[16383]);
}
