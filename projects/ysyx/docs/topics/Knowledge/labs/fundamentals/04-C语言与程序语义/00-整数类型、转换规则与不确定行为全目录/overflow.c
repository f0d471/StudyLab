/* overflow.c -- 有符号溢出（6.5 exceptional condition）与 INT_MIN/-1（6.5.5）实测。
 * 四个用例全是未定义行为：普通构建走 mode 路径观察其表现，UBSan 构建逐个点名。
 * 模式分派用 strcmp 全名比较，避免首字母撞名。无符号同运算按 2^N 取模，
 * 有定义，进默认路径对照。 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "plain";
    int big = INT_MAX, small = INT_MIN, one = 1;

    if (strcmp(mode, "add") == 0) {           /* INT_MAX+1 */
        int v = big + one;
        printf("ovf_add=%d\n", v);
        return 0;
    }
    if (strcmp(mode, "sub") == 0) {           /* INT_MIN-1 */
        int v = small - one;
        printf("ovf_sub=%d\n", v);
        return 0;
    }
    if (strcmp(mode, "mul") == 0) {           /* INT_MAX*2 */
        int v = big * 2;
        printf("ovf_mul=%d\n", v);
        return 0;
    }
    if (strcmp(mode, "minint") == 0) {        /* INT_MIN/-1，商不可表示。
         * 分子从 argv 取，防止 gcc 把常量除法折叠成 INT_MIN（编译期就绕过硬件） */
        int n = argc > 2 ? atoi(argv[2]) : INT_MIN;
        int v = n / -1;
        printf("ovf_minint_div=%d\n", v);
        return 0;
    }

    /* 对照：同样的运算落到无符号类型就是 2^N 取模，处处有定义 */
    unsigned ub = (unsigned)INT_MAX;
    printf("uadd_wrap=%u\n", ub + 1u);        /* 2147483648 */
    printf("usub_wrap=%u\n", 0u - 1u);        /* 4294967295 */
    printf("umul_wrap=%u\n", (unsigned)INT_MAX * 2u); /* 4294967294 */
    printf("trunc_div_neg=%d\n", -7 / 2);     /* -3：商朝零截断 */
    printf("mod_sign=%d\n", -7 % 2);          /* -1：余数跟被除数同号 */
    return 0;
}
