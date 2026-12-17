# 07-程序调试与分析：原始资料覆盖审查

    审查日期    2026-12-18
    学科定位    研究程序运行状态的观测、控制与故障诊断原理，涵盖操作系统调试接口（`ptrace` 与信号）、
                软硬件断点与监视点、DWARF 调试信息与符号解析、栈展开与优化代码调试、GDB 远程串行协议（RSP），
                以及编译期插桩分析工具（ASan/UBSan/LSan）
    实测基准    WSL2 沙箱 Ubuntu 26.04 LTS、GNU gdb 17.1、`gdb-multiarch` 17.1、gcc 15.2.0、
                `riscv64-linux-gnu-gcc` 15.2.0、GNU Binutils 2.46、`qemu-riscv32` 10.2.1

## 1 已归档原始资料清单

| 资料编号 | 归档路径 | 版本与规模 | 版本差异说明 |
| --- | --- | --- | --- |
| GDB-MAN | `docs/sources/gdb/gdb.pdf` | Debugging with GDB, 10th Ed. (GDB 18.1)，1,002 页 | 高于沙箱安装版 GDB 17.1，命令行为与输出以 17.1 实测为准 |
| GDB-REF | `docs/sources/gdb/refcard.pdf` | GDB Quick Reference Card | 常用命令速查对照 |
| GCC-INST | `docs/sources/gcc-manual-15.2/Instrumentation-Options.txt` | GCC 15.2.0 Instrumentation Options（57 KB） | Sanitizer 编译插桩选项与运行时开关依据 |
| RV-DWARF | `docs/sources/riscv/riscv-abi.pdf` | RISC-V ABIs Specification v1.0 Ch.10–11 | RISC-V DWARF 调试格式与寄存器编号规范 |

## 2 Debugging with GDB（GDB-MAN 18.1）逐章覆盖审查

