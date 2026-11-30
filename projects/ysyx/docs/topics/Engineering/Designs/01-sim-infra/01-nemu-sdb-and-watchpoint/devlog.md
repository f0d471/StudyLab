# NEMU 简易调试器（PA1）—— 完整研发过程纪实（DevLog）

| 属性 | 内容 |
| --- | --- |
| 状态 | **参考工程初稿**（记录讲义任务线在 `ysyx-workbench-ref/nemu` 的完整研发决策与排障实录；正式工程完成后合入正式阶段记录） |
| 关联立项单 | [Todo/D1-D2-编译链与NEMU调试器.md](../../../Todo/D1-D2-编译链与NEMU调试器.md) |
| 姊妹设计篇 | [design.md](design.md) |

---

## 1. 立项与边界

### 1.1 交付目标（Goals）
- 在不触碰正式工程 `ysyx-workbench` 的前提下，于参考仓 `ysyx-workbench-ref/nemu`（`riscv32`）完整落地 PA1 七项任务（PA1-T1 ~ T7）：`q` 优雅退出、`si`/`info r`/`x` 基础命令、支持全套讲义 BNF 与单目负号/指针解引用的表达式求值器、万级用例 `gen-expr` 随机差分验证、32 槽双链表监视点池与 `CONFIG_WATCHPOINT` Kconfig 开关，以及 `Makefile` 代码行数统计目标 `count`。
- 建立常驻工程仓内的自动化正向回归套件 `tests/pa1/check-pa1.sh` 与负向变异自检套件 `tests/pa1/mutate-pa1.sh`。

### 1.2 非目标与刻意简化（Non-Goals & Simplifications）
- **不引入全集 C 算符**：按讲义 KISS 原则，聚焦调试高频使用的算术（`+ - * /`、单目 `-`）、比较与逻辑（`== != &&`）、括号、十进制/十六进制、`$` 寄存器与 `*` 内存解引用；位运算与三目运算符留待后续实际调试需要时按同一优先级表扩展。
- **不在此阶段修改客户指令集**：PA1 保持内置 4 条 RV32 指令镜像（`auipc`、`sb`、`lbu`、`ebreak`），指令集全量扩充归属下一阶段 D3（PA2.1）。

---

## 2. 前期调研与预研探针（Spike）

动工前对 `nemu/` 初始骨架做了四项源码级核查与沙盒探针：

1. **内置客户镜像行为探针（`src/isa/riscv32/init.c`）**：
   核实 `RESET_VECTOR = 0x80000000` 处装载的 5 个 32 位字依次为：`0x00000297` (`auipc t0, 0`)、`0x00028823` (`sb zero, 16(t0)`)、`0x0102c503` (`lbu a0, 16(t0)`)、`0x00100073` (`ebreak`) 及数据字 `0xdeadbeef`（位于 `0x80000010`）。第 2 条指令 `sb` 会将小端序最低字节 `0xef` 改写为 `0x00`，使 `0x80000010` 处的 32 位字由 `0xdeadbeef` 变为 `0xdeadbe00`——这天然构成了一个无需外部 ELF 即可精确检验内存写入监视点（`w *0x80000010`）的黄金测试靶标！
2. **RV32 寄存器名字表不对称发现（`src/isa/riscv32/reg.c`）**：
   源码中 `regs[0]` 写作 `"$0"`（自带 `$` 前缀），而 `regs[1..31]` 写作 `"ra"`, `"sp"`, ..., `"t6"`（不带 `$` 前缀），且 `pc` 不在 `regs[]` 数组中。若词法器剥去首字符 `$` 后直接拿 `"0"` 与 `regs[0]` (`"$0"`) 做 `strcmp`，会导致 `$0` 查找失败！因此 `isa_reg_str2val()` 必须显式兼容 `"0"` / `"$0"` / `"zero"` 以及独立的 `"pc"`。
3. **Capstone 反汇编动态库工作目录约束（`src/utils/disasm.c:36`）**：
   首轮红灯基线运行时，从仓根 `/workspace/ysyx-workbench-ref` 直接执行 `./nemu/build/riscv32-nemu-interpreter` 触发了 `init_disasm: Assertion 'dl_handle' failed`（退出码 134）。定位源码第 36 行发现 `dlopen("tools/capstone/repo/libcapstone.so.5", ...)` 硬编码了相对当前工作目录的路径。测试驱动必须在进入前 `cd "$NEMU_DIR"`。
