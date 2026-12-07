# NEMU 简易调试器（SDB）、表达式求值引擎与静态池监视点设计

| 属性 | 内容 |
| --- | --- |
| 状态 | **正式工程定稿**（锚定正式工程 `ysyx-workbench` 提交 `e502583`，2026-12-06；相对初始骨架 `a6a400e`） |
| 所属子系统域 | `01-sim-infra`（模拟器、调试器、追踪 Trace 与差分验证 DiffTest 基建） |
| 目标架构与内存布局 | `riscv32`（`CONFIG_MBASE = 0x80000000`，`CONFIG_MSIZE = 0x8000000`，即 128 MiB 物理内存 `[0x80000000, 0x87ffffff]`） |
| 关联立项单 | [D1-D2-编译链与NEMU调试器.md](../../../Todo/D1-D2-编译链与NEMU调试器.md) |
| 姊妹研发纪实 | [devlog.md](devlog.md) |

---

## 一、问题背景与需求边界

### 1.1 为什么不能只靠宿主机 GDB 调试 NEMU？

NEMU 本质上是一个运行在宿主机（Linux）上的 C 语言程序，它内部通过数组与结构体模拟出一台虚拟 RISC-V 计算机（客户机 / Guest Machine）。这使调试存在两层完全不同的语义视角：

- **宿主机视角（Host View）**：操作系统调度的是 `riscv32-nemu-interpreter` 进程，内部只有 `cpu_exec`、`exec_once`、`pmem` 字节数组和局部变量 `Decode s`。
- **客户机视角（Guest View）**：客户程序看到的是一颗 RISC-V CPU，包含 32 个通用寄存器 `x0..x31`、`pc` 寄存器以及从 `0x80000000` 开始的 128 MiB 物理内存。

如果直接用宿主机 GDB 调试这个模拟器进程，会立刻遇上两层视角的**语义鸿沟（Semantic Gap）**：

1. **寄存器名字不匹配**：想看客户程序通用寄存器 `t0` 的值，在 GDB 中必须知道其在宿主结构体中的对应下标 `cpu.gpr[5]`，不能直接按 `t0` 查看。
2. **物理地址无法直接寻址**：想检查客户物理地址 `0x80000010` 处的数据字，直接让 GDB 解引用宿主机地址 `0x80000010` 会访问错误或读到无关数据，必须手工换算成 `pmem + addr - 0x80000000`。
3. **难以设置客户语义断点或监视点**：要定位“客户物理地址 `0x80000010` 在哪条 RISC-V 指令执行后被改写”，在宿主 GDB 中设置条件断点既繁琐又低效。

因此，需要在 NEMU 监控器（Monitor）层内建一套**面向客户机架构状态的简易调试器（Simple Debugger, SDB）**：让调试命令直接以客户机视角查看 `(PC, R, M)` 状态，并在每条客户指令执行后自动监测感兴趣表达式的值变化。

### 1.2 交付能力清单与刻意裁剪边界

| 维度 | 本专题交付内容（Goals） | 刻意裁剪与非目标（Non-Goals & Simplifications） |
| --- | --- | --- |
| **交互与步进控制** | 修复 `q` 退出状态码；支持批处理模式（`-b`）、单步执行 `si [N]`、查看全套寄存器 `info r`、扫描物理内存 `x N EXPR` | 不实现反向执行（Reverse Debugging）和复杂命令行自动补全插件 |
| **表达式求值引擎** | 支持空白跳过、十进制与 `0x/0X` 十六进制无符号数、全部 RV32 寄存器引用（`` `$pc` ``、`` `$0` ``/`zero`、`ra..t6`）、算术 `+ - * /`、逻辑与比较 `== != &&`、括号、单目取负 `-`、物理内存解引用 `*` | 按 KISS 原则，暂不引入位运算（`& | ^ << >>`）、三目运算 `?:`、浮点寄存器或符号表查询（ELF 符号查找留给后续 Trace/Debugger 专题） |
| **数据与条件监视点** | 基于 32 槽静态数组池 + 双链表（`head` / `free_`）的零动态分配监视点系统；支持 `w EXPR`、`info w`、`d N`、`CONFIG_WATCHPOINT` 编译期一键开关 | 监视点上限固定为 `32` 槽；不实现独立软件断点表（直接由条件监视点 `w $pc == ADDR` 统一承担） |
| **自动验证与工程统计** | 随机无符号表达式差分测试工具 `gen-expr`；`Makefile count` 代码行统计目标 | 本阶段不扩展 RV32I 其余指令实现（保持骨架内置 4 指令镜像，指令扩充归属下一阶段 D3 / PA2.1） |

---

## 二、系统全局架构与运行全链路

### 2.1 全局架构框图

![NEMU Monitor / SDB 调试基础设施与状态机闭环架构](fig/01-sdb-architecture.svg)

整套基础设施由 4 个解耦的层次咬合而成：

1. **宿主交互层（`sdb.c`）**：从标准输入终端读取一行命令字符串，切出命令名并查找命令分发跳转表（Command Dispatch Table `cmd_table[]`），调用对应的处理函数。
2. **求值与监视点引擎（`expr.c` + `watchpoint.c`）**：`expr()` 负责把任意人类可读的调试表达式算成一个 32 位无符号值（`word_t`）；`watchpoint.c` 管着 32 个监视点槽位，在每次客户指令执行完后逐个重算，发现值变了就立刻拉响暂停信号。
3. **解释执行主循环（`cpu-exec.c`）**：`cpu_exec(n)` 用一个循环驱动 `exec_once()` 逐条执行客户指令，每执行完 1 条就调用 `trace_and_difftest()` 做收尾检查；只要外部状态 `nemu_state.state` 不再是 `NEMU_RUNNING`，循环当拍打断，控制权交回 `(nemu)` 提示符。
4. **客户机架构状态与监控生命周期（`reg.c` + `paddr.c` + `state.c`）**：分别保存客户机的寄存器堆 `cpu`、128 MiB 物理内存 `pmem[]` 以及 NEMU 自己的运行生命周期状态 `nemu_state`。

### 2.2 从启动到退出的完整代码调用树

下面这棵调用树完整标出了从 `main()` 进入 NEMU 后每一步经过的函数，其中 **`[PA1 修改/挂载点]`** 标记了本专题全部改动落在系统的哪个位置：

```text
main()                                          [src/nemu-main.c:23]
 ├── init_monitor(argc, argv)                   [src/monitor/monitor.c:99]
 │    ├── parse_args(argc, argv)                解析 -b(批处理) / -l / -d / -p / 镜像路径
 │    ├── init_mem()                            初始化 pmem[128 MiB] 物理内存数组 [src/memory/paddr.c:44]
 │    ├── init_isa()                            写入内置 5 字 RV32 镜像并复位 pc=0x80000000, $0=0 [src/isa/riscv32/init.c:37]
 │    ├── load_img()                            若传入外部 .bin 则覆盖 RESET_VECTOR
 │    ├── init_sdb()                            [src/monitor/sdb/sdb.c:261]
 │    │    ├── init_regex()                     编译 13 条 POSIX 扩展正则 [expr.c:64]  <-- [PA1]
 │    │    └── init_wp_pool()                   串起 32 槽空闲链表 free_ [watchpoint.c:31]
 │    └── welcome()                             打印欢迎信息与 Trace 开关状态
 │
 ├── engine_start()                             [src/engine/interpreter/init.c:20]
 │    └── sdb_mainloop()                        [src/monitor/sdb/sdb.c:223]
 │         ├── [若 -b 批处理]: cmd_c(NULL) -> cpu_exec(-1)
 │         └── [交互循环]: rl_gets() -> strtok(cmd) -> cmd_table[i].handler(args)
 │              ├── cmd_c / cmd_si [N]          --> cpu_exec(n)                  <-- [PA1]
 │              │    └── execute(n)                                                [cpu-exec.c:80]
 │              │         ├── exec_once(&s, cpu.pc)     取指译码执行 1 条指令 + 更新 cpu.pc
 │              │         ├── g_nr_guest_inst++
 │              │         ├── trace_and_difftest()      [cpu-exec.c:36]
 │              │         │    ├── ITRACE / g_print_step (n < 10 才逐条打印汇编)
 │              │         │    ├── IFDEF(CONFIG_DIFFTEST, ...)
 │              │         │    └── #ifdef CONFIG_WATCHPOINT                        <-- [PA1]
 │              │         │         if (wp_check() && state == NEMU_RUNNING) -> NEMU_STOP
 │              │         └── if (nemu_state.state != NEMU_RUNNING) break;
 │              ├── cmd_q                       置 NEMU_QUIT 并 return -1          <-- [PA1]
 │              ├── cmd_info r / w              isa_reg_display() / wp_display()   <-- [PA1]
 │              ├── cmd_x N EXPR                expr() + in_pmem 校验 + vaddr_read <-- [PA1]
 │              ├── cmd_p EXPR                  expr() -> printf("%u\n", result)   <-- [PA1]
 │              └── cmd_w EXPR / cmd_d N        wp_create() / wp_delete()          <-- [PA1]
 │
 └── return is_exit_status_bad()                [src/utils/state.c:20]
      (仅当 (NEMU_END && halt_ret == 0) || NEMU_QUIT 时进程返回退出码 0)
```

