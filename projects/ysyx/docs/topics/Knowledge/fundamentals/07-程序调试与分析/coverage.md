# 07-程序调试与分析：原始资料覆盖审查

    审查日期    2026-12-13
    学科定位    研究程序运行状态的观测、控制与故障诊断原理，涵盖操作系统调试接口（`ptrace` 与信号）、
                软硬件断点与监视点、DWARF 调试信息与符号解析、栈展开与优化代码调试、GDB 远程串行协议（RSP），
                以及编译期插桩分析工具（ASan/UBSan/LSan）
    实测基准    WSL2 沙箱 Ubuntu 26.04 LTS、GNU gdb 17.1、`gdb-multiarch`、gcc 15.2.0、qemu-riscv32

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
| Ch.4 Running Programs (4.1–4.12) | `-g` 编译、`run`/`start`/`starti`、参数与环境、attach、多线程与 fork 调试 | [00-GDB全景](00-GDB全景.md)（4.1–4.2、4.8） | 已立索引待深入 | 已实测 `starti` 停在动态链接器；attach、多线程（4.10）与 fork 追踪（4.11）待后续系统编程阶段展开 |
| Ch.5 Stopping and Continuing (5.1–5.5) | 软件/硬件断点、监视点、捕获点、条件断点、单步（`s`/`n`/`si`/`ni`）、信号处理 | [00-GDB全景](00-GDB全景.md)、教程 D/02、规划专题：调试控制机制（`ptrace`、断点与监视点） | 已立索引待深入 | 命令用法已 31 PASS 实测；底层 `ptrace`、单步陷阱标志与硬件调试寄存器机制列入 Wave 2 核心专题 |
| Ch.6–7 Reverse Debugging / Record & Replay | 反向执行与指令录制回放 | 无 | 暂不纳入范围 | 高阶专项功能，留待后续按需评估 |
| Ch.8 Examining the Stack (8.1–8.6) | 栈帧、`backtrace`、切帧、`info frame` 与栈展开（Unwinding） | [00-GDB全景](00-GDB全景.md)（命令）、规划专题：DWARF 调试信息与栈展开原理 | 已立索引待深入 | 命令行已实测；`.eh_frame`/`.debug_frame`（CFI）如何无帧指针还原调用栈列入 Wave 2 核心专题 |
| Ch.9–10 Source & Examining Data | 源码位置、`disassemble`、表达式求值、`print`、`x` 内存检查、寄存器、值历史、core dump | [00-GDB全景](00-GDB全景.md)（核心子集）、教程 D/02 | 已消化入正文 | `p`/`x`/`info r`/值历史 `$n` 已实测；Core dump 离线分析（10.20）与内存区域属性待补充 |
| Ch.11 Debugging Optimized Code | 内联函数、尾调用帧、`<optimized out>` 与源码行跳动根因 | 规划专题：DWARF 调试信息、栈展开与优化代码调试 | 已立索引待深入 | Wave 2 核心优先：解释为何 `-O2` 会让变量消失、断点偏移与行号乱跳 |
| Ch.12, 16, 18 Macros / Symbol Table / GDB Files | `-g3` 宏信息、符号表检索、分离调试信息（`.debug_*`、`.gnu_debuglink`） | 规划专题：DWARF 调试信息、栈展开与优化代码调试 | 已立索引待深入 | 揭秘 GDB 为何能认出源码里的变量名、结构体成员和精确行号（Wave 2 核心优先） |
| Ch.13–14 Tracepoints / Overlays | 跟踪点与覆盖区调试 | 无 | 暂不纳入范围 | 面向特定实时/受限嵌入式环境 |
| Ch.15 Different Languages | C/C++/Rust/Ada/Fortran 等多语言支持 | [00-GDB全景](00-GDB全景.md)（C/C++ 子集） | 暂不纳入范围 | 非 C/C++/汇编语言（Ada/Fortran/Modula-2/Pascal 等）不在系统研发主线范围 |
| Ch.17 Altering Execution | 修改变量、跳转、`call` 注入函数、补丁程序 | 规划专题：调试控制机制 | 已立索引待深入 | 结合修改寄存器与内存机制简要覆盖 |
| Ch.19–20, Appendix E & G Targets / Remote Debugging / RSP | 目标抽象、远程连接、`gdbserver`、Remote Serial Protocol（数据包格式、`g`/`m`/`Z`/`vCont`）、Target Description XML | [00-GDB全景](00-GDB全景.md)（实测 `qemu gdbstub`）、规划专题：GDB 远程串行协议（RSP）与模拟器接入 | 已立索引待深入 | Wave 2 核心优先：面向后续给自研模拟器（NEMU/NPC）或 RISC-V 硬件实现 gdbstub |
| Ch.21 Configuration-Specific (21.4.2 x86, 21.4.10 RISC-V) | 体系结构专用调试特性 | `06-指令集与计算机体系结构` + 规划专题 | 已立索引待深入 | 聚焦 x86-64 与 RISC-V 两条主线；其余历史/小众架构（ARC/AVR/CRIS/M68k 等）暂不纳入 |
| Ch.22–29 Controlling / Python & Guile Extensions / TUI / MI / DAP | TUI 界面、Python 扩展、GDB/MI 与 IDE DAP 协议 | [00-GDB全景](00-GDB全景.md)（TUI 入口） | 已立索引待深入 | Python 自动化调试脚本（23.3）对大型处理器/内核调试极有用，留作进阶专题；Guile/Emacs/Annotations 暂不纳入 |
| Ch.30–34, Appendix A–D, F, H–N | JIT 接口、In-Process Agent、Readline 键绑定、维护命令与许可 | `04-C语言与程序语义/01`（readline 编程接口） | 暂不纳入范围 | 命令行键绑定、构建安装与许可证文本不作学科正文 |

