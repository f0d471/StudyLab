# D3 正式工程研发纪实 · 从第一条 ADDI 到 46 条指令的执行证据

**状态：正式工程定稿** · 2026-12-20（北京时间） · [架构与源码导读](design.md) · [立项和验收边界](../../../Todo/D3-RISC-V指令集与NEMU执行.md)

## 1. 双仓基线与交接

正式仓 ysyx-workbench 的 PA1 基线为 e502583。5f8d202 接入 am-kernels 9c433f7 及镜像生成脚本，1826fda 实现 R/I/S/B/U/J 译码与 RV32IM 执行，5bbb463 修正反汇编和短路检查。参考工程 5b37d5f 只提供历史对照及独立的 edge_rv32im.S 测试输入。早期参考设计、八项参考变异和开发过程可从 StudyLab 提交 50aae05 的本专题查阅，不计入下列正式工程数据。

本轮在 ysyx 沙箱的独立工作副本中重建。源码与正式仓逐文件比对，未复用旧 NEMU 二进制。保留原生 Makefile 和追踪机制。参考项目的源码与运行环境不参与正式构建。宿主 GCC 15.2.0，交叉 GCC 14.2.0，RV32IM_Zicsr / ILP32，NEMU 使用 GCC -O2。下表 SHA256 用于确认被测对象。

| 输入 | SHA256 |
| --- | --- |
| inst.c | 7297d944fc2fa75f920019b68e4f974d7abd2d2bc9b1792558d87f245f8cd397 |
| expr.c | af07315778c88c69f593a42a133e4223d6f426d40fc31de512ecf723824e6305 |
| disasm.c | 0dfbc187c80ec32ba5d976bfaf55261335adc82060e6a93cd09f4f99eacb88b2 |
| edge_rv32im.S | 01558400743231a98907147139381f012a352d00a19869b7005beb44feaa0d02 |
| edge.bin | 42bc07e213eb86629912addedf6595a7831cc35c9bc913d14ab595845b913841 |

## 2. 源码调查与实现选择

从 `cpu_exec → execute → exec_once → isa_exec_once → decode_exec` 读到旧模型的限制。PA1 内置镜像用 AUIPC、SB、LBU、EBREAK 走完。切到 dummy，入口机器码 0x00000413 需要 ADDI，旧模型直接进入 INV。复盘时先对照 ELF 的地址和 bin 首四字节，再用 no-aliases 反汇编还原指令名。当前 Capstone 显示 mv s0, zero，两种写法对应同一条机器码。

| 决策 | 正式工程依据与验证 |
| --- | --- |
| B/J 先拼再扩 | 将 ISA 字段位置逐项写出，最后统一按 13 或 21 位扩展。dummy 的第 9 步从 0x80000028 回跳到 0x80000010，验证负偏移与原 PC 基址 |
| 先存旧源值 | JALR 的 rd 与 rs1 可以相同，先用 src1 计算目标，链接地址取 snpc。见第 5 节的第 262 步 |
| 显式有符号比较与算术右移 | signed_lt32 分符号比较，sra32 用无符号位移和填充掩码。避免依赖负数右移结果。DIV/REM 先检查特殊输入，保留两个小函数便于审查 |
| 退出与观察分离 | a0 经 ebreak 表示 AM 结果，INV 表示解释器拒绝执行。两者都可能非零退出。反汇编器只能补充文字，不能接管终止 |

## 3. 三个排障现场

### 3.1 非法编码为何会使宿主崩溃

开启 ITRACE 后，`ff ff ff ff` 和 `01 00 01 00` 触发 disasm.c 原第 73 行断言，宿主返回 134。INV 已设置错误状态，但 exec_once 仍要生成该指令的日志。Capstone 启用 RISCVC，四个字节可能被识别为多条或仅部分解码。改为仅在 count==1 且 size==nbyte 时取助记符。否则记录原始字节和 <undecodable>，成功分配的结果照常释放。

终验用上述两组字节及 `01 00 ff ff`，逐项要求 invalid opcode、ABORT at pc = 0x80000000、退出码 1 和日志中的占位符。关闭 ITRACE 后复核全一编码，仍由 NEMU 返回 1。单独缺少 Capstone 库属于初始化问题，须先从 nemu 目录启动，不能拿缺库断言当作非法指令测试。

### 3.2 短路掩盖残缺表达式

原实现左值为 0 就从 eval 返回，使 `w 0 && (1 + )` 占用了监视点。改为递归传播 execute。即使右侧不执行，也检查括号、主运算符、数字范围和已知寄存器。运行时只在允许执行时读取客户内存或做除法。沿同一解析器处理 p 和 w，避免维护两套优先级。

正式回归包括 17 个有效表达式、10 个应拒绝输入、100 个由 gen-expr 与宿主 GCC 计算期望的表达式。覆盖 `0 && (1/0)`、嵌套非法寄存器、缺右操作数、越界解引用、左结合、负数及十六进制。检查错误监视点未分配、32 槽耗尽和三槽回收、PC 条件 0→1→0、内存监视 0xdeadbeef→0xdeadbe00、si/info r/x 和继续执行。