### 2.3 软件参考模型（NEMU）与硬件微架构（NPC）对偶关系

PA1 打造的观测与暂停机制，在后续 D8/C4 阶段接上 Verilator 硬件处理器核（NPC）后，每一个概念都在硬件仿真侧有精确的镜像对偶：

| 抽象调试能力 | NEMU 软件状态机形态（本专题 D2 / PA1） | NPC 硬件 RTL 仿真环境对偶形态（后续 D8+） |
| --- | --- | --- |
| **寄存器读数** | 直接读取宿主全局结构体 `cpu.gpr[0..31]` 与 `cpu.pc`（`reg.c`） | 通过 DPI-C 函数或 Verilator `rootp` 内部信号直接采样触发器堆与提交级 PC |
| **物理内存检视** | `guest_to_host(paddr)` 计算宿主数组下标 `pmem + addr - 0x80000000`（前置 `in_pmem` 守卫） | C++ 仿真外壳共享 `pmem[]` 镜像，只读窥探不耗费真实总线握手周期 |
| **单步与暂停控制** | `cpu_exec(N)` 控制循环拍数；`wp_check()` 将 `nemu_state.state` 置回 `NEMU_STOP` | C++ 主循环控制时钟翻转次数或指令退休有效信号（`commit_valid`）计数停止 |
| **观测与性能隔离** | Kconfig `CONFIG_WATCHPOINT` 通过 `#ifdef` 在编译期物理剔除热循环检查 | 波形导出 `--trace-fst` 与 DiffTest/Trace 开关按冒烟/全量回归模式分级启闭 |

---

## 三、核心子模块第一性原理精讲

### 3.1 NEMU 监控生命周期状态机与 SDB 交互层

#### 1. 为什么敲 `q` 直接退出曾经报错？——两套状态的区别
NEMU 里有两类不同的状态，初学者极易混淆：
- **客户机架构状态（Guest Architectural State）**：即被模拟 CPU 的寄存器、PC 和内存。
- **模拟器生命周期状态（Monitor Lifecycle State `nemu_state.state`）**：表示宿主机进程当前处于挂起等待、正在执行指令、客户程序正常结束、触发异常终止还是主动退出。该变量定义在 `src/utils/state.c`，启动时默认初始化为 `NEMU_STOP`。

5 个生命周期状态的流转规则如下：

```text
                c / si [N] (cpu_exec)
  [NEMU_STOP] -------------------------> [NEMU_RUNNING]
       ^                                    |       |
       |  1) execute(n) 跑完 N 步            |       | 遇到 ebreak 指令
       |  2) wp_check() 监视点触发            |       v
       +------------------------------------+   [NEMU_END] (记录 halt_ret = a0)
       |
       |  输入 q (cmd_q)                        遇到非法指令/越界
       +-----------------> [NEMU_QUIT]          ---------> [NEMU_ABORT]
```

当 `sdb_mainloop()` 结束并返回 `main()` 时，最终决定 Linux 进程退出码的是 `is_exit_status_bad()`：
```c
int good = (nemu_state.state == NEMU_END && nemu_state.halt_ret == 0) ||
  (nemu_state.state == NEMU_QUIT);
return !good;
```
**原始骨架的漏洞就在这里**：刚打开 NEMU 时 `nemu_state.state` 是 `NEMU_STOP`。原来的 `cmd_q()` 直接 `return -1;` 退出循环，没把状态改成 `NEMU_QUIT`。结果 `good` 算出来是 `0`，`!good` 返回 `1`，导致 GNU Make 误以为程序崩溃并打出 `make: *** Error 1`。补上一句 `nemu_state.state = NEMU_QUIT;` 后，状态流转才闭合。

#### 2. `strtok` 切词与空格表达式保留技巧
当输入一行命令（例如 `x 4 $t0 + 16`）进入 `sdb_mainloop()` 后，函数已经通过 `strtok(str, " ")` 切出了第一个词 `"x"`，并把命令字后面的字符串指针 `args` 传给对应的处理函数。不同命令对剩余参数字符串的切分规则各不相同：
- **`si [N]`、`info r|w`、`d N`**：参数间以空格分隔且各参数内部不含空格，因此用 `strtok(NULL, " ")` 读取第 1 个参数，并紧接着再调用一次 `strtok(NULL, " ")` 检查是否为 `NULL`，以拦截多余的参数。同时通过 `strtol` 配合 `errno` 与 `*endptr == '\0'` 严格校验整个字符串均为合法十进制整数（拒绝 `12abc` 或长整型溢出）。
- **`x N EXPR`**：第 1 个参数 `N` 用 `strtok(NULL, " ")` 提取；第 2 个参数 `EXPR` 允许包含空格（例如 `$t0 + 16`），若继续传入 `" "` 作分隔符会截断在 `$t0` 并丢弃 `+ 16`。因此必须传入空分隔符 **`strtok(NULL, "")`**，将整段剩余字符串完整交给 `expr()`。
- **`p EXPR` 与 `w EXPR`**：整个参数本身就是完整表达式，直接将 `args` 传入 `expr()` 或 `wp_create()`。

#### 3. 为什么 SDB 读内存前必须做 `in_pmem` 守卫？
NEMU 执行客户程序指令时，如果客户指令访存落在 `[0x80000000, 0x87ffffff]` 之外（例如指针越界到 `0x04c4b400`），底层 `paddr_read()` 会将其视为客户硬件非法访存故障，调用 `out_of_bound() -> panic()` 终止整个模拟进程——这对真实机器运行语义的模拟是正确的。

但在交互式调试命令中输入 `x N EXPR` 或 `p *EXPR` 时，输入错误地址属于常见操作（例如输入 `p *80000000` 漏写了 `0x` 前缀，十进制 `80,000,000` 对应十六进制 `0x04c4b400`）。如果因命令输入拼写错误导致整个进程 `panic()` 退出，此前累积的调试现场与寄存器状态将全部丢失。因此 `cmd_x()` 与 `expr.c` 的 `*` 解引用分支都必须在调用 `vaddr_read(addr, 4)` 之前先行检查 `in_pmem(addr) && in_pmem(addr + 3)`，若越界则打印地址提示并将 `*success = false`（或直接从命令返回），保证模拟器稳定退回 `(nemu)` 提示符。

---

### 3.2 表达式求值引擎前端

![SDB 表达式求值流水线与批量随机差分验证](fig/02-expr-eval-pipeline.svg)

把人类写的一串字符（比如 `1 + -*0x80000000`）算成一个 `uint32_t` 数值，工程上最稳的做法是拆成 4 个严丝合缝的步骤（前端编译原理的缩小版）：

#### 1. Stage 1：正则词法切分（Lexical Analysis / Tokenization）与顺序不变量
`make_token()` 从左到右扫描输入字符串，依次用 `init_regex()` 预编译好的 13 条 POSIX 扩展正则去对齐当前光标 `e + position`（要求 `pmatch.rm_so == 0`，也就是**必须从当前光标首字符开始匹配**）。切出来的每个最小词单元叫 **词法记号（Token）**，放进 `tokens[65536]`。

这里有一个生死攸关的规则排序不变量：
- **十六进制 `0[xX][0-9a-fA-F]+` 必须排在十进制 `[0-9]+` 之前**。因为如果十进制排前面，面对 `0x80000000`，规则 `[0-9]+` 会先把开头的 `'0'` 当作十进制数吞掉，光标移到 `'x'` 上，下一轮循环拿 `'x80000000'` 去匹配所有规则全部失败并报错！
- 同样，寄存器正则 `"\\$[a-zA-Z0-9$]+"` 将 `$` 纳入字符集，使得诸如 `$$0` 之类的多 `$` 输入也能作为一个完整 Token 切分并交由 `isa_reg_str2val()` 统一判定，避免产生零散的未知字符切分报错。

#### 2. Stage 2：单双目同形算符上下文消歧（Unary vs Binary Disambiguation）
减号 `-` 和星号 `*` 在词法层面长得一模一样，但语义完全不同：
- 双目减 `10 - 3` vs 单目取负 `-3`（`TK_NEG`）
- 双目乘 `2 * 3` vs 单目读内存 `*0x80000000`（`TK_DEREF`）

怎么 100% 区分？从文法结构看规律极其干净：**一个 `-` 或 `*` 是二元运算符（需要左右两个值），当且仅当它不是第 0 个 Token，且它紧挨着的前一个 Token 能够单独产出一个数值**。能产出数值的 Token 集合（值终结符集合 / Value Token Set）只有 4 种：

$$\{\text{TK\_DEC},\; \text{TK\_HEX},\; \text{TK\_REG},\; \text{')'}\}$$

