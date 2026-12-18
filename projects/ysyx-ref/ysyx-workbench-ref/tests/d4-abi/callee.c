#include "callee.h"

/* Disable inlining via noinline so -O2 still retains identifiable call/ret edges
 * where needed for D4/D7 ftrace fixture comparison, while keeping tail-call
 * optimization visible in dispatch_metric.
 */
__attribute__((noinline))
int32_t scale_elem(int32_t x, int32_t factor) {
  if (x < 0) {
    return x * factor - 1;
  }
  return x * factor + 2;
}

__attribute__((noinline))
int32_t sum_and_scale(const int32_t *arr, int32_t n, int32_t factor) {
  int32_t acc = 0;
  for (int32_t i = 0; i < n; i++) {
    acc += scale_elem(arr[i], factor);
  }
  return acc;
}

__attribute__((noinline))
int32_t add_op(int32_t acc, int32_t elem) {
  return acc + elem;
}

__attribute__((noinline))
int32_t xor_op(int32_t acc, int32_t elem) {
  return acc ^ elem;
}

__attribute__((noinline))
int32_t apply_reduce(const int32_t *arr, int32_t n, reduce_op_t op, int32_t init) {
  int32_t acc = init;
  for (int32_t i = 0; i < n; i++) {
    acc = op(acc, arr[i]);
  }
  return acc;
}

__attribute__((noinline))
int32_t fib_acc(int32_t n) {
  if (n <= 1) {
    return n;
  }
  return fib_acc(n - 1) + fib_acc(n - 2);
}

/* Tail-call candidate under -O2: direct tail jump to apply_reduce or sum_and_scale. */
__attribute__((noinline))
int32_t dispatch_metric(int32_t kind, const int32_t *arr, int32_t n) {
  if (kind == 0) {
    return sum_and_scale(arr, n, 3);
  }
  return apply_reduce(arr, n, xor_op, 0x55);
}
