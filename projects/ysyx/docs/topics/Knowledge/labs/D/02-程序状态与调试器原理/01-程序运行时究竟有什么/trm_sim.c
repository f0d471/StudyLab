#include <stdint.h>
#include <stdio.h>

/* 最小教学状态机：存储器、PC、两个通用寄存器。
 * 指令用 5 字段编码：op rd rs imm target。
 * op 0: mov  rd, imm            立即数装寄存器
 * op 1: addi rd, rs, imm       寄存器加立即数
 * op 2: add  rd, rs             寄存器加寄存器
 * op 3: blt  rs, imm, target    rs < imm 则跳到 target
 * op 4: jmp  target             无条件跳转
 */

typedef struct {
  int pc;
  int r[2]; /* r[0] 是 r1，r[1] 是 r2 */
} state;

typedef struct {
  int op, rd, rs, imm, target;
} inst;

/* 计算 1+2+...+100 的指令序列，与讲义的例子一致。
 * 0: mov  r1, 0
 * 1: mov  r2, 0
 * 2: addi r2, r2, 1
 * 3: add  r1, r2
 * 4: blt  r2, 100, 2
 * 5: jmp  5
 */
static inst mem[6] = {
  {0, 0, 0, 0, 0},
  {0, 1, 0, 0, 0},
  {1, 1, 1, 1, 0},
  {2, 0, 1, 0, 0},
  {3, 0, 1, 100, 2},
  {4, 0, 0, 0, 5},
};

int main(void) {
  state s = {0, {0, 0}};
  int x = -1; /* 未初始化寄存器用 -1 表示，避免与合法值混淆 */
  s.r[0] = x;
  s.r[1] = x;
  int steps = 0;
  printf("initial (PC, r1, r2) = (%d, %d, %d)\n", s.pc, s.r[0], s.r[1]);
  for (;;) {
    int old_pc = s.pc;
    inst in = mem[old_pc];
    int next = s.pc + 1;
    switch (in.op) {
      case 0: s.r[in.rd] = in.imm; break;
      case 1: s.r[in.rd] = s.r[in.rs] + in.imm; break;
      case 2: s.r[in.rd] = s.r[in.rd] + s.r[in.rs]; break;
      case 3:
        if (s.r[in.rs] < in.imm) next = in.target;
        break;
      case 4: next = in.target; break;
      default: return 2;
    }
    s.pc = next;
    steps++;
    /* 前两次循环和最后两次循环各打印全部状态，中间只打省略号 */
    if (steps <= 6 || steps >= 301) {
      printf("after %3d inst: (%d, %d, %d)\n", steps, s.pc, s.r[0], s.r[1]);
    } else if (steps == 7) {
      printf("...\n");
    }
    /* jmp 跳到自己：状态不再变化，计算已经结束 */
    if (in.op == 4 && in.target == old_pc) {
      printf("self-jump at PC=%d, state fixed\n", s.pc);
      printf("1+2+...+100 = r1 = %d, after %d instructions\n", s.r[0], steps);
      return s.r[0] == 5050 ? 0 : 1;
    }
    if (steps >= 500) {
      printf("step limit reached at (PC, r1, r2) = (%d, %d, %d)\n",
             s.pc, s.r[0], s.r[1]);
      return 3;
    }
  }
}
