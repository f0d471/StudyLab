/* rv_target.c -- RV32 远程调试目标（freestanding，无 libc）：
 * qemu-riscv32 -g 起 gdbstub，gdb-multiarch 经 remote 协议连上后
 * 断点/寄存器/内存检查走远程协议。退出码 = x & 0xff = 53。 */
int main(void)
{
    int x = 0x1234;
    x = x + 1;
    return x & 0xff;        /* 0x35 = 53 */
}
