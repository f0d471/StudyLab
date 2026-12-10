/* readline_probe.c -- readline(3) 契约实测（stdin 非 tty 管道模式）：空行得空串不是 NULL、
 * EOF 且行空返回 NULL、add_history 正常登记。mini 循环，不写 NEMU 的 sdb_mainloop。 */
#include <stdio.h>
#include <stdlib.h>
#include <readline/readline.h>
#include <readline/history.h>

int main(void)
{
    int i = 1;
    for (;;) {
        char *line = readline("mini> ");
        if (line == NULL) {
            printf("read_%d=NULL\n", i);
            break;
        }
        if (line[0] != '\0') {
            add_history(line);
        }
        printf("read_%d=[%s]\n", i, line);
        i = i + 1;
        free(line);
    }
    return 0;
}
