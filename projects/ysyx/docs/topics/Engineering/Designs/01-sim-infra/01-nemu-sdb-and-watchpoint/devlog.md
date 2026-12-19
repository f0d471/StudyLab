# NEMU 简易调试器（PA1）—— 开发监控与研发复盘纪实（DevLog）

| 属性 | 内容 |
| --- | --- |
| 状态 | **正式工程定稿**（完整记录正式工程 `ysyx-workbench` PA1 全周期 + 参考工程 `ysyx-workbench-ref` 探路过程） |
| 正式工程提交区间 | `a6a400e`（初始骨架） -> `e502583`（`2026-12-06`，9 个文件 `+636 / -44`） |
| 参考工程对照提交 | `ysyx-workbench-ref` 提交 `fc97f94`（`2026-11-30`，含自动化套件 `check-pa1.sh` / `mutate-pa1.sh`） |
| 关联立项单 | [Todo/D1-D2-编译链与NEMU调试器.md](../../../Todo/D1-D2-编译链与NEMU调试器.md) |
| 姊妹设计篇 | [design.md](design.md) |

---

## 一、立项元信息与双仓基线

### 1.1 交付目标（Goals）
1. **双仓隔离推进机制**：先在独立参考仓 `ysyx-workbench-ref` 完成 PA1 全流程验证并归档（提交 `fc97f94`）；正式仓 `ysyx-workbench` 从初始骨架 `a6a400e` 起步，分 6 轮实现全部模块并在 WSL 沙盒 `-Project ysyx` 逐轮验证后完成正式提交（`e502583`，提交者 `f0d471`）。两仓库代码相互隔离、独立演进。
2. **覆盖完整 PA1-T1 ~ T7 任务**：优雅退出 `q`；基础命令 `si`/`info r`/`x`；POSIX 正则 + 递归下降表达式引擎（含 `0x`、`$`/`$0`/`$pc`、`==`/`!=`/`&&` 短路、单目 `-`/`*`）；`gen-expr` 随机差分验证；32 槽静态池监视点（`w`/`info w`/`d`）与 `CONFIG_WATCHPOINT` Kconfig 开关；`Makefile count` 行统计。

### 1.2 非目标与刻意简化（Non-Goals & Simplifications）
- **暂不扩充 RV32I 客户指令集**：本阶段专注把调试基础设施打牢，内置程序保持骨架自带的 4 条指令镜像（指令译码扩充划归 D3 / PA2.1）。
- **暂不做位运算与符号表解析**：聚焦 PA1 高频调试运算集合，不把复杂 C 全集算符和 ELF 调试符号提前塞进来干扰主线节奏。

---

## 二、RTFSC 源码调研与分析

动工修改代码前，沿程序真实执行流对 NEMU 初始骨架（`a6a400e`）进行了源码逐站剖析。以下每站的源码分析与结论构成了 PA1 实现的直接依据：

### 第一站：程序入口与监控初始化链
- **源码分析**：
  - `src/nemu-main.c:23-35`：`main()` 按固定三步执行：调用 `init_monitor(argc, argv)` -> 调用 `engine_start()` -> 返回 `is_exit_status_bad()`。
  - `src/monitor/monitor.c:99-133`：`init_monitor()` 依次初始化各模块：`parse_args` 解析 `-b/-l/-d/-p` 参数 -> `init_rand` -> `init_log` -> `init_mem` -> `init_isa` -> `load_img`（未指定外部 `.bin` 时，第 48 行返回内置镜像约定大小 `4096` 并保留内置镜像）-> `init_difftest` -> **`init_sdb()`**（第 127 行）-> `init_disasm()`（受 `CONFIG_ITRACE` 控制）-> `welcome()`。
  - `src/engine/interpreter/init.c:20-27`：宿主机模式下 `engine_start()` 直接进入 `sdb_mainloop()`。
- **结论**：NEMU 启动后不会自动执行客户程序，而是先通过 `init_sdb()` 完成正则编译与监视点池初始化，随后停留在 `sdb_mainloop()` 交互循环等待输入命令；批处理模式 `-b` 通过 `sdb.c:25` 的 `is_batch_mode` 控制。

