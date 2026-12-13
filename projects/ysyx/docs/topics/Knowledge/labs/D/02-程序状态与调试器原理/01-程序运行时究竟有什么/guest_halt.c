/* 客户机的停机约定：用一条专门的指令表示"程序到此结束"。
 * NEMU 在 riscv32 里选了 ebreak 充当 nemu_trap。
 * 这里写一个最小的 RISC-V 程序：输出一个字，然后 ebreak。
 * 用 qemu-riscv64 跑它，观察宿主对 ebreak 的处理。
 */

static const char msg[6] = "done\n";

void _start(void) {
  register long a0 asm("a0") = 1;
  register long a1 asm("a1") = (long)msg;
  register long a2 asm("a2") = 5;
  register long a7 asm("a7") = 64;
  asm volatile("ecall" : "+r"(a0) : "r"(a1), "r"(a2), "r"(a7) : "memory");
  asm volatile("ebreak");
  asm volatile("j .");
}
