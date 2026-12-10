/* oob.c -- 数组下标越界（6.5.6：下标不合法即未定义行为）实测。
 * 普通构建静默跑完，ASan 构建当场点名 stack-buffer-overflow。 */
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "plain";
    int a[4] = {10, 20, 30, 40};

    if (mode[0] == 'o') {                     /* oob：写 a[4]，越界 */
        a[4] = 1;
        printf("oob_write_done=%d\n", a[3]);
        return 0;
    }

    printf("in_range_last=%d\n", a[3]);       /* 40：合法最后元素 */
    printf("one_past_addr_ok=%d\n", (a + 4) != (int *)0); /* 尾后一位置可形成，不可解引用 */
    return 0;
}
