/* conv.c -- 转换取值规则（6.3.1.2/6.3.1.3）实测：无符号按 N 取模、截断取零、
 * 有符号窄化是实现定义。UB 用例（浮点超出目标范围）不进默认路径，放 foob 模式。 */
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "plain";

    if (mode[0] == 'f' && mode[1] == 'o') {   /* foob：float out-of-bounds，UBSan 跑 */
        double d = 1e10;
        int v = (int)d;                        /* 超出 int 值域：未定义行为 */
        printf("float_to_int_oob=%d\n", v);
        return 0;
    }

    unsigned u = 0u - 1;
    printf("unsigned_zero_minus_one=%u\n", u);          /* 4294967295：mod 2^32 */
    printf("uchar_from_minus1=%d\n", (unsigned char)-1);/* 255：mod 2^8 */
    printf("uchar_from_300=%d\n", (unsigned char)300);  /* 44：300-256 */
    printf("ushort_from_65537=%d\n", (unsigned short)65537); /* 1 */
    printf("schar_from_200=%d\n", (signed char)200);    /* -56：实现定义（gcc 取模） */
    printf("short_from_100000=%d\n", (short)100000);    /* -31072：实现定义 */
    printf("bool_from_two=%d\n", (_Bool)2);             /* 1：非零一律得 1 */

    printf("trunc_pos=%d\n", (int)1.9);                 /* 1：朝零截断 */
    printf("trunc_neg=%d\n", (int)-1.9);                /* -1：朝零截断 */
    printf("trunc_half=%d\n", (int)-1.5);               /* -1：不是四舍五入 */
    printf("ulong_from_1e10=%lu\n", (unsigned long)1e10);/* 10000000000：值域内，有定义 */
    return 0;
}