4. **Kconfig 非交互同步方式核实（`scripts/config.mk`）**：
   注意 `configs/riscv32-am_defconfig` 是将 NEMU 编译到 AM 裸机上的配置（会把 `CONFIG_TARGET_AM` 打开），不能用于宿主机调试器构建。宿主机新增 `Kconfig` 选项后，正确非交互同步命令是 `./tools/kconfig/build/conf -s --olddefconfig Kconfig && ./tools/kconfig/build/conf -s --syncconfig Kconfig`。

---

## 3. 方案权衡与被否决路径

| 决策点 | 采纳方案 | 被否决方案及具体死因 |
| --- | --- | --- |
| **表达式缓冲规模** | 静态数组扩容至 `MAX_TOKENS = 4096`、`MAX_TOKEN_STR = 64` 并做显式上界拦截 | 沿用框架默认的 `tokens[32]`：**死因**：深度 6 的随机生成表达式常含 80~300 个 Token，32 槽会越界踩坏相邻静态区或大面积拒收合法长式 |
| **SDB 内存访问越界处置** | 在 `cmd_x` 与 `expr` 的 `TK_DEREF` 中先校验 `in_pmem(addr)` 与尾字节再调 `vaddr_read` | 直接裸调 `vaddr_read(addr, 4)`：**死因**：`paddr_read` 遇越界直接调 `panic()` 中止进程；用户在调试提示符手滑输错一个指针就会把整个调试会话炸掉 |
| **`gen-expr` 万级用例生成架构** | 200 例合并单文件 + GCC `-fsanitize=integer-divide-by-zero -fsanitize-undefined-trap-on-error` + `sigsetjmp` 逐例捕获隔离 | ① 讲义原始骨架逐条 `system("gcc ...")`：**死因**：10,000 次进程树创建耗时约 14 分钟，严重拖慢回归反馈。<br>② 32 例同批编译遇 `-Werror=div-by-zero` 整批回退单步：**死因**：单式含除零概率约 10%，整批无除零概率仅 $0.9^{32} \approx 3.4\%$，96.6% 批次仍退化回单步编译 |
| **监视点链插入顺序** | 空闲池 `free_` 头插头取 $O(1)$；活跃链 `head` 尾插保序 | 活跃链头插：**死因**：`info w` 打印顺序与用户创建顺序相反，交互体验反直觉；最多 32 节点下尾插遍历成本可忽略 |

---

## 4. 实施推进与中途修正（Pivots）

1. **判据先行红灯验证**：先编写 `tests/pa1/check-pa1.sh` 覆盖 T1~T7 共 28 项断言，在未改动的初始骨架上实跑确认 `q` 返回退出码 `1`、未实现命令返回失败。
2. **核心模块实现与首轮 200 例对拍**：完成 `reg.c`、`sdb.c`、`expr.c`、`watchpoint.c`、`cpu-exec.c` 与 `Kconfig` 后，T1~T3、T5~T7 全部一次通过，但 T4 在 200 例随机差分中出现 `196 / 200`（少输出 4 行）。由此抓出 **Bug #1（`&&` 短路语义缺失）**。
3. **万级用例提速与两轮 Oracle 修正（关键 Pivot）**：
   - **原规划**：将 200 条表达式塞入同一 `main()`，用 `gcc -O0 -w` 编译并靠 `SIGFPE` 信号跳过除零式。
   - **撞上的真实约束（第一层）**：跑完 10,000 例耗时虽降至 28.5 秒，但出现 `9969 / 10000`（31 例被 NEMU 拒判除零而 Oracle 放行）。抽样抓出 `88u / 0x0u`——GCC 前端即便在 `-O0` 下仍对纯常量表达式做常量折叠，`-w` 吞掉警告后直接算出常数而不生成 `divl` 指令，`SIGFPE` 根本不触发。
   - **第一次尝试与第二层更深约束**：给每个字面量加上 `volatile uint32_t z = 0` 偏移 `(z + lit)` 阻止常量折叠，收敛至 `9990 / 10000`，仍剩 **0.1%（10 例）** 漏网！抓取样本全部形如 `9u / (0x9u / 0xfu) && 46u`（除零直接出现在 `&&` 的布尔测试上下文）。根因直指 **C 未定义行为（UB）代数化简**：C 标准规定除零是 UB，GCC 的 `match.pd` 规则假定除数必非零，对无符号数在 `-O0` 下也将布尔判别 `(X / Y) != 0` 代数化简为 `X >= Y`（`9u >= 0u` 恒真，连除法指令都被优化器消除了！）。
   - **最终根治方案**：在纯 C 批量测试桩编译命令启用 `-fsanitize=integer-divide-by-zero -fsanitize-undefined-trap-on-error` 并同时捕获 `SIGILL` 与 `SIGFPE`。GCC C 前端在进入中间表示与 `match.pd` 化简**之前**，直接在每个 `/` 处插入 `if (divisor == 0) __builtin_trap()`，既 100% 保留了原生 C 语法与 `&&` 短路语义，又在 20.5 秒内跑出 **`10000 / 10000` 零误差**！

