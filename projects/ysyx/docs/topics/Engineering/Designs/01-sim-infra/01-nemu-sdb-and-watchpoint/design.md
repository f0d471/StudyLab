# NEMU 简易调试器（SDB）、算符求值引擎与静态池监视点设计

| 属性 | 内容 |
| --- | --- |
| 状态 | **参考工程初稿**（基于 `ysyx-workbench-ref/nemu` 实测；待正式工程 `ysyx-workbench` PA1 验收后升格定稿。**学习线在学员完成正式工程 PA1 前严禁读取或剧透本文实现代码**） |
| 所属子系统 | `01-sim-infra`（模拟器、调试器、Trace 与 DiffTest 协同基建） |
| 目标架构 | `riscv32`（`CONFIG_MBASE = 0x80000000`，`CONFIG_MSIZE = 0x8000000`） |
| 姊妹研发纪实 | [devlog.md](devlog.md) |

---

## 1. 问题与动机

在构建包含处理器核、运行时环境与操作系统的计算机系统时，系统软件与硬件模拟器的联合排障面临显著的**语义鸿沟（Semantic Gap）**：若仅依赖宿主机原生调试器（如 GDB）调试模拟器进程，开发者观测到的是宿主 C 变量与解释器内部分发栈帧，而非客户程序（Guest Program）的架构状态 $S = (PC, R, M)$。每定位一次客户态寄存器篡改或栈帧踩踏，往往需要在宿主循环中手动打条件断点并换算客户物理地址偏移。

本专题在 NEMU 监控器（Monitor）层构建一套面向客户态架构语义的内建调试基础设施——**简易调试器（Simple Debugger, SDB）**：
1. **交互式客户态检视与步进控制**：支持指令级单步步进（`si`）、全寄存器快照（`info r`）与任意表达式寻址的物理内存扫描（`x N EXPR`）。
2. **完备调试表达式引擎**：支持十进制/十六进制常量、客户寄存器引用（`$pc`、`$0`、`$ra`..`$t6`）、算术与逻辑比较运算、单目负号与客户物理内存解引用（`*expr`），支撑复杂状态断言的即时计算。
3. **零动态分配数据/条件监视点（Watchpoint）**：在指令执行闭环尾部监测任意表达式的值跳变并自动挂起执行流，捕获诸如「某全局内存字何时被哪条存储指令覆写」的非局部缺陷。

---

## 2. 规范与工业界对标

### 2.1 标准契约依据
- **C 语言标准无符号模算术与短路契约（ISO/IEC 9899:2011 §6.2.5 / §6.5.13）**：调试表达式统一采用 `word_t`（RV32 下为 `uint32_t`）按模 $2^{32}$ 运算，彻底规避 C 有符号整数溢出未定义行为（UB）；逻辑与 `&&` 严格遵循左操作数为 `0` 时不求值右操作数的短路契约，确保形如 `$t0 != 0 && *$t0 == 0xdeadbeef` 的空指针守卫监视点安全工作。
- **RISC-V 非特权架构状态（RISC-V Unprivileged Spec, RV32I §2.1）**：架构可见用户态状态由 32 个 32 位通用整数寄存器 `x0`–`x31`（其中 `x0` 恒为 `0`，ABI 别名 `$0`/`zero`、`ra`、`sp` 等）及独立程序计数器 `pc` 构成。

### 2.2 工业界与主流开源实现对比

| 维度 | GDB / Linux `ptrace` 原生调试 | Spike (`riscv-isa-sim` `-d`) | QEMU (`gdbstub` + TCG) | NEMU SDB（本设计） |
| --- | --- | --- | --- | --- |
| **执行载体** | 真实宿主 CPU 原生执行被调进程 | C++ 解释器（快路径分块 + 慢路径逐条） | 动态二进制翻译（TCG TB 块） | C 语言逐指令解释循环 `cpu_exec` |
| **单步机制** | x86 `EFLAGS.TF` 陷阱标志或下一指令覆写断点 | 慢路径 `step(1)` 执行一条后返回交互提示符 | 单指令 TB 编译或 `gdbstub` 单步包 | 直接调用 `cpu_exec(N)` 控制循环上限 |
| **软件断点** | 将目标指令首字节覆写为 `0xcc` (`int3`) / `ebreak` | 交互循环比对 `pc` 或触发器模块 | 使对应 TB 失效并在翻译期插入 `helper_debug` | 通过监视点表达式 `w $pc == ADDR` 统一承载 |
| **数据监视点** | 复用硬件调试寄存器（x86 `DR0-DR3` / RV `tdata1-3`），超出硬件槽位退化为页保护或软单步 | 模拟 RISC-V Debug Spec `Trigger Module` (`mcontrol`) | 软 MMU TLB 标记脏页拦截访存，仅命中的访存调回调 | 指令提交尾部 `trace_and_difftest` 遍历活跃监视点链表重算表达式 |
| **设计取舍** | 零常态开销，但受限于硬件寄存器数量（通常 4 个） | 贴合硬件规范，仅监控地址/指令匹配 | 大程序性能极高，但实现复杂度高 | 实现极简且支持**任意复合代数/内存表达式**跳变触发；常态开销通过 `CONFIG_WATCHPOINT` 编译期宏一键剥离 |