| 章节 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Ch.1–3 Sample / Invoking / Commands | 启动退出、批处理、命令语法、补全与日志 | [00-GDB全景](00-GDB全景.md) | 已消化入正文 | 实测 `-batch`、启动参数与帮助体系 |
| Ch.4 Running Programs (4.1–4.12) | `-g` 编译、`run`/`start`/`starti`、参数与环境、attach、多线程与 fork 调试 | [00-GDB全景](00-GDB全景.md)（4.1–4.2、4.8） | 已立索引待深入 | 已实测 `starti` 停在动态链接器；[05](05-信号、系统调用与进程切换.md) 已对比 follow-fork-mode 两条路径。attach、多线程与同时调度多个 inferior 待深入 |
| Ch.5 Stopping and Continuing (5.1–5.5) | 软件/硬件断点、监视点、捕获点、条件断点、单步（`s`/`n`/`si`/`ni`）、信号处理 | [00-GDB全景](00-GDB全景.md)、[01-调试控制机制：ptrace、断点与监视点](01-调试控制机制：ptrace、断点与监视点.md)、教程 `D/02` 第 02、03、05 章 | 已消化入正文 | 命令用法（31 PASS）、条件断点（`D/02` 第 02 章）与底层 `ptrace`、单步陷阱标志、`0xCC`/`ebreak`/`c.ebreak`、x86 `DR0–DR7` 硬件监视点均已实测；[05](05-信号、系统调用与进程切换.md) 已测系统调用进入和返回、fork 捕获、信号传递与抑制 |
| Ch.6–7 Reverse Debugging / Record & Replay | 反向执行与指令录制回放 | 无 | 暂不纳入范围 | 高阶专项功能，留待后续按需评估 |
| Ch.8 Examining the Stack (8.1–8.6) | 栈帧、`backtrace`、切帧、`info frame` 与栈展开（Unwinding） | [00-GDB全景](00-GDB全景.md)、[02-DWARF调试信息、栈展开与优化代码调试](02-DWARF调试信息、栈展开与优化代码调试.md) | 已消化入正文 | 实测 `-fomit-frame-pointer` 下 `.eh_frame` CIE/FDE（`CFA=rsp+8`, `ra=c-8`）无帧指针栈展开与 `info frame` |
| Ch.9–10 Source & Examining Data | 源码位置、`disassemble`、表达式求值、`print`、`x` 内存检查、寄存器、值历史、core dump | [00-GDB全景](00-GDB全景.md)（核心子集）、教程 D/02 | 已消化入正文 | `p`/`x`/`info r`/值历史 `$n` 已实测；[07](07-用内存快照重建一次错误.md) 已测主动生成 core 和离线回溯，内核崩溃转储策略与映射过滤待深入 |
| Ch.11 Debugging Optimized Code | 内联函数、尾调用帧、`<optimized out>` 与源码行跳动根因 | [02-DWARF调试信息、栈展开与优化代码调试](02-DWARF调试信息、栈展开与优化代码调试.md)、教程 `D/02` 第 03 章 | 已消化入正文 | 实测 `-O2` 下 `DW_TAG_inlined_subroutine`、`a@entry=5` 与 `mid = <optimized out>` |
| Ch.12, 16, 18 Macros / Symbol Table / GDB Files | `-g3` 宏信息、符号表检索、分离调试信息（`.debug_*`、`.gnu_debuglink`） | [02-DWARF调试信息、栈展开与优化代码调试](02-DWARF调试信息、栈展开与优化代码调试.md) | 已消化入正文 | 实测 `.debug_line`/`.debug_info`、`-g3` `info macro` 与 `objcopy --only-keep-debug` + `.gnu_debuglink`（32 PASS / 7 OK） |
| Ch.13–14 Tracepoints / Overlays | 跟踪点与覆盖区调试 | 无 | 暂不纳入范围 | 面向特定实时/受限嵌入式环境 |
| Ch.15 Different Languages | C/C++/Rust/Ada/Fortran 等多语言支持 | [00-GDB全景](00-GDB全景.md)（C/C++ 子集） | 暂不纳入范围 | 非 C/C++/汇编语言（Ada/Fortran/Modula-2/Pascal 等）不在系统研发主线范围 |
| Ch.17 Altering Execution | 修改变量、跳转、`call` 注入函数、补丁程序 | [01-调试控制机制：ptrace、断点与监视点](01-调试控制机制：ptrace、断点与监视点.md)（变量与寄存器改写子集） | 已消化入正文 | 实测 `PTRACE_SETREGS` 改写 `rdi`（41→99）并与 GDB `set var x = 99` 等价印证；`jump`/`call` 注入留待按需补充 |
| Ch.19–20, Appendix E & G Targets / Remote Debugging / RSP | 目标抽象、远程连接、`gdbserver`、Remote Serial Protocol（数据包格式、`g`/`m`/`Z`/`vCont`）、Target Description XML | [00-GDB全景](00-GDB全景.md)、[03-GDB远程串行协议与模拟器接入](03-GDB远程串行协议与模拟器接入.md)、教程 `D/02` 第 06 章 | 已消化入正文 | 实测 `rsp_codec.c` 校验/转义与 `qemu-riscv32 -g` 抓包（`qSupported`/`target.xml`/`$?#3f`/`$g`/`$m`/`$Z0`/`$vCont;c`/`$D`，23 PASS / 7 OK） |
| Ch.21 Configuration-Specific (21.4.2 x86, 21.4.10 RISC-V) | 体系结构专用调试特性 | `06-指令集与计算机体系结构` + 规划专题 | 已立索引待深入 | 聚焦 x86-64 与 RISC-V 两条主线；其余历史/小众架构（ARC/AVR/CRIS/M68k 等）暂不纳入 |
| Ch.22–29 Controlling / Python & Guile Extensions / TUI / MI / DAP | TUI 界面、Python 扩展、GDB/MI 与 IDE DAP 协议 | [00-GDB全景](00-GDB全景.md)（TUI 入口） | 已立索引待深入 | Python 自动化调试脚本（23.3）对大型处理器/内核调试极有用，留作进阶专题；Guile/Emacs/Annotations 暂不纳入 |
| Ch.30–34, Appendix A–D, F, H–N | JIT 接口、In-Process Agent、Readline 键绑定、维护命令与许可 | `04-C语言与程序语义/01`（readline 编程接口） | 暂不纳入范围 | 命令行键绑定、构建安装与许可证文本不作学科正文 |

