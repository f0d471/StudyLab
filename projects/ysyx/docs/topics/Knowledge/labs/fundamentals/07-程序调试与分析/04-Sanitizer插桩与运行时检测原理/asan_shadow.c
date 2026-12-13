#include <sanitizer/asan_interface.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

int global_arr[4] = {10, 20, 30, 40};

__attribute__((no_sanitize("address")))
static unsigned char read_shadow(const void *p) {
  size_t scale = 0, offset = 0;
  __asan_get_shadow_mapping(&scale, &offset);
  uintptr_t addr = (uintptr_t)p;
  return *(const unsigned char *)((addr >> scale) + offset);
}

__attribute__((noinline)) static void probe_stack(void) {
  int first_arr[4] = {1, 2, 3, 4};
  int second_arr[4] = {5, 6, 7, 8};
  printf("stack_in    shadow=0x%02x poisoned=%d\n",
         read_shadow(first_arr), __asan_address_is_poisoned(first_arr));
  printf("stack_rzL   shadow=0x%02x poisoned=%d\n",
         read_shadow(first_arr - 2), __asan_address_is_poisoned(first_arr - 2));
  printf("stack_rzMid shadow=0x%02x poisoned=%d\n",
         read_shadow(first_arr + 4), __asan_address_is_poisoned(first_arr + 4));
  printf("stack_rzR   shadow=0x%02x poisoned=%d\n",
         read_shadow(second_arr + 4), __asan_address_is_poisoned(second_arr + 4));
}

int main(void) {
  size_t scale = 0, offset = 0;
  __asan_get_shadow_mapping(&scale, &offset);
  printf("shadow_scale=%zu shadow_offset=0x%zx\n", scale, offset);

  probe_stack();

  printf("global_in   shadow=0x%02x global_rzR shadow=0x%02x\n",
         read_shadow(global_arr), read_shadow(global_arr + 4));

  int *heap_arr = malloc(16);
  printf("heap_in     shadow=0x%02x heap_rzR   shadow=0x%02x\n",
         read_shadow(heap_arr), read_shadow(heap_arr + 4));
  free(heap_arr);
  printf("heap_freed  shadow=0x%02x poisoned=%d\n",
         read_shadow(heap_arr), __asan_address_is_poisoned(heap_arr));
  return 0;
}