凡是不满足上述条件的 `-` 或 `*`（包括站在最开头 `i == 0`，或者前一个 Token 是 `(`、`+`、`-`、`*`、`/`、`==`、`!=`、`&&`、`TK_NEG`、`TK_DEREF`），全部原地改写为 `TK_NEG` 或 `TK_DEREF`。我们顺手拿难例检验一遍：
- `2 * *0x80000000`：第 1 个 `*` 前面是 `2`（`TK_DEC`），保留为乘法 `*`；第 2 个 `*` 前面是乘法 `*`（不在值集合中），改写为解引用 `TK_DEREF`！
- `1 - -1`：第 1 个 `-` 前面是 `1`（保留减法 `-`）；第 2 个 `-` 前面是 `-`（不在值集合中），改写为单目负号 `TK_NEG`！
- `(*$pc) + 1`：`(` 前面后接 `*`，`(` 不在值集合中，改写为 `TK_DEREF`！

#### 3. Stage 3：括号剥离的数学充要条件与主算符（Dominant Operator）定位
`eval(p, q, success)` 用分治递归（Divide and Conquer）求一段 Token 区间 `[p, q]` 的值：
- **假括号包围的陷阱**：遇到 `(1 + 2) * (3 + 4)` 时，`tokens[p]` 是 `'('` 且 `tokens[q]` 是 `')'`。如果直接剥掉首尾括号，里面就变成了语法崩坏的 `1 + 2) * (3 + 4`！
  因此 `check_parentheses(p, q)` 必须从左到右维护括号嵌套深度 `depth`：遇到 `'('` 加 1，遇到 `')'` 减 1。只有同时满足 **（a）中途 `depth` 从未小于 0；（b）在最后下标 `q` 之前（`i < q`）`depth` 从未归零；（c）到达 `q` 时恰好 `depth == 0`**，才说明首尾这对括号确实严严实实地包住了整个区间。
- **什么是主算符（Dominant Operator）？**：主算符是**当前这层表达式最后才被计算的那一个运算符**（抽象语法树 AST 的根节点）。寻找规则三条：
  1. **括号内的算符不能选**（只有 `depth == 0` 的算符才有资格竞选当前层的最后一步）；
  2. **优先级越低，越晚计算，越先入选**：
     `&&`（优先级 1） `<` `==, !=`（优先级 2） `<` `+, -`（优先级 3） `<` `*, /`（优先级 4） `<` `TK_NEG, TK_DEREF`（优先级 5）。
  3. **同级平局谁在最后算（结合性 / Associativity）？**：
     - 双目算符（优先级 `1..4`）都是**左结合（Left-Associative）**：`100 - 20 - 5` 等于 `(100 - 20) - 5`，先算左边、**最后算最右边的 `-`**。因此遍历时遇到同级 `prec <= min_prec` 要覆盖更新 `op = i`，让**最右侧**胜出。
     - 单目算符（优先级 `5`）是**右结合（Right-Associative）**：`--1` 等于 `-(-1)`、`-*0x80000000` 等于 `-(*0x80000000)`，先算贴近数字的右边那个、**最后算最外层最左边的那个**。因此遇到 `TK_NEG` / `TK_DEREF` 时必须严格用 **`prec < min_prec`**（不覆盖同级），让**最左侧**那个一直保留到循环结束（并且合法时必定 `op == p`）。

#### 4. Stage 4：真实算例手工推演与 `&&` 短路求值
- **推演示例 `1 + -*0x80000000`**：
  1. `make_token` 切出：`[1, +, -, *, 0x80000000]`；
  2. 消歧：第 2 项 `+` 后面的 `-` -> `TK_NEG`，第 3 项 `-` 后面的 `*` -> `TK_DEREF`；
  3. 找主算符：在 `+`(3)、`TK_NEG`(5)、`TK_DEREF`(5) 里最低优先级是 `+`(3)，作为根把式子拆成左支 `1` 和右支 `TK_NEG TK_DEREF 0x80000000`；
  4. 右支找主算符：两个优先级 5，右结合规则只取最左 `TK_NEG`（`op == p`），切下 `eval(op + 1, q)` 即 `TK_DEREF 0x80000000`，先读出 `0x80000000` 处的 4 字节指令 `0x00000297`（`663`），再按无符号 32 位取反 `-663 = 4294966633`（即补码 `0xfffffd69`），最后与左支 `1` 相加得 `4294966634`。
- **`&&` 短路求值（Short-Circuit Evaluation）**：如果写成先同时算好 `val1` 和 `val2` 再在 `switch` 里算 `val1 && val2`，遇到 `$t0 != 0 && *$t0 == 0xdeadbeef` 而此时 `$t0` 恰好为 `0` 时，右边的 `*$t0` 会去读 `0x0` 导致越界报错，使“防空指针保护式”彻底失效。因此代码中把 `TK_AND` 从双目算符通用流程中**提前截胡**：先算左支 `val1`，只要 `val1 == 0` 立刻返回 `0`，根本不去碰右支。

---

### 3.3 静态对象池双链表监视点与 Kconfig 条件编译

#### 1. 为什么用静态定长数组 + 两条单链表，而不是动态堆分配？
从物理内存的存储本质看，内存是一段连续按字节编号的线性地址空间。监视点池的设计上限仅为 32 个槽位；如果每次执行 `w` 或 `d` 时都通过 `malloc` / `free` 向运行时堆动态申请或归还内存，会引入三类可避免的工程问题：一是堆分配存在失败或碎片化风险；二是高频创建与删除更容易因漏释放或重复释放造成内存泄漏（Memory Leak）与悬空指针（Dangling Pointer）；三是动态分配耗时受系统分配器状态影响而不可预测。

由于上限固定且规模极小，NEMU 在程序静态数据区直接声明了编译期定长数组 `static WP wp_pool[32]`：32 个 `WP` 结构体在内存连续排布，总大小在编译期完全确定，不存在分配失败或泄漏问题。

为了在 O(1) 时间内追踪“哪些槽位空闲”与“哪些槽位正在生效”，静态数据区中另设两个固定地址的指针变量——**头指针（Head Pointer）`head` 与 `free_`**。头指针变量自身不存储监视点内容，它占 8 字节内存（64 位宿主机下），专门保存对应链表的第 1 个节点结构体在内存中的首地址；每个 `WP` 节点结构体内部的 `next` 字段同样保存下一个节点的首地址，指针值为 `NULL`（`0x0`）表示链表终止：

- **刚初始化 `init_wp_pool()` 时**（全部 32 个槽位空闲）：
  - `head = NULL`（活跃监视点链表为空）
  - `free_ -> [WP #0] -> [WP #1] -> [WP #2] -> ... -> [WP #31] -> NULL`
- **连续创建 3 个监视点（#0、#1、#2）**：每次 O(1) 从 `free_` 链表头部摘下首节点，再通过**头插法（Head Insertion）**挂入 `head` 链表前端：
  - `free_ -> [WP #3] -> [WP #4] -> ... -> NULL`
  - `head  -> [WP #2] -> [WP #1] -> [WP #0] -> NULL`（最近创建的节点位于链表最前端）
- **执行 `d 1` 删除中间节点 #1**：`wp_delete(1)` 遍历 `head` 找到 `NO == 1` 的节点，由 `free_wp()` 将前驱节点（`#2`）的 `next` 改指 `#0` 完成摘链，随后通过头插法将其放回 `free_` 头部：
  - `head  -> [WP #2] -> [WP #0] -> NULL`
  - `free_ -> [WP #1] -> [WP #3] -> ... -> NULL`
- **再次创建新监视点 `w`**：`new_wp()` 直接取用 `free_` 当前首节点，立即复用了刚归还的 **`#1` 号槽位**，全程满足不变量「`head` 节点集合 $\sqcup$ `free_` 节点集合 = `wp_pool[0..31]`（互不相交且总数恒为 32）」。

#### 2. `Kconfig` 编译期开关如何实现“关闭即零开销”？
监视点机制在每执行完一条客户指令后都要遍历活跃链表、重算所有表达式并与旧值比对。当使用 NEMU 运行大规模程序或操作系统启动流程（数亿至数十亿条指令）时，逐条重算表达式会拖慢仿真吞吐量。

通过沿用 Linux 内核同源的 Kconfig 构建配置系统，只需调整开关项 `CONFIG_WATCHPOINT` 即可在编译期剥离这一检查：
1. 在 `nemu/Kconfig` 定义布尔配置项 `config WATCHPOINT`（默认 `y`）。
2. 构建工具 `conf`（由 `scripts/config.mk` 调用）读取 `nemu/Kconfig` 与 `nemu/.config`，自动生成 C 头文件 `nemu/include/generated/autoconf.h`：
   - 启用时生成 `#define CONFIG_WATCHPOINT 1`；
   - 禁用时不生成该宏定义（仅保留注释 `/* CONFIG_WATCHPOINT is not defined */`）。
