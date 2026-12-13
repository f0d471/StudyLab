/* shift.c -- 移位语义（6.5.7）实测：有定义的部分在这里跑；
 * 三类 UB（计数越宽、负计数、有符号左移溢出）放 mode 路径给 UBSan 抓。 */
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "plain";
    unsigned uc200 = 200;

    if (mode[0] == 'w') {                     /* wide：计数 >= 位宽，UB */
        int sh = argc > 2 ? atoi(argv[2]) : 32;
        unsigned v = 1u << sh;
        printf("shift_wide=%u\n", v);
        return 0;
    }
    if (mode[0] == 'n') {                     /* neg：负计数，UB */
        int sh = -1;
        unsigned v = 1u << sh;
        printf("shift_neg=%u\n", v);
        return 0;
    }
    if (mode[0] == 's') {                     /* soff：有符号左移结果不可表示，UB */
        int sh = 31;
        int v = 1 << sh;
        printf("shift_signed_oob=%d\n", v);
        return 0;
    }

    printf("unsigned_1sh31=%u\n", 1u << 31);  /* 2147483648：无符号移位永不溢出 */
    printf("signed_1sh30=%d\n", 1 << 30);     /* 1073741824：int 里可表示 */
    printf("neg_right=%d\n", -1 >> 1);        /* -1：有符号右移负值是实现定义（gcc 算术移位） */
    printf("neg_right_2=%d\n", -5 >> 1);      /* -3：同上，实现定义 */
    printf("uminus_right=%u\n", (unsigned)-1 >> 1); /* 2147483647：无符号右移补零 */
    printf("uchar_promo_shift=%d\n", (int)(uc200 << 1)); /* 400：先提升成 int 再移 */
    return 0;
}