---

## 3. 工作原理与软硬对偶模型

### 3.1 状态机统一视角与模拟器生命周期

客户程序在 NEMU 中的运行严格等价于离散状态机 $S = (PC, R, M)$ 在指令语义函数 $f_{\text{ISA}}$ 驱动下的步进序列；而 NEMU 自身作为宿主进程，还维护一层**监控生命周期状态机** `nemu_state.state`：

- `NEMU_STOP`：初始挂起态或单步/监视点命中后的交互等待态。
- `NEMU_RUNNING`：进入 `cpu_exec(n)` 执行循环后的活跃态；每拍若状态被外部事件改为非 `NEMU_RUNNING`，循环立即终止。
- `NEMU_END`：客户指令执行 `ebreak`（`NEMUTRAP`）正常结束，`halt_ret` 记录 `a0` 退出码。
- `NEMU_ABORT`：遇到非法指令、物理地址越界或 DiffTest 失配时的异常终止态。
- `NEMU_QUIT`：用户在 SDB 提示符键入 `q` 主动退出监控器。进程退出判定函数 `is_exit_status_bad()` 仅对 `(NEMU_END && halt_ret == 0) || NEMU_QUIT` 返回 `0`。

![NEMU Monitor / SDB 架构与状态闭环](fig/01-sdb-architecture.svg)

### 3.2 软件模拟器与后续硬件微架构（NPC）的对偶关系

| 抽象概念 | NEMU 软件状态机实现（D2 / PA1） | NPC 硬件 RTL 仿真环境对偶形态（D8+） |
| --- | --- | --- |
| **架构寄存器读取** | 直接读取宿主全局结构体 `cpu.gpr[i]` 与 `cpu.pc` | 通过 DPI-C 导出接口或 Verilator `rootp` 层次信号采样寄存器堆与提交级 PC |
| **物理存储检视 (`x` / `*addr`)** | `guest_to_host(paddr)` 线性映射至 `pmem[]` 数组（前置 `in_pmem` 边界校验） | C++ 仿真环境侧共享物理内存镜像 `pmem[]`（绕过总线周期直接零副作用窥探） |
| **单步与断点挂起** | `execute(n)` 循环计数归零或 `wp_difftest_check` 置 `NEMU_STOP` | Verilator C++ 主循环控制 `single_cycle()` 拍数或指令退休有效信号（`commit_valid`）计数暂停 |
| **性能与观测解耦** | Kconfig `CONFIG_WATCHPOINT` 宏在编译期剔除每拍求值分支 | 波形追踪（`--trace-fst`）与 ITrace/DiffTest 开关按回归模式分级启闭 |

### 3.3 表达式求值：上下文消歧与优先级结合性推导

表达式引擎采用「POSIX 扩展正则词法切分 -> 单双目上下文预处理消歧 -> 递归下降分治求值」三段式流水线：

![表达式求值流水线与批量随机差分验证](fig/02-expr-eval-pipeline.svg)

