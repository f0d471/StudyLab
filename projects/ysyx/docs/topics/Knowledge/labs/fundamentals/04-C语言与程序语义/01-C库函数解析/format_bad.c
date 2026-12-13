/* format_bad.c -- 故意参数不匹配：printf("%d", 1.5)。-Wformat 在编译期给出最早信号。
 * 这个文件只用于编译抓警告，不运行（不匹配在运行期是未定义行为）。 */
#include <stdio.h>

void bad(void)
{
    printf("bad=%d\n", 1.5);
}
