volatile int remote_acc = 0x100;

void _start(void) {
  remote_acc = remote_acc + 0x23;
  __asm__ volatile (
    "li a7, 93\n\t"
    "li a0, 0\n\t"
    "ecall\n\t"
  );
}
