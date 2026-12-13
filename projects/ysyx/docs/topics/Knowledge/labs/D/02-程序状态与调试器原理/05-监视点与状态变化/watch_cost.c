#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static volatile uint64_t sink;
static volatile uint64_t g_watch = 1;
static uint64_t g_watch_shadow;
static const char *expr_str = "42";

/* 软件监视点的两级代价，程序内部计时、各取三次最小值。
 * cheap：检查体只做"读表达式值、与旧值比较"——单次读加比较；
 * reeval：检查体先把监视表达式重新求值一遍（这里用一个最小的
 *   字符串转数值代表"求值有实际工作"），再比较——这是 NEMU 每条
 *   指令后重新调用 expr() 的形态。
 * 硬件对照：gdb 的 watch 命令走调试寄存器，由硬件比较，
 * argv 第二个参数 fire 时第 10 次迭代改变表达式的值，供单次触发演示。
 */

static __attribute__((noinline)) uint64_t cheap_reval(void) {
  return g_watch;
}

static __attribute__((noinline)) uint64_t reeval(void) {
  volatile const char *s = expr_str;
  uint64_t v = (uint64_t)strtoul((const char *)s, NULL, 10);
  return v + g_watch - g_watch;
}

static __attribute__((noinline)) int cmp_changed(uint64_t now) {
  int changed = now != g_watch_shadow;
  g_watch_shadow = now;
  return changed;
}

static uint64_t work_plain(uint64_t n) {
  uint64_t s = 0;
  for (uint64_t i = 0; i < n; i++) {
    s += i;
  }
  return s;
}

static uint64_t work_watched_cheap(uint64_t n) {
  uint64_t s = 0;
  g_watch_shadow = g_watch;
  for (uint64_t i = 0; i < n; i++) {
    s += i;
    if (cmp_changed(cheap_reval())) {
      sink = i;
    }
  }
  return s;
}

static uint64_t work_watched_reeval(uint64_t n) {
  uint64_t s = 0;
  g_watch_shadow = g_watch;
  for (uint64_t i = 0; i < n; i++) {
    s += i;
    if (cmp_changed(reeval())) {
      sink = i;
    }
  }
  return s;
}

static double ms_now(const struct timespec *t0) {
  struct timespec t1;
  clock_gettime(CLOCK_MONOTONIC, &t1);
  return (double)(t1.tv_sec - t0->tv_sec) * 1e3 + (double)(t1.tv_nsec - t0->tv_nsec) / 1e6;
}

typedef uint64_t (*worker)(uint64_t);

static double best_of_3(worker w, uint64_t n, uint64_t *sum_out) {
  double best = -1.0;
  struct timespec t0;
  for (int r = 0; r < 3; r++) {
    clock_gettime(CLOCK_MONOTONIC, &t0);
    uint64_t s = w(n);
    if (r == 2) {
      *sum_out = s;
    }
    double ms = ms_now(&t0);
    if (best < 0 || ms < best) {
      best = ms;
    }
  }
  return best;
}

int main(int argc, char **argv) {
  uint64_t n = 1000000ULL;
  int fire = 0;
  if (argc > 1) {
    n = strtoull(argv[1], NULL, 10);
  }
  if (argc > 2 && argv[2][0] == 'f') {
    fire = 1;
  }
  (void)fire; /* fire 由循环内的 hook 读取；单文件里保持命令行语义 */
  if (fire) {
    /* fire 模式走 reeval 路径并在第 10 次迭代改变值，供 gdb 演示 */
    uint64_t s = 0;
    g_watch_shadow = g_watch;
    for (uint64_t i = 0; i < n; i++) {
      s += i;
      if (i == 10) {
        g_watch = 2;
      }
      if (cmp_changed(cheap_reval())) {
        sink = i;
      }
    }
    printf("plain=%llu watched=%llu\n", (unsigned long long)s, (unsigned long long)s);
    return 0;
  }
  uint64_t a, b, c;
  double ms_plain = best_of_3(work_plain, n, &a);
  double ms_cheap = best_of_3(work_watched_cheap, n, &b);
  double ms_reeval = best_of_3(work_watched_reeval, n, &c);
  printf("plain=%llu cheap=%llu reeval=%llu\n",
         (unsigned long long)a, (unsigned long long)b, (unsigned long long)c);
  printf("plain_ms=%.1f cheap_ms=%.1f reeval_ms=%.1f\n", ms_plain, ms_cheap, ms_reeval);
  printf("cheap_ratio=%.2f reeval_ratio=%.2f\n",
         ms_cheap / ms_plain, ms_reeval / ms_plain);
  return 0;
}
