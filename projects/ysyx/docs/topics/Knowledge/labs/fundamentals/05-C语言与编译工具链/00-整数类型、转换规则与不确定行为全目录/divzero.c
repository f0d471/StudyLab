/* divzero.c -- 除零与模零（6.5.5 约束）实测：整数 0 作除数没有约束允许，
 * 普通构建死在 SIGFPE（退出码 136），UBSan 构建报 integer-divide-by-zero。 */
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "div";
    int x = 7;
    int z = 0;

    if (mode[0] == 'd') {
        int v = x / z;
        printf("div_zero=%d\n", v);
        return 0;
    }
    int v = x % z;                            /* mod */
    printf("mod_zero=%d\n", v);
    return 0;
}
