# D1-D2 从 C 到二进制程序 & NEMU 简易调试器（PA1）—— 阶段立项单

| 项 | 值 |
| --- | --- |
| 状态 | **PA1 工程实现与专题文档均已定稿收口；2026-12-18 教材修订含 D1、D2 各 7 章，配套基础篇见[学科目录](../../Knowledge/fundamentals/README.md)和[验证记录](../../Knowledge/labs/验证记录.md)**（参考工程 `fc97f94` 与正式工程 `e502583` 均已验收并升格为正式工程定稿） |
| 建立 | 2026-11-30（精读 2607 讲义 `D1`、`D2` 及中文 `ics-pa/1.1~1.7` 全文，勘察 `nemu/` 初始骨架后定稿） |
| 总路线 | [学习与项目路线.md](学习与项目路线.md) |
| 目标 ISA | `riscv32`（`CONFIG_ISA="riscv32"`，`CONFIG_MBASE=0x80000000`） |
| 记录分工 | 正式工程与学习进度 -> [ysyx/README.md](../../../../README.md)；参考工程进度 -> [ysyx-ref/README.md](../../../../../ysyx-ref/README.md)；知识库 -> [Knowledge/](../../Knowledge/README.md)；工程设计与开发纪实 -> `Engineering/Designs/01-sim-infra/01-nemu-sdb-and-watchpoint/` |

## 一、阶段定位与合并立项理由

1. **为什么将 D1 与 D2 联合立项**：
   - **D1《从 C 代码到二进制程序》**没有需要写入主工程的代码，但它讲透的「预处理宏展开、编译优化正确性边界、C 语言标准四类不确定行为（尤其未定义行为 UB 与无符号模运算语义）、目标文件反汇编与程序真实起止机制（`_start` / `exit_group`）」恰恰是读懂 **D2（PA1 NEMU 框架）** 中 Kconfig 宏元编程、`cpu_exec(-1)` 无符号转换、`gen-expr` 随机差分测试（规避有符号溢出 UB）与客户机/宿主机生命周期差异的直接前置底座。
   - **D2《简易调试器》（对应 PA1 `1.1~1.7`）**是路径 B 在正式工程 `ysyx-workbench/nemu/` 落地的**第一个长期积累里程碑**。在此阶段打造的简易调试器（SDB）、表达式求值引擎与监视点池，将贯穿后续 PA2~PA4 及 NPC 软硬件联合调试全过程。
2. **三线独立推进约定**：
   - **资产线**可先行汲取 C 标准（C99/C11）、GCC/Clang 手册、RISC-V 非特权/特权手册与 psABI 规范，生产 D1/D2 的 `tutorials`、`fundamentals` 与独立 `labs`（严禁出现可直接交 PA1 作业的 NEMU 实现代码）。
   - **讲义任务线**在参考工程 `ysyx-workbench-ref/nemu/` 独立完成 PA1 全部工程任务（T1~T7），并在 `Designs/01-sim-infra/01-nemu-sdb-and-watchpoint/` 产出首篇标杆级技术设计与研发纪实（标 `状态：参考工程初稿`，学习线在学员完成正式工程 PA1 前严禁读取或剧透）。
   - **学习线与正式工程**由课堂对话带学 D1 与 PA1 原理（同时反向审校 `Knowledge` 资产），学员在正式工程 `ysyx-workbench/nemu/` 亲手完成 PA1 与必答题，验收后将 `Designs/` 初稿升格为 `状态：正式工程定稿`。

---

## 二、资产线交付规划（`Knowledge/`）

### 2.1 主线教程（`tutorials/D/`）

