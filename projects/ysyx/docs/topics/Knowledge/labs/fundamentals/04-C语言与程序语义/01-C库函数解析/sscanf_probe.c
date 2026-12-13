/* sscanf_probe.c -- sscanf(3) 契约实测：返回值三态（成功项数/匹配失败 0/输入耗尽 EOF）、
 * %n 记位、域宽截断、%* 抑制赋值。输入全部是程序内固定缓冲，输出稳定。 */
#include <stdio.h>

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "plain";
    if (mode[0] == 'x') {                     /* hex：%x 读 0x 前缀十六进制 */
        int v = 0;
        int got = sscanf("0x10", "%x", &v);
        printf("hexx got=%d val=%d\n", got, v);
        return 0;
    }

    char cmd[16];
    int a = -1, b = -1, n = -1;

    int r1 = sscanf("si 4 0x10", "%15s %d", cmd, &a);
    printf("full got=%d cmd=%s a=%d\n", r1, cmd, a);

    int r2 = sscanf("si 4", "%15s %d %d", cmd, &a, &b);
    printf("partial got=%d cmd=%s a=%d b=%d\n", r2, cmd, a, b);

    a = -1;
    int r3 = sscanf("x abc", "%d", &a);
    printf("match_fail got=%d a=%d\n", r3, a);

    int r4 = sscanf("hello 123", "%15s %n", cmd, &n);
    printf("npos got=%d cmd=%s n=%d\n", r4, cmd, n);

    int r5 = sscanf("12345", "%3d", &a);
    printf("width got=%d a=%d\n", r5, a);

    int r6 = sscanf("1 2 3", "%d %*d %d", &a, &b);
    printf("suppress got=%d a=%d b=%d\n", r6, a, b);

    int r7 = sscanf("hello     123", "%15s %n", cmd, &n);
    printf("spaces got=%d cmd=%s n=%d\n", r7, cmd, n);
    return 0;
}
