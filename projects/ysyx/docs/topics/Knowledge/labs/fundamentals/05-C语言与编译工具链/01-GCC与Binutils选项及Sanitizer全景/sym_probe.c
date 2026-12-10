/* sym_probe.c -- 符号三视图探针：全局/静态/未用变量各一个，供 nm 与 objdump -t 对照 */
#include <stdio.h>

int global_used = 1;
static int static_used = 2;
int global_unused = 3;

int exported(void)
{
    return global_used + static_used;
}

static int hidden(void)
{
    return global_unused;
}

int main(void)
{
    printf("sym=%d %d\n", exported(), hidden());
    return 0;
}
