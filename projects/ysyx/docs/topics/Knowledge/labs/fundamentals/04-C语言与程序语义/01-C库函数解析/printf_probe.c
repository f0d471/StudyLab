/* printf_probe.c -- printf(3) 转换说明实测：宽度/零填充/精度/星宽/%%，
 * 参数与转换说明不匹配是未定义行为（编译期 -Wformat 能给最早信号，判据抓警告行）。 */
#include <stdio.h>

int main(void)
{
    printf("d5=[%5d]\n", 42);
    printf("d05=[%05d]\n", -42);
    printf("f2=[%.2f]\n", 3.14159);
    printf("s3=[%.3s]\n", "hello");
    printf("pct=[100%%]\n");
    printf("star=[%*d]\n", 6, 42);
    printf("xh=[%#x]\n", 255);
    printf("c=[%c]\n", 'A');
    int w = printf("ret_probe=ABC\n");
    printf("ret=%d\n", w);
    return 0;
}