### 第二站：内置客户程序黄金靶标（`src/isa/riscv32/init.c:21-43`）
- **源码分析**：在不传入外部镜像启动 NEMU 时，`init_isa()` 通过 `memcpy(guest_to_host(RESET_VECTOR), img, sizeof(img))` 将内置的 5 个 32 位字写入 `0x80000000` 起始物理地址，并设置 `cpu.pc = 0x80000000`、`cpu.gpr[0] = 0`：
  ```text
  0x80000000: 0x00000297   // auipc t0, 0      -> t0 = pc + 0 = 0x80000000
  0x80000004: 0x00028823   // sb    zero, 16(t0)-> 将地址 0x80000010 最低字节改写为 0x00
  0x80000008: 0x0102c503   // lbu   a0, 16(t0) -> 读回 0x80000010 最低字节 (0x00) 到 a0，作为退出码
  0x8000000c: 0x00100073   // ebreak           -> 触发 nemu_trap，状态切为 NEMU_END
  0x80000010: 0xdeadbeef   // 数据字           -> 初始为 0xdeadbeef，执行第 2 条指令后变成 0xdeadbe00
  ```
- **结论**：内置程序天然构成验证内存写入监视点的标准测试靶标。无需额外编译外部测试镜像，只需设置 `w *0x80000010` 并运行 `c`，NEMU 理应在执行完第 2 条指令 `0x80000004` 后、下一拍 `pc = 0x80000008` 处触发暂停，且旧值 `0xdeadbeef` 跳变为 `0xdeadbe00`。

### 第三站：物理内存映射与越界保护机制（`include/memory/paddr.h:21-32`, `src/memory/paddr.c:24-64`）
- **源码分析**：
  - `pmem` 为宿主机静态全局字节数组，长度 `CONFIG_MSIZE = 0x8000000`（128 MiB，`paddr.c:24`）。
  - 客户物理地址 `[0x80000000, 0x87ffffff]` 与宿主指针间通过基址偏移转换：`guest_to_host(paddr) = pmem + paddr - CONFIG_MBASE`（`paddr.c:27`）。
  - 范围判定函数 `in_pmem(paddr_t addr)` 采用无符号减法比较：`return addr - CONFIG_MBASE < CONFIG_MSIZE;`（`paddr.h:31`）。
  - 当底层 `paddr_read(addr, len)` 发现 `in_pmem(addr)` 为假且未启用对应外设 MMIO 时，会直接调用 `out_of_bound(addr) -> panic(...)`（`paddr.c:56`）终止进程。
- **结论**：SDB 的 `x` 命令与表达式 `*addr` 解引用不能直接调用 `vaddr_read(addr, 4)`，必须在调用前先行校验 `in_pmem()` 拦截越界地址，防止调试输入拼写错误导致整个模拟会话意外退出。

### 第四站：直接输入 `q` 退出返回非零状态码的根因（`src/utils/state.c:18-24` & `sdb.c:48-51`）
- **源码分析**：
  - `state.c:18` 定义 `NEMUState nemu_state = { .state = NEMU_STOP };`；
  - `state.c:20-24` 中 `is_exit_status_bad()` 计算 `good = (nemu_state.state == NEMU_END && nemu_state.halt_ret == 0) || (nemu_state.state == NEMU_QUIT); return !good;`；
  - `sdb.c` 原骨架中的 `cmd_q` 仅包含 `return -1;`。
- **结论**：启动初始状态为 `NEMU_STOP`，直接输入 `q` 时原 `cmd_q` 未将 `nemu_state.state` 更新为 `NEMU_QUIT` 即返回 `main()`，导致 `is_exit_status_bad()` 返回 `1`。修复方式是在 `cmd_q` 返回 `-1` 前设置 `nemu_state.state = NEMU_QUIT;`。

### 第五站：RV32 寄存器定义的不对称性（`src/isa/riscv32/reg.c:19-31`）
- **源码分析**：
  ```c
  const char *regs[] = {
    "$0", "ra", "sp", "gp", "tp", "t0", "t1", "t2", ...
  };
  ```
- **结论**：`regs[0]` 的字符串自带 `$` 前缀（`"$0"`），而 `regs[1..31]` 均为纯 ABI 名称且 `cpu.pc` 不在 `regs[]` 数组中。因此 `isa_reg_str2val(s, success)` 在剥除词法前缀 `$` 后，必须对 `"pc"`、`"0"`、`"zero"` 进行显式判断，不能仅遍历比对 `regs[i]`。