1. **词法顺序不变量**：十六进制规则 `0[xX][0-9a-fA-F]+[uU]?` 必须排在十进制 `[0-9]+[uU]?` 之前，否则输入 `0x10` 的前缀 `0` 会被十进制规则提前吞噬，剩余 `x10` 报词法失配。
2. **单目与双目同形算符消歧**：`*`（乘法 vs 解引用 `TK_DEREF`）与 `-`（减法 vs 取负 `TK_NEG`）在正则词法层字面完全相同。扫描 Token 序列时，某处的 `*` 或 `-` 为**双目算符当且仅当**它不在首位且前驱 Token 属于「值终结符集合」$\{\text{DEC}, \text{HEX}, \text{REG}, \text{')'}\}$；其余情形（位于表达式开头、紧跟 `(` 或紧跟另一算符之后，如 `1 + -1`、`--1`、`2 * *0x80000000`）一律归类为单目算符。
3. **括号包裹判定的假阳性排除**：对区间 $[p, q]$，不能仅凭 `tokens[p] == '(' && tokens[q] == ')'` 剥离外层括号（反例：`(1 + 2) * (3 + 4)` 首尾虽为括号，但剥离后变为非法的 `1 + 2) * (3 + 4`）。正确充要条件是：全区间括号深度平衡（末尾 `depth == 0` 且途中从不 `< 0`），且在 $i \in [p, q-1]$ 内**没有任何位置提前回到 `depth == 0`**。
4. **主算符（Dominant Operator）的结合性不变量**：主算符是语法树根节点（即**最后一步执行**的运算）：
   - 括号内部的算符（`depth > 0`）绝不能成为主算符；
   - 优先级越低的算符越晚执行，优先入选主算符（`&&` [1] < `==, !=` [2] < `+, -` [3] < `*, /` [4] < `NEG, DEREF` [5]）；
   - **同级决胜规则**：双目算符（优先级 1~4）均为**左结合**（如 $100 - 20 - 5 = (100 - 20) - 5$），最后执行的是**最右侧**同级算符，扫描遇到 `prec == best_prec` 时必须覆盖更新 `op = i`；而单目算符（优先级 5，如 `--1 = -(-1)`、`- *addr`）为**右结合**，最后执行的是最外层即**最左侧**算符（必位于 $i = p$），遇到后续同级单目算符时保持首位置不变。

---

## 4. 数据结构与接口契约

### 4.1 静态对象池双链表（`WP`）

为避免在高频调试交互中引入动态堆分配碎片或泄漏，监视点采用编译期定长数组 `wp_pool[32]` 配合两条单向链表管理：

```text
free_ ──► [WP #3] ──► [WP #0] ──► ... ──► NULL   (O(1) 头插回收 / 头取分配)
head  ──► [WP #1: *0x80000010] ──► [WP #2: $pc == 0x8000000c] ──► NULL (按创建序保序遍历)
```

- **结构不变量**：任意时刻 `head` 链与 `free_` 链的节点集合构成 `wp_pool[0..31]` 的严格不交划分（节点总数恒为 32）；每个节点的槽位编号 `NO` 在 `init_wp_pool()` 初始化后终生固定不变。
- **物理访存安全契约**：客户机运行态越界访存应调用 `out_of_bound()` 终止模拟；但用户在 SDB 交互式输入 `x N EXPR` 或 `p *EXPR` 敲错地址时**绝不能让调试器自身崩溃**。为此统一抽取防回绕区间谓词 `in_pmem_range(addr, len)`（以 64 位无符号加法拦截 `0xfffffffe + 4` 整数回绕与 `0x87fffffd` 跨上界部分越界），在 SDB 入口与 `TK_DEREF` 求值前强制把关。
- **短路求值与语法校验正交契约**：`TK_AND` 在左操作数为 `0` 时进入 `dry_run = true` 模式遍历右子树——既严格跳过右子树的内存解引用与除法运算（保留短路语义），又照常检验右子树的括号配对、算符完整性与寄存器名合法性，杜绝 `0 && (1 + )` 这类畸形表达式借短路蒙混过关。

---

## 5. 关键实现映射

| 源码路径（相对 `nemu/`） | 职责说明 |
| --- | --- |
| `src/monitor/sdb/sdb.h` | 声明 `expr()`、防回绕区间检查 `in_pmem_range()`、监视点结构体 `WP` 及池管理接口 |
| `src/monitor/sdb/sdb.c` | 实现 `cmd_q` 状态修正及 `si`、`info r/w`、`x`、`p`、`w`、`d` 命令解析（`strtok_r` 可重入切分 + `ERANGE` 溢出防护） |
| `src/monitor/sdb/expr.c` | 实现 POSIX 正则词法切分、单双目消歧、括号校验、结合性主算符查找与带 `dry_run` 语法校验的短路求值 |
| `src/monitor/sdb/watchpoint.c` | 实现 32 槽静态池 `new_wp` / `free_wp` / `delete_wp` / `wp_display` / `wp_difftest_check` |
| `src/isa/riscv32/reg.c` | 实现 `isa_reg_display()` 与兼容 `$0`/`0`/`zero`/`$pc`/`ra..t6` 的 `isa_reg_str2val()` |
| `src/cpu/cpu-exec.c` & `Kconfig` | 新增 `CONFIG_WATCHPOINT` 开关并在 `trace_and_difftest()` 尾部挂载监视点触发暂停逻辑 |
| `tools/gen-expr/gen-expr.c` | 随机无符号表达式生成器（200 例批编译 + UBSan 除零陷阱 + `sigsetjmp` 隔离高速 Oracle） |
| `tests/pa1/{check-pa1.sh, mutate-pa1.sh}` | PA1 全阶段自动化正向验收脚本（29 项判据）与 6 项负向变异/配置自检脚本 |