## 3 编译期插桩与运行时分析工具（GCC-INST）覆盖审查

| 资料与主题 | 核心内容 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| AddressSanitizer (`-fsanitize=address`) | 影子内存（Shadow Memory）映射、栈/堆/全局红区（Redzone）、隔离区（Quarantine）抓 UAF、运行库拦截 | [04-Sanitizer插桩与运行时检测原理](04-Sanitizer插桩与运行时检测原理.md)、教程 `D/02` 第 02 章 | 已消化入正文 | 实测 `scale=3, offset=0x7fff8000` 及 7 种影子码（`0x00`/`0xf1`/`0xf2`/`0xf3`/`0xf9`/`0xfa`/`0xfd`）、栈/堆越界、UAF 与结构体内越界盲区 |
| LeakSanitizer (`-fsanitize=leak`) | 程序退出前根集合扫描与不可达堆块盘点 | [04-Sanitizer插桩与运行时检测原理](04-Sanitizer插桩与运行时检测原理.md) | 已消化入正文 | 实测 64 字节直接泄漏捕获与根集合扫描原理 |
| UndefinedBehaviorSanitizer (`-fsanitize=undefined`) | 有符号溢出、越界、移位、除零、空指针的编译期插桩与 `halt_on_error` 策略 | [04-Sanitizer插桩与运行时检测原理](04-Sanitizer插桩与运行时检测原理.md)、教程 `D/01`、`D/02`、`04-C语言与程序语义/00` | 已消化入正文 | 实测 `-fno-sanitize-recover=all` 拦下有符号溢出与左移 31 位，并实证退化指针越界盲区（28 PASS / 7 OK） |
| ThreadSanitizer (`-fsanitize=thread`) | 数据竞争动态检测（Happens-Before / 向量时钟） | 后续多线程/并发阶段 | 已立索引待深入 | 留待并发内存模型阶段展开 |

## 4 怎样复查一个调试结论

本表把手册条目细化到可单独观察的动作。安装的 GDB 17.1 与归档手册版本不同，精确地址和消息用[实验基线](../../labs/验证记录.md)核对。

| 入口 | 已经观察到什么 | 仍不能推断什么 |
| --- | --- | --- |
| [05-信号、系统调用与进程切换](05-信号、系统调用与进程切换.md) | SIGUSR1 投递策略、getppid 的两个停止、fork 后跟踪哪一个进程 | 多线程调度、远程 fork 和 attach 权限 |
| [06-从运行地址还原栈帧与变量](06-从运行地址还原栈帧与变量.md) | PIE 的装载偏移、成员位置、CFA 和源码行相互印证 | 所有编译器都能恢复优化变量 |
| [07-用内存快照重建一次错误](07-用内存快照重建一次错误.md) | GDB 主动生成 ELF core，离线读取局部与调用者的数据 | 系统自动留存 core、离线回放完整历史 |
| [08-从类型边界到影子内存](08-从类型边界到影子内存.md) | 有效长度、声明长度、13 字节分配与最后一组影子状态 | 所有越界均由一种插桩发现 |
| [09-远程调试中的地址、字节与证据](09-远程调试中的地址、字节与证据.md) | 请求校验、两次内存响应及请求插入和删除同一断点的顺序 | 目标真实改写指令、完整 RSP 状态机 |

对照原始资料时，优先从 GDB 手册中的 Signals、Forks、Set Catchpoints、Core File Generation 和 Remote Protocol 进入。DWARF 5 的 §2.5、§5、§6.2、§6.4 分别解释位置、类型、行表和调用帧。对 Linux 信号停止的分类另查 ptrace(2)。这些入口和实测覆盖的子集分开登记。尚未做逆向回放、GDB Python 自动化和 ThreadSanitizer 并发实验。
