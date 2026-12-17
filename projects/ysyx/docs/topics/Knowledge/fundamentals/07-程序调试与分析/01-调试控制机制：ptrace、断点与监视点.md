# 01 调试控制机制：ptrace、断点与监视点

[实验目录](../../labs/fundamentals/07-程序调试与分析/01-调试控制机制：ptrace、断点与监视点/) · [沙箱与工具版本](../../labs/验证记录.md) · Linux x86-64、GCC 与 GDB

    实验    labs/fundamentals/07-程序调试与分析/01-调试控制机制：ptrace、断点与监视点/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，内核 6.6.114.1-microsoft-standard-WSL2
            gcc 15.2.0、riscv64-linux-gnu-gcc 15.2.0、GNU Binutils 2.46、GNU gdb 17.1
            本章命令输出均于 2026-12-13 在上述沙箱环境实测取得
    资料    Debugging with GDB 10th Ed. (Ch.5, Ch.17)、Linux man-pages ptrace(2)、
            Intel 64 and IA-32 Architectures SDM Vol.3B (Debug Registers)、
            RISC-V Debug Specification (Trigger Module)

---

**导读**：在[00-GDB全景](00-GDB全景.md)里，`break`、`stepi`、`watch` 和 `set var` 都是敲一条命令就能生效的操作。本篇把这些命令拆到操作系统内核与处理器硬件这一层，直接用 142 行 C 代码调用 Linux `ptrace` 系统调用，从零复现软件断点、硬件单步、硬件监视点与寄存器改写四项核心能力，并把 x86-64 与 RISC-V 的硬件机制放在同一套模型里对照。

## 0 起点：一个进程凭什么能暂停并修改另一个进程

在现代操作系统里，每个进程拥有独立的虚拟地址空间和寄存器上下文。普通进程既读不到另一个进程的内存，也不能让对方停在某一条指令上。然而调试器本身也只是一个普通的用户态进程。它既没有直接操作物理内存的权限，也不共享被调试进程的地址空间。

把下面的目标程序 `pt_target.c` 核心片段（完整文件见实验目录）编译后交给本章自写的极简控制器 `mini_tracer`（不依赖 GDB）：

```c
volatile int watched_var = 0x10;

__attribute__((noinline)) int add1(int x) {
  return x + 1;
}

__attribute__((noinline)) void mutate_var(void) {
  watched_var = 0x20;
  watched_var = 0x30;
}
```

三种模式实测输出如下（重定向至文件时父进程全缓冲，子进程退出时先冲刷 stdout，故 `target_res=...` 行排在首行）：

```text
# 模式 1：软件断点与单步（swbp）
target_res=42 watched=0x30
swbp_orig_byte=0xf3
swbp_hit_rip=0x401137 bp=0x401136 delta=1
swbp_rewound_delta=0
swbp_after_step_rip=0x40113a step_len=4
swbp_child_exited=1 code=0

# 模式 2：硬件监视点（hwwp）
target_res=42 watched=0x30
hwwp_poke_dr0=0 poke_dr7=0
hwwp_hit=1 sig=5 dr6_b0=1 val=0x20
hwwp_hit=2 sig=5 dr6_b0=1 val=0x30
hwwp_child_exited=1 code=0

# 模式 3：改写参数寄存器（alter）
target_res=100 watched=0x30
alter_before_rdi=41
alter_after_rdi=99
alter_child_exited=1 code=0
```

这三段输出背后是同一条控制链：操作系统内核通过 `ptrace` 系统调用把被调试进程（tracee）的暂停权、寄存器副本和内存访问权委托给调试器进程（tracer），处理器硬件则提供异常陷阱、单步标志和地址比较寄存器来产生停机事件。

![Linux ptrace 调试控制通路：软件断点与硬件监视点](fig/01-ptrace控制循环与软硬件断点通路.svg)

## 1 操作系统调试接口：ptrace 控制循环

Linux 进程控制由 `ptrace(enum __ptrace_request op, pid_t pid, void *addr, void *data)` 与 `waitpid()` 协同完成。要启动一个受控子进程，需要经过四个固定步骤：

