#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ptrace.h>
#include <sys/types.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <unistd.h>

static pid_t spawn_traced(const char *prog) {
  pid_t child = fork();
  if (child < 0) {
    perror("fork");
    exit(1);
  }
  if (child == 0) {
    if (ptrace(PTRACE_TRACEME, 0, NULL, NULL) < 0) {
      perror("PTRACE_TRACEME");
      _exit(126);
    }
    raise(SIGSTOP);
    execl(prog, prog, NULL);
    perror("execl");
    _exit(127);
  }
  int status = 0;
  waitpid(child, &status, 0);
  ptrace(PTRACE_SETOPTIONS, child, 0, PTRACE_O_TRACEEXEC);
  ptrace(PTRACE_CONT, child, 0, 0);
  waitpid(child, &status, 0); /* stop right after execve */
  return child;
}

static int run_swbp(const char *prog, unsigned long bp_addr) {
  pid_t child = spawn_traced(prog);
  int status = 0;

  long orig = ptrace(PTRACE_PEEKDATA, child, (void *)bp_addr, NULL);
  printf("swbp_orig_byte=0x%02lx\n", (unsigned long)(orig & 0xff));

  long patched = (orig & ~0xffL) | 0xccL;
  ptrace(PTRACE_POKEDATA, child, (void *)bp_addr, (void *)patched);
  ptrace(PTRACE_CONT, child, 0, 0);
  waitpid(child, &status, 0);

  if (!WIFSTOPPED(status) || WSTOPSIG(status) != SIGTRAP) {
    fprintf(stderr, "unexpected stop status=0x%x\n", status);
    return 1;
  }

  struct user_regs_struct regs;
  ptrace(PTRACE_GETREGS, child, NULL, &regs);
  printf("swbp_hit_rip=0x%llx bp=0x%lx delta=%lld\n",
         regs.rip, bp_addr, (long long)(regs.rip - bp_addr));

  ptrace(PTRACE_POKEDATA, child, (void *)bp_addr, (void *)orig);
  regs.rip = bp_addr;
  ptrace(PTRACE_SETREGS, child, NULL, &regs);
  ptrace(PTRACE_GETREGS, child, NULL, &regs);
  printf("swbp_rewound_delta=%lld\n", (long long)(regs.rip - bp_addr));

  ptrace(PTRACE_SINGLESTEP, child, 0, 0);
  waitpid(child, &status, 0);
  ptrace(PTRACE_GETREGS, child, NULL, &regs);
  printf("swbp_after_step_rip=0x%llx step_len=%lld\n",
         regs.rip, (long long)(regs.rip - bp_addr));

  ptrace(PTRACE_CONT, child, 0, 0);
  waitpid(child, &status, 0);
  printf("swbp_child_exited=%d code=%d\n", WIFEXITED(status), WEXITSTATUS(status));
  return 0;
}

static int run_hwwp(const char *prog, unsigned long var_addr) {
  pid_t child = spawn_traced(prog);
  int status = 0;

  /* DR0 = var_addr; DR7: L0=1 (bit 0), RW0=01 (write, bits 17:16), LEN0=11 (4B, bits 19:18) */
  unsigned long dr7 = (1UL << 0) | (1UL << 16) | (3UL << 18);
  long r0 = ptrace(PTRACE_POKEUSER, child, (void *)offsetof(struct user, u_debugreg[0]), (void *)var_addr);
  long r7 = ptrace(PTRACE_POKEUSER, child, (void *)offsetof(struct user, u_debugreg[7]), (void *)dr7);
  printf("hwwp_poke_dr0=%ld poke_dr7=%ld\n", r0, r7);

  for (int hit = 1; hit <= 2; hit++) {
    ptrace(PTRACE_CONT, child, 0, 0);
    waitpid(child, &status, 0);
    if (!WIFSTOPPED(status) || WSTOPSIG(status) != SIGTRAP) {
      fprintf(stderr, "hwwp hit %d unexpected status=0x%x\n", hit, status);
      return 1;
    }
    long dr6 = ptrace(PTRACE_PEEKUSER, child, (void *)offsetof(struct user, u_debugreg[6]), NULL);
    long word = ptrace(PTRACE_PEEKDATA, child, (void *)var_addr, NULL);
    printf("hwwp_hit=%d sig=%d dr6_b0=%lu val=0x%x\n",
           hit, WSTOPSIG(status), (unsigned long)(dr6 & 1UL), (unsigned int)(word & 0xffffffffU));
  }

  ptrace(PTRACE_CONT, child, 0, 0);
  waitpid(child, &status, 0);
  printf("hwwp_child_exited=%d code=%d\n", WIFEXITED(status), WEXITSTATUS(status));
  return 0;
}

static int run_alter(const char *prog, unsigned long bp_addr) {
  pid_t child = spawn_traced(prog);
  int status = 0;

  long orig = ptrace(PTRACE_PEEKDATA, child, (void *)bp_addr, NULL);
  long patched = (orig & ~0xffL) | 0xccL;
  ptrace(PTRACE_POKEDATA, child, (void *)bp_addr, (void *)patched);
  ptrace(PTRACE_CONT, child, 0, 0);
  waitpid(child, &status, 0);

  struct user_regs_struct regs;
  ptrace(PTRACE_GETREGS, child, NULL, &regs);
  printf("alter_before_rdi=%llu\n", regs.rdi);
  ptrace(PTRACE_POKEDATA, child, (void *)bp_addr, (void *)orig);
  regs.rip = bp_addr;
  regs.rdi = 99;
  ptrace(PTRACE_SETREGS, child, NULL, &regs);
  printf("alter_after_rdi=%llu\n", regs.rdi);

  ptrace(PTRACE_CONT, child, 0, 0);
  waitpid(child, &status, 0);
  printf("alter_child_exited=%d code=%d\n", WIFEXITED(status), WEXITSTATUS(status));
  return 0;
}

int main(int argc, char **argv) {
  if (argc < 4) {
    fprintf(stderr, "usage: %s <swbp|hwwp|alter> <target> <hex_addr>\n", argv[0]);
    return 2;
  }
  unsigned long addr = strtoul(argv[3], NULL, 16);
  if (strcmp(argv[1], "swbp") == 0) return run_swbp(argv[2], addr);
  if (strcmp(argv[1], "hwwp") == 0) return run_hwwp(argv[2], addr);
  if (strcmp(argv[1], "alter") == 0) return run_alter(argv[2], addr);
  fprintf(stderr, "unknown mode: %s\n", argv[1]);
  return 2;
}
