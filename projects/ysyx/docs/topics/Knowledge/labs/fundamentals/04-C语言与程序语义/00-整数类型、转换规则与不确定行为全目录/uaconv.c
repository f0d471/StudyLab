/* uaconv.c -- 通常算术转换（6.3.1.8）矩阵实测：11 种整数类型两两相加，
 * _Generic 在编译期判出结果类型。值一律取 0，运算本身零风险。
 * 本文件行宽与配对清单由脚本生成，类型表与 fundamentals 章正文一致。 */
#include <stdio.h>

#define TN(x) _Generic((x), \
    char: "char", \
    signed char: "signed char", \
    unsigned char: "unsigned char", \
    short: "short", \
    unsigned short: "unsigned short", \
    int: "int", \
    unsigned int: "unsigned int", \
    long: "long", \
    unsigned long: "unsigned long", \
    long long: "long long", \
    unsigned long long: "unsigned long long")

#define ROW(T1, T2) printf("%-18s + %-18s -> %s\n", #T1, #T2, TN((T1)0 + (T2)0));

#define PAIRS(X) \
    X(char, char) X(char, signed char) \
    X(char, unsigned char) X(char, short) \
    X(char, unsigned short) X(char, int) \
    X(char, unsigned int) X(char, long) \
    X(char, unsigned long) X(char, long long) \
    X(char, unsigned long long) X(signed char, char) \
    X(signed char, signed char) X(signed char, unsigned char) \
    X(signed char, short) X(signed char, unsigned short) \
    X(signed char, int) X(signed char, unsigned int) \
    X(signed char, long) X(signed char, unsigned long) \
    X(signed char, long long) X(signed char, unsigned long long) \
    X(unsigned char, char) X(unsigned char, signed char) \
    X(unsigned char, unsigned char) X(unsigned char, short) \
    X(unsigned char, unsigned short) X(unsigned char, int) \
    X(unsigned char, unsigned int) X(unsigned char, long) \
    X(unsigned char, unsigned long) X(unsigned char, long long) \
    X(unsigned char, unsigned long long) X(short, char) \
    X(short, signed char) X(short, unsigned char) \
    X(short, short) X(short, unsigned short) \
    X(short, int) X(short, unsigned int) \
    X(short, long) X(short, unsigned long) \
    X(short, long long) X(short, unsigned long long) \
    X(unsigned short, char) X(unsigned short, signed char) \
    X(unsigned short, unsigned char) X(unsigned short, short) \
    X(unsigned short, unsigned short) X(unsigned short, int) \
    X(unsigned short, unsigned int) X(unsigned short, long) \
    X(unsigned short, unsigned long) X(unsigned short, long long) \
    X(unsigned short, unsigned long long) X(int, char) \
    X(int, signed char) X(int, unsigned char) \
    X(int, short) X(int, unsigned short) \
    X(int, int) X(int, unsigned int) \
    X(int, long) X(int, unsigned long) \
    X(int, long long) X(int, unsigned long long) \
    X(unsigned int, char) X(unsigned int, signed char) \
    X(unsigned int, unsigned char) X(unsigned int, short) \
    X(unsigned int, unsigned short) X(unsigned int, int) \
    X(unsigned int, unsigned int) X(unsigned int, long) \
    X(unsigned int, unsigned long) X(unsigned int, long long) \
    X(unsigned int, unsigned long long) X(long, char) \
    X(long, signed char) X(long, unsigned char) \
    X(long, short) X(long, unsigned short) \
    X(long, int) X(long, unsigned int) \
    X(long, long) X(long, unsigned long) \
    X(long, long long) X(long, unsigned long long) \
    X(unsigned long, char) X(unsigned long, signed char) \
    X(unsigned long, unsigned char) X(unsigned long, short) \
    X(unsigned long, unsigned short) X(unsigned long, int) \
    X(unsigned long, unsigned int) X(unsigned long, long) \
    X(unsigned long, unsigned long) X(unsigned long, long long) \
    X(unsigned long, unsigned long long) X(long long, char) \
    X(long long, signed char) X(long long, unsigned char) \
    X(long long, short) X(long long, unsigned short) \
    X(long long, int) X(long long, unsigned int) \
    X(long long, long) X(long long, unsigned long) \
    X(long long, long long) X(long long, unsigned long long) \
    X(unsigned long long, char) X(unsigned long long, signed char) \
    X(unsigned long long, unsigned char) X(unsigned long long, short) \
    X(unsigned long long, unsigned short) X(unsigned long long, int) \
    X(unsigned long long, unsigned int) X(unsigned long long, long) \
    X(unsigned long long, unsigned long) X(unsigned long long, long long) \
    X(unsigned long long, unsigned long long)

int main(void)
{
    printf("sizeof_char=%zu sizeof_schar=%zu sizeof_uchar=%zu\n",
           sizeof(char), sizeof(signed char), sizeof(unsigned char));
    printf("sizeof_short=%zu sizeof_ushort=%zu sizeof_int=%zu sizeof_uint=%zu\n",
           sizeof(short), sizeof(unsigned short), sizeof(int), sizeof(unsigned int));
    printf("sizeof_long=%zu sizeof_ulong=%zu sizeof_ll=%zu sizeof_ull=%zu\n",
           sizeof(long), sizeof(unsigned long), sizeof(long long), sizeof(unsigned long long));
    PAIRS(ROW)
    return 0;
}