| 规划目录与章目 | 核心问题链 | 对应讲义范围 | 实验形态（`labs/D/`） |
| --- | --- | --- | --- |
| `D/01-从C到二进制/01-预处理编译与优化边界.md` | `#include` 与宏到底把源文件变成了什么；编译器历经哪几步生成汇编；什么叫「可观测行为等价」；为什么加了 `-O1` 代码会消失而加 `volatile` 又留住 | 2607 `D1` 前半（预处理、编译前端、IR 与优化） | 宿主机 `gcc` 与 `riscv64-linux-gnu-gcc` 预定义宏对照、`-I` 头文件截胡、`-O0/-O1/volatile` 中间表示与汇编实测 |
| `D/01-从C到二进制/02-汇编链接与程序真起点.md` | `.s`、`.o` 与最终 ELF 的反汇编差在哪（重定位前后的地址）；程序为什么不是从 `main` 开始也不是在 `main` 返回时结束 | 2607 `D1` 中段（汇编、链接、执行） | `.o` 与可执行文件 `objdump -d` 逐行比对、GDB `starti` 与 `strace` 追踪 `_start -> main -> exit_group` |
| `D/01-从C到二进制/03-C语言抽象机与未定义行为.md` | 编译器为什么可以改变写下的程序；未指定、实现定义、区域特定与未定义行为（UB）如何严格区分；序列点与可观测行为契约 | 2607 `D1` 后段（C 标准与四类行为） | 参数求值顺序（未指定）、`<limits.h>` 宽度（实现定义）、有符号溢出被编译器优化消除（UB）对照实验 |
| `D/01-从C到二进制/04-跨编译单元协作与ABI契约.md` | 分别编译的目标文件为什么能协作；ILP32/LP64 数据模型、对齐、浮点 ABI 与 `e_flags` 冲突检查；同一份源码到 x86-64 / RV32I / RV32IM 的软硬件分工 | 2607 `D1` 末尾 ABI + 衔接 `D3` | 三平台 `struct mix` 布局、软硬浮点与 `ld -r` 拒链、`isa_compare.c` 在 x86-64 / RV32I（`__mulsi3`） / RV32IM（`mul`）的汇编对照 |
| [05-从源文件追到同一个运行对象](../../Knowledge/tutorials/D/01-从C到二进制/05-从源文件追到同一个运行对象.md) | 通过三个目标文件追踪 total | D1 综合实验 | [源码与运行记录](../../Knowledge/labs/验证记录.md) |
| [06-从分支到寄存器分配](../../Knowledge/tutorials/D/01-从C到二进制/06-从分支到寄存器分配.md) | 分支汇合与跨调用活跃值 | D1 综合实验 | [源码与运行记录](../../Knowledge/labs/验证记录.md) |
| [07-把机器地址还原到源码](../../Knowledge/tutorials/D/01-从C到二进制/07-把机器地址还原到源码.md) | 从机器地址查回源码行 | D1 综合实验 | [源码与运行记录](../../Knowledge/labs/验证记录.md) |
| `D/02-程序状态与调试器原理/01-程序运行时究竟有什么.md` | 程序状态 `(PC, R, M)`、Linux 进程虚存与模拟器物理内存映射、`ebreak` 停机、`cpu_exec(-1)` 与零 `#ifdef` 配置宏 | `ics-pa` `1.1 ~ 1.3` | 最小 TRM 状态机、`/proc/self/maps` 对照、`pmem` 映射、Kconfig 粘贴宏最小示例 |
| `D/02-程序状态与调试器原理/02-用GDB追踪一次真实错误.md` | 贯穿越界程序 `buggy_sum.c` 为何有时对有时错；GDB 断点/栈帧/内存排查流程；Fault–Error–Failure 模型与 ASan/UBSan 对照 | `ics-pa` `1.4` | `buggy_sum.c`、`fef_chain.c`、GDB 批处理追踪与 ASan/UBSan 对照 |
| `D/02-程序状态与调试器原理/03-调试器怎样控制程序.md` | GDB `ptrace` + 单字节 `int3` 覆写 vs SDB 同进程直调；指令边界与中字节断点；`-O2` 对调试的影响 | `ics-pa` `1.6`（断点思考题） | `bp_target.c` 自读实证、50 行 `mini_ctrl.c`（`ptrace`）、`opt_step.c` |
| `D/02-程序状态与调试器原理/04-调试器怎样理解表达式.md` | GDB DWARF 符号求值 `a[i]` vs SDB 表达式求值；POSIX 正则、括号三态、主运算符递归下降、单双目消歧与 5,000 例三方随机差分 | `ics-pa` `1.5`、`1.6` 前半 | **学术诚信隔离**：独立位运算小语法演示正则、括号与三方随机差分，不写 NEMU `expr.c` 作业代码 |
| `D/02-程序状态与调试器原理/05-监视点与状态变化.md` | `w *0x80000010` + `sb` 小端写入（`0xdeadbeef → 0xdeadbe00`）、停机 PC 与 `SIM_END` 保护、软件重求值代价与 GDB 硬件监视点对照 | `ics-pa` `1.6` 后半 | `wp_sim.c` 教学模拟器监视点剖面、`watch_cost.c` 开销基准与 GDB `watch` 对照 |
| `D/02-程序状态与调试器原理/06-从GDB到模拟器调试器.md` | 原生 GDB、远程 GDB（RSP）与内置 SDB 三架构对照；模拟器调试原语接口；RV32 远程抓包与调试器正确性四层验证法 | `ics-pa` `1.4 ~ 1.7` 总结 | `mini_sdb_api.c` 调试原语、`qemu-riscv32 -g` + `gdb-multiarch` RSP 远程调试 |
| [07-从错误总和追到第一条多余的访存](../../Knowledge/tutorials/D/02-程序状态与调试器原理/07-从错误总和追到第一条多余的访存.md) | 比较相同总和背后的访问次数 | D2 综合实验 | [源码与运行记录](../../Knowledge/labs/验证记录.md) |

