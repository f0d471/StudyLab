#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int g_data = 0x12345678;

int main(void) {
  int local_var = 42;
  int *heap_var = malloc(sizeof(int));
  if (!heap_var) return 1;
  *heap_var = 99;

  printf("text_addr=0x%lx\n", (unsigned long)(uintptr_t)&main);
  printf("data_addr=0x%lx\n", (unsigned long)(uintptr_t)&g_data);
  printf("heap_addr=0x%lx\n", (unsigned long)(uintptr_t)heap_var);
  printf("stack_addr=0x%lx\n", (unsigned long)(uintptr_t)&local_var);

  FILE *fp = fopen("/proc/self/maps", "r");
  if (!fp) {
    free(heap_var);
    return 1;
  }
  char line[512];
  int has_heap = 0, has_stack = 0, has_rx = 0;
  while (fgets(line, sizeof(line), fp)) {
    if (strstr(line, "[heap]")) has_heap = 1;
    if (strstr(line, "[stack]")) has_stack = 1;
    if (strstr(line, " r-xp ")) has_rx = 1;
  }
  fclose(fp);
  printf("maps_rx=%d maps_heap=%d maps_stack=%d\n", has_rx, has_heap, has_stack);
  free(heap_var);
  return 0;
}
