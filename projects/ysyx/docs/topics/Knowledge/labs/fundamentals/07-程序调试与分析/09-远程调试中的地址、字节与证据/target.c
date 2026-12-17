volatile unsigned g_val=0x1234;
void _start(void) {
  g_val = g_val + 1;
  __asm__ volatile ("" ::: "memory");
  __asm__ volatile ("li a7,93; li a0,0; ecall");
}