3. `src/cpu/cpu-exec.c` 在每指令结尾使用 `#ifdef CONFIG_WATCHPOINT ... #endif` 包裹监视点扫描调用。当 `CONFIG_WATCHPOINT=n` 时，C 预处理器在编译前直接剔除该段源码，最终生成的机器码中不包含任何监视点检查或分支跳转指令，实现零运行时开销（Zero Runtime Overhead）。

#### 3. 监视点为什么不能覆盖 `ebreak` 的结束状态？
`cpu-exec.c:43` 写入的条件判断为：
```c
if (wp_check() && nemu_state.state == NEMU_RUNNING) {
  nemu_state.state = NEMU_STOP;
}
```
必须在置 `NEMU_STOP` 前检查 `nemu_state.state == NEMU_RUNNING`。假设此时生效着监视点 `w $pc`，随后执行 `c` 跑到了位于 `0x8000000c` 的终止指令 `ebreak`（`NEMUTRAP`）。在该指令执行的 `exec_once()` 内部，`nemu_state.state` 已经被设置成 `NEMU_END`（标志着客户程序正常退出）。紧接着进入 `trace_and_difftest()` 后，`wp_check()` 仍会运行并检测到 `pc` 从 `0x80000008` 变化到 `0x8000000c` 而返回 `true`。若缺少 `&& nemu_state.state == NEMU_RUNNING` 守卫，就会把 `NEMU_END` 覆写回 `NEMU_STOP`，破坏程序结束判别并导致外层状态循环失真。加上守卫后，系统既会照常打印出最后一条指令的 `pc` 变化信息，又完整保留了 `NEMU_END` 终止状态。

---

### 3.4 `gen-expr` 随机差分验证与 `make count` 代码统计

手工编造一二十个测试算例，永远测不到像 `((12 - 90) * (0 / 1 + ...))` 这种几十层嵌套和无符号回绕边缘情况。因此 PA1 引入硬件验证领域常用的**差分测试（Differential Testing）**思想：
- **被测对象（DUT）**：我们自己写的 NEMU `expr()`。
- **真值预言机（Oracle）**：已经经过全世界检验的宿主 GCC 编译器——把随机生成的合法 C 无符号表达式塞进一段最小 `main()` 源码模板，用宿主 GCC 编译并运行，算出来的就是“标准答案”。
- **为什么数字后缀必须不同？**：在 C 语言里，写死字面量 `0 - 1` 时两边默认是有符号 `int`，结果 `-1` 虽然打印成 `%u` 后巧合是 `4294967295`，但有符号溢出本身属于未定义行为（Undefined Behavior, UB），一旦带进更复杂的乘除表达式就可能触发编译器不可预测的优化。因此 `gen-expr` 维护**双缓冲**：给 NEMU 吐出的 `buf` 是纯数字 `"0"`（因为 NEMU 全程用 `word_t` 即 `uint32_t` 计算），而喂给 GCC 编译的 `c_buf` 每个数字都加了 `u` 后缀 `"0u"`，强迫 GCC 也严格按照无符号 32 位模 $2^{32}$ 规则计算。
- **怎么拦掉除零式？**：随机生成必然会造出类似 `x / (5 - 5)` 的除零表达式。`gen-expr` 用两道门过滤：**第一道门**用 `gcc -Werror=div-by-zero` 把编译期能一眼看出的常数除零直接编不过并 `continue` 重抽；**第二道门**运行生成的可执行文件 `/tmp/.expr` 时检查 `pclose(fp) != 0`（运行期除零触发宿主 CPU 浮点异常信号 `SIGFPE` 导致非正常退出）也直接重抽，保证吐向 NEMU 的每一条随机用例都是合法且有唯一真值的表达式。

---

## 四、数据结构与接口契约总表

### 4.1 核心数据结构与全局静态状态

| 名称与定义位置 | 类型 / 关键字段 | 物理含义、容量限制与不变量 |
| --- | --- | --- |
| `cmd_table[]`<br>(`sdb.c:178-192`) | 结构体数组：`const char *name`, `const char *description`, `int (*handler)(char *)` | 共 9 个命令表项（`help`、`c`、`q`、`si`、`info`、`x`、`p`、`w`、`d`）；handler 返回负数时 `sdb_mainloop()` 立即退出 |
| `rules[]` & `re[]`<br>(`expr.c:37-58`) | `struct rule { const char *regex; int token_type; }` 与 `regex_t re[13]` | 13 条 POSIX ERE 规则；`TK_HEX` 必须严格排在 `TK_DEC` 之前；启动时由 `init_regex()` 一次性编译 |
| `Token` & `tokens[]`<br>(`expr.c:78-84`) | `struct token { int type; char str[32]; }`、`tokens[65536]`、`nr_token` | `type` 取字符字面量（`'+'` 等）或枚举 `256..264`；数字/寄存器串长限制 `< 32` 字节；最多容纳 `65536` 个 Token；未超出则拒绝求值并报 `Too many tokens` |
| `WP` & `wp_pool[]`<br>(`watchpoint.c:18-29`) | `int NO`, `struct watchpoint *next`, `char expr[256]`, `word_t val`；`wp_pool[32]`、`*head`、`*free_` | `NO` 恒等于数组下标 `0..31`；表达式长度严格 `< 256` 字符；任意时刻 `head` 与 `free_` 两链不相交且并集恒为 `wp_pool[0..31]` |

### 4.2 Token 枚举、优先级与结合性契约（`expr.c:25-35, 169-188`）

| 符号 / 枚举值 | 编码值 | 正则规则顺序 | 优先级（越大越先算） | 结合性 | 单/双目消歧条件与求值规则 |
| --- | --- | --- | --- | --- | --- |
| `TK_NOTYPE` | `256` | `#1`（`" +"`） | — | — | 词法阶段跳过空白，不写入 `tokens[]` |
| `'+'`, `'-'` | `'+'`, `'-'` | `#2`, `#3` | `3` | 左结合 | `'-'` 仅当前驱属于 `{DEC, HEX, REG, ')'}` 时保持减法 |
| `'*'`, `'/'` | `'*'`, `'/'` | `#4`, `#5` | `4` | 左结合 | `'*'` 仅当前驱属于值集合时保持乘法；`/` 遇 `val2 == 0` 置 `*success = false` |
| `'('`, `')'` | `'('`, `')'` | `#6`, `#7` | — | — | 包围整段区间时剥离括号并递归求值内部 `[p+1, q-1]` |
| `TK_EQ`, `TK_NEQ` | `257`, `258` | `#8`, `#9` | `2` | 左结合 | 相等/不等比较，结果为 `uint32_t` 的 `0` 或 `1` |
| `TK_AND` | `259` | `#10` | `1` | 左结合 | **短路**：先算左支，为 `0` 则直接返回 `0`，否则返回 `val2 != 0` |
| `TK_HEX` | `260` | `#11`（先于十进制） | `0`（原子） | — | `strtoul(..., 16)` 校验 `errno == 0 && val <= UINT32_MAX` |
| `TK_DEC` | `261` | `#12` | `0`（原子） | — | `strtoul(..., 10)` 校验 `errno == 0 && val <= UINT32_MAX` |
| `TK_REG` | `262` | `#13`（`"\\$[a-zA-Z0-9$]+"`） | `0`（原子） | — | 剥去首字符 `'$'` 调 `isa_reg_str2val(str + 1, success)` |
| `TK_NEG` | `263` | 预处理注入 | `5` | **右结合** | 必须满足 `op == p`，返回无符号 32 位取负 `-val` |
| `TK_DEREF` | `264` | 预处理注入 | `5` | **右结合** | 必须满足 `op == p`，校验 `in_pmem(val) && in_pmem(val + 3)` 后调 `vaddr_read(val, 4)` |

### 4.3 跨文件公共函数接口（`sdb.h`, `reg.c`, `cpu-exec.c`）

| 函数签名 | 所在文件 | 输入前提与输出后置条件 |
| --- | --- | --- |
| `word_t expr(char *e, bool *success);` | `sdb.h:21` / `expr.c:339` | 调用后 `*success == true` 时返回合法 `uint32_t` 求值结果；词法失败、括号不配、除零、数溢出、坏寄存器或地址越界时置 `*success = false` 并返回 `0` |
| `void isa_reg_display();` | `reg.c:26` | 按 `gpr[0..31]` 顺序及末尾 `pc`，以 `%-4s 0x%08x  %u` 打印全部 33 个架构寄存器状态 |
| `word_t isa_reg_str2val(const char *s, bool *success);` | `reg.c:34` | `s` 为不含首 `$` 的寄存器名；兼容 `"pc"`、`"0"`、`"zero"`、`"$0"`、`ra..t6`；未匹配时置 `*success = false` |
| `void wp_create(char *e);` | `sdb.h:22` / `watchpoint.c:79` | 校验非空、`strlen(e) < 256`、`expr()` 成功且池未满后分配节点、写入初值并打印提示 |
| `void wp_delete(int no);` | `sdb.h:23` / `watchpoint.c:107` | 按 `NO` 查找 `head` 链并调用 `free_wp()` 归还 `free_` 链；不存在时打印提示 |
| `void wp_display(void);` | `sdb.h:24` / `watchpoint.c:119` | 打印全部活跃监视点表（`NO`, `Value(Dec)`, `Value(Hex)`, `Expr`），为空时打印 `No watchpoints.` |
| `bool wp_check(void);` | `sdb.h:25` / `watchpoint.c:131` | 重算全部活跃监视点；只要有一个以上新旧值不等即打印跳变详情、更新 `p->val` 并返回 `true`（确保多个同时触发的监视点全都能报出来，不因早退漏报） |

