/* dbg_probe.c -- -g 系列探针：带宏与多行函数，.s 里的调试指令随 -g 级别变化 */
#define ANSWER 42

int add_then_scale(int a, int b)
{
    int s = a + b;
    return s * ANSWER;
}

int main(void)
{
    return add_then_scale(1, 2) == 126 ? 0 : 1;
}