---

## 5. 缺陷与排障纪实（Bug Postmortems）

### Bug #1：递归求值未实现 `&&` 短路导致死分支除零与空指针解引用误报
- **现象与最小复现**：200 例随机差分中 NEMU 少输出 4 行结果；最小复现输入为 `p 0u && (1u / 0u)`，GCC 输出 `0`，而 NEMU 报错 `Division by zero in expression`。
- **病理根因**：初版 `eval(p, q)` 在定位到双目主算符后，无条件先求值左子树 `val1 = eval(p, op - 1)` **紧接着求值右子树 `val2 = eval(op + 1, q)`**，最后才进入 `switch (op_type)`。这使 `TK_AND` 退化成了及早求值（Eager Evaluation），不仅违背 C 标准 §6.5.13 短路规则，更导致实战中常用的守卫监视点 `w $a0 != 0 && *$a0 == 1` 在 `$a0 == 0` 时强行解引用零地址报错。
- **修复与防呆规律**：在双目求值分支前单独处理 `TK_AND`——若 `lhs == 0` 立即返回 `0`，完全跳过右子树求值。**规律**：实现控制流性质的逻辑算符（`&&`、`||`、`?:`）时，绝不能套用算术算符的「先算左右操作数再分发」模板。

### Bug #2：代码行数统计把 Kconfig 自动生成头文件计入人工增量
- **现象**：首次运行 `make -C nemu count` 显示相对初始提交 `0e7bd5b` 净增 `+582` 行（1,000 例初版），排查发现 `nemu/include/generated/autoconf.h` 与 `nemu/include/config/*.h`（约 330 行自动生成宏头文件，被 `.gitignore` 忽略故不在 `git archive` 基线中）若未排除会污染统计。
- **处置**：在 `Makefile` 的 `COUNT_FILES` 中以 `find -prune` 提前剪枝 `build`、`repo`、`generated`、`config` 目录，确保与 `0e7bd5b` 源码树严格同口径且零磁盘额外遍历。

### Bug #3：独立代码评审抓出的边界隐患（短路语法漏检、地址回绕与 `.gitignore` 通配吞噬）
- **短路右子树语法漏检**：初版 `TK_AND` 在 `lhs == 0` 时直接 `return 0`，导致 `p 0 && (1 + )` 或 `p 0 && $badreg` 未经语法检查即返回 `0`。引入 `eval(p, q, dry_run, ok)`：当 `lhs == 0` 时以 `dry_run = true` 递归扫描右子树，抑制除零与内存读取副作用但保留全部词法/语法校验。
- **四字节跨界与 32 位地址回绕**：若仅测 `in_pmem(addr) && in_pmem(addr + 3)`，在 32 位 `paddr_t` 下 `addr = 0xfffffffe` 会回绕到 `0x00000001`（虽在默认 `0x80000000` 基址下侥幸为假，但若 `MBASE = 0` 则构成真实越界漏洞）。统一改用 `(uint64_t)addr + len - 1 <= PMEM_RIGHT` 的 `in_pmem_range(addr, len)` 并在测试集中显式覆盖 `0x87fffffd` 与 `0xfffffffe`。
- **C Oracle 关系算符有符号整型回退**：在 C 中 `==`/`!=`/`&&` 返回有符号 `int`（`0` 或 `1`），当外接括号取负如 `(1u == 1u) / -(1u == 1u)` 时会触发有符号除法得到 `-1`（转无符号为 `0xffffffff`），与 NEMU 全程 `uint32_t` 语义（`1u / 0xffffffffu == 0`）分叉。修复 `gen-expr` 将括号子表达式显式包裹 `((uint32_t)(...))` 并在测试集固化该回归用例。
- **上游 `nemu/.gitignore` 首行 `*` 规则吞噬 `.sh` 脚本**：`nemu/.gitignore` 采用首行 `*` 白名单模式，未放行 `*.sh`，导致新增 `tests/pa1/*.sh` 默认被 Git 静默忽略。补充 `!*.sh` 白名单使自动化测试脚本随仓受控。

