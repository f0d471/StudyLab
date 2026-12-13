# 06 从 GDB 到模拟器调试器

    实验    labs/D/02-程序状态与调试器原理/06-从GDB到模拟器调试器/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，内核 6.6.114.1-microsoft-standard-WSL2
            gcc 15.2.0、riscv64-linux-gnu-gcc 15.2.0、qemu-riscv32 10.2.1、gdb-multiarch 17.1
            本章命令输出均于 2026-12-13 在上述沙箱环境实测取得
    伴读    fundamentals/07-程序调试与分析/00-GDB全景.md
            fundamentals/07-程序调试与分析/03-GDB远程串行协议与模拟器接入.md
    讲义    2607 版 PA1 对应中文实验讲义 ics-pa 1.4 至 1.7（简易调试器总装与验证思路）

---

**读前须知**：

- 读过本组前五章（[01](01-程序运行时究竟有什么.md)–[05](05-监视点与状态变化.md)）：具备程序状态机、GDB 排错、软件断点、表达式求值与监视点的完整背景。
- 伴读专题：[00-GDB全景](../../../fundamentals/07-程序调试与分析/00-GDB全景.md)与[03-GDB远程串行协议与模拟器接入](../../../fundamentals/07-程序调试与分析/03-GDB远程串行协议与模拟器接入.md)。

**导读**：前五章逐一拆解了程序状态、GDB 排错流程、控制接口与断点、表达式求值以及监视点。现在回到最顶层的工程问题：把 GDB 和 NEMU SDB 放在同一张架构图上对照，为什么二者命令几乎一致，实现路径却大相径庭？如果要为自己的模拟器或未来的处理器设计一套调试基础设施，接口该如何分层，又怎样证明调试器本身没有 bug？

## 0 起点：三种调试架构的统一视图

无论面对的是宿主机上的原生程序、另一台机器上的 RISC-V 开发板，还是运行在内存数组里的软件模拟器，调试器都只干四件事：**暂停与推进执行、读取状态、修改状态、按条件停机**。真正拉开架构差异的，是调试前端与目标执行体之间隔着哪一道边界。

![三种调试架构对照：原生 GDB、远程 GDB 与模拟器内置 SDB](fig/06-GDB与NEMU-SDB双路径调试架构.svg)

以最基础的“查看寄存器”为例，三条路径的调用栈完全不同：

- **原生 GDB**：命令 `info registers` → Linux `ptrace(PTRACE_GETREGS)` → 内核从被调试线程的内核态上下文帧拷贝寄存器组。
- **远程 GDB**：命令 `info registers` → RSP 报文 `$g#67` 经 TCP/串口发出 → 目标侧 `gdbstub`（或 OpenOCD + JTAG + Debug Module）采集目标 CPU 寄存器并编成十六进制串回传。
- **模拟器内置 SDB**：命令 `info r` → 同进程直接调用 C 函数 → 直接遍历并打印模拟器全局结构体 `cpu.gpr[]` 与 `cpu.pc`。

## 1 GDB 与 NEMU SDB 完整能力与机制对照

把前五章的全部实验汇入同一张总表，可以清楚看出 NEMU SDB 在工业调试器谱系中的位置与取舍：

| 调试能力 | GDB 命令 | NEMU SDB 命令 | 底层实现机制差异 |
| --- | --- | --- | --- |
| 继续运行 | `continue` (`c`) | `c` | GDB 发 `PTRACE_CONT` / `$vCont;c`；SDB 调 `cpu_exec(-1)` |
| 指令单步 | `stepi [N]` (`si`) | `si [N]` | x86 GDB 走 `RFLAGS.TF`；RV32 GDB 走临时 `$Z0` 软单步；SDB 调 `cpu_exec(N)` |
| 源码行单步 | `next` / `step` | 暂无 | 依赖 DWARF `.debug_line` 把行号映射为 PC 区间 |
| 查看寄存器 | `info registers` / `p $pc` | `info r` / `p $pc` | GDB 跨 `ptrace`/RSP 读取；SDB 直接读 `cpu.gpr[]` 与 `cpu.pc` |
| 查看内存 | `x/4wx EXPR` | `x N EXPR` | GDB 支持丰富格式串与宽度；SDB 经 `paddr_read` 读模拟物理内存 |
| 表达式求值 | `print EXPR` (`p`) | `p EXPR` | GDB 结合 DWARF 解析变量与类型；SDB 解析字面量、寄存器与 `*` 解引用 |
| 软件断点 | `break` (`b`) | 可用 `w $pc==addr` 近似 | GDB 改写指令首字节（`0xCC`/`ebreak`）；SDB 可在指令循环直接比对 `pc` |
| 监视点 | `watch EXPR` | `w EXPR` | GDB 优先用硬件 `DR0–DR7`（满槽回退软件）；SDB 每步重求值表达式 |
| 管理监视点 | `info watchpoints` / `delete N` | `info w` / `d N` | 均维护激活列表与编号，触发时更新旧值 |
| 函数调用栈 | `bt` / `frame N` | 暂无 | 依赖 `.eh_frame` CFI 规则与符号表，无需帧指针 |
| 远程与跨架构 | `target remote` + `gdb-multiarch` | 暂无（可扩展 gdbstub） | RSP 纯文本协议彻底解耦前端符号解析与目标执行 |

