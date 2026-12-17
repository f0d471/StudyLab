# 00 GDB 全景

[实验目录](../../labs/fundamentals/07-程序调试与分析/00-GDB全景/) · [沙箱与工具版本](../../labs/验证记录.md) · Linux x86-64、GCC 与 GDB

    实验    labs/fundamentals/07-程序调试与分析/00-GDB全景/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，GNU gdb 17.1、gdb-multiarch、
            riscv64-linux-gnu-gcc 15.2.0、qemu-riscv32 用户模式模拟器
            本章命令输出均于 2026-12-10 在上述沙箱环境实测取得
    手册    Debugging with GDB（docs/sources/gdb/gdb.pdf，registry 已登记 gdb-manual-source.json）
            与随发行版安装的 gdb 17.1 文档；各命令的完整选项以 gdb 17.1 实测为准

---

**读前须知**：

- 读过本主题章 `06-指令集与计算机体系结构/00-RV32编程模型与指令编码`：RV32 寄存器、指令编码与 qemu 探针形态在那里，本章第 8 节的远程调试直接复用其工具链。
- 读过 `D/02-程序状态与调试器原理` 的 `06-从GDB到模拟器调试器` 第 1 节：SDB 命令表（`si`/`info r`/`x N EXPR`/`p EXPR`/`w EXPR`）在那里，本章第 9 节给出与 GDB 的一一对照。
- 读过本学科专题 [01-调试控制机制：ptrace、断点与监视点](01-调试控制机制：ptrace、断点与监视点.md)、[02-DWARF调试信息、栈展开与优化代码调试](02-DWARF调试信息、栈展开与优化代码调试.md) 与 [03-GDB远程串行协议与模拟器接入](03-GDB远程串行协议与模拟器接入.md)：`ptrace`、`int3`/`ebreak`、硬件监视点、栈展开与 RSP 报文底层机制分别在那里展开。
- 正式工程的 GDB 使用按学术诚信边界不在本章给出实现，本章给的是命令契约与实测。

**这一篇在知识体系里的位置**：SDB 是 PA1 里的简易调试器，GDB 是工业界现成的全功能调试器。本篇把 GDB 的核心命令族（断点、监视点、单步、栈帧、表达式、内存检查、starti、远程调试）逐族实测，并与 SDB 命令一一对照，让"自己写的调试器"与"工业调试器"在同一张表上对齐。

## 0 起点：三个现象

现象一。`watch acc` 一个监视点，程序连续两次触发，GDB 打出 `Old value = 0` / `New value = 2`、`Old value = 2` / `New value = 6`。变量的每一次变化都被截获，且新旧值成对出现；探针循环共三次迭代（还有一次 6 到 12），batch 会话里只 continue 两次，所以只捕到前两次（第 3 节实测）。

现象二。`bt` 一条命令列出的调用栈是**三帧**：`#0 scale` → `#1 accumulate` → `#2 main`，`frame 1` 一条命令就能切到调用方的帧，看它的参数与局部变量（第 4 节实测）。

现象三。`starti` 停下的位置不是 main，是动态链接器 `ld-linux-x86-64.so.2` 的第一条指令。main 执行之前还有动态链接器这一整段流程（第 7 节实测）。

本章按命令族分八节，每节给出实测输出与契约；第 8 节专门讲远程调试（RV32 目标 + qemu gdbstub），第 9 节给 SDB 对照表。

## 1 断点与运行

`break accumulate` 在函数入口设断点，`run` 启动程序，停在断点处并显示停在哪一行：

```text
Breakpoint 1, accumulate (n=3) at dbg_target.c:13
13  {
```

断点自带编号（Breakpoint 1），`info breakpoints` 列出全部断点的编号、类型、处置与启用状态（`keep y`：处置为保持、启用为是）与命中计数（`breakpoint already hit 1 time`）。目标程序的局部变量与参数用 `info locals` 与 `print n` 就地可查（`$1 = 3`；GDB 把每次求值结果存进历史，`$1`、`$2` 递增编号）。

这一版未优化构建中，按函数名设置的断点停在**第一条可定位的源码语句之前**，此时参数已由调用方传入（`n=3` 可见），函数体尚未执行。断点按"文件：行号"或函数名设置；`D/02` 03 章的对照实验用的是符号形式 `break compute` 与地址形式 `break *compute` 两种。

