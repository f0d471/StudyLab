#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/ptrace.h>
#include <sys/types.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc < 3) return 2;
  unsigned long bp_addr = strtoul(argv[2], NULL, 16);
  pid_t child = fork();
  if (child == 0) {
    ptrace(PTRACE_TRACEME, 0, NULL, NULL);
    raise(SIGSTOP);
    execl(argv[1], argv[1], NULL);
    _exit(127);
  }
  int st = 0;
  waitpid(child, &st, 0);
  ptrace(PTRACE_SETOPTIONS, child, 0, PTRACE_O_TRACEEXEC);
  ptrace(PTRACE_CONT, child, 0, 0);
  waitpid(child, &st, 0);

  long orig = ptrace(PTRACE_PEEKDATA, child, (void *)bp_addr, NULL);
  printf("orig_byte=0x%02lx\n", (unsigned long)(orig & 0xff));
  long patched = (orig & ~0xffL) | 0xccL;
  ptrace(PTRACE_POKEDATA, child, (void *)bp_addr, (void *)patched);
  ptrace(PTRACE_CONT, child, 0, 0);
  waitpid(child, &st, 0);

  struct user_regs_struct regs;
  ptrace(PTRACE_GETREGS, child, NULL, &regs);
  printf("trap_sig=%d rip_delta=%lld\n", WSTOPSIG(st), (long long)(regs.rip - bp_addr));

  ptrace(PTRACE_POKEDATA, child, (void *)bp_addr, (void *)orig);
  regs.rip = bp_addr;
  ptrace(PTRACE_SETREGS, child, NULL, &regs);

  ptrace(PTRACE_SINGLESTEP, child, 0, 0);
  waitpid(child, &st, 0);
  ptrace(PTRACE_GETREGS, child, NULL, &regs);
  printf("single_step_bytes=%lld\n", (long long)(regs.rip - bp_addr));

  ptrace(PTRACE_CONT, child, 0, 0);
  waitpid(child, &st, 0);
  printf("exited=%d code=%d\n", WIFEXITED(st), WEXITSTATUS(st));
  return 0;
}
