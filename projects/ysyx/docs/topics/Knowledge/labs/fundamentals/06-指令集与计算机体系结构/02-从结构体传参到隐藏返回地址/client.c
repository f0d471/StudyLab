struct small { int x,y; };
struct big { int x,y,z; };
extern struct small two(int,int);
extern struct big three(int,int);
extern int sum10(int,int,int,int,int,int,int,int,int,int);
void _start(void) {
  struct small p=two(4,5);
  struct big q=three(4,5);
  int s=sum10(1,2,3,4,5,6,7,8,9,10);
  register long status asm("a0")=(p.x!=5 || p.y!=7) ? 11 :
    (q.x!=4 || q.y!=5 || q.z!=9) ? 12 : (s!=55) ? 13 : 0;
  register long nr asm("a7")=93;
  asm volatile("ecall" : : "r"(status),"r"(nr) : "memory");
  __builtin_unreachable();
}