从这张表能看出一个清晰的演进规律：SDB 选择了**最小可用集合**，跳过操作系统隔离与 DWARF 解析，让学习者在几百行代码内就拥有单步、读寄存器、扫内存、求值和监视点五大核心观测武器；而 GDB 则在同样的四大原语之上叠加了 DWARF 语义层、跨进程/远程协议层和多架构后端。

## 2 设计一套干净的模拟器调试接口

在动手编写或维护模拟器调试器时，最忌讳把命令行解析（`readline`、参数拆分、格式打印）和模拟器内部数据结构（`pmem[]`、`cpu`、译码细节）缠绕在一起。良好的工程边界是让模拟器核心只向上暴露一组极简、带越界保护的**调试原语接口**。

本章的 `mini_sdb_api.c` 展示了这四个最小只读观测与单步控制原语的形态（如需支持改写状态或插断点，按同一边界补充 `sim_write_reg` 与 `sim_write_mem` 即可）：

```c
static int      sim_step(SimCore *s);
static uint32_t sim_read_reg(const SimCore *s, int idx);
static int      sim_read_mem(const SimCore *s, uint32_t addr, uint32_t *out);
static int      sim_is_halted(const SimCore *s);
```

运行实测输出：

```text
step0 pc=0x80000000 r3=0 mem10=0x11223344
step1 pc=0x80000004 r3=30 mem10=0x11223344
step2 pc=0x80000008 r3=30 mem10=0x0000001e
oob_read_ok=0
halted=1
```

注意第四行 `oob_read_ok=0`：当调试前端传入非法地址 `0x04c4b400`（漏写 `0x` 导致的十进制误读）时，`sim_read_mem` 返回 `0` 表示读取失败，而不是直接崩溃。这条边界同样决定着**未来接入远程 GDB 的难易度**：一旦核心抽象出“单步、读写寄存器、安全读写内存、查询停机状态”四个原语，上层无论是挂接命令行 SDB，还是挂接监听 TCP 端口的 RSP `gdbstub`，底层模拟器核心一行都不用改。

## 3 实测远程调试：跨架构调试 RV32 目标

在下一阶段（D3）进入真正的 RISC-V 指令集与模拟器实现后，工业界最常用的对照与排错手段就是把宿主机 `gdb-multiarch` 连上运行 RV32 程序的 `qemu-riscv32 -g`。本实验用极简裸机程序 `rv_remote.c`（将全局变量 `remote_acc` 从 `0x100` 加 `0x23` 变为 `0x123`）实测这条远程链路并捕获底层 RSP 报文：

```text
0x11000 <remote_acc>:   Sending packet: $m11000,4#bf
0x00000100
Sending packet: $Z0,100fc,4#70       # RV32 stepi：插入临时 4 字节断点
Sending packet: $vCont;c:p38f.-1#af  # 放行至下一条指令
Sending packet: $z0,100fc,4#90       # 摘除临时断点
Sending packet: $Z0,10124,4#0e       # break rv_remote.c:5
Sending packet: $vCont;c:p38f.-1#af
Sending packet: $z0,10124,4#2e
0x11000 <remote_acc>:   Sending packet: $m11000,4#bf
0x00000123
Sending packet: $D;38f#50            # detach 脱离目标
```

这份实测再次印证了[03-GDB远程串行协议与模拟器接入](../../../fundamentals/07-程序调试与分析/03-GDB远程串行协议与模拟器接入.md)的结论：当目标机是 RV32 时，哪怕目标端完全没有操作系统支持，只要目标侧实现了 `$m`、`$g`、`$Z0`/`$z0`、`$vCont;c`、`$D` 这几条基础 RSP 报文，宿主机上的 GDB 就能直接给出完整的源码级断点、变量解析和单步体验。这同样是未来调试自研处理器（NPC / FPGA / SoC）的标准工业接口。

## 4 如何证明调试器本身是正确的

调试器是用来找其他程序 bug 的工具；如果调试器自己算错表达式、读错内存或者把终止态改坏，排查过程会被彻底误导。回顾整个 D2 六章的实验验证体系，证明一个调试基础设施正确可靠，至少需要四层测试互相兜底：

1. **参照差分测试（Differential Testing）**：为复杂逻辑寻找独立黄金参照机。例如[第 4 章](04-调试器怎样理解表达式.md)用 5,000 条随机表达式在“宿主 GCC 编译执行”、“两栈求值器”与“递归下降求值器”三方之间做零差异比对；到了后续 CPU 模拟器开发，还会把整台 NEMU 与参考模拟器 QEMU / Spike 做逐指令寄存器差分（DiffTest）。
2. **负面与边界测试（Negative & Boundary Tests）**：专门输入非法 token、失配括号、除零、越界物理地址 `0x04c4b400`、指令中间字节断点 `*(compute+3)` 以及 `ebreak` 同时触发监视点的临界场景，确认程序优雅报错并守住状态机不变量，而不是崩溃或静默出错。
3. **跨工具交叉印证**：把自写 `mini_ctrl`（第 3 章 `ptrace` 控制器，及伴读专题的 `mini_tracer`）的输出与原生 GDB 输出逐项核对，把 `buggy_sum.c` 在 GDB 里的内存观测与 ASan 影子红区报告互相印证，把 `wp_sim` 的停机时机与 GDB 硬件监视点逐项核对，确保自研实现对底层契约的理解没有偏差。
4. **变异测试**：故意把关键逻辑改坏（例如修改左结合判断、去掉 `SIM_END` 状态保护、取消 `rip` 回退），确认自动化校验脚本能可靠报警，保证测试本身具备拦截缺陷的能力。

