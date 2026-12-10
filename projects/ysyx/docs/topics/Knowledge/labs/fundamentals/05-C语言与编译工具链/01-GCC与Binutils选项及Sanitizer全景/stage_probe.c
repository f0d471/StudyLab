/* stage_probe.c -- 四阶段探针原料：一行 printf，足够让 -v 打出 cc1/as/collect2 全链 */
#include <stdio.h>
int main(void)
{
    printf("stage=ok\n");
    return 0;
}