---

## 6. 验收账本与下游交接

### 6.1 PA1.7 必答题核定结论（供正式工程对照）
1. **状态机推演**：`1+2+...+100` 循环程序每条指令唯一确定一次 $(PC, r_1, r_2) \to (PC', r_1', r_2')$ 转移，共经初始化、100 轮累加条件跳转至终止态输出 `5050`。
2. **基础设施时间账**：$500 \times 90\% = 450$ 次调试会话，每次分析 20 条信息；纯靠宿主 GDB 耗时 $450 \times 20 \times 30\text{s} = 270,000\text{s} = 75\text{ 小时}$，引入 SDB（10s/条）后耗时 $25\text{ 小时}$，**净省 50 小时**。
3. **RTFM（RISC-V 手册核查）**：
   - RV32I 基础指令共 **6 种格式**：`R-type`、`I-type`、`S-type`、`B-type`、`U-type`、`J-type`（手册 RV32I §2.2/§2.3）。
   - `LUI`（Load Upper Immediate）语义：将 20 位立即数置于目标寄存器 `rd[31:12]`，低 12 位 `rd[11:0]` 清零（`x[rd] = sext(imm[31:12] << 12)`，RV32I §2.4）。
   - RV32 `mstatus` 寄存器结构（Privileged Spec §3.1.6）：32 位机器模式状态寄存器，核心字段包括全局中断使能 `MIE` (bit 3) / `SIE` (bit 1)、异常前中断使能栈 `MPIE` (bit 7) / `SPIE` (bit 5)、异常前特权级 `MPP[1:0]` (bits 12:11) / `SPP` (bit 8)、存储特权修改 `MPRV` (bit 17)、浮点/扩展脏汇总位 `SD` (bit 31) 等。
4. **代码统计与参考仓归档**：
   - 参考工程提交：`ysyx-workbench-ref` `fc97f94`（运行证据：`logs/ysyx-ref/studylab-ysyx-ref-20261130T083401-f95a3f49.json`）。
   - 正向验收 `make -C nemu pa1-check`：**`29 PASS / 0 FAIL`**（含 10,000 条随机表达式差分 0 误差，全程耗时 `20.05 s`）；负向变异 `mutate-pa1.sh`：**`6 OK / 0 BAD`**（`M1`~`M6`）。
   - `make -C nemu count` 实测当前 `nemu/` C/H 源码总计 `17,713` 行，非空行 `15,554` 行（基线 `0e7bd5b` 为 `14,865` 行，净增 **`+689` 行**）。

### 6.2 留给下游阶段（D3 / D7）的接口与反哺项
- **下游接口就绪**：`trace_and_difftest()` 已按 `ITRACE -> DIFFTEST -> WATCHPOINT` 顺序解耦，D7 接入 Spike/NEMU DiffTest 时零冲突；后续若在调试中需要按位与 `&`、按位或 `|` 或移位运算，只需在 `expr.c` 的 `rules[]` 与 `op_precedence()` 增加优先级层即可无缝扩展。
- **可反哺 `Knowledge/` 的鲜活案例**：本次实测抓到的「GCC `-O0` 下 `(X / Y) != 0 -> X >= Y` 因除零 UB 消掉除法指令」及「UBSan 前端插桩与优化器先后次序」，是 `tutorials/D/01`（C 标准 UB 与编译优化）的绝佳实证素材。