### 第六站：执行循环、单步打印开关与 Capstone 目录依赖（`src/cpu/cpu-exec.c:26-134`, `src/utils/disasm.c:36`）
- **源码分析**：
  - `cpu-exec.c:107`：`g_print_step = (n < MAX_INST_TO_PRINT);`（`MAX_INST_TO_PRINT = 10`），仅当步进数小于 10（如 `si` 或 `si 5`）时输出反汇编，执行 `c`（参数 `-1` 转无符号为 `UINT64_MAX`）不输出逐条反汇编。
  - `cpu-exec.c:36-47`：`trace_and_difftest()` 位于每执行 1 条 `exec_once()` 之后、`if (nemu_state.state != NEMU_RUNNING) break;` 检查之前。
  - `cpu-exec.c:122-133`：循环结束时若状态仍为 `NEMU_RUNNING`，`cpu_exec` 会将其切回 `NEMU_STOP`。
  - `src/utils/disasm.c:36`：`dlopen("tools/capstone/repo/libcapstone.so.5", ...)` 硬编码了相对当前工作目录的路径。
- **结论**：`trace_and_difftest()` 尾部是接入 `CONFIG_WATCHPOINT` 检查的精确卡位；运行或测试 `riscv32-nemu-interpreter` 时当前工作目录必须置于 `nemu/` 内。

---

## 三、架构决策记录（ADR）

| 编号 | 决策主题 | 背景约束 | 备选方案 | 最终拍板与否决理由 | 影响范围 |
| --- | --- | --- | --- | --- | --- |
| **ADR-01** | Token 数组扩容规模 | 原骨架 `tokens[32]` 过小，随机生成表达式常达上百个 Token，不扩容必定数组溢出或大量拒收合法长式 | A. `malloc`/`realloc` 动态数组<br>B. 扩大静态定长数组（参考版 `4096`，正式版 `65536`） | **选定 B**。`gen-expr` 单个表达式在 `buf[65536]` 内顶多几万个字符，静态数组零堆管理心智负担，加 `nr_token >= ARRLEN(tokens)` 防溢出即可；动态分配对固定调试工具属于过度设计 | `expr.c:83, 109` |
| **ADR-02** | SDB 读内存越界保护 | 在命令中输 `x 4 0x0` 或少写 `0x` 输入 `p *80000000` 时，直接调底层 `vaddr_read` 会进 `out_of_bound -> panic` 终止调试会话 | A. 修改 `paddr.c` 把越界从 `panic` 改为返回错误码<br>B. 保持 `paddr.c` 对客户程序严格语义不变，仅在 `sdb.c` / `expr.c` 调 `vaddr_read` 前先调 `in_pmem` | **选定 B**。A 方案会破坏后续 CPU 非法访存异常捕捉机制；B 方案在调试接口边界拦截无效输入并保留当前调试现场 | `sdb.c:123`、`expr.c:284` |
| **ADR-03** | `TK_AND` 求值顺序 | 常见监视点写作 `$t0 != 0 && *$t0 == 1`；若沿用双目通用分支先求 `val1` 和 `val2`，`$t0 == 0` 时右边强行解引用 `0x0` 会报错 | A. 通用双目分支（先算左右再 `val1 && val2`）<br>B. `TK_AND` 在算 `val2` 前单独提前短路判断 | **选定 B**。严格遵循 C99/C11 §6.5.13 短路契约（左假不算右），使空指针守卫条件表达式可用 | `expr.c:292-305` |
| **ADR-04** | 监视点存储管理 | 监视点上限 `NR_WP = 32`，需要频密创建、按号删除、全表遍历 | A. 每次 `w`/`d` 调用 `malloc`/`free`<br>B. 编译期静态数组 `wp_pool[32]` + 两条单链表（`head` / `free_`） | **选定 B**。100% 避免系统堆碎片、分配失败和释放遗漏；全员静态区零运行时风险，且可按 `NO` O(1) 头插/头取分配归还 | `watchpoint.c:28-77` |
| **ADR-05** | 活跃链表 `head` 插入位置 | `new_wp()` 把空闲槽挂进 `head` 链时，可以头插也可尾插 | A. **头插法**（正式版 `e502583`）<br>B. **尾插法**（参考版 `fc97f94`） | **正式版采用 A（头插）**：代码仅 2 行、O(1) 无指针遍历，适合教学清晰落地；代价是 `info w` 按最新创建在前的逆序输出（`2 -> 1 -> 0`），功能完全等价，日后有展示序需求可随时改为尾插 | `watchpoint.c:51-52` |
| **ADR-06** | `gen-expr` 除零过滤架构 | 生成表达式必须过滤编译期/运行期除零，同时对齐 NEMU 32 位无符号算术 | A. **双缓冲 `buf`/`c_buf` + 逐条 `gcc -Werror=div-by-zero` + `pclose` 状态校验**（正式版，100 例）<br>B. **200 例批编译 + UBSan 除零陷阱 + `sigsetjmp`**（参考版，10,000 例） | **正式版采用 A**：代码结构简单直观（141 行），零 GCC 信号黑魔法依赖，100 例回归秒级完成；参考版保留 B 用于大吞吐万级压力压测（详见第六章差异审计） | `tools/gen-expr/gen-expr.c` |

