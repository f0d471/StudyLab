# fundamentals：基础与完备知识库

`fundamentals` 与主线 `tutorials` 共同构成独立自足的计算机系统知识体系：即使脱离一生一芯课程，这里沉淀的原理、标准规范与工具机制依然可以直接支撑后续 CPU、GPU、SoC 等自主研发工作。

目录按**独立计算机学科域**划分一级目录，将通用原理与成熟工具实现纳入同一学科下统一组织（例如把通用仿真原理与 Verilator 合并至 `01-数字电路仿真/`）。每个一级学科目录下维护一份 `coverage.md` 原始资料覆盖审查账本，对照 `docs/sources/` 中已归档的原版手册与标准，逐章登记五种覆盖状态（`已消化入正文` / `归属其他学科` / `已立索引待深入` / `暂不纳入范围` / `受环境限制未实测`），确保知识体系的完备度可审计、可追踪。

**目录与编号规则**：

1. 每一学科目录内部从 `00` 开始顺序编号（`00-<篇名>.md`、`01-<篇名>.md`……），一篇只讲一个聚焦主题；实验目录 `labs/fundamentals/<NN-学科>/<MM-篇名>/` 一一镜像对应。
2. 跨学科文字引用写清学科目录与篇号（如 `fundamentals/01-数字电路仿真/02`）。
3. 同一事实只留一个主位置并双向互链，不跨篇重复；罗列型规则尽量表格化。
4. 写作体例、覆盖审查与审稿流程见 [Knowledge README](../README.md) 与 [生产指南](../生产指南.md)。

## 学科总览与篇目

### 01-数字电路仿真

原始资料覆盖审查：[coverage.md](01-数字电路仿真/coverage.md)（对照 `verilator-guide.pdf`、`sv-1800-2017.pdf` 与 Verilator 5.052 man 页）

