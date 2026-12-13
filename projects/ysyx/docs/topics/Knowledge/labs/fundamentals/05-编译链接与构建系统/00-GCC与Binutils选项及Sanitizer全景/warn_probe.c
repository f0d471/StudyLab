/* warn_probe.c -- 警告分级探针：每个函数踩一类警告，供 -Wall/-Wextra/-Wconversion 覆盖差实测 */
#include <stdio.h>

static int unused_var = 7;                /* -Wall：静态未用变量 */

int sign_compare(int a, unsigned b)
{
    return a < b;                          /* -Wextra/-Wall 的 -Wsign-compare */
}

int narrow(int x)
{
    short t = x * 1000;                    /* -Wconversion：int 隐式落 short */
    return t;
}

int main(void)
{
    printf("%d %d\n", sign_compare(-1, 2u), narrow(30000));
    return 0;
}