1. **建立追踪关系**：父进程调用 `fork()`。子进程先调用 `ptrace(PTRACE_TRACEME, 0, NULL, NULL)` 向内核声明接受父进程控制，再调用 `raise(SIGSTOP)` 主动暂停。
2. **拦截程序装入**：父进程通过 `waitpid(child, &status, 0)` 收到子进程的 `SIGSTOP`，配置 `PTRACE_O_TRACEEXEC` 选项后发 `PTRACE_CONT` 放行。子进程调用 `execl()` 装入目标 ELF 镜像时，内核在真正执行用户态指令前再次暂停子进程，把控制权交回父进程。此时目标代码段已经映射到内存，正是插入初始断点的窗口。
3. **读写状态与恢复运行**：目标停住后，内核已将其寄存器现场保存在内核态栈帧中。调试器调用 `PTRACE_GETREGS` / `PTRACE_SETREGS` 读写全部通用寄存器与 `rip`，调用 `PTRACE_PEEKDATA` / `PTRACE_POKEDATA` 按机器字读写目标虚拟内存，最后调用 `PTRACE_CONT` 或 `PTRACE_SINGLESTEP` 让目标继续。
4. **信号汇合**：只要被调试进程收到任何信号（包括异常转换成的 `SIGTRAP`，编号 5），内核不会立即把信号交给目标进程处理，而是先挂起目标并唤醒阻塞在 `waitpid()` 上的调试器。

除了 `fork` 加 `PTRACE_TRACEME`，调试器也可以对已经运行的进程调用 `PTRACE_ATTACH` 或 `PTRACE_SEIZE` 临时挂接，条件是具备相同 UID 且不被内核安全策略 `kernel.yama.ptrace_scope` 拦截。

## 2 软件断点的完整生命周期

软件断点不依赖特殊的地址比较硬件，它只依赖处理器提供的一条“执行即触发断点异常”的指令。在 x86-64 上，这条指令是 `int3`，编码为单字节 `0xCC`。

### 2.1 插入、命中、回退与单步越过

`mini_tracer.c` 的 `swbp` 模式完整演示了软件断点的一次命中与恢复：

1. **保存与替换**：用 `nm` 查得 `add1` 入口地址 `0x401136`。`PTRACE_PEEKDATA` 读出该地址所在机器字，最低字节为 `0xf3`（`endbr64` 指令 `f3 0f 1e fa` 的首字节）。调试器把该字节替换成 `0xcc` 并通过 `PTRACE_POKEDATA` 写回。Linux 内核处理 `PTRACE_POKEDATA` 时，即使目标页在用户态映射为只读代码段（`r-xp`），内核也会通过写时复制（COW）完成写入，仅影响当前被调试进程，不会污染共享的二进制文件或其他进程。
2. **触发陷阱与 `rip` 偏移**：目标执行到 `0x401136`，CPU 取指译码出 `0xCC`，触发 `#BP`（Breakpoint Exception）陷阱异常。对于 `#BP` 陷阱，处理器先将 `rip` 推到 `int3` 之后（`0x401136 + 1 = 0x401137`），再陷入内核并向调试器投递 `SIGTRAP`。实测 `swbp_hit_rip=0x401137 bp=0x401136 delta=1` 验证了这 1 字节偏差。
3. **还原字节并回退 `rip`**：此时原指令已被破坏，且 `rip` 指向原指令第二个字节。调试器必须把保存的原始字节 `0xf3` 写回 `0x401136`，同时将 `regs.rip` 改回 `0x401136`（`PTRACE_SETREGS` 后回读确认 `swbp_rewound_delta=0`）。
4. **单步越过原指令**：若断点需要保留以便下次继续命中，调试器先调用 `PTRACE_SINGLESTEP` 执行一次原指令（实测 `endbr64` 长 4 字节，`swbp_after_step_rip=0x40113a step_len=4`），随后重新写回 `0xCC` 再 `PTRACE_CONT`。

需要特别注意一个容易在实验里被掩盖的细节：`endbr64` 的后三个字节 `0f 1e fa` 恰好是 x86-64 的一条合法 3 字节空操作指令。如果在测试脚本里忘记把 `rip` 回退到 `0x401136`、直接从 `0x401137` 单步执行，CPU 会把 `0f 1e fa` 当成空操作走过 3 字节，仍然落到 `0x40113a` 且结果恰好还是 42。若原指令是单字节 `push rbp`，直接继续会漏掉压栈；若原指令有多个字节，可能从中间开始解码。结果可以是静默算错，也可能引发异常。本例 x86 INT3 报告的 RIP 要减 1，其他目标应按各自的陷阱 PC 语义处理。

### 2.2 断点指令宽度与跨架构对照（x86-64 与 RISC-V）

原位替换时应先确认当前位置有多少字节可用。补丁若覆盖下一条指令，从其他路径跳到下一条入口就会执行错误字节。保守做法是选最短宽度。支持压缩指令的 RISC-V 目标上，对完整的 32 位指令仍可按目标约定选用 32 位补丁。