| 篇 | 主题 | 实验 | 被谁引用 | 状态 |
| --- | --- | --- | --- | --- |
| [00-两种范式与工具谱系](01-数字电路仿真/00-两种范式与工具谱系.md) | 调度语义与实现方式两个维度、四态两态、竞争条件、工具谱系 | [labs](../labs/fundamentals/01-数字电路仿真/00-两种范式与工具谱系/) | 教程 E/04 第 01 章；`01-数字电路仿真/04, 05`；`03-数字系统验证/00` | 定稿 2026-11-16（check 11 PASS / mutate 7 OK） |
| [01-波形格式与GTKWave](01-数字电路仿真/01-波形格式与GTKWave.md) | VCD 文本结构、时间戳计数、FST 的二进制性质、GTKWave 用法 | [labs](../labs/fundamentals/01-数字电路仿真/01-波形格式与GTKWave/) | 教程 E/04 第 03 章 | 定稿 2026-11-16（check 6 PASS / mutate 5 OK） |
| [02-Verilator模型与eval](01-数字电路仿真/02-Verilator模型与eval.md) | Verilator 生成的模型：三层对象、端口位宽类型、层次命名、eval 逐区轨迹、静态排序、收敛上限、输入与时钟同拍、延迟与 `--timing` | [labs](../labs/fundamentals/01-数字电路仿真/02-Verilator模型与eval/) | 教程 E/04 第 01、02、06 章；`01-数字电路仿真/00, 04..08`；`03-数字系统验证/00` | 定稿 2026-11-13（2026-12-13 迁入并去旧标签） |
| [03-Verilator命令行选项速查](01-数字电路仿真/03-Verilator命令行选项速查.md) | 选项分组总表（5.052 man 页核对）与五条行为探针 | [labs](../labs/fundamentals/01-数字电路仿真/03-Verilator命令行选项速查/) | E/04 各章与 `01-数字电路仿真/07` 的案头手册 | 定稿 2026-11-16（check 17 PASS / mutate 6 OK） |
| [04-Verilator编译管线、内部优化与语言边界](01-数字电路仿真/04-Verilator编译管线、内部优化与语言边界.md) | 125 阶段编译管线与 DFG 死代码消除/常量折叠、二值随机初值（`--x-initial unique`）vs 四值 `x`、语言支持边界、`--hierarchical` 与 `.vlt` 行级豁免 | [labs](../labs/fundamentals/01-数字电路仿真/04-Verilator编译管线、内部优化与语言边界/) | 教程 E/04 第 01、02 章；`01-数字电路仿真/05..08` | 定稿 2026-12-13（check 15 PASS / mutate 7 OK） |
| [05-SystemVerilog调度语义、时间与延迟模型](01-数字电路仿真/05-SystemVerilog调度语义、时间与延迟模型.md) | IEEE 1800 分层事件队列（Preponed/Active/Inactive/NBA/Observed/Reactive/Postponed）、阻塞赋值竞争与 NBA 无竞争互换、`` `timescale `` 舍入与 `$time`/`$realtime`、`--timing` C++20 协程 | [labs](../labs/fundamentals/01-数字电路仿真/05-SystemVerilog调度语义、时间与延迟模型/) | 教程 E/04 第 02、04 章；`01-数字电路仿真/04` | 定稿 2026-12-13（check 14 PASS / mutate 7 OK） |
| [06-DPI-C与VPI外部编程接口](01-数字电路仿真/06-DPI-C与VPI外部编程接口.md) | DPI-C 编译期静态绑定（`import`/`export`、`V<top>__Dpi.h`、`svSetScope`、类型映射）与 VPI 运行期动态反射（`--vpi`、`public_flat_rd` 可见性边界） | [labs](../labs/fundamentals/01-数字电路仿真/06-DPI-C与VPI外部编程接口/) | 教程 E/04 第 06 章；后续 NPC 内存与 DiffTest 接入 | 定稿 2026-12-13（check 8 PASS / mutate 7 OK） |
| [07-Verilator诊断、警告体系与静态检查纪律](01-数字电路仿真/07-Verilator诊断、警告体系与静态检查纪律.md) | P0–P3 硬件语义风险分级、8 类高频警告最小反例实测、`-Wno-fatal` 危害 vs 行级 `.vlt` 精准豁免与 RTL `--no-timing` 静态门禁 | [labs](../labs/fundamentals/01-数字电路仿真/07-Verilator诊断、警告体系与静态检查纪律/) | 教程 E/04 第 04 章；RTL 仓 CI 门禁基线 | 定稿 2026-12-13（check 13 PASS / mutate 7 OK） |
| [08-多线程仿真、性能剖析与覆盖率收集](01-数字电路仿真/08-多线程仿真、性能剖析与覆盖率收集.md) | 五类覆盖率与 `verilator_coverage` 多轮合并（`75.0% -> 100.0%`）、`--savable` 快照回档及与 `--coverage` 互斥、`--threads 2` MTask 分区与 `verilator_gantt` 同步开销剖析 | [labs](../labs/fundamentals/01-数字电路仿真/08-多线程仿真、性能剖析与覆盖率收集/) | 教程 E/04 第 05 章；大规模 SoC 性能调优与回归 | 定稿 2026-12-13（check 16 PASS / mutate 7 OK） |

### 02-硬件描述语言与RTL设计

原始资料覆盖审查：[coverage.md](02-硬件描述语言与RTL设计/coverage.md)（对照 `sv-1800-2017.pdf` 可综合 RTL 与层次化设计条款）

| 篇 | 主题 | 实验 | 被谁引用 | 状态 |
| --- | --- | --- | --- | --- |
| [00-Reg与MuxKey模板逐行拆](02-硬件描述语言与RTL设计/00-Reg与MuxKey模板逐行拆.md) | 模板内部逐行与两条使用注意的实测后果 | [labs](../labs/fundamentals/02-硬件描述语言与RTL设计/00-Reg与MuxKey模板逐行拆/) | 教程 E/04 第 04 章读前须知与第 1、2 节 | 定稿 2026-11-16（check 12 PASS / mutate 9 OK） |

### 03-数字系统验证

原始资料覆盖审查：[coverage.md](03-数字系统验证/coverage.md)（对照 `bergeron-testbenches-1st.pdf` / `2nd.pdf` 与 `sv-1800-2017.pdf` 验证条款）

| 篇 | 主题 | 实验 | 被谁引用 | 状态 |
| --- | --- | --- | --- | --- |
| [00-验证方法学总览](03-数字系统验证/00-验证方法学总览.md) | 验证学科地图（功能与代码覆盖、断言、形式验证、UVM、参考模型与差分测试、SystemC），地图型判据按引用核对制 | [labs](../labs/fundamentals/03-数字系统验证/00-验证方法学总览/) | E4 课题地图；各章验证术语定位 | 定稿 2026-11-16（check 21 PASS / mutate 6 OK） |

### 04-C语言与程序语义

原始资料覆盖审查：[coverage.md](04-C语言与程序语义/coverage.md)（对照 `n1256.pdf` C99、`n1570.pdf` C11、`n3220.pdf` C23 与 Linux man-pages）

| 篇 | 主题 | 实验 | 被谁引用 | 状态 |
| --- | --- | --- | --- | --- |
| [00-整数类型、转换规则与不确定行为全目录](04-C语言与程序语义/00-整数类型、转换规则与不确定行为全目录.md) | `<limits.h>` 宽度契约与三版符号表示、编译期警告分级、整数提升、通常算术转换五步与 121 行实测矩阵、转换取值、6.5 逐运算符 UB 目录、附录 J.2 三版地形（191/203/221 条）、五级检测器矩阵 | [labs](../labs/fundamentals/04-C语言与程序语义/00-整数类型、转换规则与不确定行为全目录/) | `04-C语言与程序语义/01`；`05-编译链接与构建系统/00`；教程 D/01 第 03 章 | 定稿 2026-12-10（check 108 PASS / mutate 11 OK） |
| [01-C库函数解析](04-C语言与程序语义/01-C库函数解析.md) | `strtok` 原串改写与静态状态、`strtol` 三步检查与 `ERANGE`、`sscanf` 三态与 `%n`、`printf` 与 `-Wformat`、`readline` 三态与 `free` 契约、`getopt_long` 五组实测 | [labs](../labs/fundamentals/04-C语言与程序语义/01-C库函数解析/) | `05-编译链接与构建系统/00`；教程 D/02 调试器命令解析 | 定稿 2026-12-10（check 58 PASS / mutate 10 OK） |

### 05-编译链接与构建系统

原始资料覆盖审查：[coverage.md](05-编译链接与构建系统/coverage.md)（对照 `gcc-manual-15.2/`、`binutils-manual/`、`glibc-2.43/`、`linux-6.6/fs/binfmt_elf.c` 及后续 Make/Kconfig 资料）

| 篇 | 主题 | 实验 | 被谁引用 | 状态 |
| --- | --- | --- | --- | --- |
| [00-GCC与Binutils选项及Sanitizer全景](05-编译链接与构建系统/00-GCC与Binutils选项及Sanitizer全景.md) | 编译四阶段的进程链（`cc1`/`as`/`collect2`）与停点选项表、警告分级阶梯（`-Q --help=warnings`）与覆盖差实测、`-g` 档位、`-fsanitize` 选项族与运行时库、`nm`/`objdump -t`/`readelf -s` 符号三视图与 `strip` 三重效应 | [labs](../labs/fundamentals/05-编译链接与构建系统/00-GCC与Binutils选项及Sanitizer全景/) | `04-C语言与程序语义/00`；教程 D/01、D/02 | 定稿 2026-12-10（check 50 PASS / mutate 9 OK） |

### 06-指令集与计算机体系结构

原始资料覆盖审查：[coverage.md](06-指令集与计算机体系结构/coverage.md)（对照 `riscv-spec.pdf` 与 `riscv-abi.pdf`）

| 篇 | 主题 | 实验 | 被谁引用 | 状态 |
| --- | --- | --- | --- | --- |
| [00-RV32编程模型与指令编码](06-指令集与计算机体系结构/00-RV32编程模型与指令编码.md) | 32 通用寄存器与硬连线零、ABI 名表、六种指令格式的字段切分（按真实位宽）、B/J 立即数重拼、手织机器码对照、`rd` 错位翻车实录与 `qemu in_asm` 自查、访存与指令双小端、伪指令展开 | [labs](../labs/fundamentals/06-指令集与计算机体系结构/00-RV32编程模型与指令编码/) | `04-C语言与程序语义/01`；`06-指令集与计算机体系结构/01`；教程 D/02；D3 前置 | 定稿 2026-12-10（check 34 PASS / mutate 11 OK） |
| [01-调用约定与psABI](06-指令集与计算机体系结构/01-调用约定与psABI.md) | 寄存器保存责任三列（t/a 系 caller-saved、s 系 callee-saved、gp/tp 不可分配）、坏 callee 损坏与保全对照实测、八参数传递与 2×XLEN 寄存器对、`sp` 16 字节对齐断言、返回值走 `a0` | [labs](../labs/fundamentals/06-指令集与计算机体系结构/01-调用约定与psABI/) | `06-指令集与计算机体系结构/00`；D3 与 PA2.1 前置 | 定稿 2026-12-10（check 15 PASS / mutate 7 OK） |

### 07-程序调试与分析

原始资料覆盖审查：[coverage.md](07-程序调试与分析/coverage.md)（对照 `gdb.pdf`、`refcard.pdf` 与 GCC Instrumentation/Sanitizer 文档）

| 篇 | 主题 | 实验 | 被谁引用 | 状态 |
| --- | --- | --- | --- | --- |
| [00-GDB全景](07-程序调试与分析/00-GDB全景.md) | 断点/单步/监视点/栈帧/表达式/内存检查六命令族实测、`starti` 与动态链接器、`qemu gdbstub` 加 `gdb-multiarch` 的 RV32 远程调试、与 SDB 命令一一对照 | [labs](../labs/fundamentals/07-程序调试与分析/00-GDB全景/) | `04-C语言与程序语义/00, 01`；`05-编译链接与构建系统/00`；`06-指令集与计算机体系结构/00, 01`；教程 D/02 | 定稿 2026-12-10（check 31 PASS / mutate 6 OK） |
| [01-调试控制机制：ptrace、断点与监视点](07-程序调试与分析/01-调试控制机制：ptrace、断点与监视点.md) | Linux `ptrace` 控制循环、`0xCC`/`ebreak`/`c.ebreak` 软件断点生命周期、硬件单步（`RFLAGS.TF`）与软件单步、x86 `DR0–DR7` 硬件监视点与 RISC-V Trigger、`PTRACE_SETREGS` 改写执行 | [labs](../labs/fundamentals/07-程序调试与分析/01-调试控制机制：ptrace、断点与监视点/) | `07-程序调试与分析/00, 03`；教程 D/02 第 03、05 章 | 定稿 2026-12-13（check 29 PASS / mutate 7 OK） |
| [02-DWARF调试信息、栈展开与优化代码调试](07-程序调试与分析/02-DWARF调试信息、栈展开与优化代码调试.md) | `.debug_line`/`.debug_info`/`.debug_macro`、分离 `.debug` 与 `.gnu_debuglink`、无帧指针 `.eh_frame` CFI 栈展开、RV32 DWARF 寄存器编号、`-O2` 内联与 `<optimized out>` | [labs](../labs/fundamentals/07-程序调试与分析/02-DWARF调试信息、栈展开与优化代码调试/) | `07-程序调试与分析/00`；教程 D/02 第 03、04 章 | 定稿 2026-12-13（check 32 PASS / mutate 7 OK） |
| [03-GDB远程串行协议与模拟器接入](07-程序调试与分析/03-GDB远程串行协议与模拟器接入.md) | RSP `$payload#xx` 帧格式/校验/转义、`qSupported` 与 `target.xml`、`qemu-riscv32 -g` 抓包（RV32 软件单步 `$Z0` + `$vCont;c`）、自研模拟器 gdbstub 与 RISC-V Debug Module 接入链路 | [labs](../labs/fundamentals/07-程序调试与分析/03-GDB远程串行协议与模拟器接入/) | `07-程序调试与分析/00, 01`；教程 D/02 第 06 章 | 定稿 2026-12-13（check 23 PASS / mutate 7 OK） |
| [04-Sanitizer插桩与运行时检测原理](07-程序调试与分析/04-Sanitizer插桩与运行时检测原理.md) | ASan 8:1 影子内存与 7 种实测毒化码、红区与 Quarantine UAF、LSan 退出根集合扫描、UBSan `-fno-sanitize-recover=all`、结构体内越界与退化指针两类实测盲区 | [labs](../labs/fundamentals/07-程序调试与分析/04-Sanitizer插桩与运行时检测原理/) | `05-编译链接与构建系统/00`；教程 D/02 第 02 章 | 定稿 2026-12-13（check 28 PASS / mutate 7 OK） |

地图型篇目（`03-数字系统验证/00`）的判据是引用核对（标准书签摘录、man 页、登记的外部链接），其余篇目的判据是沙箱实验，两者都出自[生产指南](../生产指南.md)。