### 2.2 基础篇与资料范围

下表保留首轮主题。修订后增加了对象身份、ELF 文件偏移、依赖重建、结构体返回，以及进程停止、栈帧还原、离线快照、影子内存和远程报文。按问题查阅[阅读路线](../../Knowledge/README.md)。

在现有 `01~04` 章之后，按「汲取原版手册与标准全文精华」定位规划新增三章（随本阶段及后续 D3/C1 持续扩充）：

| 主题章目录 | 本阶段已开篇目与后续规划 | 汲取的原版权威资料 |
| --- | --- | --- |
| `04-C语言与程序语义/` | `00-整数类型、转换规则与不确定行为全目录.md`<br>`01-C库函数解析.md`（覆盖审查见 `coverage.md`） | ISO/IEC 9899 草案 N1256 / N1570 / N3220、glibc 与 readline 手册、Linux man-pages |
| `05-编译链接与构建系统/` | `00-GCC与Binutils选项及Sanitizer全景.md`（GNU Make 与 Kconfig 接续 D3 开篇；覆盖审查见 `coverage.md`） | GCC 15.2 Manual、GNU Binutils Manual、glibc 与 Linux `binfmt_elf.c` |
| `06-指令集与计算机体系结构/` | `00-RV32编程模型与指令编码.md`<br>`01-调用约定与psABI.md`（RV32I/M 语义与执行环境接续 D3 扩充；覆盖审查见 `coverage.md`） | `docs/sources/riscv/riscv-spec.pdf`、`docs/sources/riscv/riscv-abi.pdf` |
| `07-程序调试与分析/` | `00-GDB全景.md`<br>`01-调试控制机制：ptrace、断点与监视点.md`<br>`02-DWARF调试信息、栈展开与优化代码调试.md`<br>`03-GDB远程串行协议与模拟器接入.md`<br>`04-Sanitizer插桩与运行时检测原理.md`（覆盖审查见 `coverage.md`） | `docs/sources/gdb/gdb.pdf`（GDB 18.1）、`refcard.pdf`、GCC 15.2 Instrumentation Options、`riscv-abi.pdf` Ch.10–11，以沙箱实测为准 |