---

## 五、仓库全量代码改动总账与逐文件深度解析

正式工程提交 `e502583`（相对基线 `a6a400e`）共修改 **`nemu/` 下 9 个受控文件，累计 `+636` 行、`-44` 行**。下面先给总账表，再**对全部 9 个文件逐一展开“改前原貌 + 改后清单与核心代码 + 逐段含义 + 反事实检验”**。

| 序号 | 文件路径（相对仓根） | 增删行（Before -> After） | 职责定位 |
| --- | --- | --- | --- |
| 1 | `nemu/src/monitor/sdb/sdb.h` | `+5 / -0`（19 -> 28 行） | 监视点模块对 `sdb.c` 暴露的公共 API 声明 |
| 2 | `nemu/src/isa/riscv32/reg.c` | `+30 / -1`（27 -> 60 行） | 寄存器快照展示 `isa_reg_display()` 与名值查找 `isa_reg_str2val()` |
| 3 | `nemu/src/monitor/sdb/sdb.c` | `+128 / -4`（115 -> 267 行） | 退出修复与 `si` / `info` / `x` / `p` / `w` / `d` 六大交互命令接入 |
| 4 | `nemu/src/monitor/sdb/expr.c` | `+260 / -25`（97 -> 360 行） | POSIX 正则词法、单双目消歧、括号/结合性主算符分析、递归求值与短路 |
| 5 | `nemu/src/monitor/sdb/watchpoint.c` | `+111 / -3`（33 -> 151 行） | `WP` 扩展字段、32 槽静态池 `new_wp`/`free_wp` 与创建/删除/展示/触发检查 |
| 6 | `nemu/src/cpu/cpu-exec.c` | `+6 / -0`（112 -> 134 行） | `trace_and_difftest()` 尾部挂载条件编译监视点暂停钩子 |
| 7 | `nemu/Kconfig` | `+6 / -0`（182 -> 223 行） | 在 Debugging 菜单新增 `config WATCHPOINT` 编译开关 |
| 8 | `nemu/tools/gen-expr/gen-expr.c` | `+83 / -11`（59 -> 141 行） | 无符号双缓冲随机表达式生成器 + GCC 除零过滤 Oracle |
| 9 | `nemu/Makefile` | `+7 / -0`（55 -> 71 行） | 新增 `.PHONY: count` 源码总行数与非空行数统计目标 |

> 行数说明：统计表前段（Before）为 `git show a6a400e:<file>` 实测行数，后段（After）为工作区当前 `read_file` 实测总行（均含版权文件头）。

---

### 文件 1：`nemu/src/monitor/sdb/sdb.h`（28 行）

1. **改前原貌（Before）**：只包含 `word_t expr(char *e, bool *success);` 一行声明，监视点模块没有任何公开头文件接口。
2. **改后代码清单（After，`sdb.h:22-25`）**：
   ```c
   word_t expr(char *e, bool *success);
   void wp_create(char *e);
   void wp_delete(int no);
   void wp_display(void);
   bool wp_check(void);
   ```
3. **逐段逻辑与含义**：把监视点池内部数据（`WP` 结构体、数组 `wp_pool[]`、指针 `head`/`free_`）全部藏在 `watchpoint.c` 内部用 `static` 私有化，只通过 `sdb.h` 暴露 4 个业务动作接口给 `sdb.c`。这实现了**信息隐藏与模块化封装（Encapsulation）**：`sdb.c` 只管接命令调用 `wp_create`，完全不用关心底层用的是静态池链表还是哈希表。
4. **反事实检验**：如果不把 `wp_create` 等声明写进 `sdb.h`，`sdb.c` 编译会直接因为隐式函数声明（Implicit Function Declaration，在 `-Werror` 下直接报错）而失败。

---

### 文件 2：`nemu/src/isa/riscv32/reg.c`（60 行）

1. **改前原貌（Before）**：已有 `const char *regs[32]` 字符串数组，但 `isa_reg_display()` 函数体全空，`isa_reg_str2val()` 直接 `return 0;`。
2. **改后函数清单与核心代码（After，`reg.c:26-60`）**：
   - `isa_reg_display()`（`#L26-L32`）：循环输出 `gpr(0..31)`，末尾单独补打 `"pc"`。
   - `isa_reg_str2val(const char *s, bool *success)`（`#L34-L60`）：
   ```c
   word_t isa_reg_str2val(const char *s, bool *success) {
     if (s == NULL) { *success = false; return 0; }
     if (strcmp(s, "pc") == 0) { *success = true; return cpu.pc; }
     if (strcmp(s, "0") == 0 || strcmp(s, "zero") == 0) {
       *success = true; return gpr(0);
     }
     int nr_regs = ARRLEN(cpu.gpr);
     for (int i = 0; i < nr_regs; i ++) {
       if (strcmp(s, reg_name(i)) == 0) {
         *success = true; return gpr(i);
       }
     }
     *success = false;
     return 0;
   }
   ```
3. **逐段逻辑与含义**：
   - **同时打印 16 进制与 10 进制**（`reg.c:29`）：`FMT_WORD`（`0x%08x`）方便对齐机器地址和指令码，`%u` 方便对照无符号数值或计数器，一条指令两套视角全看见。
   - **解决 `regs[]` 命名不对称隐患**（`reg.c:45-56`）：NEMU 框架的 `regs[0]` 写死为 `"$0"`（自带 `$`），而 `regs[1..31]` 为 `"ra"`..`"t6"`（不带 `$`），`pc` 则不在 `regs[]` 数组中。若词法器把输入 `$0` 去掉首字符 `$` 后直接拿 `"0"` 比对 `regs[0]`（`"$0"`），查找必定失败；因此函数显式拦截 `"pc"`、`"0"` 与 RISC-V ABI 别名 `"zero"`，再按循环比对 `reg_name(i)`（在 `expr.c` 把 `"\\$[a-zA-Z0-9$]+"` 当作整体切出并剥除首 `$` 后，`$$0` 会命中 `regs[0]` 返回 `0`，而 `$0` 命中第 45 行也返回 `0`，两者语义差异在 `devlog.md` 第六章另有记录）。
4. **反事实检验**：如果漏写 `strcmp(s, "pc")` 或 `strcmp(s, "0")` 分支，`p $pc` 与 `w $pc == 0x80000008`、`$0 == 0` 全部会因 `*success = false` 报 `Invalid expression` 瘫痪。

---

### 文件 3：`nemu/src/monitor/sdb/sdb.c`（267 行）

1. **改前原貌（Before）**：只带 `help`、`c`、`q` 三条命令，`cmd_table[]` 尾部留有 `/* TODO: Add more commands */`，且 `cmd_q` 只写了一句 `return -1;`；头文件只有 `<isa.h>`、`<cpu/cpu.h>`、`<readline/...>` 和 `"sdb.h"`。
2. **改后全部改动清单（After）**：
   - 新增头文件（`#L21-L23`）：`<errno.h>`、`<memory/vaddr.h>`、`<memory/paddr.h>`。
   - 修改 `cmd_q`（`#L53-L56`）：返回 `-1` 前设置 `nemu_state.state = NEMU_QUIT;`。
   - 新增 6 个命令 handler 与 3 项表注册：
     - `cmd_si`（`#L58-L80`）：支持缺省 `1` 步与严格正整数 `si N` 校验，调用 `cpu_exec(n)`。
     - `cmd_info`（`#L82-L97`）：严格校验仅 1 个参数，分发 `"r" -> isa_reg_display()` 与 `"w" -> wp_display()`。
     - `cmd_x`（`#L99-L133`）：解析 `N`（正整数）和任意表达式 `EXPR`（`strtok(NULL, "")`），循环按 4 字节步进扫描，每次调用 `vaddr_read(addr, 4)` 前先检验 `in_pmem(addr) && in_pmem(addr + 3)`。
     - `cmd_p`（`#L135-L150`）：判空后调用 `expr(args, &success)`，成功打印 `%u\n`。
     - `cmd_w`（`#L152-L155`）& `cmd_d`（`#L157-L174`）：分别委派给 `wp_create(args)` 与严格校验 `[0, INT32_MAX]` 序号的 `wp_delete((int)no)`。
     - `cmd_table[]`（`#L178-L192`）：新增 `si`、`info`、`x`、`p`、`w`、`d` 六项及帮助文案。
