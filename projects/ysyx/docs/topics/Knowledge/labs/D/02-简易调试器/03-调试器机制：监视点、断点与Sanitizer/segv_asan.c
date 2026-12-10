#include <stdio.h>
#include <stdlib.h>

/* 段错误靶子：向只读映射与未映射地址各写一次。
 * 默认构建：core dump，只有 "Segmentation fault" 一句话；
 * ASan 构建：SIGSEGV 报告带访问类型、地址与调用栈。
 * 第二阶段故意制造堆上的 use-after-free，ASan 同样当场点名。
 */

static void write_ro(void) {
  volatile int *ro = (volatile int *)(const void *)"this is a read-only string";
  *ro = 42;
}

static void write_wild(void) {
  volatile int *wild = (volatile int *)(unsigned long)0x12345678UL;
  *wild = 7;
}

static void use_after_free(void) {
  int *p = malloc(sizeof(int) * 4);
  p[0] = 1;
  free(p);
  printf("stale read: %d\n", p[0]);
}

static void leak_some(void) {
  int *p = malloc(sizeof(int) * 16);
  p[0] = 1;
  printf("leaked a block at %p without freeing\n", (void *)p);
  /* 故意不 free：LeakSanitizer 在进程退出时盘点 */
}

int main(int argc, char **argv) {
  if (argc < 2) {
    printf("usage: %s ro|wild|uaf|leak\n", argv[0]);
    return 2;
  }
  switch (argv[1][0]) {
    case 'r': write_ro(); break;
    case 'w': write_wild(); break;
    case 'u': use_after_free(); break;
    case 'l': leak_some(); break;
    default: printf("unknown mode\n"); return 2;
  }
  printf("survived\n");
  return 0;
}
