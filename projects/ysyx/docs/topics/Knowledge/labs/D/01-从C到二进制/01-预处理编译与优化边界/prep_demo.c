#include <stdio.h>

#define PREFIX cfg_
#define NAME watchpoint

#define RAW_CAT(a, b) a##b
#define CAT_INNER(a, b) a##b
#define EXPAND_CAT(a, b) CAT_INNER(a, b)

#define TO_STR(x) #x

#define GREETING "Hello " \
                 "Compiler!\n"

int/*comment_becomes_space*/RAW_CAT(PREFIX, NAME) = 10;
int EXPAND_CAT(PREFIX, NAME) = 20;

int main(void) {
  puts(GREETING /* stripped before phase 4 */);
#ifdef __riscv
  puts("TARGET=RISCV " TO_STR(RV64));
#else
  puts("TARGET=HOST " TO_STR(NATIVE));
#endif
  return PREFIXNAME + cfg_watchpoint - 30;
}
