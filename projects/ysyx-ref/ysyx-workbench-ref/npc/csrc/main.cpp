#include <stdio.h>
#include <stdlib.h>
#include <assert.h>
#include <verilated.h>
#include "verilated_fst_c.h"
#include "Vtop.h"

int main(int argc, char** argv, char** envp) {
  Verilated::commandArgs(argc, argv);
  Vtop* top = new Vtop;

  // 波形追踪：每次循环按时间戳 i 记录一拍，输出到 obj_dir/top.fst（被 .gitignore 挡住的目录）
  Verilated::traceEverOn(true);
  VerilatedFstC* tfp = new VerilatedFstC;
  top->trace(tfp, 99);
  tfp->open("obj_dir/top.fst");

  // 讲义伪代码的 while(???) 在此取固定上界 100 次；rand() 未播种即种子 1，输出可复现
  unsigned seen = 0;
  for (int i = 0; i < 100; i++) {
    int a = rand() & 1;
    int b = rand() & 1;
    top->a = a;
    top->b = b;
    top->eval();
    tfp->dump(i);
    printf("a = %d, b = %d, f = %d\n", a, b, top->f);
    assert(top->f == (a ^ b));
    seen |= 1u << ((a << 1) | b);
  }
  assert(seen == 0xF);  // 四种 (a, b) 组合都出现过
  printf("T1 PASS: 100 iterations, input combinations covered = %x\n", seen);

  tfp->close();
  top->final();
  delete top;
  return 0;
}
