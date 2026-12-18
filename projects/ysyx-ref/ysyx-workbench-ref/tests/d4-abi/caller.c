#include <stdint.h>
#include "callee.h"

extern int32_t abi_probe_call(const int32_t *arr, int32_t n, int32_t factor, uint32_t *log_out);

/* Volatile runtime inputs prevent constant folding across -O0 and -O2. */
volatile int32_t g_arr_pos[4] = { 1, 2, 3, 4 };
volatile int32_t g_arr_neg[4] = { -3, 0, 5, -2 };
volatile int32_t g_n_pos = 4;
volatile int32_t g_n_zero = 0;
volatile int32_t g_factor_a = 3;
volatile int32_t g_factor_b = -2;
volatile reduce_op_t g_cb_add = add_op;
volatile reduce_op_t g_cb_xor = xor_op;
volatile int32_t g_fib_n = 5;
volatile int32_t g_kind0 = 0;
volatile int32_t g_kind1 = 1;

uint32_t g_probe_log_a[6];
uint32_t g_probe_log_b[6];

int d4_main(void) {
  int32_t r;

  /* T2: ABI probe with distinct inputs */
  /* pos={1,2,3,4}, factor=3: (1*3+2)+(2*3+2)+(3*3+2)+(4*3+2) = 5+8+11+14 = 38 */
  r = abi_probe_call((const int32_t *)g_arr_pos, g_n_pos, g_factor_a, g_probe_log_a);
  if (r != 38) return 1;
  if ((g_probe_log_a[0] & 0xfu) != 0) return 2;
  if (g_probe_log_a[2] != 0x12345678u) return 3;
  if (g_probe_log_a[3] != 0x89abcdefu) return 4;
  if (g_probe_log_a[4] != g_probe_log_a[0]) return 5;
  if ((int32_t)g_probe_log_a[5] != 38) return 6;

  /* neg={-3,0,5,-2}, factor=-2:
   * x=-3 (<0): -3*-2-1 = 5
   * x= 0 (>=0): 0*-2+2 = 2
   * x= 5 (>=0): 5*-2+2 = -8
   * x=-2 (<0): -2*-2-1 = 3
   * sum = 5 + 2 - 8 + 3 = 2
   */
  r = abi_probe_call((const int32_t *)g_arr_neg, g_n_pos, g_factor_b, g_probe_log_b);
  if (r != 2) return 7;
  if (g_probe_log_b[2] != 0x12345678u || g_probe_log_b[3] != 0x89abcdefu) return 8;
  if (g_probe_log_b[4] != g_probe_log_b[0]) return 9;

  /* T3: zero-length array boundary */
  r = sum_and_scale((const int32_t *)g_arr_pos, g_n_zero, g_factor_a);
  if (r != 0) return 10;

  /* Indirect callbacks */
  r = apply_reduce((const int32_t *)g_arr_pos, g_n_pos, g_cb_add, 10);
  if (r != 20) return 11;
  /* 0x55 ^ 1 ^ 2 ^ 3 ^ 4 = 0x55 ^ 4 = 0x51 */
  r = apply_reduce((const int32_t *)g_arr_pos, g_n_pos, g_cb_xor, 0x55);
  if (r != 0x51) return 12;
  r = apply_reduce((const int32_t *)g_arr_neg, g_n_zero, g_cb_add, 77);
  if (r != 77) return 13;

  /* Recursive call: fib(5) = 5 */
  r = fib_acc(g_fib_n);
  if (r != 5) return 14;

  /* Tail-call candidates */
  r = dispatch_metric(g_kind0, (const int32_t *)g_arr_pos, g_n_pos);
  if (r != 38) return 15;
  r = dispatch_metric(g_kind1, (const int32_t *)g_arr_pos, g_n_pos);
  if (r != 0x51) return 16;

  return 0;
}

__attribute__((section(".entry"), naked))
void _start(void) {
  __asm__ volatile(
      "la sp, _stack_pointer\n"
      "la t0, __bss_start\n"
      "la t1, __bss_end\n"
      "1:\n"
      "bgeu t0, t1, 2f\n"
      "sw zero, 0(t0)\n"
      "addi t0, t0, 4\n"
      "j 1b\n"
      "2:\n"
      "call d4_main\n"
      "ebreak\n"
      "j .\n");
}