### 3.3 追踪窗口导致覆盖数据不完整

配置为 10000 时，crc32 运行 16349 条，narcissistic 运行 10080 条。终态以 stdout、退出码和失败标志共同判断。首次只改副本 .config，生成头仍为 10000，日志对账拒收。随后执行 `tools/kconfig/build/conf --syncconfig Kconfig`、清理副本构建目录并重新编译，检查 include/generated/autoconf.h 中限制为 100000。逐份对照 trace 的 PC 行数与 total guest instructions。35 份全部一致后才汇总。正式工程配置保留原值。

## 4. 运行账本

用 [设计篇的命令](design.md) 生成 36 组镜像。按独立进程设置 30 秒超时，正例要求唯一 GOOD 和 rc=0；wrong 要求唯一 BAD 和 rc=1，均不得出现 ABORT。下表末行是独立边界程序，不计入 36 组。

| 用例 | TRAP | rc | 执行条数 | 不同指令数 |
| --- | --- | --- | --- | --- |
| add-longlong | GOOD | 0 | 1267 | 14 |
| add | GOOD | 0 | 845 | 12 |
| bit | GOOD | 0 | 313 | 21 |
| bubble-sort | GOOD | 0 | 3084 | 13 |
| crc32 | GOOD | 0 | 16349 | 21 |
| div | GOOD | 0 | 868 | 13 |
| dummy | GOOD | 0 | 13 | 6 |
| fact | GOOD | 0 | 476 | 13 |
| fib | GOOD | 0 | 527 | 12 |
| goldbach | GOOD | 0 | 1430 | 12 |
| if-else | GOOD | 0 | 276 | 13 |
| leap-year | GOOD | 0 | 2020 | 19 |
| load-store | GOOD | 0 | 384 | 21 |
| matrix-mul | GOOD | 0 | 8967 | 13 |
| max | GOOD | 0 | 873 | 12 |
| mersenne | GOOD | 0 | 4754 | 24 |
| min3 | GOOD | 0 | 1054 | 13 |
| mov-c | GOOD | 0 | 79 | 9 |
| movsx | GOOD | 0 | 130 | 13 |
| mul-longlong | GOOD | 0 | 250 | 17 |
| narcissistic | GOOD | 0 | 10080 | 17 |
| pascal | GOOD | 0 | 3132 | 12 |
| prime | GOOD | 0 | 5209 | 14 |
| quick-sort | GOOD | 0 | 3265 | 15 |
| recursion | GOOD | 0 | 4669 | 16 |
| select-sort | GOOD | 0 | 2856 | 14 |
| shift | GOOD | 0 | 324 | 14 |
| sub-longlong | GOOD | 0 | 1267 | 14 |
| sum | GOOD | 0 | 528 | 12 |
| switch | GOOD | 0 | 220 | 12 |
| to-lower-case | GOOD | 0 | 1924 | 16 |
| unalign | GOOD | 0 | 200 | 16 |
| wanshu | GOOD | 0 | 1893 | 14 |
| wrong | BAD | 1 | 13 | 6 |
| edge.bin | GOOD | 0 | 420 | 46 |

**D5 接手两项**。string 在 strcmp 的占位 panic 后，从 putch 的 0x80000124 访问 0xa00003f8。hello-str 在 sprintf 的占位 panic 后从 0x800000f4 访问同一地址。当前设备未映射，均实际触发物理内存断言，rc=134。两者按 D3 T5 归 DEFERRED，不能当预期 BAD 或成功。D5 用自写函数重新链接并确认正常返回。这个故障与反汇编断言来源不同。

## 5. 错误对照与恢复

在独立副本中每次从正确源码只改一处，单独构建并运行相同边界程序。下面的 BAD 地址是客户检查失败的 ebreak 位置，不等同于首次错误的指令。

| 注入 | 观测 |
| --- | --- |
| 取消 x0 清零 | BAD，0x80000024 |
| LB 不符号扩展 | BAD，0x800003d4 |
| 取消 SRA 高位填充 | BAD，0x800002cc |
| DIV 零除数返回零 | BAD，0x800007b0 |
| MULHSU 的第二个源误作有符号数 | BAD，0x8000068c |
| JALR 不清 bit0 | 连续运行收到 SIGABRT，单看信号不能验收。改用下述首错检查 |

以 edge.bin 启动 SDB，`si 262` 后 `p $pc`。第 262 条位于 0x80000568，指令 0x001282e7，t0 沿用跳转前的 0x80000570。原版读到 2147485040，变异版 2147485041，恢复版 2147485040。地址恰好相差 bit0。随后重新构建，复验所有可执行正负例和边界程序，确认源码摘要复原。

## 6. 三份清单如何核对