## 5 讲义任务与必答题落点对照

本组 6 篇主线教程与 5 篇 `fundamentals/07-程序调试与分析` 伴读专题共同覆盖 2607 版 PA1（`ics-pa 1.1–1.7`）的全部核心原理与必答题要点：

| 讲义主题与必答题 | 对应本组章节与伴读落点 |
| --- | --- |
| 最简单的计算机（TRM）与状态机视角、Kconfig 零 `#ifdef` 配置宏、`cpu_exec(-1)` 无符号转换、客户机停机机制 | [第 1 章](01-程序运行时究竟有什么.md)第 1–4 节 |
| 调试方法学（Fault–Error–Failure）、`-Wall -Werror`、`assert` 与 GDB/Sanitizer 排错 | [第 2 章](02-用GDB追踪一次真实错误.md)全篇；[04-Sanitizer原理](../../../fundamentals/07-程序调试与分析/04-Sanitizer插桩与运行时检测原理.md) |
| 软件断点原理、为何 `int3` 必须是 1 字节、断点打在指令中间的后果 | [第 3 章](03-调试器怎样控制程序.md)第 2–3 节；[01-调试控制机制](../../../fundamentals/07-程序调试与分析/01-调试控制机制：ptrace、断点与监视点.md) |
| 正则词法、括号三态、主运算符递归下降、单双目消歧与随机差分自检 | [第 4 章](04-调试器怎样理解表达式.md)全篇 |
| 监视点触发时机、小端字节改写、停机不覆盖终止态与软硬件监视点开销对比 | [第 5 章](05-监视点与状态变化.md)全篇 |
| GDB 与 SDB 架构对照、远程调试（RSP）、模拟器调试原语接口与验证体系 | 本章第 1–4 节；[00-GDB全景](../../../fundamentals/07-程序调试与分析/00-GDB全景.md)、[03-RSP协议](../../../fundamentals/07-程序调试与分析/03-GDB远程串行协议与模拟器接入.md) |

## 6 走向下一阶段：从“观察机器”到“执行指令”

到这里，我们已经完整建立了两块基石：D1 打通了“C 源码 → 预处理 → 编译优化 → 汇编链接 → ELF 装载 → 进程启动与 ABI”的静态与启动链路；D2 建立起了“状态机 `(PC, R, M)` → 调试接口 → 断点/单步/监视点 → 表达式求值 → DWARF/RSP/Sanitizer”的运行时观测与诊断体系。

在 D1 最后一章的跨目标对照里，同一份乘法代码在 RV32I 和 RV32IM 上编译出了截然不同的机器指令。接下来的 **D3（RISC-V 指令集与 NEMU 执行）** 将正式进入处理器指令集本身：拆解 RV32I/M 指令编码、立即数拼接、取指译码执行流水，以及如何把这些机制落到一台能够运行真实程序的模拟器中。

## 7 已知的坑

- **把调试前端与模拟器内核强耦合**：一旦命令行解析直接访问 `pmem` 或修改全局状态，后续接入远程 RSP `gdbstub` 或自动化测试框架时就不得不大面积重写。
- **RV32 远程 `stepi` 误判为硬件单步**：RISC-V 用户态无硬件单步位，GDB 依赖临时 `$Z0` 断点实现软单步；自研模拟器若未实现 `$Z0` 或 `$M` 写内存，单步命令会直接失败。

## 8 依据

本章实验工件位于 `labs/D/02-程序状态与调试器原理/06-从GDB到模拟器调试器/`，主要实测与资料依据如下：

| 结论或现象 | 对应小节 | 实测工件或资料依据 |
| --- | --- | --- |
| 模拟器四原语接口推进 `pc`、`r3` 与 `mem10`，并安全拒绝越界地址 `0x04c4b400` | 2 | `build/api.out`（`mini_sdb_api.c`） |
| `gdb-multiarch` 经 RSP 连接 `qemu-riscv32 -g`，捕获 `$m`/`$Z0`/`$vCont;c`/`$z0`/`$D` | 3 | `build/remote_gdb.log`（`rv_remote.c`） |
| `remote_acc` 在断点前为 `0x00000100`，执行加法后更新为 `0x00000123` | 3 | `build/remote_gdb.log` |
| GDB 命令集与远程调试协议规范 | 1, 3 | `docs/sources/gdb/gdb.pdf` Ch.5, Ch.8, Ch.10, Ch.20, Appendix E |
