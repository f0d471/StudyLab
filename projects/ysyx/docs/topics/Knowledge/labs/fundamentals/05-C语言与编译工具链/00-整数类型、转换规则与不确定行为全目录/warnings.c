/* warnings.c -- 隐式窄化与常量溢出：编译期警告是他们能给的最早信号。
 * 实测警告分级：常量装不下 unsigned char 是 -Woverflow，常量装不下
 * signed char 却报 -Wconversion，赋值窄化报 -Wconversion——分级看实现，
 * 不按"该不该"分。 */
#include <stdio.h>
#include <limits.h>

int main(void)
{
    short s = 30000;              /* 装得下，无警告 */
    unsigned char uc2 = 300;      /* -Woverflow：常量 300 装不进 unsigned char */
    signed char sc2 = 200;        /* -Wconversion：常量 200 装不进 signed char */
    short t = s * 1000;           /* -Wconversion：int 结果隐式落进 short */
    int k = INT_MAX + 1;          /* -Woverflow：常量表达式整型溢出 */
    printf("narrow_const_uc=%d\n", uc2);   /* 44 */
    printf("narrow_const_sc=%d\n", sc2);   /* -56 */
    printf("narrow_implicit=%d\n", t);     /* 30000000 mod 65536 取负段，实测定 */
    printf("const_ovf_fold=%d\n", k);      /* 常量折叠后的 UB 值，gcc 实测 -2147483648 */
    return 0;
}
