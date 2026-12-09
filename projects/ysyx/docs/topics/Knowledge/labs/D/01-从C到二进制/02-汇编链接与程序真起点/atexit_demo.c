#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static void bye(void) {
  fprintf(stderr, "atexit: bye runs after main returned\n");
}

int main(void) {
  atexit(bye);
  printf("main: buffered line without flush");
#ifdef USE_UNDERSCORE_EXIT
  _exit(3);
#endif
  return 3;
}