## 2 单步

机器级单步 `stepi N`（走 N 条机器指令）与 `nexti N`（越过 call 的 N 条指令）在指令粒度推进；源码级 `next`/`step` 在行粒度推进。实测 `nexti 3` 后 `info registers pc` 显示 pc 停在 `accumulate+30`（函数入口后第 30 字节）。单步的推进单位就是机器指令，pc 是唯一的进度指针。

## 3 监视点：变量的每次变化都被截获

`watch acc` 为变量 `acc` 设监视点。程序继续运行，acc 每变一次就停下来：

```text
Hardware watchpoint 2: acc

Hardware watchpoint 2: acc

Old value = 0
New value = 2
accumulate (n=3) at dbg_target.c:16
16	    for (i = 0; i < n && i < 4; i++) {

Hardware watchpoint 2: acc

Old value = 2
New value = 6
accumulate (n=3) at dbg_target.c:16
16	    for (i = 0; i < n && i < 4; i++) {
```

两对 Old/New 是两次 `continue` 捕获的前两次变化（acc 0 加 2 到 2、再加 4 到 6）；探针循环共三次，继续运行还有第三次 6 到 12。GDB 这里用的是**硬件监视点**（处理器调试寄存器实现，`Hardware watchpoint` 字样标明）。与 NEMU 的软件每指令重求值机制不同，但"值变了就停"的契约完全一致，机制对照详见 `D/02` 第 05 章与本学科 `01-调试控制机制：ptrace、断点与监视点`。

## 4 栈帧

`bt`（backtrace）列出从当前帧到 main 的全部调用帧：

```text
#0  scale (v=1) at dbg_target.c:9
#1  0x00005555555551ce in accumulate (n=3) at dbg_target.c:17
#2  0x0000555555555220 in main () at dbg_target.c:24
```

每帧有编号。`frame 1` 切换到 accumulate 的帧，之后 `info args`（`n = 3`）与 `info locals`（`buf = {1, 2, 3, 4}`）显示的是**那一帧**的参数与局部变量。同一个变量名在不同帧里值不同，切换帧就是切换视角。契约要点：`bt` 的帧顺序是从最内层（正在执行的函数）到最外层（main）；本次非当前帧显示了返回地址和函数名。

## 5 表达式与类型

`print` 直接求值 C 表达式，遵守 C 的运算优先级；`sizeof` 与 `ptype` 查类型：

```text
print 2 + 3 * 4   ->  $1 = 14      乘法优先于加法
print sizeof(int) ->  $2 = 4
ptype accumulate  ->  type = int (int)
```

`$1`/`$2` 同样进求值历史。表达式可以使用目标程序的变量与符号，GDB 在当前帧的语境里求值。

## 6 内存检查：x 命令族

`x`（examine）按格式读内存，格式串 = 个数 + 格式字母 + 大小：

| 命令 | 语义 | 实测（读 buf 数组） |
| --- | --- | --- |
| `x/4xw buf` | 4 个十六进制字 | `0x00000001 0x00000002 0x00000003 0x00000004` |
| `x/4dw buf` | 4 个十进制有符号字 | `1 2 3 4` |
| `x/1s buf` | 按字符串读一个 | `"\001"`（首字节） |

本组实测先 `next 2` 越过断点行与数组初始化行再读，读到的是初始化后的 1、2、3、4。若停在断点行直接读（去掉 next 2），读到的是未初始化的栈残渣：`buf = {6, 183, 0, 0}`、`i = 32767`：局部变量在初始化语句执行前没有确定值。同一内存三种读法：十六进制字、十进制字、字符串。这是 SDB `x N EXPR` 命令的工业对应物：SDB 的 `x` 与 GDB 的 `x` 连命令字母都相同，差别在 GDB 的格式串更完整（GDB 手册 Examining Memory 一节列全了格式字母与大小字母）。

## 7 starti 与动态链接器

`starti` 在**程序第一条指令**处停下，而不是 main：