---

## 四、分阶段开发与验证时间线

下面逐轮记录参考探路与正式仓提交之前的全部代码变更与沙盒验证记录（所有日志位于 `StudyLab/logs/ysyx/` 或 `StudyLab/logs/ysyx-ref/`）：

| 阶段 / 轮次 | 日期 | 仓库 / 改动者 | 改动内容与验证流程 | 沙盒验证证据（`runId` / 结果） |
| --- | --- | --- | --- | --- |
| **阶段 0：参考线探路** | `2026-11-30` | `ysyx-workbench-ref` | 完成 PA1-T1~T7 实现，编写 `check-pa1.sh`（29 项）与 `mutate-pa1.sh`（6 项），排查出 Capstone 目录、`&&` 短路、GCC UB 优化等约束并提交 `fc97f94` | `studylab-ysyx-ref-20261130T083401-f95a3f49.json`（29 PASS / 0 FAIL，10,000 用例 0 误差，20.05s） |
| **正式 Round 1** | `2026-12-02` | `ysyx-workbench` (`f0d471`) | 实现 PA1-T1：在 `sdb.c` 的 `cmd_q` 中补齐 `nemu_state.state = NEMU_QUIT;` | 沙盒交互执行 `q` 验证进程退出码为 `0` |
| **正式 Round 2** | `2026-12-02` | `ysyx-workbench` (`f0d471`) | 实现 PA1-T2：补齐 `reg.c` 的 `isa_reg_display()`；在 `sdb.c` 新增 `cmd_si`、`cmd_info`、`cmd_x` 并校验 `strtol` + `in_pmem` 保护 | `studylab-ysyx-20261202T172708-642b8ab3`（exit=0：`-b` 批处理 + `x 5`/`si`/`info r`/全部非法参数与越界地址均过） |
| **正式 Round 3** | `2026-12-02 ~ 12-03` | `ysyx-workbench` (`f0d471`) | 分步实现 PA1-T3 表达式引擎：正则 `make_token` -> `check_parentheses` 假括号排除 -> `op_precedence` + `find_dominant_op` 左结合覆盖 -> `eval` 与 `cmd_p`。中途经历一次 `expr.c` 括号/边界编译失败后随即修复通过 | 初版词法验证 `20261202T211639-8168846a`、`20261202T222810-7c974ff6`；括号修通 `20261203T171304-d6275b62`；全算术正负用例汇总过 `20261203T172409-88e4197b` |
| **正式 Round 4** | `2026-12-03` | `ysyx-workbench` (`f0d471`) | 完成 `tools/gen-expr/gen-expr.c`（双缓冲 `buf`/`c_buf`、深度/长度限制、`gcc -Werror=div-by-zero` 与 `pclose` 双重除零过滤） | `studylab-ysyx-20261203T172409-88e4197b`（100 例随机表达式与 NEMU `p` 差分 **`100/100 PASS, 0 MISMATCHES`**） |
| **正式 Round 5** | `2026-12-04` | `ysyx-workbench` (`f0d471`) | 分 3 步扩充：5.1 实现 `TK_HEX`/`TK_REG`/`==`/`!=`/`&&` 短路 + `isa_reg_str2val`；5.2 实现上下文消歧与单目 `-` (`TK_NEG`)；5.3 实现内存解引用 `*` (`TK_DEREF`) 并升级 `cmd_x` 支持任意 `EXPR`（`strtok(NULL, "")`） | `20261204T094936-7ee16bf2`（十六进制/寄存器/短路 `0 && (1/0)`）、`20261204T132303-9c27b0e5`（`--1` 等单目负号）、`20261204T161215-38981372`（`*` 与 `x` 升级全绿 0 警告） |
| **正式 Round 6** | `2026-12-05 ~ 12-06` | `ysyx-workbench` (`f0d471`) | 分 5 步完成 PA1-T6/T7：`watchpoint.c`+`sdb.h` -> `sdb.c` 接 `w`/`info w`/`d` -> `Kconfig`+`cpu-exec.c` 挂载 -> 同步 `.config`/`autoconf.h` 跑通实时暂停 -> 新增 `Makefile count`；最终校验工作区并提交 `e502583` | `fc3463c3`（监视点池编译）、`af9712df`（`head->2->1->0` 增删复用）、`44699dea`（`w *0x80000010` 精准捕获 `sb` 改写）、`4f5580b6`（`count` 与双态编译 + `w $pc` 跨 `ebreak`）、`f2314577`（修复测试解析器后终版 `gen-expr` **100/100 PASS**） |

