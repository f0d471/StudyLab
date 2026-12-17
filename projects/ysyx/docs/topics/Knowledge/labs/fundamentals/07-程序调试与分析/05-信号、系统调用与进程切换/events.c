#define _GNU_SOURCE
#include <unistd.h>
#include <signal.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <stdlib.h>
static volatile sig_atomic_t seen;
static void handler(int signo) { (void)signo; seen=1; }
__attribute__((noinline)) void mark(int tag) { (void)tag; }
int main(void) {
  struct sigaction sa={.sa_handler=handler};
  sigemptyset(&sa.sa_mask);
  if(sigaction(SIGUSR1,&sa,NULL)||raise(SIGUSR1)) return 9;
  printf("handled=%d\n",(int)seen); fflush(stdout);
  (void)syscall(SYS_getppid);
  pid_t p=fork();
  if(p<0) return 10;
  if(!p) { mark(22); _exit(0); }
  int status;
  if(waitpid(p,&status,0)<0) return 11;
  mark(11);
  return WIFEXITED(status)?WEXITSTATUS(status):12;
}