核心主算符定位与短路求值实现摘录（`src/monitor/sdb/expr.c`）：

```c
static int find_dominant_op(int p, int q) {
  int depth = 0, op = -1, best_prec = 100;
  for (int i = p; i <= q; i++) {
    int t = tokens[i].type;
    if (t == '(') { depth++; continue; }
    if (t == ')') { depth--; continue; }
    if (depth > 0) continue;
    int prec = op_precedence(t);
    if (prec == 0) continue;
    /* 双目算符(1..4)左结合取最右；单目算符(5)右结合保留最左 */
    if (prec < best_prec || (prec == best_prec && prec <= 4)) {
      best_prec = prec;
      op = i;
    }
  }
  return op;
}
```

指令退休后的监视点检查钩子（`src/cpu/cpu-exec.c`，仅在 `NEMU_RUNNING` 态翻转为 `NEMU_STOP`，不覆盖 `ebreak` 产生的 `NEMU_END`）：

```c
#ifdef CONFIG_WATCHPOINT
  if (wp_difftest_check(dnpc) && nemu_state.state == NEMU_RUNNING) {
    nemu_state.state = NEMU_STOP;
  }
#endif
```

---

## 6. 验证体系与量化评估

### 6.1 正向回归与万级随机差分（`make -C nemu pa1-check`）
自动化套件覆盖 PA1-T1 至 T7 全部 **29 项判据（实测 `29 PASS / 0 FAIL`）**：
- **状态与命令交互**：交互 `q` 零退出码、批处理 `-b` 正常 `GOOD TRAP`、`si` / `si 2` 单步推进、`info r` 32 寄存器与 PC 对齐、`x 5 0x80000000` 验证内置指令序列及 `sb` 改写后的 `0xdeadbe00`、越界地址 `x 4 0x0` / `0x87fffffd` / `0xfffffffe` 零崩溃拦截。
- **万级随机差分 Fuzzing**：`gen-expr` 随机组合十进制/十六进制字面量、空白、括号、单目 `-` 及 `+ - * / == != &&`，通过 GCC 原生编译执行生成真值，连续 **10,000 条复杂表达式灌入 NEMU 求值 100% 吻合（0 mismatch）**。
- **硬件级监视点闭环**：对内置镜像数据字设置 `w *0x80000010`，`c` 运行后精确在第二条指令 `sb zero, 16(t0)` 完成拍（`pc = 0x80000008`）捕获 `0xdeadbeef -> 0xdeadbe00` 跳变并暂停；32 槽满池分配、64 位编号溢出拦截与头/中/尾释放重用全部通过。

### 6.2 负向变异注错自检（`mutate-pa1.sh`，实测 `6 OK / 0 BAD`）

| 变异编号 | 注入故障 | 拦截阶段与实测表现 |
| --- | --- | --- |
| **M1** | 注释 `cmd_q` 中的 `NEMU_QUIT` 赋值 | `t1` 捕获退出码由 `0` 变为 `1`（红灯） |
| **M2** | 关闭双目同级算符向右覆盖（退化为右结合） | `t3` 在 `100 - 20 - 5`（误算为 85）与 `100 / 10 / 2`（误算为 20）当场拦截 |
| **M3** | 移除 `check_parentheses` 内部 `depth == 0` 检查 | `t3` 在并列括号 `(1 + 2) * (3 + 4)` 处因误剥外括号报语法错被拦截 |
| **M4** | 旁路 `cpu-exec.c` 中的 `wp_difftest_check` 调用 | `t6` 监测到 `*0x80000010` 改写未暂停直接跑穿至 `GOOD TRAP`（红灯） |
| **M5** | 破坏 `free_wp` 空闲池头插归还逻辑（池泄漏） | `t6` 在 32 槽耗尽释放后再分配时报 `pool exhausted` 被当场拦截 |
| **M6** | Kconfig 切换 `# CONFIG_WATCHPOINT is not set` | 全量重编零警告通过；运行态设置 `w` 返回禁用提示且跑穿至 `GOOD TRAP` |

### 6.3 工程规模与运行效率指标

| 指标项 | 实测数值 |
| --- | --- |
| `nemu/` 非空 C/H 代码行数（不含构建生成与外部库） | 基线 `14,865` 行 -> 实现后 `15,554` 行（净增 **`+689` 行**，含 `gen-expr`） |
| 正向验收全套件（含 10,000 条随机表达式生成+对账）总耗时 | **`20.05 s`**（采用 200 例批编译 + UBSan 陷阱隔离，较逐条起 `gcc` 进程提速约 **40 倍**） |
| 编译警告容忍度 | `-O2 -Wall -Werror` **0 警告** |