```text
Program stopped.
0x00007ffff7fe32c0 in ?? () from /lib64/ld-linux-x86-64.so.2
pc    0x7ffff7fe32c0
=> 0x7ffff7fe32c0:  mov    %rsp,%rdi
```

停下时 pc 在动态链接器里。main 之前，内核先加载并运行动态链接器，链接器再装填共享库、完成重定位，把控制交给 `_start`，经 `__libc_start_main` 进入 main（这条链在 `D/01` 02 章第 4 节已整段走过）。`x/2i $pc` 就地反汇编 pc 处两条指令，`=>` 箭头标出 pc 所指。想观察"main 之前发生了什么"，starti 是最直接的入口。

## 8 远程调试：qemu gdbstub + multiarch

GDB 的调试器与被调试程序可以分居两台机器（或同一台机器的两个进程）：调试器经 remote 协议（`target remote`）与另一端的 stub 通信。本篇的实测组合是 RV32：

```text
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -g -O0 -nostdlib -static \
  rv_target.c -o build/rv_target
qemu-riscv32 -g 12345 build/rv_target   # qemu 起 gdbstub，监听 12345
gdb-multiarch -q -batch -nx \
  -ex 'set architecture riscv:rv32' \
  -ex 'target remote :12345' \
  -ex 'break rv_target.c:6' \
  -ex 'continue' \
  -ex 'print x' \
  -ex 'break rv_target.c:8' \
  -ex 'continue' \
  -ex 'print x' \
  -ex 'x/1xw &x' \
  -ex 'info registers pc' \
  -ex 'detach' \
  build/rv_target
```

（-q 静默不显示横幅，-batch 批处理模式跑完即退，-nx 不读初始化文件，让脚本输出只含命令结果。）实测输出：断点命中 `rv_target.c:6`（`int x = 0x1234` 的赋值行），`print x` 得 0（断点停在该语句之前，赋值尚未发生，这次读到的 0 不具有初始化保证）；`break rv_target.c:8` 再 `continue` 后 `print x` 得 4661（行 7 的加法已执行，0x1234+1=0x1235=4661），`x/1xw &x` 读得 `0x00001235`，`info registers pc` 走 remote 协议读取，`detach` 干净脱开。这条链正是 NEMU 之后调试 RV32 的工业形态：**qemu 提供 gdbstub，multiarch GDB 提供前端**，与 SDB 完全运行在目标进程内部的形态互为对照。RV32 远程调试需要支持多架构或交叉的 GDB 构建（本沙箱用 gdb-multiarch）。

`detach` 与 `kill` 的差别：detach 让目标脱离调试器继续运行，kill 则终止目标。

## 9 与 SDB 的对照表

| 能力 | SDB（PA1 亲手实现） | GDB（本章实测） | 机制差异 |
| --- | --- | --- | --- |
| 单步 | `si [N]` | `stepi`/`nexti N` | 同为指令粒度；GDB 另有源码行粒度 |
| 寄存器 | `info r` | `info registers` / `p $pc` | GDB 可按名引用单个寄存器参与表达式 |
| 内存 | `x N EXPR` | `x/Nxw EXPR` | 格式串支持格式字母与大小字母 |
| 求值 | `p EXPR` | `print EXPR` | GDB 带求值历史 `$1/$2` 与类型查询 |
| 断点 | 无（讲义未要求） | `break` + `info breakpoints` | GDB 断点走 `int3` 覆写（详见 `D/02` 第 03 章与 `01-调试控制机制`） |
| 监视点 | `w EXPR`（软件重求值） | `watch EXPR`（本实测为硬件监视点） | 都能观察值变化，采样时机与作用域不同 |
| 调用栈 | 无（PA1 未要求） | `bt` / `frame N` | GDB 依赖帧指针/调试信息 |
| 远程 | 不适用（SDB 无远程形态） | `target remote` | SDB 在目标进程内部运行，GDB 可远程挂接 |

使用上表时，先写清楚当前调试目标。GDB 的 si 可能推进一条宿主指令，SDB 的 si 推进一条客户指令。用 gdb-multiarch 连接客户机 stub 后，前端仍是 GDB，推进的对象却变成了客户机。

## 10 已知的坑