---

## 五、完整缺陷与排障尸检档案（Bug Postmortems）

### A 组：正式工程实战与验证排障记录

#### Bug F1：终端输入 `p *80000000` 触发 `Address 0x04c4b400 is out of physical memory bounds`
- **现象与最小复现**：交互输入 `p *80000000` 时，NEMU 拒绝求值并打印 `Address 0x04c4b400 is out of physical memory bounds`、`Invalid expression: '*80000000'`。
- **排查与病理根因**：`80000000` 缺少十六进制前缀 `0x`，词法器严格按规则将其归类为十进制 `TK_DEC`。十进制的 `80,000,000` 换算成十六进制恰好就是 `0x04c4b400`。该地址不在客户物理内存范围 `[0x80000000, 0x87ffffff]` 内，`eval()` 里的 `in_pmem` 守卫在解引用前拦下了此次非法读取。
- **解决与防呆价值**：将输入修正为 **`p *0x80000000`** 后正确读出第一条指令 `0x00000297`。该案例现场证明 `in_pmem` 守卫能够在输入遗漏进制前缀时阻止进程触发 `panic()`，保住当前调试状态并提示精确的十六进制地址。

#### Bug F2：`gen-expr` 回归脚本在最后一次全量跑分时出现 `count mismatch: 96 vs 100` 假阴性
- **现象与最小复现**：在 Round 6 收尾跑 `gen-expr 100` 对拍时（日志 `studylab-ysyx-20261205T224318-4f5580b6`），Python 验证脚本初次报错称只抓到 96 个输出，后续手工排查脚本（`9213368c`）甚至报出 `93/100`。
- **排查弯路与底层根因**：人工核对其中几个“失配用例”发现 NEMU 在手工运行下完全正确！真正出问题的是 **Python 解析器假设每条输入回显占一行**（`if ol.startswith("(nemu) p "): 下一行就是答案`）。而 GNU `readline` 库在收到超过终端默认 80 字符的长随机表达式时会自动把输入行回显**折成 2~3 行**（还在下一行带上空格或 `\r`），导致 `(nemu) p ...` 的紧邻下一行还是输入表达式的后半截而不是数字答案！
- **修复与验证结果**：改用按欢迎尾行 `"For help, type \"help\"\n"` 切分 stdout 后，统计纯数字输出行（`re.fullmatch(r"\d+", l.strip())`）同时断言报错关键字（`Invalid` / `Division` / `no match`）行数为 `0`。复跑日志 `studylab-ysyx-20261205T224427-f2314577` 立刻证明 **`100/100 PASS, 0 MISMATCHES`**。
- **防呆规律**：解析交互式 `readline` / PTY 程序输出时，绝不能假定“一条输入必然只占据 1 行回显”；超长输入会被行编辑库折行。

#### Bug F3：沙盒工作目录差异与 `/tmp` 跨命令不持久
- **现象**：部分独立脚本曾尝试 `cd /mnt/e/...` 或期待上一个 `sandbox.ps1` 命令写入的 `/tmp/pa1_input.txt` 能保留到下一条命令，均报 `No such file or directory`。
- **根因与规范**：`-Project ysyx` 沙盒直接挂载仓根为 `/workspace/ysyx-workbench`，且每次独立 `sandbox.ps1 Run` 会处于隔离状态。修正为固定使用 `cd nemu` 并把临时文件的生成与消费放进同一次 bash 会话中闭环完成。

