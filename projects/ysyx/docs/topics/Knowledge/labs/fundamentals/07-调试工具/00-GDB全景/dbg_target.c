/* dbg_target.c -- GDB 全景探针目标程序：有函数、局部变量、数组与循环，
 * 供断点/监视点/单步/栈帧/表达式/内存检查各命令族实测。 */
#include <stdio.h>

int acc = 0;

int scale(int v)
{
    return v * 2;
}

int accumulate(int n)
{
    int buf[4] = {1, 2, 3, 4};
    int i;
    for (i = 0; i < n && i < 4; i++) {
        acc += scale(buf[i]);
    }
    return acc;
}

int main(void)
{
    int r = accumulate(3);
    printf("r=%d acc=%d\n", r, acc);
    return 0;
}
