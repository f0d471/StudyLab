#ifndef D4_CALLEE_H
#define D4_CALLEE_H

#include <stdint.h>

typedef int32_t (*reduce_op_t)(int32_t acc, int32_t elem);

int32_t scale_elem(int32_t x, int32_t factor);
int32_t sum_and_scale(const int32_t *arr, int32_t n, int32_t factor);
int32_t add_op(int32_t acc, int32_t elem);
int32_t xor_op(int32_t acc, int32_t elem);
int32_t apply_reduce(const int32_t *arr, int32_t n, reduce_op_t op, int32_t init);
int32_t fib_acc(int32_t n);
int32_t dispatch_metric(int32_t kind, const int32_t *arr, int32_t n);

#endif
