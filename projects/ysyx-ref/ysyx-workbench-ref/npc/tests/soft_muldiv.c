#include <am.h>
#include <klib-macros.h>
#include <stdint.h>

/* D8 T14: Runtime-variable software multiply/divide/remainder verification on RV32E.
 * Volatile operands prevent compile-time constant folding; avoids /0 and INT32_MIN / -1.
 */
static volatile int32_t g_sa = -123456;
static volatile int32_t g_sb = 789;
static volatile uint32_t g_ua = 0x89abcdefu;
static volatile uint32_t g_ub = 0x12345u;
static volatile int64_t g_s64a = -1234567890123LL;
static volatile int64_t g_s64b = 98765LL;

__attribute__((noinline)) static int32_t do_smul(int32_t a, int32_t b) { return a * b; }
__attribute__((noinline)) static int32_t do_sdiv(int32_t a, int32_t b) { return a / b; }
__attribute__((noinline)) static int32_t do_srem(int32_t a, int32_t b) { return a % b; }
__attribute__((noinline)) static uint32_t do_udiv(uint32_t a, uint32_t b) { return a / b; }
__attribute__((noinline)) static uint32_t do_urem(uint32_t a, uint32_t b) { return a % b; }
__attribute__((noinline)) static int64_t do_mul64(int64_t a, int64_t b) { return a * b; }

int main(const char *args) {
  (void)args;
  int32_t sa = g_sa, sb = g_sb;
  uint32_t ua = g_ua, ub = g_ub;
  int64_t s64a = g_s64a, s64b = g_s64b;

  int32_t pm = do_smul(sa, sb);
  int32_t q  = do_sdiv(sa, sb);
  int32_t r  = do_srem(sa, sb);
  if (pm != -97406784) return 1;
  if (q * sb + r != sa) return 2;
  if (q != -156 || r != -372) return 3;

  uint32_t uq = do_udiv(ua, ub);
  uint32_t ur = do_urem(ua, ub);
  if (uq * ub + ur != ua) return 4;
  if (uq != 30976u || ur != 12527u) return 5;

  int64_t p64 = do_mul64(s64a, s64b);
  if (p64 != -121932097667998095LL) return 6;

  return 0;
}