| 架构与扩展 | 最小指令长度 | 软件断点指令 | 机器码编码（实测） | 触发机制 |
| --- | --- | --- | --- | --- |
| x86-64 | 1 字节 | `int3` | `cc`（1 字节） | `#BP` 异常，内核转 `SIGTRAP` |
| RV32I（无 C 扩展） | 4 字节 | `ebreak` | `00100073`（4 字节） | Breakpoint 异常（mcause=3） |
| RV32IC（含 C 扩展） | 2 字节 | `c.ebreak` | `9002`（2 字节） | Breakpoint 异常（mcause=3） |

本实验分别用 `-march=rv32i` 汇编 `ebreak`、用 `-march=rv32ic` 汇编 `c.ebreak`，`riscv64-linux-gnu-objdump -d` 实测编码分别为 `00100073` 与 `9002`。在启用压缩指令扩展（RVC）的目标上，远程调试器插入软件断点时必须使用 2 字节宽度（RSP `$Z0,<addr>,2`）的 `c.ebreak`，避免覆盖紧随其后的 2 字节压缩指令。

软件断点的优势是数量不受硬件槽位限制，缺点是不能打在只读物理存储（如片上 ROM、未映射为 RAM 的 Flash）上，且多线程程序在“摘除断点、单步、重插断点”的短暂窗口内，其他线程可能无断点地穿过同一地址（工业调试器采用 displaced stepping 即异地单步指令槽缓解此竞态）。

## 3 硬件单步与软件单步

`PTRACE_SINGLESTEP` 在不同处理器上的底层实现并不相同：

- **x86-64 硬件陷阱标志（TF）**：`RFLAGS` 寄存器的第 8 位是 Trap Flag（TF）。当内核响应 `PTRACE_SINGLESTEP` 恢复子进程时，内核在子进程保存的 `RFLAGS` 中将 TF 置 1。处理器每完成一条指令就会触发 `#DB`（Debug Exception）异常并自动清零 TF，内核随即将 `SIGTRAP` 交给调试器。整个过程无需修改指令流。
- **RISC-V 用户态与硬件调试模式的差异**：RISC-V 的普通用户态与监管态指令集架构并未提供类似 `RFLAGS.TF` 的单步标志位（只有片上硬件调试模块 Debug Mode 的 `dcsr.step` 支持硬件单步）。这并不排除远程 stub 用自身执行引擎提供单步。本次 QEMU 远程会话中的 GDB 使用**软件单步**：先读出当前 PC 处的指令字节并解码，计算下一条可能的 PC（分支指令还要考虑跳转条件和目标），在目标地址插入临时软件断点，放行运行至命中后再摘除临时断点。这一行为在[03-GDB远程串行协议与模拟器接入](03-GDB远程串行协议与模拟器接入.md)的 RV32 抓包中得到了直接印证。

## 4 硬件断点与硬件监视点

要捕获某个内存地址被改写的瞬间，如果采用软件方式，只能每执行一条指令就暂停检查一次表达式，执行速度会下降数十倍至上百倍。现代处理器为此内置了专门的硬件地址比较器。

### 4.1 x86-64 调试寄存器（DR0–DR7）

x86-64 提供 4 组地址寄存器 `DR0`–`DR3`、1 个状态寄存器 `DR6` 和 1 个控制寄存器 `DR7`。每个槽位可在 `DR7` 中独立配置：

- **使能位**：`L0`–`L3`（位 0、2、4、6，局部当前任务有效）与 `G0`–`G3`（全局有效）。
- **触发条件（R/W0–R/W3）**：位于 `DR7` 位 16 起，每槽占 2 位：`00` 仅取指执行（硬件断点），`01` 仅数据写入（写监视点），`11` 数据读或写（读写监视点）。
- **监控宽度（LEN0–LEN3）**：紧随 R/W 之后，每槽占 2 位：`00` 为 1 字节，`01` 为 2 字节，`11` 为 4 字节，`10` 为 8 字节。

`mini_tracer.c` 的 `hwwp` 模式通过 `PTRACE_POKEUSER` 向内核 `struct user` 的 `u_debugreg[0]` 写入 `&watched_var`，向 `u_debugreg[7]` 写入 `(1UL << 0) | (1UL << 16) | (3UL << 18)`（开启槽 0、写触发、4 字节宽度）。运行后无需修改任何指令，两次写操作均精准触发 `SIGTRAP`：