3. **逐段逻辑与含义**：
   - **为什么所有整数参数都不使用 `atoi`/`sscanf`，而全部使用 `strtol` + `errno` + `endptr`？**（`#L68-L74`、`#L107-L113`、`#L164-L170`）：`atoi("abc")` 会静默返回 `0`（无法区分是数字 0 还是乱码），`atoi("12abc")` 会偷偷吃掉前面 `12` 当作合法，`sscanf` 遇大数溢出是未定义行为。用 `strtol(arg, &endptr, 10)` 时，只要检查 `errno != 0`（溢出）、`endptr == arg`（完全没读出数字）、`*endptr != '\0'`（数字后面挂了垃圾后缀），就能把一切畸形参数拦截干净。
   - **为什么 `cmd_x` 写 `if (!in_pmem(addr) || !in_pmem(addr + 3))`？**（`#L123`）：`vaddr_read(addr, 4)` 要一次读取 `addr, addr+1, addr+2, addr+3` 连续 4 个字节。只检查首地址 `addr` 时，如果 `addr = 0x87ffffff`（物理内存最后一个字节），首字节在界内、后 3 字节却踩出边界，仍会在底层触发 `panic`。检查首尾两字节确保整整 4 字节全部落在 `[0x80000000, 0x87ffffff]` 内（注：对于更极端的 `MBASE = 0` 情况下的 `addr + 3` 回绕边界，已在 `devlog.md` 差异审计中登记为后续可增强项）。
4. **反事实检验**：若把 `cmd_x` 的 `strtok(NULL, "")` 误写成 `strtok(NULL, " ")`，输入 `x 4 $t0 + 4` 时只会求值 `$t0` 并丢弃 `+ 4`；若删掉 `in_pmem` 守卫，输入非法内存地址会导致 NEMU 直接触发 `panic` 退出。

---

### 文件 4：`nemu/src/monitor/sdb/expr.c`（360 行）

1. **改前原貌（Before）**：仅定义 `TK_NOTYPE`/`TK_EQ` 两个枚举和 3 条占位正则、`tokens[32]`、`make_token` 到 `switch` 处直接 `TODO()`、`expr()` 结尾直接 `TODO()`。
2. **改后完整结构与精确行号清单（After）**：
   - 头文件增加 `<errno.h>`、`<memory/vaddr.h>`、`<memory/paddr.h>`（`#L21-L23`）。
   - Token 枚举扩展为 10 类（`#L25-L35`）：新增 `TK_NEQ`, `TK_AND`, `TK_DEC`, `TK_HEX`, `TK_REG`, `TK_NEG`, `TK_DEREF`。
   - `rules[]` 扩展为 13 条规则（`#L37-L54`），`TK_HEX`（`#L51`）严格先于 `TK_DEC`（`#L52`）。
   - `tokens[65536]`（`#L83`）：容量由 `32` 扩容至 `65536` 槽。
   - `make_token(char *e)`（`#L86-L143`）：识别 Token 后跳过 `TK_NOTYPE`，做 `nr_token >= 65536` 防溢出与 `substr_len >= 32` 防截断，复制字面串到 `tokens[nr_token].str`。
   - `check_parentheses(int p, int q)`（`#L145-L167`）：深度计数器过滤 `(1+2)*(3+4)` 等假包围。
   - `op_precedence(int type)`（`#L169-L188`）：定义 5 级运算符优先级表。
   - `find_dominant_op(int p, int q, bool *success)`（`#L190-L231`）：核心主算符定位，核心区分单/双目结合性（`#L214-L222`）：
     ```c
     int prec = op_precedence(t);
     if (t == TK_NEG || t == TK_DEREF) {
       if (prec < min_prec) {   // 单目右结合：严禁被同级右边的单目算符覆盖，保留最左！
         min_prec = prec;
         op = i;
       }
     } else if (prec > 0 && prec <= min_prec) { // 双目左结合：同级时覆盖，取最右！
       min_prec = prec;
       op = i;
     }
     ```
   - `eval(int p, int q, bool *success)`（`#L233-L333`）：处理原子项（十/十六进制 overflow 检验 + `$reg` 查询）、括号剥离、单目 `-` / `*`（要求 `op == p` + `in_pmem` 防越界）、`TK_AND` 短路（`#L292-L305`）及常规双目运算（`/` 除零拦截 `#L320-L326`）。
   - `is_value_token(int type)` 与 `expr(char *e, bool *success)`（`#L335-L360`）：词法切分 -> 空式检查 -> 单双目预处理扫描（`#L350-L356`）-> 调用 `eval(0, nr_token - 1, success)`。
3. **逐段逻辑与含义**：
   - **为什么把 `tokens[32]` 改成 `tokens[65536]` 且强制检查下标上限？**（`#L83, #L109`）：原框架 `tokens[32]` 连一条几十个字符的随机表达式都装不下，极易导致数组越界写坏相邻静态全局变量；扩到 `65536` 并加显式上界保护后，面对上万字符长式也不会内存破坏。
   - **为什么单目分支还要加判 `if (op != p)`？**（`#L264, #L276`）：理论上单目算符优先级最高，当它成为当前子式主算符时，整个子式必须由它起始向右展开（如 `--1`、`*0x80000000`）。若在非法输入下出现某单目算符成为主算符且 `op != p`，意味着主算符左侧残留了无法归约的无效 Token，此时必须立刻置 `*success = false` 报错，防止静默丢弃左侧区间导致错误计算。
4. **反事实检验**：若把第 215 行 `prec < min_prec` 误写成 `prec <= min_prec`，面对 `-*0x80000000` 时 `op` 会变成右边的 `*`，进入 `op != p` 报错；若把第 219 行 `prec <= min_prec` 误写成 `prec < min_prec`，`10 - 3 - 2` 会按 `10 - (3 - 2)` 错算成 `9`；若删掉第 292 行单独的 `TK_AND` 分支，`0 && (1 / 0)` 会触发除零报错。

---

### 文件 5：`nemu/src/monitor/sdb/watchpoint.c`（151 行）

1. **改前原貌（Before）**：仅定义了带 `NO` 和 `next` 的 `WP` 结构体（中间留 `/* TODO: Add more members if necessary */`）、`wp_pool[32]`、`head`/`free_` 以及 `init_wp_pool()`，底部留 `/* TODO: Implement the functionality of watchpoint */`。
2. **改后全部改动清单（After）**：
   - 扩展 `WP` 结构体（`#L24-L25`）：增加 `char expr[256];`（保存原始表达式字符串）和 `word_t val;`（保存上一次求值结果）。
   - 静态私有池分配与回收（`#L42-L77`）：`static WP *new_wp()` 从 `free_` 头部摘节点并头插进 `head`；`static void free_wp(WP *wp)` 从 `head`（区分头节点和中间/尾节点）摘除后头插还回 `free_`。
   - 4 个公共业务函数（`#L79-L151`）：
     - `wp_create(char *e)`（`#L79-L105`）：先全部校验（非空、长度 `< 256`、`expr` 成功算出初值）再 `new_wp()` 申请节点（保证出错时不污染空闲池），记录 `strcpy(wp->expr, e)` 和 `wp->val = val`。
     - `wp_delete(int no)`（`#L107-L117`）：按 `NO` 扫描 `head`，找到后调 `free_wp(p)` 并立即 `return`。
     - `wp_display(void)`（`#L119-L129`）：表头对齐输出 `NO`、`Value(Dec)`、`Value(Hex)`、`Expr`。
     - `wp_check(void)`（`#L131-L151`）：遍历全表逐一重算，遇到变化时打印新旧对比、更新 `p->val` 并置 `triggered = true`，**扫完整个链表后才统一返回 `triggered`**。
3. **逐段逻辑与含义**：
   - **`wp_create` 的“先校验后分配”顺序原则**：如果先调用 `new_wp()` 申请节点再去执行 `expr(e, &success)`，当输入语法错误的表达式时，`new_wp()` 分配出的槽位会残留在 `head` 链表中形成槽位泄漏（否则还需补充失败回滚释放分支）。将所有参数与语法校验前置在 `new_wp()` 之前，确保写入活跃链表 `head` 的节点 100% 有效。
   - **`wp_delete` 找到后立刻 `return` 的指针安全**：在 `for (WP *p = head; p != NULL; p = p->next)` 里调用 `free_wp(p)` 后，`p->next` 会立刻被改成指向空闲链里的下一个节点！因为随即就执行 `return;`，不会再访问被篡改后的 `p->next`，从而天然避开了“遍历链表时修改当前节点 `next` 指针导致跑飞”的经典 C 语言缺陷。
   - **`wp_check` 遍历全表而不早退**：假设同一条指令同时让 0 号（`w $pc`）和 1 号（`w *0x80000010`）发生变化，如果见到第 1 个变化就直接 `return true`，第 2 个监视点会漏报并且它的旧值 `p->val` 没刷新，下一拍指令还会连累误报。坚持扫完整个链表把所有变化一次播报并更新 `p->val`，才能保证状态严格同步。