暂缓登记：GNU Make 与 Kconfig 全景（2026-12-09 用户定为推迟，待 D3 起 NEMU/AM 构建体系展开时再开篇）；E4 旧配图重画不在本阶段范围。

---

## 三、学习线课题地图（对话课堂与理解检验）

学习线围绕以下 6 个递进问题开展课堂对话、亲手实验与三类检验（复述解释 / 找错验证 / 改造迁移）：

1. **课题 L1：C 源码变成机器指令的全过程与优化契约**
   - 亲手跑通预处理、交叉编译汇编、目标文件与可执行文件反汇编对比；用 GDB `starti` 和 `strace` 抓出 `main()` 之前与之后的真实执行流；解释编译器凭什么删代码、`volatile` 拦住了什么。
2. **课题 L2：C 标准语义边界——为什么「在我的机器上能跑」不算数**
   - 严格区分 Unspecified / Implementation-defined / Undefined Behavior；用标准条款回答：`cpu_exec(-1)` 传给 `uint64_t` 是不是 UB？为什么 `gen-expr` 必须强制无符号运算？
3. **课题 L3：状态机统一模型与 NEMU 框架解剖（RTFSC）**
   - 画出 `1+2+...+100` 状态机；走通 `main -> init_monitor -> engine_start -> sdb_mainloop -> cpu_exec -> execute -> exec_once` 全调用链；拆解 Kconfig 生成文件与 `MUXDEF` 粘贴宏技巧；解释物理地址 `0x80000000` 如何映射到宿主数组 `pmem`；独立找出直接敲 `q` 报错的根因并修复。
4. **课题 L4：基础设施哲学与 SDB 交互层**
   - 掌握 `readline`、`strtok`/`sscanf` 解析边界，实现并自测 `si`、`info r`、`x N EXPR`；搞清 `g_print_step` 与 `ITRACE` 的联动条件，以及客户地址越界时的宿主保护。
5. **课题 L5：小型前端实战——正则词法、算符递归求值与随机差分测试**
   - 独立推导 Token 优先级顺序、`check_parentheses` 假包围反例、结合性与主运算符定位规则、`*`/`-` 单双目上下文消歧条件；构建 `gen-expr` 并解决无符号语义对齐与除零过滤，跑通万级随机用例。
6. **课题 L6：监视点、软件断点底层机制与调试武器库**
   - 完成静态链表池 `WP` 与 `CONFIG_WATCHPOINT` 接入；深入回答讲义二周目灵魂四问（解释器断点性能瓶颈与优化、假设 2 字节 `int3` 覆写短指令破坏跳转目标的反例、非首字节断点的后果、NEMU 模拟器 vs GDB 原生调试器的机制差异）；掌握 GDB + ASan 定位段错误与内存错误。

---

## 四、工程任务清单（PA1-T1 ~ PA1-T7）

以下任务由**讲义任务线**在 `ysyx-workbench-ref/nemu/` 先行探路实现并固化自动验收脚本，随后由**学员**在正式工程 `ysyx-workbench/nemu/` 独立实现：

