static const char msg[] = "hello from _start\n";

void _start(void) {
  register long a0 asm("a0") = 1;
  register long a1 asm("a1") = (long)msg;
  register long a2 asm("a2") = sizeof(msg) - 1;
  register long a7 asm("a7") = 64;
  asm volatile("ecall" : "+r"(a0) : "r"(a1), "r"(a2), "r"(a7) : "memory");
#ifndef NO_EXIT
  a0 = 7;
  a7 = 94;
  asm volatile("ecall" : "+r"(a0) : "r"(a7));
#endif
}
