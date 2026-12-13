/* limits.c -- <limits.h> 契约值实测：每个宏是标准给的下限/上限承诺，
 * 编译器只会更宽不会更窄。CHAR_MIN/MAX 顺带回答 char 有没有符号。 */
#include <stdio.h>
#include <limits.h>

int main(void)
{
    printf("char_bit=%d\n", CHAR_BIT);
    printf("schar_min=%d schar_max=%d uchar_max=%d\n", SCHAR_MIN, SCHAR_MAX, UCHAR_MAX);
    printf("char_min=%d char_max=%d\n", CHAR_MIN, CHAR_MAX);
    printf("shrt_min=%d shrt_max=%d ushrt_max=%d\n", SHRT_MIN, SHRT_MAX, USHRT_MAX);
    printf("int_min=%d int_max=%d uint_max=%u\n", INT_MIN, INT_MAX, UINT_MAX);
    printf("long_min=%ld long_max=%ld ulong_max=%lu\n", LONG_MIN, LONG_MAX, ULONG_MAX);
    printf("llong_min=%lld llong_max=%lld ullong_max=%llu\n", LLONG_MIN, LLONG_MAX, ULLONG_MAX);
    return 0;
}