- **先核对停点对应的机器指令**。`break rv_target.c:6` 命中时打印该行变量，读到的还是赋值前的值（实测 `print x` 得 0，行内容却是 `int x = 0x1234`）；要看赋值后的值，`next` 过一行再 print。
- **print 结果进历史**。`$1`、`$2` 是 GDB 的求值历史编号，每条 print 递增；编号会随会话漂移，用变量名而非 `$n` 定位更稳。
- **`li` 大常量展开成两条**。源码一条 `li s0, 0x4444`，反汇编是 `lui` 加 `addi` 两条（展开规则见本主题章 `06-指令集与计算机体系结构/00` 第 5 节，`0x4444` 实例见 `06-指令集与计算机体系结构/01` 第 1 节）；在 GDB 里单步"一行源码"可能走过两条机器指令。
- **还能看到函数名，为什么找不到源行？** `--strip-debug` 去掉调试信息后，普通符号表或动态符号表仍可能提供名字。查 `nm`、`nm -D`、独立调试文件和行表。栈能否展开还取决于调用帧信息或平台回溯规则。
- **RV32 远程调试需要 multiarch 或交叉构建，且 gdbstub 要先就绪**。本沙箱用 gdb-multiarch；gdbstub 所在进程未起来时 `target remote` 连接失败（拒绝或超时，视环境而定）。测试脚本里先 `sleep 1` 等 stub、用完 `kill` stub。
- **会话结束时的异常**。早期一次回收 QEMU 进程时观察到 SIGSEGV，原因未确认。该记录发生在取值之后，不能据此推断客户程序崩溃或 QEMU 的正常退出行为。

先用 [D2 的错误总和](../../tutorials/D/02-程序状态与调试器原理/07-从错误总和追到第一条多余的访存.md)练习选择观察点，再试 [信号、系统调用与进程切换](05-信号、系统调用与进程切换.md)。

## 11 依据

手册与文档（PDF 在 `docs/sources/gdb/gdb.pdf`，registry 已登记 `gdb-manual-source.json`；该 PDF 为第十版、for GDB 18.1，本沙箱实装 gdb 17.1，章节按 PDF 目录：第 5 章 Stopping and Continuing（5.1.1 Setting Breakpoints、5.1.2 Setting Watchpoints）、第 8 章 Examining the Stack、10.6 节 Examining Memory、第 20 章 Debugging Remote Programs）：

| 结论 / 现象 | 对应小节 | 依据出处与沙箱实测命令 |
| --- | --- | --- |
| 断点/运行/info breakpoints/info locals/print | 1 | 断点族实测（`build/breakpoints.log`） |
| stepi/nexti 的 pc 推进 | 2 | 单步族实测（`build/stepi.log`） |
| watch 的硬件监视点与 Old/New 成对输出 | 3 | 监视点族实测（`build/watch.log`）；机制对照归 `D/02` 第 05 章与 `01-调试控制机制` |
| bt/frame/info args/info locals | 4 | 栈帧族实测（`build/frame.log`） |
| print 求值历史与 ptype | 5 | 表达式族实测（`build/expr.log`：$1 = 14 / $2 = 4 / type = int (int)） |
| x 命令族格式串 | 6 | 内存检查实测（`build/xmem.log`）；GDB 手册 Examining Memory 一节 |
| starti 停在动态链接器 | 7 | starti 实测（`build/starti.log`）；动态链接器链归 `D/01` 02 章第 4 节 |
| remote 协议/gdbstub/multiarch/detach | 8 | RV32 远程实测（`build/remote.log`）；qemu gdbstub 为 qemu 文档行为 |
| SDB 命令表 | 9 | `D/02` 第 06 章第 1 节 |
| li 展开两条 | 10 | `f06/00` 第 5 节实测 |
| 本次回溯的地址与名称 | 10 | 本章带 `-g` 实测（`build/frame.log`，`#1` 帧地址与函数名并存） |

实测环境与工具版本：GNU gdb 17.1、gdb-multiarch、riscv64-linux-gnu-gcc 15.2.0、qemu-riscv32（Ubuntu 26.04 沙箱）。全部工件在实验目录 `build/` 下，完整运行日志归档于 `cache/asset-scratch/`（`f0700-*.log`）。