工具链允许的范围见设计篇，软件实现有 46 个有效模式，另有 inv 兜底。排除 inv 后逐对检查掩码是否相交，并要求观测到的每个机器字恰好命中一个模式。静态列统计 36 份 ELF 的 objdump -d -M no-aliases 32 位指令字，含延期镜像。动态列从 33 正例及 wrong 的 ITRACE 中读取原始机器字，不依赖助记符别名。边界程序单列。三列总数为 3497、79539、420。

| 指令 | 静态出现 | cpu-tests 执行 | edge 执行 |
| --- | --- | --- | --- |
| lui | 16 | 42 | 97 |
| auipc | 233 | 950 | 6 |
| lb | 0 | 0 | 2 |
| lh | 1 | 8 | 2 |
| lw | 393 | 7579 | 4 |
| lbu | 54 | 238 | 1 |
| lhu | 1 | 8 | 1 |
| sb | 13 | 35 | 1 |
| sh | 2 | 9 | 1 |
| sw | 383 | 2769 | 4 |
| addi | 1154 | 18466 | 135 |
| slti | 0 | 0 | 2 |
| sltiu | 79 | 1023 | 3 |
| xori | 9 | 18 | 1 |
| ori | 0 | 0 | 1 |
| andi | 26 | 2638 | 1 |
| slli | 58 | 2215 | 2 |
| srli | 21 | 3434 | 2 |
| srai | 13 | 224 | 2 |
| add | 52 | 4206 | 7 |
| sub | 75 | 4535 | 3 |
| slt | 0 | 0 | 1 |
| sltu | 11 | 449 | 2 |
| xor | 15 | 2830 | 1 |
| or | 29 | 290 | 1 |
| and | 11 | 2060 | 1 |
| sll | 12 | 24 | 2 |
| srl | 20 | 8 | 2 |
| sra | 1 | 8 | 3 |
| beq | 63 | 3542 | 80 |
| bne | 95 | 8719 | 7 |
| blt | 16 | 746 | 2 |
| bge | 32 | 1607 | 2 |
| bltu | 5 | 116 | 2 |
| bgeu | 3 | 58 | 2 |
| jal | 394 | 1635 | 1 |
| jalr | 104 | 1796 | 3 |
| mul | 15 | 3778 | 3 |
| mulh | 4 | 111 | 3 |
| mulhsu | 0 | 0 | 3 |
| mulhu | 3 | 1200 | 2 |
| div | 1 | 100 | 6 |
| divu | 2 | 70 | 3 |
| rem | 5 | 1891 | 6 |
| remu | 2 | 70 | 3 |
| ebreak | 71 | 34 | 1 |

LB、SLTI、ORI、SLT、MULHSU 在前两列均为零，边界程序补齐。FENCE、ECALL 和六种 Zicsr 未实现，也没有出现在上述静态或动态样本。模式命中只表明曾执行，边界断言另查结果。独立模型差分留到 D7。

## 7. 复跑与证据入口

在 StudyLab 历史提交 5b37d5f 中提取 `projects/ysyx-ref/ysyx-workbench-ref/nemu/tests/pa2/edge_rv32im.S` 作为数据输入，在 ysyx 沙箱临时目录核对摘要。无需运行参考工程。以下从放置测试源的目录开始。

```sh
riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles \
  -Wl,-Ttext=0x80000000 -Wl,--entry=_start edge_rv32im.S -o edge.elf
riscv64-unknown-elf-objcopy -O binary edge.elf edge.bin
edge="$PWD/edge.bin"
cd "$NEMU_HOME"
build/riscv32-nemu-interpreter -b -l /tmp/d3-edge.log "$edge"
```

正常应在 0x800008e0 收到 GOOD，420 条动态指令，78 项定向检查。原始沙箱记录按以下完整批次号定位。工作副本 cache/closeD3.wZaO4Q 内的 audit.py、rand.txt 和日志为本机辅助材料，不依赖它们构建正式工程。

| 批次 | 证据 |
| --- | --- |
| studylab-ysyx-20261219T203203-3b725323 | 修复前的反汇编断言和错误监视点 |
| studylab-ysyx-20261219T205704-fc77ec06 | 正式源码副本构建、36 份镜像和随机输入 |
| studylab-ysyx-20261219T205917-02f750b1 | 默认配置 D2/D3 回归及两项延期现场 |
| studylab-ysyx-20261219T210054-8fc7cc81 | ITRACE 与 WATCHPOINT 同时关闭，边界、非法和短路冒烟 |
| studylab-ysyx-20261219T210037-a99fd216 | 旧生成头导致长轨迹不完整，未采纳 |
| studylab-ysyx-20261219T210147-af568d61 | 全轨迹对账、六项源码变异与恢复 |
| studylab-ysyx-20261219T210422-39804273 | JALR 单步三方对照、恢复回归、最终源码摘要 |
| studylab-ysyx-20261219T210542-f076ffa0 | 从最后一次日志重算逐指令矩阵 |
