#include <stdio.h>
#include <stdlib.h>

long long sum_to(long long n) {
  long long s = 0;
  for (long long i = 1; i <= n; i++) {
    s += i;
  }
  return s;
}

int main(int argc, char *argv[]) {
  long long n = argc > 1 ? atoll(argv[1]) : 100;
  printf("sum=%lld\n", sum_to(n));
  return 0;
}