#### Bug F4：`w $pc` 跨 `ebreak` 停机保护验证
- **现象隐患**：若 `cpu-exec.c:43` 仅写 `if (wp_check()) { nemu_state.state = NEMU_STOP; }`，在挂载 `w $pc` 时，程序执行到 `ebreak` 把状态置为 `NEMU_END` 后，同一拍尾部依然会走 `wp_check()` 并把 `NEMU_END` 覆写成 `NEMU_STOP`，破坏 `HIT GOOD TRAP` 结束判别。
- **修复与实测验证**：正式代码严格加上 `&& nemu_state.state == NEMU_RUNNING` 守卫（`cpu-exec.c:43`）。在 `4f5580b6` 实测执行 `w $pc` + 连续 `c` 到结束，最终精确打印 `HIT GOOD TRAP at pc = 0x8000000c` 且状态保持 `NEMU_END`。

---

### B 组：参考工程（`ysyx-ref`）探路预先揭露的深层机制暗坑

这些坑在参考线先行压测万级随机用例与变异注入时被彻底挖出并形成防呆认知（部分同步避开于正式工程实现中）：

1. **`&&` 短路缺失导致死分支除零**：参考版初测 200 例对拍跑出 `196/200`，最小复现式为 `p 0u && (1u / 0u)`——及早求值强行计算了右边除零。因此在正式工程 Round 5 设计 `eval()` 时，从第一天就将 `TK_AND` 从双目通用分支里独立前置出来做短路求值，彻底避开此坑。
2. **GCC `-O0` 下由 C 未定义行为触发的代数化简（参考仓万级压测发现）**：参考仓扩到 10,000 条用 `-O0 -w` + `SIGFPE` 过滤除零时，仍有 10 例形如 `9u / (0x9u / 0xfu) && 46u` 漏网。原因在于 GCC 的 `match.pd` 规则认为“合规 C 代码绝不会出现除零”，于是在布尔上下文把 `(X / Y) != 0` 直接等价改写为 `X >= Y`（连除法指令都消掉了，当然不会 `SIGFPE`）。正式版使用经典单条 `-Werror=div-by-zero` 编译 + 独立进程跑实值过滤，而参考仓通过启用 `-fsanitize=integer-divide-by-zero -fsanitize-undefined-trap-on-error` 在前端 IR 之前插入 `SIGILL` 陷阱根治了该问题。
3. **32 位 `addr + 3` 回绕隐患**：参考仓代码评审指出 `in_pmem(addr) && in_pmem(addr + 3)` 在默认基址 `0x80000000` 下安全，但如果未来某个配置把 `MBASE` 设在接近 `0` 或更高基址使 `addr = 0xfffffffe` 发生 32 位加 3 溢出回绕成 `0x00000001`，就会误过判定。参考仓抽象出 `(uint64_t)addr + len - 1` 的 64 位宽防回绕写法（见第六章审计保留建议）。

---

## 六、正式工程 vs 参考工程对照审计 & 全量验收账本

### 6.1 双仓真实实现差异对照（客观审计）

| 维度 | 正式工程 `ysyx-workbench`（`e502583`） | 参考工程 `ysyx-workbench-ref`（`fc97f94`） | 差异评估与后续改进建议 |
| --- | --- | --- | --- |
| **Token 缓冲容量** | `tokens[65536]`（`expr.c:83`） | `MAX_TOKENS = 4096` | 正式版上限更宽裕（占约 2.3 MiB `.bss`），安全无忧；无需改动 |
| **表达式字面量扩展** | 不支持字面量末尾 `u` 后缀（`gen-expr` 通过双缓冲 `buf`/`c_buf` 对齐无符号，设计干净） | 允许字面量可选 `u` 后缀 | 两方案均严格对齐无符号算术；正式版甚至更贴近真实调试输入习惯（没人会在调试器里手敲 `1u + 2u`） |
| **`&&` 短路时右支语法检查** | `val1 == 0` 直接 `return 0;`（`expr.c:297-299`） | 带 `dry_run` 遍历右子树检查语法 | 正式版满足 PA1 全部要求；**建议**：后续若想拦 `p 0 && (1 + )` 这类故意写坏右半边语法的用例，可补充 `dry_run` 校验 |
| **`in_pmem` 4 字节尾界判定** | `in_pmem(addr) && in_pmem(addr + 3)` | 64 位加法 `(uint64_t)addr + 3 <= PMEM_RIGHT` | 在 `MBASE = 0x80000000`、`MSIZE = 0x8000000` 下完全等价；**建议**：跨平台移植或 `MBASE = 0` 前升级为 64 位加法防 `0xffffffff` 回绕 |
| **`$$0` 寄存器规则** | `reg.c:52` 命中 `regs[0]` (`"$0"`)，故 `p $$0` 返回 `0`（而 `p $0` 命中 `reg.c:45` 也返回 `0`） | 正则 `"\\$[a-zA-Z0-9_]+"` 不吞多 `$$`，故 `p $$0` 报词法错 | 属 `reg.c` 与词法配合的细微语义选择，不影响任何合法寄存器与 `$$` 以外的错误串报错；可在后续清理正则时一并收紧 `"\\$[a-zA-Z0-9]+"` |
| **活跃监视点链 `head` 序** | O(1) 头插法（`info w` 打印顺序 `2 -> 1 -> 0`） | 尾插法（`info w` 按创建顺序 `0 -> 1 -> 2`） | 功能 100% 等价；头插最简且零额外遍历，若后续监视点增多希望按序号排序展示可微调为尾插或按号插入 |
| **`gen-expr` 与 `make count`** | 经典双缓冲 100 例（`100/100` PASS）；`count` 扫 `src` + `include` 得 `5,397` / `4,655` | 200 例批编译压测 `10,000/10,000`；`count` `-prune` 排除 `include/generated` 与 `build` | 若未来需要万级回归或纯粹扣除 `include/generated/autoconf.h` 行数，可将参考版 `Makefile` 的 `-prune` 思路迁入正式版 |