## 3 编译期插桩与运行时分析工具（GCC-INST）覆盖审查

| 资料与主题 | 核心内容 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| AddressSanitizer (`-fsanitize=address`) | 影子内存（Shadow Memory）映射、栈/堆/全局红区（Redzone）、隔离区（Quarantine）抓 UAF、运行库拦截 | 教程 D/02（现象对照）、规划专题：Sanitizer 插桩与运行时检测原理 | 已立索引待深入 | 选项与链接已归 `05-编译链接与构建系统/00`；红区与影子内存底层机制在 Wave 2 独立成篇 |
| LeakSanitizer (`-fsanitize=leak`) | 程序退出前根集合扫描与不可达堆块盘点 | 规划专题：Sanitizer 插桩与运行时检测原理 | 已立索引待深入 | 已有最小泄漏实测，待纳入 Sanitizer 专题系统展开 |
| UndefinedBehaviorSanitizer (`-fsanitize=undefined`) | 有符号溢出、越界、移位、除零、空指针的编译期插桩与 `halt_on_error` 策略 | 教程 D/01、D/02、`04-C语言与程序语义/00`、规划专题 | 已立索引待深入 | 多篇已有实测案例，需在 Sanitizer 专题统一收口其能力边界与漏报场景 |
| ThreadSanitizer (`-fsanitize=thread`) | 数据竞争动态检测（Happens-Before / 向量时钟） | 后续多线程/并发阶段 | 已立索引待深入 | 留待并发内存模型阶段展开 |

## 4 缺口汇总与 Wave 2 核心优先补齐队列

按「支撑 D2 重构与后续 CPU/SoC/内核调试」的优先级，Wave 2 计划重点补齐以下 4 篇核心专题：

1. **操作系统调试接口、断点与监视点底层机制**（覆盖 GDB-MAN Ch.5 + Linux `ptrace` + x86 `DR0-DR7` / RISC-V Trigger）：讲透调试器为何能暂停、单步和读写另一个进程，以及软件/硬件断点与监视点的硬件根基。
2. **DWARF 调试信息、符号解析、栈展开与优化代码调试**（覆盖 GDB-MAN Ch.8, 11, 12, 16, 18 与 RV-DWARF Ch.10–11）：用 `readelf --debug-dump` 实测 `.debug_info`/`.debug_line`/`.eh_frame`，解释源码变量定位、无帧指针回溯与 `-O2` 调试失真。
3. **GDB 远程串行协议（RSP）与模拟器调试接入**（覆盖 GDB-MAN Ch.20, Appendix E & G）：抓包实测 `gdb-multiarch` 与 `qemu-riscv32 -g` 的 `$packet#checksum` 对话，为自研模拟器与处理器片上调试（Debug Module）打底。
4. **Sanitizer 编译期插桩与运行时检测原理**（覆盖 GCC-INST）：系统整合 ASan（Shadow Memory / Redzone / Quarantine）、LSan、UBSan 的实现原理、性能开销与检测盲区。