| 编号 | 模块与任务 | 涉及核心文件（`nemu/`） | 机器可验证过关判据 |
| --- | --- | --- | --- |
| **PA1-T1** | **优美地退出**：修复启动 NEMU 后直接输入 `q` 退出返回非零状态码的问题 | `src/monitor/sdb/sdb.c`、`src/utils/state.c` | 启动交互模式输入 `q` 回车后进程退出码为 `0`，`make run` 正常退出不报 Makefile Error |
| **PA1-T2** | **SDB 基础调试命令**：实现单步执行 `si [N]`、打印寄存器 `info r`、扫描物理内存 `x N EXPR` | `src/monitor/sdb/sdb.c`、`src/isa/riscv32/reg.c` | `si` 缺省走 1 步、`si N` 走 N 步；`info r` 完整打印 `pc` 与 32 个 RV32 GPR；`x 4 0x80000000` 读出字节序与内置 `img[]` 机器码完全一致；缺参/非法参数有清晰提示且不崩溃 |
| **PA1-T3** | **基础算术表达式求值**：POSIX 正则词法分析 `make_token` + 递归下降 `eval` + `p EXPR` 命令 | `src/monitor/sdb/expr.c`、`src/monitor/sdb/sdb.c` | 支持空白、十进制无符号整数、`+ - * /`、嵌套括号；正确拒绝不匹配括号与语法错误；`(1+2)*(3+4)` 等双括号并列用例求值正确 |
| **PA1-T4** | **随机表达式生成器与万级差分测试**：实现 `gen-expr` 并与宿主 GCC 计算结果批量比对 | `tools/gen-expr/gen-expr.c`、测试驱动入口 | 保证无符号运算语义一致、有效过滤编译期与运行期除零表达式；连续生成并测试 `>= 10000` 条随机表达式 **100% 通过（0 mismatch）** |
| **PA1-T5** | **扩展表达式与单目消歧**：支持十六进制、`!=`/`==`/`&&`、`$reg`/`$pc`、指针解引用 `*expr` 与单目负号 `-expr` | `src/monitor/sdb/expr.c`、`src/isa/riscv32/reg.c` | 完整覆盖讲义 1.6 BNF 及负数选做（如 `1 + -1`、`--1`、`*0x80000000`、`$pc == 0x80000000 && $0 == 0`）；`x N EXPR` 无缝支持复杂表达式作为地址 |
| **PA1-T6** | **监视点子系统与 Kconfig 开关**：静态池链表管理 `new_wp`/`free_wp`、`w`/`info w`/`d` 命令、`CONFIG_WATCHPOINT` 触发暂停 | `src/monitor/sdb/watchpoint.c`、`sdb.h`、`sdb.c`、`src/cpu/cpu-exec.c`、`Kconfig` | 支持设置多个监视点（如 `w $pc == 0x80000008`、`w *0x80000000`）、查看与删除、耗尽 32 个节点及归还复用；触发时打印旧/新值并停回 `(nemu)` 提示符；Kconfig 开关可正常启闭 |
| **PA1-T7** | **代码统计目标与 PA1 必答题**：`Makefile` 新增 `count` 目标；完成状态机、基础设施时间账与 RV32 RTFM 三问 | `nemu/Makefile`、学习记录 / 工程文档 | `make -C nemu count` 准确输出 `.c`/`.h` 总行数、非空行数及相对初始基线增量；四组必答题全部有据作答 |

---

## 五、工程文档沉淀规划（`Engineering/`）

1. **系统设计与研发纪实专题**：`Engineering/Designs/01-sim-infra/01-nemu-sdb-and-watchpoint/`
   - `design.md`：阐述指令集模拟器状态机架构、Kconfig 编译期配置解耦、SDB REPL 与表达式递归下降求值器（含单双目上下文消歧与随机差分 Fuzzing 验证法）、静态池监视点机制，以及与 GDB 原生调试器（`ptrace` + 软硬件断点）和后续 NPC DiffTest 基建的架构映射，配 SVG 状态/数据流图。
   - `devlog.md`：记录需求边界、方案比选（Token 存储边界、除零过滤策略、客户非法地址安全兜底）、完整实现与踩坑复盘、开启/关闭 `CONFIG_WATCHPOINT` 的模拟频率量化对比。
2. **全局架构台账同步**：任务线初稿（`fc97f94`）与正式工程定稿（`e502583`）均已同步写入 [Architecture.md](../Architecture.md) 的里程碑量化演进总账与 [项目 README](../../../../README.md)。
