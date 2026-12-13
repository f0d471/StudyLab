#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <locale.h>
int main(int argc, char **argv) {
  const char *s = "一生一芯";
  const char *name = argc > 1 ? argv[1] : "C";
  char *got = setlocale(LC_ALL, name);
  printf("setlocale(\"%s\") -> %s\n", name, got ? got : "(null)");
  printf("strlen=%zu\n", strlen(s));
  printf("mbstowcs=%ld\n", (long)mbstowcs(NULL, s, 0));
  return 0;
}