4. **反事实检验**：若删掉 `free_wp()` 中 `head == wp`（删头节点）的特判，删除最近创建的监视点时 `head` 仍指着已归还进 `free_` 的节点，直接把两条链表粘串；若删掉 `p->val = new_val;`，后续每条指令即使不再改写该地址也会因为旧值没刷新而反复误暂停。

---

### 文件 6：`nemu/src/cpu/cpu-exec.c`（134 行）

1. **改前原貌（Before）**：`trace_and_difftest()` 只有 `CONFIG_ITRACE_COND`、`g_print_step` 和 `IFDEF(CONFIG_DIFFTEST, ...)` 三行，没有监视点相关代码。
2. **改后代码清单（After，`cpu-exec.c:34, 42-46`）**：
   ```c
   bool wp_check(void);
   ...
   static void trace_and_difftest(Decode *_this, vaddr_t dnpc) {
   ...
   #ifdef CONFIG_WATCHPOINT
     if (wp_check() && nemu_state.state == NEMU_RUNNING) {
       nemu_state.state = NEMU_STOP;
     }
   #endif
   }
   ```
3. **逐段逻辑与含义**：`execute()` 循环每执行完 1 条 `exec_once()` 就走进 `trace_and_difftest()`，然后判断 `if (nemu_state.state != NEMU_RUNNING) break;`（`#L86`）。因此把 `wp_check()` 挂在这里，刚好卡在“每拍指令刚刚写回生效、下一拍取指还没开始之前”，一发现监视点跳变就把 `state` 踩成 `NEMU_STOP`，下一行 `break;` 当场停住执行循环，把 `(nemu)` 控制台还给开发者。同时通过 `nemu_state.state == NEMU_RUNNING` 保护 `ebreak` 写下的 `NEMU_END` 不被覆写。
4. **反事实检验**：如果把这段钩子删掉或条件写成无 `&& nemu_state.state == NEMU_RUNNING`，前者会让所有监视点设上去形同虚设、永远不停；后者会在程序 `ebreak` 结束的瞬间被 `w $pc` 劫持状态，破坏 `HIT GOOD TRAP` 收尾逻辑。

---

### 文件 7：`nemu/Kconfig`（223 行）

1. **改前原貌（Before）**：`menu "Testing and Debugging"` 下只有 `TRACE`、`TRACE_START`、`TRACE_END`、`ITRACE`、`ITRACE_COND` 与 `DIFFTEST`。
2. **改后代码清单（After，`Kconfig:154-159`）**：
   ```kconfig
   config WATCHPOINT
     bool "Enable watchpoint"
     default y
     help
       Enable watchpoint support in SDB.
       Disabling this option removes watchpoint scanning overhead after every instruction.
   ```
3. **逐段逻辑与含义**：向配置树注册布尔开关 `WATCHPOINT`，默认开启 `y` 以保证 PA1 调试能力开箱即用；当需要冲刺高性能运行大负载时，可在配置里关闭并自动同步进 `include/generated/autoconf.h`，彻底关掉 `cpu-exec.c` 中的每拍遍历检查。
4. **反事实检验**：如果没在 `Kconfig` 里定义 `WATCHPOINT`，即便在 `.config` 里手写 `CONFIG_WATCHPOINT=y` 也会在下次执行 `conf` 同步配置时被当成未知废弃宏直接删掉。

---

### 文件 8：`nemu/tools/gen-expr/gen-expr.c`（141 行）

1. **改前原貌（Before）**：只声明了 `buf[65536]` 和 `code_buf`，`gen_rand_expr()` 函数体只有一行 `buf[0] = '\0';`，`main` 里用危险的 `sprintf` 拼接 `code_buf`、调用无参数 `gcc`、按有符号 `%d` 读结果且未校验 `pclose` 状态。
2. **改后全部改动清单（After）**：
   - 新增双缓冲支持（`#L25, #L28, #L42-L45`）：`c_buf[65536]` + `c_buf_len`，以及原子对齐追加函数 `append_both(nemu_str, c_str)`。
   - 修改常量模板（`#L30-L36`）：`code_format` 加 `static const char *`，消除 C++ 风格字符串常量的隐式转换警告。
   - 新增随机语法树构造器（`#L38-L106`）：`choose(n)`、`gen_spaces()`（1/3 概率插入空格）、`gen_num()`（同步给 `buf` 写 `"%u"`，给 `c_buf` 写 `"%uu"`）、`gen_rand_op()`（覆盖 `+ - * /`）、`gen_rand_expr_rec(int depth)`（深度 `>= 8` 或 `buf_len > 1000` 强制收敛为数字，避免递归爆栈或超长溢出缓冲）。
   - 加固 `main()` 过滤环（`#L108-L141`）：用 `snprintf` 替换 `sprintf`；改用 `gcc -Werror=div-by-zero /tmp/.code.c -o /tmp/.expr 2>/dev/null` 拦截编译期除零；改用 `unsigned` + `"%u"` 无符号读取，并同时校验 `ret != 1 || status != 0`（`status = pclose(fp)`）把运行期除以 0 引发 `SIGFPE` 崩溃的废式子干净筛掉。
3. **逐段逻辑与含义**：
   - **为什么必须保证 `depth >= 8 || buf_len > 1000` 强制停止展开？**：在语法递归中，如果 `choose(3)` 每次恰好都选到二元展开分支 `E op E`，生成式长度会按 $2^d$ 指数级爆炸，既容易撑爆 `buf[65536]`，也容易把栈或后续 NEMU Token 数组撑满。设好深度与长度双重刹车线，生成的表达式既有复杂嵌套又绝对可控。
   - **为什么要判 `status = pclose(fp); if (ret != 1 || status != 0) continue;`？**：运行期除零发生时，子进程被内核 `SIGFPE` 杀死，标准输出什么都没来得及打印，同时 `pclose()` 返回非零退出状态。同时判 `ret` 和 `status` 能避免把未定义输出或乱码印出来污染真值样本集。
4. **反事实检验**：如果去掉 `gen_num()` 中的 `u` 后缀且输入碰到大无符号数运算，GCC 会按有符号 `int` 溢出处理（UB），优化器下可能算得与 NEMU `uint32_t` 完全不一致；如果去掉 `buf_len > 1000` 防护或放行 `status != 0`，生成器会输出残缺空值或偶发卡死。

---

### 文件 9：`nemu/Makefile`（71 行）

1. **改前原貌（Before）**：仅到 `include $(NEMU_HOME)/scripts/native.mk` 为止，没有代码量统计目标。
2. **改后代码清单（After，`Makefile:66-71`）**：
   ```makefile
   .PHONY: count
   count:
   	@echo "Total lines (src + include):"
   	@find src include -name "*.c" -o -name "*.h" | xargs cat | wc -l
   	@echo "Non-empty lines (src + include):"
   	@find src include -name "*.c" -o -name "*.h" | xargs cat | grep -v '^[[:space:]]*$$' | wc -l
   ```
3. **逐段逻辑与含义**：声明 `.PHONY: count` 伪目标防止目录下若出现同名 `count` 文件导致 Make 拒绝执行；统计 `src` 与 `include` 下所有 `.c`/`.h` 文件的总行数（`wc -l`）和过滤纯空白行后的非空行数（`grep -v '^[[:space:]]*$$'`），用于量化每个阶段的工程代码增长规模。
4. **反事实检验**：若省略 `.PHONY: count`，目录中一旦存在名为 `count` 的文件，敲 `make count` 只会提示 `'count' is up to date`；另注 `include/` 下含 Kconfig 自动生成的 `include/generated/autoconf.h` 等（已归入 `devlog.md` 第六章差异审计，供后续按需加 `-prune` 精细排除）。

---

## 六、实战使用与调试指南（User Guide）

### 6.1 SDB 全部命令速查表

| 命令 | 参数格式 | 作用 | 典型示例 |
| --- | --- | --- | --- |
| `help` | `help [CMD]` | 打印全部命令说明或指定命令用法 | `help w` |
| `c` | `c` | 从当前 `pc` 一直执行到程序结束或撞上监视点 | `c` |
| `si` | `si [N]` | 单步执行 `N` 条指令（缺省 1 条；`N < 10` 时印汇编） | `si`、`si 3` |
| `info` | `info r \| info w` | 打印全部 32 个 GPR + `pc`，或查看所有活跃监视点 | `info r`、`info w` |
| `x` | `x N EXPR` | 以 `EXPR` 的值为起始地址，连续打印 `N` 个 4 字节字（十六进制） | `x 5 0x80000000`、`x 2 $t0 + 16` |
| `p` | `p EXPR` | 按 32 位无符号规则计算调试表达式并输出十进制结果 | `p *0x80000010`、`p $pc == 0x80000008` |
| `w` | `w EXPR` | 新增监视点，当 `EXPR` 的值发生变化时自动暂停 NEMU | `w *0x80000010`、`w $pc == 0x8000000c` |
| `d` | `d N` | 删除并回收编号为 `N` 的监视点，释放槽位供后续复用 | `d 0` |
| `q` | `q` | 正常退出 NEMU（进程退出码返回 `0`） | `q` |

