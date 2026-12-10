/* promote.c -- 整数提升（6.3.1.1）实测：小类型运算一律先升到 int/unsigned int。
 * 每个 printf 打一行稳定的"标签=值"，供 check.sh 逐条比对。
 * short s = 40000 是故意留的隐式窄化：常量装不下，值在初始化那一刻就变味。 */
#include <stdio.h>

int main(void)
{
    char c = 'a';
    signed char sc = -100;
    unsigned char uc = 200;
    unsigned short us = 60000;
    short s = 40000;              /* -Wconversion：装不下，实际得到 -25536 */
    short s2 = 30000;             /* 装得下，做干净的提升对照 */
    int i = -1;

    printf("sizeof_char_expr=%zu\n", sizeof('a'));
    printf("sizeof_char_plus=%zu\n", sizeof(c + c));
    printf("sizeof_uchar_plus=%zu\n", sizeof(uc + uc));
    printf("sizeof_schar_shift=%zu\n", sizeof(sc << 1));
    printf("sizeof_eq_expr=%zu\n", sizeof(1 == 1));

    printf("uc_plus_uc=%d\n", uc + uc);          /* 400：int 里算，装得下 */
    printf("uc_wrap_back=%d\n", (unsigned char)(uc + uc)); /* 144：回窄才绕回 */
    printf("sc_plus_sc=%d\n", sc + sc);          /* -200：int 里算 */
    printf("sc_wrap_back=%d\n", (signed char)(sc + sc));   /* 56：-200 mod 256 */
    printf("s_plus_s=%d\n", s + s);              /* -51072：s 早已是 -25536 */
    printf("s2_plus_s2=%d\n", s2 + s2);          /* 60000：提升后在 int 里算得下 */
    printf("short_wrap_back=%d\n", (short)(s + s));        /* 14464：-51072 mod 65536 */
    printf("us_plus_us=%d\n", us + us);          /* 120000：同为 int */

    /* 同值不同型的比较陷阱：-1 在比较里按对方类型换一次身份 */
    printf("int_lt_unsigned=%d\n", i < 200u);    /* 0：-1 转成 UINT_MAX */
    printf("schar_lt_int=%d\n", sc < 200);       /* 1：sc 提升成 int，值保留 */
    printf("uchar_lt_int=%d\n", uc < sc);        /* 0：200 与 -100 都在 int 里比 */
    return 0;
}
