/* strtok_probe.c -- strtok(3) 契约实测：连续分隔符当一个用（不产生空 token）、原串被改写、
 * 内部静态状态（不可重入）、NULL 续切。模式由 argv 选择，输出行全部稳定。 */
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "plain";

    if (mode[0] == 's') {                     /* state：内部静态状态与不可重入 */
        char s1[] = "a1,b1,c1";
        char s2[] = "a2,b2,c2";
        printf("mix_a1=%s\n", strtok(s1, ","));
        printf("mix_a2=%s\n", strtok(s2, ","));
        printf("mix_b1=%s\n", strtok(NULL, ","));
        printf("mix_b2=%s\n", strtok(NULL, ","));
        return 0;
    }

    char s[] = "a,b,,c";
    char *t = strtok(s, ",");
    int i = 1;
    while (t != NULL) {
        printf("tok_%d=%s\n", i, t);
        i = i + 1;
        t = strtok(NULL, ",");
    }
    printf("tok_count=%d\n", i - 1);          /* 3：a、b、c */
    printf("tok_bytes=");                     /* 原串逐字节：两个逗号被换成 0 */
    for (int k = 0; k < (int)sizeof(s); k++) {
        printf("%d,", (unsigned char)s[k]);
    }
    printf("\n");
    return 0;
}