### 6.2 正式工程终验汇总与 PA1.7 必答题核定结论

1. **终验证据索引**（全部位于 `StudyLab/logs/ysyx/`）：
   - Round 2 命令验收：`studylab-ysyx-20261202T172708-642b8ab3`（exit 0）
   - Round 3~4 表达式与 `gen-expr` 首轮验收：`studylab-ysyx-20261203T172409-88e4197b`（100/100 PASS）
   - Round 5 扩展表达式与 `x` 升级验收：`studylab-ysyx-20261204T161215-38981372`（exit 0）
   - Round 6 监视点池增删复用：`studylab-ysyx-20261205T223350-af9712df`（exit 0）
   - Round 6 实时内存监视点暂停与恢复：`studylab-ysyx-20261205T224022-44699dea`（exit 0）
   - Round 6 `make count` + `CONFIG_WATCHPOINT=n/y` 双态编包 + `w $pc` 跨 `ebreak`：`studylab-ysyx-20261205T224318-4f5580b6`（`5397` 总行 / `4655` 非空行，exit 0）
   - Round 6 终版 `gen-expr` 差分复验：`studylab-ysyx-20261205T224427-f2314577`（`100/100 PASS, 0 MISMATCHES`）
2. **PA1.7 核心思考与 RTFM 核定结论摘要**：
   - **状态机推演**：`1+2+...+100` 求和程序以 `(PC, r1, r2)` 为状态，在初始化、100 轮迭代累加及结束跳转下唯一确定转移至结果 `5050`。
   - **基础设施时间账**：假设开发全程调试 `500` 个程序、90% 耗时在排错、每次看 `20` 条状态，把单次检视成本从不用基础设施的 `30s` 降至用 SDB 的 `10s`，直接净省 $(500 \times 0.9 \times 20) \times (30 - 10) = 180,000\text{s} = 50\text{ 小时}$。
   - **RISC-V 官方手册 RTFM 核查**（`docs/sources/riscv/riscv-spec.pdf`）：RV32I 基础指令共 **6 种格式**（R / I / S / B / U / J）；`LUI` 将 20 位立即数高置 `rd[31:12]` 并将低 12 位清零；`mstatus` 控制机器/监管中断使能栈（`MIE`/`MPIE`/`SIE`/`SPIE`）、异常前特权模式（`MPP`/`SPP`）、特权访问改写（`MPRV`）等关键系统字段。

## D3 联合回归补记 · 2026-12-20 · 5bbb463

此前 `w 0 && (1 + )` 会注册无效监视点。eval 原先只要左支为零就结束，遗漏右支语法和名称检查。保留同一解析器，逐层传递 execute，禁用时跳过算术和客户访存。复测 17 个有效表达式、10 个错误输入和 100 个随机表达式，通过 PC 和内存监视、32 槽耗尽与回收。两次错误创建后 info w 为空。批次及 ITRACE 修复见 [D3 正式工程纪实](../../02-isa-and-runtime/01-rv32im-execution/devlog.md)。
