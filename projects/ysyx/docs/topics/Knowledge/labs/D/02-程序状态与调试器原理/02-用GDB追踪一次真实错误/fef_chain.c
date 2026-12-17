#include <stdio.h>
#include <stdlib.h>

/* Fault / Error / Failure 链：讲义的调试学模型，用它的经典例子。
 * fault：把比较写成了赋值 if (p = NULL)，实现错误；
 * error：key=7 时 p 原本为空，但赋值表达式为假，错误地跳过了返回分支；
 * failure：直到后面的解引用才段错误，观测点离 fault 很远。
 * 编译时加 -DUSE_ASSERT 在解引用之前插一道闸（p 为 NULL 即中止）；加 -DFIXED 用 == 修复。
 */

static int *find_slot(int *pool, int n, int key) {
  int *p = NULL;
  for (int i = 0; i < n; i++) {
    if (pool[i] == key) {
      p = &pool[i];
    }
  }
  return p;
}

int main(void) {
  static int pool[8] = {3, 1, 4, 1, 5, 9, 2, 6};
  int *p = find_slot(pool, 8, 7); /* 7 不在池里，p 为 NULL 是正常结果 */

  printf("find_slot returned: %p\n", (void *)p);
#ifdef FIXED
  if (p == NULL) {
    printf("key not found, nothing to write\n");
    return 0;
  }
#else
  if (p = NULL) { /* fault：赋值顶替了比较 */
    printf("key not found, nothing to write\n");
    return 0;
  }
#endif
#ifdef USE_ASSERT
  if (p != NULL) {
    fputs("assert passed\n", stderr);
  } else {
    fputs("assert: p is NULL, stop before the deref\n", stderr);
    abort();
  }
#endif
  *p = 42; /* failure 在这里才观测到 */
  printf("wrote 42\n");
  return 0;
}