```text
hwwp_poke_dr0=0 poke_dr7=0
hwwp_hit=1 sig=5 dr6_b0=1 val=0x20
hwwp_hit=2 sig=5 dr6_b0=1 val=0x30
```

读取 `DR6` 的第 0 位（`B0`）均为 1，表明正是 0 号比较槽命中；同时 `PTRACE_PEEKDATA` 读到的内存值已经是写入后的新值（`0x20`、`0x30`）。这是因为数据监视点属于**陷阱型（trap）**异常，处理器在写操作提交、PC 指向下一条指令之后才交付 `#DB`；相对地，指令执行型硬件断点属于**故障型（fault）**异常，在目标指令执行之前触发，PC 仍停在该指令本身。

### 4.2 RISC-V Debug Trigger Module 与资源上限

RISC-V 调试规范定义了架构无关的触发器模块（Trigger Module），通过一组 CSR（`tselect`、`tdata1`、`tdata2`、`tdata3`）对外暴露：写 `tselect` 选中触发器编号，在 `tdata1`（`mcontrol` / `mcontrol6`）中配置匹配模式（取指 `execute`、读 `load`、写 `store`）与触发动作（陷入 M 态断点异常或进入片上 Debug Mode），在 `tdata2` 中写入目标地址或数据值。

无论 x86-64 还是 RISC-V，硬件比较器都占用昂贵的芯片面积与关键路径时序：x86-64 只有 4 个槽位（最多同时监控 4 个对齐区域，每个最宽 8 字节）；RISC-V 处理器通常只实现 2 至 8 个触发器。因此当监视对象超过硬件宽度（例如监控整个数组）或槽位用尽时，GDB 会自动回退为软件监视点，逐条指令单步并重求值表达式。

## 5 改写程序执行状态：GDB `set var` 的本质

调试器不仅能观测状态，也能主动干预执行。`mini_tracer.c` 的 `alter` 模式在 `add1(41)` 入口停住后，按 System V AMD64 调用约定（第 1 个整型参数在 `rdi`），直接把 `regs.rdi` 从 `41` 改写为 `99` 并通过 `PTRACE_SETREGS` 写回内核，随后继续运行。目标程序最终打印 `target_res=100` 而不是 `42`。

同一组实验也用 GDB 对同一个二进制执行 `break add1`、`set var x = 99`、`watch watched_var`，得到了完全一致的 `target_res=100` 与两次硬件监视点输出（`16 -> 32`、`32 -> 48`）。两种操作得到了相同的函数结果，却未必改了同一处存储。函数入口的参数寄存器与序言执行后 DWARF 指向的栈槽可能不同。要确认 GDB 实际走过哪个系统调用，还需要单独跟踪调试器。

要区分调试器接到通知和目标收到信号，继续做[信号、系统调用与进程切换](05-信号、系统调用与进程切换.md)。

## 6 依据

本章实验工件位于 `labs/fundamentals/07-程序调试与分析/01-调试控制机制：ptrace、断点与监视点/`，主要实测与资料依据如下：

| 结论或现象 | 对应小节 | 实测工件或资料依据 |
| --- | --- | --- |
| `add1` 入口指令为 `endbr64`（`f3 0f 1e fa`）；`ptrace` 写 `0xCC` 命中时 `rip = bp + 1` | 0, 2.1 | `build/pt_target.dis`, `build/swbp.out`（`swbp_orig_byte=0xf3`, `delta=1`） |
| 还原字节并回退 `rip` 后，`PTRACE_SINGLESTEP` 跨过 4 字节 `endbr64` | 2.1, 3 | `build/swbp.out`（`swbp_rewound_delta=0`, `step_len=4`） |
| RV32I `ebreak` 为 `00100073`，RV32IC `c.ebreak` 为 `9002` | 2.2 | `build/rv_brk32.dis`, `build/rv_brk16.dis` |
| `PTRACE_POKEUSER` 配置 `DR0`/`DR7` 捕获两次写入，`DR6.B0=1` | 0, 4.1 | `build/hwwp.out`（`val=0x20`, `val=0x30`） |
| `PTRACE_SETREGS` 改写 `rdi`（41→99）与 GDB `set var x = 99` 等价 | 0, 5 | `build/alter.out`, `build/gdb_cmp.out`（`target_res=100`） |
| GDB 断点、监视点与执行修改规范 | 1–5 | `docs/sources/gdb/gdb.pdf` Ch.5 (Stopping and Continuing), Ch.17 (Altering Execution) |
