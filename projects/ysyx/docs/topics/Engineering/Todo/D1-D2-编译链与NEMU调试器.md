# D1-D2 从 C 到二进制程序 & NEMU 简易调试器（PA1）—— 阶段立项单

| 项 | 值 |
| --- | --- |
| 状态 | **PA1 工程实现与专题文档均已定稿收口；`Knowledge` 资产线 D1、D2 主线各三篇教程均已全部定稿，fundamentals 新标准前三篇（05/00 整数与 UB 全目录、05/01 选项与 Sanitizer 全景、05/02 C 库函数解析）定稿**（参考工程 `fc97f94` 与正式工程 `e502583` 均已验收并升格为正式工程定稿；`tutorials/D/01-从C到二进制/01-预处理编译与优化边界.md` 于 `2026-12-08` 完成重写、三张结构配图渲染验收与二轮独立审稿修复，`69 PASS / 8 OK`；第二篇 `02-汇编链接与程序真起点.md` 于 `2026-12-09` 定稿，`226 PASS / 17 OK`；第三篇 `03-C标准四类不确定行为与ABI.md` 于 `2026-12-09` 定稿，`160 PASS / 17 OK`；D2 主线 `01-状态机视角与模拟器骨架.md` 于 `2026-12-10` 定稿（两轮独立审稿），`52 PASS / 14 OK`；`02-词法正则与递归下降求值原理.md` 于 `2026-12-10` 定稿（独立审稿加两轮复核签收），`43 PASS / 12 OK`；`03-调试器机制：监视点、断点与Sanitizer.md` 于 `2026-12-10` 定稿（独立审稿加三轮复核签收），`50 PASS / 11 OK`；fundamentals 新标准首篇 `05-C语言与编译工具链/00-整数类型、转换规则与不确定行为全目录.md` 于 `2026-12-10` 定稿（独立审稿加定向复核签收），`108 PASS / 11 OK`；第二篇 `05-C语言与编译工具链/01-GCC与Binutils选项及Sanitizer全景.md` 于 `2026-12-10` 定稿（独立审稿加定向复核签收），`50 PASS / 9 OK`；第三篇 `05-C语言与编译工具链/02-C库函数解析.md` 于 `2026-12-10` 定稿（独立审稿加定向复核签收），`58 PASS / 10 OK`；`06-RISC-V规范/00-RV32编程模型与指令编码.md` 于 `2026-12-10` 定稿（独立审稿签收），`34 PASS / 11 OK`；`06-RISC-V规范/01-调用约定与psABI.md` 于 `2026-12-10` 定稿（独立审稿签收），`15 PASS / 7 OK`；`07-调试工具/00-GDB全景.md` 于 `2026-12-10` 定稿（独立审稿签收），`31 PASS / 6 OK`。**D1-D2 阶段的知识资产线至此全部定稿收口**：主线教程 6 篇、fundamentals 新标准 7 篇，共 13 篇，实验判据与归档日志全部双绿入库） |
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
| `D/01-从C到二进制/03-C标准四类不确定行为与ABI.md` | 为什么两台合规编译器对同一段 C 代码给出不同结果甚至删掉分支；未指定、实现定义、区域特定与未定义行为（UB）如何严格区分；ABI 管了哪些契约 | 2607 `D1` 后段（手册行为与 ABI） | 参数求值顺序（未指定）、`<limits.h>` 宽度（实现定义）、有符号溢出被编译器优化消除（UB）对照实验 |
| `D/02-简易调试器/01-状态机视角与模拟器骨架.md` | 为什么说计算机和程序都是状态机 $(PC, R, M)$；Kconfig 如何用粘贴宏实现零 `#ifdef` 条件编译；客户机内存映射与宿主/客户两套停机机制差在哪 | `ics-pa` `1.1 ~ 1.3` | 最小三元组状态机推演、C 预处理器二阶宏展开（`MUXDEF` 同构最小示例）独立实验 |
| `D/02-简易调试器/02-词法正则与递归下降求值原理.md` | 一串字符怎样经 POSIX 正则切分成 Token；括号合法性有哪些边界陷阱；递归下降如何按优先级与结合性找主运算符；单目与双目同符号怎样消歧；怎样用随机生成做差分自检 | `ics-pa` `1.5`、`1.6` 前半 | **学术诚信隔离**：在 `labs/` 用独立小语法（如位运算布尔计算器或逆波兰对照器）演示 `regcomp`、括号判别与随机 Oracle 测试，不写 NEMU `expr.c` 作业算符集 |
| `D/02-简易调试器/03-调试器机制：监视点、断点与Sanitizer.md` | 静态对象池双链表怎样管理资源；解释器监视点与原生调试器（GDB `ptrace` + `int3`/`ebreak` 覆写 + 硬件触发器）本质区别在哪；为什么 `int3` 必须是 1 字节；ASan/UBSan 怎样在编译期插桩抓越界 | `ics-pa` `1.4`、`1.6` 后半、`1.7` | GDB 观测 `int3` 断点覆写与非首字节断点行为实验、ASan/UBSan 捕获越界与内存泄漏实验 |

### 2.2 基础与全景知识库（`fundamentals/` 新增主题章）

在现有 `01~04` 章之后，按「汲取原版手册与标准全文精华」定位规划新增三章（随本阶段及后续 D3/C1 持续扩充）：

| 主题章目录 | 本阶段拟开篇目 | 汲取的原版权威资料 |
| --- | --- | --- |
| `05-C语言与编译工具链/` | `00-整数类型、转换规则与不确定行为全目录.md`（消化 C99/C11/C23 §5.1.2.3、§6.2.5、§6.3、§6.5 与附录 J：整数提升、通常算术转换、无符号模运算与有符号溢出 UB、序列点与 sequenced-before、四类行为分类全表）<br>`01-GCC与Binutils选项及Sanitizer全景.md`（编译四阶段选项、警告分级、`-g`/`-fsanitize=address,undefined`、`objdump`/`nm`/`readelf` 核心用法表）<br>`02-C库函数解析.md`（2026-12-09 增补：`strtok`、`strtol`、`sscanf`、`printf` 格式串、GNU `readline`、`getopt_long` 的契约、出错约定与边界，支撑 SDB 命令解析与 NEMU 启动参数） | ISO/IEC 9899 草案 N1256 / N1570 / N3220、GCC Manual、GNU Binutils Manual、glibc 与 readline 手册、Linux man-pages |
| `06-RISC-V规范/` | `00-RV32编程模型与指令编码.md`（消化 RISC-V Unprivileged Spec：32 个通用寄存器 + PC 编程模型、R/I/S/B/U/J 六种编码格式与立即数拼接规则、RV32I 与 M 扩展全指令表，支撑 PA1.7 必答题并为 D3 铺路）<br>`01-调用约定与psABI.md`（寄存器角色 caller/callee-saved、栈对齐与传参返回值契约、ILP32 数据模型、ELF 重定位类型） | `docs/sources/riscv/riscv-spec.pdf`（RISC-V 非特权与特权规范）、`docs/sources/riscv/riscv-abi.pdf`（RISC-V ELF psABI v1.0） |
| `07-调试工具/` | `00-GDB全景.md`（2026-12-09 增补：断点、监视点、单步、栈帧、表达式、`x` 内存检查、`starti`、TUI、远程调试与 `gdb-multiarch` 的完整命令体系，与 SDB 命令一一对照） | `docs/sources/gdb/gdb.pdf`（Debugging with GDB, GDB 18.1）与 `refcard.pdf`，以沙箱 GDB 17.1 实测为准 |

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