### 6.2 高频陷阱与排障提示

1. **十六进制地址必须加 `0x` 前缀**：`expr.c` 严格按 C 语法区分十进制 `[0-9]+` 与十六进制 `0[xX][0-9a-fA-F]+`。输入 `p *80000000` 会把 `80000000` 当十进制数处理（对应十六进制 `0x04c4b400`），立刻被 `in_pmem` 守卫拦截并提示 `Address 0x04c4b400 is out of physical memory bounds`；正确写法是 **`p *0x80000000`**。
2. **必须在 `nemu/` 目录下启动可执行文件**：`src/utils/disasm.c` 加载反汇编库 `tools/capstone/repo/libcapstone.so.5` 使用相对工作目录路径，从父目录直接执行 `./nemu/build/...` 会报 `dlopen` 断言失败。
3. **带空格的参数命令不要丢括号/引号混淆**：`x 4 $t0 + 16` 已支持在 `EXPR` 中包含空格，直接自然书写即可。

### 6.3 一分钟端到端实操剧本（内置 4 指令靶标验证）

在项目沙箱进入 `/workspace/ysyx-workbench/nemu` 后执行：

```bash
# 1. 编译 NEMU 并查看代码规模
make -j4
make count

# 2. 启动交互式 SDB（依次观察初始内存 -> 下内存监视点 -> 捕获 sb 改写 -> 恢复跑到 GOOD TRAP -> 退出）
./build/riscv32-nemu-interpreter
```

在 `(nemu)` 提示符下依次敲入：
```text
(nemu) x 5 0x80000000       # 看 0x80000010 初始为 0xdeadbeef
(nemu) w *0x80000010        # 设内存写入监视点，报告编号 0 与初值 3735928559 (0xdeadbeef)
(nemu) info w               # 查看当前监视点表
(nemu) c                    # 全速运行，在执行完第 2 条 sb zero, 16(t0) 后瞬间停在 pc=0x80000008！
                            # 输出 Old value = 0xdeadbeef -> New value = 0xdeadbe00
(nemu) x 1 0x80000010       # 二次确认内存中低字节 ef 已被改写为 00
(nemu) c                    # 继续运行至 ebreak 正常打印 HIT GOOD TRAP
(nemu) q                    # 优雅退出，返回码 0
```

批量随机差分回归与 Kconfig 开关切换命令：
```bash
# 生成 100 条随机无符号表达式并与 NEMU 对账
make -C tools/gen-expr
./tools/gen-expr/build/gen-expr 100 > /tmp/pa1_input.txt

# 非交互关闭 / 恢复 CONFIG_WATCHPOINT 后重新编包零警告
sed -i 's/^CONFIG_WATCHPOINT=y/# CONFIG_WATCHPOINT is not set/' .config
./tools/kconfig/build/conf -s --olddefconfig Kconfig && ./tools/kconfig/build/conf -s --syncconfig Kconfig
make -j4
```

---

## 七、工业界原型对标与架构取舍

| PA1 模块 | 工业界真实原型 | 工业原型是怎么做的 | NEMU PA1 保留了什么本质 & 做了什么裁剪 |
| --- | --- | --- | --- |
| **SDB 命令与单步** | **GDB / `ptrace` / JTAG / QEMU Monitor** | 原生 GDB 通过内核 `ptrace` 控制被调进程、用 `EFLAGS.TF` 或写回指令 `ebreak`/`0xcc` 断点中断；QEMU 通过 `gdbstub` TCP 协议与单指令翻译块实现调试 | **保留了**交互命令分发与状态机停启闭环；因为 NEMU 本身就是解释器循环，单步只需调 `cpu_exec(N)`，免去了复杂的跨进程 `ptrace` 和指令覆写 |
| **表达式求值引擎** | **Clang/GCC 编译器前端 / GDB Expr** | 词法分析器 -> AST 抽象语法树 -> 类型检查与语义求值（结合 DWARF 调试信息查变量地址） | **完整保留了**“正则词法切分 -> 上下文单双目消歧 -> 运算符优先级/结合性构造递归下降求值树”的编译器前端经典管线；裁剪了类型系统与符号表 |
| **静态池监视点** | **Linux Slab 空闲链表 + x86 `DR0-DR3` / RISC-V Trigger / QEMU 软 MMU 脏页** | OS 内核 Slab/Free-list 预分配定长对象池实现 O(1) 零碎片分配；真硬件 CPU 利用调试寄存器（x86 4 个 `DR0-DR3`、RISC-V `tdata1-3`）比较地址硬件暂停；QEMU 标记 TLB 脏页触发回调 | **100% 复刻了**工业内核 `free_list` 静态池零动态分配算法；用每指令尾部表达式轮询替换了硬件调试器，换取了**支持任意复合条件表达式**（不止单地址）的灵活性，并用 `Kconfig` 编译期宏解决常态性能损失 |
| **随机差分验证** | **Csmith / RISCV-DV / DiffTest / OSS-Fuzz** | 随机生成合规程序/指令流喂给多个独立实现（如 GCC vs Clang，或硬件 RTL vs Spike 参考模型）比对可观测结果 | **完整落地了** Differential Testing 黄金范式：用宿主 GCC 当 Oracle 自动交叉验算我们手写的表达式解析器，用极少代码实现高强度边界覆盖 |
| **Kconfig 裁切** | **Linux Kernel Kconfig / Zephyr / U-Boot** | 通过 Kconfig 声明依赖树，由构建前端生成 `.config` 与 `autoconf.h`，C 源码用 `#ifdef CONFIG_*` 零成本裁掉未选特性 | **直接复用了** Linux Kconfig 原版基础设施工具链与条件编译哲学 |
| **行统计与构建** | **GNU Make / CMake / Bazel / CI 度量钩子** | `.PHONY` 伪目标管理构建、统计与回归检查流水线 | 用极简 `.PHONY: count` 建立了量化代码增量基线 |

---

## 八、验证体系、量化基线与演进账本（Changelog）

### 8.1 正式工程（`e502583`）实测验收汇总

| 验证项 | 验证范围与方法 | 实测结果 | 沙盒 / 命令证据 |
| --- | --- | --- | --- |
| **构建与静态警告** | `CONFIG_WATCHPOINT=y` 与 `CONFIG_WATCHPOINT=n` 双状态全量编译（含 `-O2 -Wall -Werror`） | **全部 0 警告编译通过** | `studylab-ysyx-20261205T224318-4f5580b6` |
| **SDB 基础命令 & 状态机** | `-b` 批处理、`q` 退出码、`si`/`si N`/`info r`/`x N EXPR` 及各类缺参/越界/畸形数字负向测试 | **全部通过（进程退出码 0，越界零崩溃）** | `studylab-ysyx-20261202T172708-642b8ab3` |
| **表达式引擎全能力** | 括号/假括号、左右结合性、负数溢出、除零、`0x`、`$`/`$0`/`$pc`、`&&` 短路、单目 `-`、`*` 解引用及 `x` 复杂表达式地址 | **全部正负向用例精确符合预期** | `studylab-ysyx-20261204T161215-38981372` 等 |
| **随机差分测试** | 编译并运行 `tools/gen-expr/gen-expr 100`，抽取结果送入 NEMU `p` 逐行比对 | **`100/100 PASS, 0 MISMATCHES`** | `studylab-ysyx-20261205T224427-f2314577` |
| **监视点动态闭环** | 创造 `head -> 2 -> 1 -> 0`、删除 `1` 后新建复用槽位 `1`、`w *0x80000010` 精准停在 `sb` 指令（`0xdeadbeef -> 0xdeadbe00`）、`w $pc` 跨 `ebreak` 保持 `HIT GOOD TRAP` | **全部精确命中，池管理与生命周期零异常** | `223350-af9712df`、`224022-44699dea`、`224318-4f5580b6` |
| **代码规模统计** | 在 `nemu/` 下执行 `make count`（统计 `src + include`） | **总行数 `5,397`，非空行数 `4,655`**（9 修改文件净增 `+636 / -44`） | `studylab-ysyx-20261205T224318-4f5580b6` |

### 8.2 演进账本（Changelog）

| 日期 | 关联提交 | 演进说明 |
| --- | --- | --- |
| `2026-11-30` | 参考仓 `fc97f94` | 讲义任务线完成参考工程 PA1 全套实现，产出专题参考初稿 |
| `2026-12-06` | 正式仓 `e502583` | 正式工程分 6 轮独立完成 PA1 全部功能并验证通过，本设计说明书升格为「正式工程定稿」 |
