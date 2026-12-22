# NEMU RV32IM 指令译码、执行与显式验证架构设计

> 本文按 D3 的 46 个模式保留历史基线。D5 在 `5c54018` 加入基础 FENCE，当前共 47 个有效模式，适用范围见 [D5 设计](../02-am-runtime-and-klib/design.md)。

| 属性 | 内容 |
| --- | --- |
| 状态 | **正式工程定稿** · 2026-12-20 · `ysyx-workbench` 指令实现 `1826fda`，调试修复 `5bbb463` |
| 所属子系统域 | `02-isa-and-runtime`（指令集状态机、AM 裸机运行时、`klib`、加载器与系统软件） |
| 目标架构与内存布局 | `rv32im_zicsr / ilp32`（`CONFIG_MBASE = 0x80000000`，`CONFIG_MSIZE = 0x8000000`，即 128 MiB 线性物理内存 `[0x80000000, 0x87ffffff]`） |
| 关联立项单 | [D3-RISC-V指令集与NEMU执行.md](../../../Todo/D3-RISC-V指令集与NEMU执行.md) |
| 姊妹研发纪实 | [devlog.md](devlog.md) |

---

## 1. 问题背景与需求边界

### 1.1 为什么 PA1 完成后的 NEMU 仍无法执行任何真实 RV32 客户程序

PA1 阶段收官时，NEMU 的交互调试器、表达式求值引擎和监视点系统已经就位，但 `nemu/src/isa/riscv32/inst.c` 仍停留在最初的 78 行骨架：仅定义了 `TYPE_I`、`TYPE_U`、`TYPE_S`、`TYPE_N` 四种操作数格式，仅实现了内置 5 字镜像用到的 4 条指令（`auipc`、`lbu`、`sb`、`ebreak`）和兜底规则 `inv`。

接入 `am-kernels`（`ics2026`，`9c433f7`）后，旧模型在 `dummy` 入口遇到 ADDI。正式工程早期批次 `studylab-ysyx-20261213T100144-e5f43b2d` 的首错可归纳为

```text
invalid opcode(PC = 0x80000000):
    13 04 00 00 17 91 00 00 ...
    00000413 00009117...
nemu: ABORT at pc = 0x80000000
OLD_NEMU_DUMMY_RC=1
```

入口 `0x80000000` 处的 4 个小端字节 `13 04 00 00` 组成机器码 `0x00000413`，对应 `start.S` 第一条指令 `addi s0, zero, 0`（反汇编别名 `li s0, 0` / `mv s0, zero`）。因为 `inst.c` 中尚未登记 `addi`，匹配链一路穿透到兜底规则 `inv`，调用 `INV(s->pc)` 将 `nemu_state.state` 置为 `NEMU_ABORT` 并以退出码 `1` 终止。

要将 NEMU 建设成后续 AM 运行时、差分测试（DiffTest）和硬件处理器核（NPC）的可信软件参考模型，本阶段必须同时解决三个工程问题：

1. **补齐 RV32IM 译码与状态迁移闭环**：覆盖 RV32I 全部 6 种指令格式（`R/I/S/B/U/J`）、37 条计算/访存/分支/跳转指令、8 条 M 扩展乘除指令以及平台退出指令 `ebreak`，使 `(pc, gpr[0..31], pmem)` 的每拍状态迁移严格对齐 RISC-V 非特权规范。
2. **处理宿主与客户运算差异**。先约束移位量、指定乘法扩展方式，再拦截除零和溢出。结果由目标 ISA 定义，不能靠宿主碰巧返回所需值。
3. **建立反假绿的显式验证与三清单覆盖体系**：上游 `am-kernels/tests/cpu-tests/Makefile:28` 存在 `grep -q` 管道假绿缺陷，且 GCC 在 `rv32im_zicsr / ilp32` 下编译全部 36 个 `cpu-tests` 后从未生成 `lb`、`slti`、`ori`、`slt`、`mulhsu` 五条指令（静态与动态覆盖均止步于 `41/46`）。因此必须建设独立显式批处理测试器、纯汇编定向边界微测试、负向变异自检与三清单覆盖审计脚本。

### 1.2 交付能力清单与刻意裁剪边界

| 维度 | 本专题交付内容（Goals） | 刻意裁剪与延期边界（Non-Goals & Deferred） |
| --- | --- | --- |
| **指令译码与格式** | 补全 `TYPE_R`、`TYPE_B`、`TYPE_J` 操作数类型与 `immB()`（13 位）、`immJ()`（21 位）位重排宏；锁定移位与 R 型指令的 `funct7` 全部 7 位掩码 | 不支持压缩指令扩展（RVC 16 位定长），所有指令固定 4 字节步进 |
| **指令执行语义** | 实现 RV32I 37 条非系统指令、RV32M 8 条乘除指令与 `ebreak` 停机，共 46 条指令；保持末尾 `R(0) = 0` 硬连线零兜底 | `fence`、`ecall` 与 `Zicsr` 6 条指令（`csrrw/csrrs/csrrc/csrrwi/csrrsi/csrrci`）显式不实现，命中后落入 `inv` 报错，留待 CTE 异常、特权级与缓存一致性阶段 |
| **平台退出与访存约定** | 维持 AM `rv32im_zicsr / ilp32` 配置，通过 `ebreak` 读取 `a0`（`R(10)`）传回退出码 | `ebreak` 携带退出码仅是 NEMU 平台测试约定，不等价于 RISC-V 规范的断点异常；非对齐访存由宿主小端 `host_read`/`host_write` 透传，不触发地址非对齐异常 |
| 构建与验证 | 正式仓 `tools/cpu-images.sh` 生成 ELF、bin、txt。逐项检查进程和轨迹，借用独立汇编测试输入 | 参考工程的 pa2-check 和变异脚本不属于正式仓。复验方法见第六节 |

---

## 2. 系统全局架构与运行全链路

### 2.1 单指令执行数据通路与 NPC 硬件接口对偶

![NEMU RV32IM 单条指令执行数据通路与 NPC 硬件接口对偶](fig/01-rv32im-exec-datapath.svg)

NEMU 的单条指令解释执行围绕局部上下文 `Decode s` 组织，由 4 个严格解耦的阶段构成闭环：

1. **取指阶段（IF）**：`exec_once()` 将当前架构程序计数器 `cpu.pc` 同时赋给 `s->pc` 与 `s->snpc`，调用 `isa_exec_once(s)`；后者调用 `inst_fetch(&s->snpc, 4)` 从 `pmem` 读入 4 字节小端指令存入 `s->isa.inst`，并顺带把 `s->snpc` 推进为 `s->pc + 4`。
2. **模式匹配与操作数译码阶段（ID）**：`decode_exec(s)` 先默认设定 `s->dnpc = s->snpc`，再进入 `INSTPAT` 模式链。每个 `INSTPAT` 通过 `always_inline` 函数 `pattern_decode()` 在编译期将 32 位模式串常量折叠为 `(key, mask, shift)`，运行时只需一次移位、掩码与相等判断。命中后调用 `decode_operand()` 统一抽取 `rs1`/`rs2`/`rd` 并按 6 种格式读取寄存器源操作数与符号扩展立即数。
3. **执行与访存阶段（EX / MEM）**：在命中的动作体中分流至 4 类功能路径：RV32I 算术逻辑与移位（21 条）、加载存储 `Mr`/`Mw` 与符号扩展（8 条）、分支跳转更新 `s->dnpc`（8 条）、RV32M 64 位乘法与带边界保护除法（8 条）；平台停机 `ebreak` 调用 `NEMUTRAP(s->pc, R(10))`，未识别编码落入 `inv` 调用 `INV(s->pc)`。
4. **提交与写回阶段（WB）**：`INSTPAT_END()` 之后统一执行 `R(0) = 0` 保证 `x0` 恒为零；返回 `exec_once()` 后将 `s->dnpc` 写入 `cpu.pc`；随后 `execute()` 递增 `g_nr_guest_inst` 并调用 `trace_and_difftest()` 执行反汇编日志、条件编译的 DiffTest 以及 `CONFIG_WATCHPOINT` 监视点扫描。

### 2.2 从入口到进程退出的完整调用树

以下路径相对正式工程。`CONFIG_DIFFTEST` 是后续接口，本次没有启用独立 REF。

```text
main()                                              [nemu/src/nemu-main.c]
 ├── init_monitor(argc, argv)                       [nemu/src/monitor/monitor.c]
 │    ├── parse_args(argc, argv)                    解析 -b(批处理) / --log=<file> / 镜像路径
 │    ├── init_log(log_file)                        打开日志文件，受 CONFIG_TRACE_END=10000 门控 [log.c]
 │    ├── init_mem()                                初始化 128 MiB pmem（默认 CONFIG_MEM_RANDOM=y 随机填充）[paddr.c]
 │    ├── init_isa()                                复位 cpu.pc = 0x80000000, cpu.gpr[0] = 0 [init.c]
 │    ├── load_img()                                将 cpu-tests/*.bin 或 edge_rv32im.bin 载入 0x80000000
 │    ├── init_sdb() / init_disasm()                初始化正则、监视点池与 Capstone 相对路径库
 │    └── welcome()
 │
 ├── engine_start()                                 [nemu/src/engine/interpreter/init.c]
 │    └── sdb_mainloop()                            [nemu/src/monitor/sdb/sdb.c]
 │         └── [批处理 -b]: cmd_c(NULL) -> cpu_exec(-1)  [nemu/src/cpu/cpu-exec.c]
 │              └── execute(n)                      [nemu/src/cpu/cpu-exec.c]
 │                   ├── exec_once(&s, cpu.pc)      [nemu/src/cpu/cpu-exec.c]
 │                   │    ├── s->pc = pc; s->snpc = pc;
 │                   │    ├── isa_exec_once(&s)     [nemu/src/isa/riscv32/inst.c]
 │                   │    │    ├── inst_fetch(&s->snpc, 4)    [include/cpu/ifetch.h]
 │                   │    │    │    └── vaddr_ifetch -> paddr_read(pc, 4); snpc += 4
 │                   │    │    └── decode_exec(&s)  [nemu/src/isa/riscv32/inst.c]   <-- [D3 核心]
 │                   │    │         ├── s->dnpc = s->snpc
 │                   │    │         ├── INSTPAT 链 (46 条指令 + inv) [inst.c]   <-- [D3 新增]
 │                   │    │         │    └── decode_operand() 6 种格式 [inst.c]  <-- [D3 新增]
 │                   │    │         └── R(0) = 0    [inst.c]
 │                   │    ├── cpu.pc = s->dnpc      [cpu-exec.c]
 │                   │    └── [CONFIG_ITRACE]       格式化 s->logbuf + Capstone 反汇编
 │                   ├── g_nr_guest_inst++
 │                   ├── trace_and_difftest(&s, cpu.pc)       [cpu-exec.c]
 │                   │    ├── ITRACE_COND -> log_write (受 log_enable() 窗口门控)
 │                   │    ├── IFDEF(CONFIG_DIFFTEST, difftest_step)
 │                   │    └── CONFIG_WATCHPOINT → wp_check()，仅 RUNNING 可转 STOP
 │                   └── if (nemu_state.state != NEMU_RUNNING) break
 │
 └── return is_exit_status_bad()                    [nemu/src/utils/state.c]
      (仅当 (NEMU_END && halt_ret == 0) || NEMU_QUIT 时返回 0；BAD TRAP/ABORT 均返回 1)
```

### 2.3 软件参考模型（NEMU）与硬件微架构（NPC）对偶关系

下面将本阶段的软件状态更新与后续 NPC 的设计目标对照。解释器的一步和硬件的一个时钟周期需要分别计量。

| 抽象机制 | NEMU 软件状态机形态（本专题 D3 / PA2.1） | NPC 硬件微架构对偶形态（后续 D8 / C 阶段） |
| --- | --- | --- |
| **三类 PC 分离** | `s->pc` 保存当前指令地址；`s->snpc = s->pc + 4` 供顺序执行与 `jal`/`jalr` 写回链接地址；`s->dnpc` 经由跳转/分支改写并最终赋给 `cpu.pc` | IFU 输出 `pc_reg` 与 `snpc = pc_reg + 4`；EXU/BRU 计算 `dnpc`；PC 触发器在时钟上升沿由 `pc_next` 多路选择器锁存 |
| **指令模式译码** | `INSTPAT` 宏把 32 位模式串在编译期折叠为 `(key, mask, shift)` 顺序比较并跳转至 `INSTPAT_END` | IDU 组合逻辑（Chisel `ListLookup` / `BitPat` 或 Verilog `casez`）并行产出 `alu_op`、`mem_wen`、`br_type` 等控制信号 |
| **立即数生成** | `decode_operand()` 按 6 种格式调用 `immI`/`immU`/`immS`/`immB`/`immJ` 拼接并 `SEXT` | `ImmGen` 纯组合电路：多路选择器按格式重排 `inst[31:7]` 各固定位段，高位全部复用 `inst[31]` 扇出 |
| **访存宽度与字节对齐** | `Mr(addr, 1/2/4)` 配合 `SEXT(..., 8/16)`；`Mw(addr, 1/2/4, src2)` 按宿主小端写入局部字节 | LSU 写路径按 `addr[1:0]` 将写数据和 `wmask`（`0001`/`0011`/`1111`）左移对齐总线字；读路径按 `addr[1:0]` 右移截取字节/半字并做符号或零扩展 |
| **M 扩展** | 由 `div32`、`rem32` 隔离宿主特例，高半乘法显式扩宽 | D8 RV32E 通过软件辅助例程实现乘除，不能把这里的 M 指令直接搬到 DUT |
| **硬连线零寄存器** | `decode_exec()` 结尾无条件执行 `R(0) = 0` | 寄存器堆写使能门控 `rf_wen && (rd != 5'd0)`，组合读口 `rs == 0 ? 32'd0 : rf[rs]` |
| **终止与差分** | `ebreak` 按 AM 约定取得 `a0`，保存原 PC | D8 只对照 x0–x15 和 PC，终止单独判断；完整 REF 缓冲区仍按 NEMU 的布局分配 |

---

## 3. 核心子模块原理解析

### 3.1 `INSTPAT` 编译期模式匹配与 Computed Goto 机制

NEMU 并没有手工编写嵌套的 `switch (opcode) { switch (funct3) { ... } }`，在 `nemu/include/cpu/decode.h:30-100` 中用两层宏把声明式位模式字符串直接编译成高效机器码：

```c
#define INSTPAT(pattern, ...) do { \
  uint64_t key, mask, shift; \
  pattern_decode(pattern, STRLEN(pattern), &key, &mask, &shift); \
  if ((((uint64_t)INSTPAT_INST(s) >> shift) & mask) == key) { \
    INSTPAT_MATCH(s, ##__VA_ARGS__); \
    goto *(__instpat_end); \
  } \
} while (0)

#define INSTPAT_START(name) { const void * __instpat_end = &&concat(__instpat_end_, name);
#define INSTPAT_END(name)   concat(__instpat_end_, name): ; }
```

#### 1. `pattern_decode()` 如何在编译期算出 `(key, mask, shift)`
`pattern_decode()` 带有 `__attribute__((always_inline))`，内部通过 `macro64(0)` 将最多 64 字符的遍历完全展开，逐字符扫描模式串（跳过空格）：
- 遇到 `'0'` 或 `'1'`：`__key` 左移 1 位并写入 `0`/`1`，`__mask` 左移 1 位并写入 `1`，同时将尾部通配符计数 `__shift` 归零；
- 遇到 `'?'`：`__key` 与 `__mask` 各左移 1 位并补 `0`，同时 `__shift` 加 `1`；
- 遍历完毕后将 `__key` 和 `__mask` 均右移 `__shift` 位。

以真实指令 `addi`（`inst.c:149`）与 `srai`（`inst.c:159`）和兜底规则 `inv`（`inst.c:203`）为例，手工推演展开结果：

| 指令 | 模式串（32 位，去除空格） | 折叠后 `key` | 折叠后 `mask` | 折叠后 `shift` | 代入 `0x00000413` (`addi s0, zero, 0`) 的判定结果 |
| --- | --- | --- | --- | --- | --- |
| `addi` | `?????????????????000?????0010011` | `0x00000013` | `0x0000707f` | `0` | `((0x00000413 >> 0) & 0x0000707f) == 0x00000013`（命中） |
| `srai` | `0100000??????????101?????0010011` | `0x40005013` | `0xfe00707f` | `0` | `((0x00000413 >> 0) & 0xfe00707f) == 0x00000013 != 0x40005013`（跳过） |
| `inv` | `????????????????????????????????` | `0x00000000` | `0x00000000` | `32` | `(((uint64_t)0x00000413 >> 32) & 0) == 0`（恒真兜底） |

模式串是常量，内联后编译器可以提前折叠掩码和键值。实际机器指令数量需查看当前编译产物。兜底移位前先扩为 `uint64_t`，右移 32 位才有定义。

#### 2. 为什么需要 `goto *(__instpat_end)` 与严格排布顺序
`INSTPAT_START()` 定义局部标签指针 `__instpat_end = &&__instpat_end_`（GCC Computed Goto 扩展），每条 `INSTPAT` 命中后立刻 `goto *(__instpat_end)` 跳出整个匹配块，避免再往下探测后续规则（同时支持在同一个函数内用不同 `name` 嵌套多个 `INSTPAT_START/END` 块）。由此导出两条工程不变量：

1. **最宽泛的规则必须位于最末**：兜底规则 `inv` 恒匹配所有 32 位编码，必须排在 `INSTPAT_END()` 前最后一行。
2. **高 7 位约束不得放松**：在 RV32I 中，立即数移位 `slli`/`srli`/`srai` 的 `shamt` 只占 `inst[24:20]`，高 7 位 `inst[31:25]` 必须严格锁定为 `0000000`（`slli`/`srli`）或 `0100000`（`srai`）。若将 `inst[25]` 错写成 `?`，原本属于 RV64I 的非法 RV32 编码（`shamt >= 32`）就会被误匹配而不触发 `INV(s->pc)`。

---

### 3.2 六种指令格式、`SEXT` 位域原理与 B/J 立即数重排

![RV32 六种指令格式固定位段对齐与 B/J 立即数重排映射](fig/02-rv32-imm-bit-reconstruction.svg)

#### 1. `BITS` 与 `SEXT` 宏的底层 C 实现
`nemu/include/macro.h:86-88` 定义了所有位提取与符号扩展的基础原语：

```c
#define BITMASK(bits) ((1ull << (bits)) - 1)
#define BITS(x, hi, lo) (((x) >> (lo)) & BITMASK((hi) - (lo) + 1))
#define SEXT(x, len) ({ struct { int64_t n : len; } __x = { .n = x }; (uint64_t)__x.n; })
```

`SEXT(x, len)` 利用 GNU C 语句表达式（Statement Expression）和**带符号位域结构体（Signed Bit-Field）**：将 `x` 的低 `len` 位装入宽为 `len` 位的有符号成员 `int64_t n : len`，随后再读取 `__x.n` 时，编译器自动按其最高位（第 `len - 1` 位）向 64 位做符号扩展，最后转为 `uint64_t` 返回。由于返回值是无符号 `uint64_t`，后续对其执行左移（如 `<< 12`、`<< 20`）属于标准定义的无符号位左移，**完全避免了 C 语言中对有符号负数左移的未定义行为（UB）**；最终赋值给 `word_t`（`uint32_t`）时保留低 32 位补码。

#### 2. 五类立即数宏的逐位数值推演

| 格式 | `inst.c` 宏定义（`inst.c:32-50`） | 有效位宽与对齐 | 真实指令机器码推演 |
| --- | --- | --- | --- |
| `immI` | `SEXT(BITS(i, 31, 20), 12)` | 12 位有符号 `[-2048, +2047]` | `dummy` `0x80000008`: `0xffc10113` (`addi sp, sp, -4`) -> `BITS(i,31,20) = 0xffc` -> `SEXT(0xffc, 12) = 0xfffffffc` (`-4`) |
| `immU` | `SEXT(BITS(i, 31, 12), 20) << 12` | 高 20 位，低 12 位补 0 | `dummy` `0x80000004`: `0x00009117` (`auipc sp, 0x9`) -> `BITS(i,31,12) = 0x00009` -> `<< 12` 得 `0x00009000` |
| `immS` | `(SEXT(BITS(i, 31, 25), 7) << 5) \| BITS(i, 11, 7)` | 12 位有符号 `[-2048, +2047]` | `dummy` `0x80000024`: `0x00112623` (`sw ra, 12(sp)`) -> 高 7 位 `0x00`、低 5 位 `0x0c` -> `0x0000000c` (`+12`) |
| `immB` | `SEXT({i[31],i[7],i[30:25],i[11:8],0},13)` | 13 位有符号偶数 | 后跳 8 字节先得 `0x1ff8`，再扩为 `0xfffffff8` |
| `immJ` | `SEXT({i[31],i[19:12],i[20],i[30:21],0},21)` | 21 位有符号偶数 | `0xfe9ff0ef` 拼成 `0x1fffe8`，扩展得 `0xffffffe8`，即 −24 |

花括号表示位拼接。正式实现先拼完整的低位再调用一次 SEXT。参考版先扩展符号位再合并其余字段，两种方法的低 32 位相同。

---

### 3.3 三 PC 协同、小端访存扩展、移位掩码与 `jalr` 源目的重叠

#### 1. `s->pc`、`s->snpc` 与 `s->dnpc` 的完整 13 拍流转（`dummy` 实测轨迹）
`dummy-riscv32-nemu.bin` 从启动到 `HIT GOOD TRAP` 恰好执行 **13 条动态指令**（沙箱实测 `insts=13`）。下表完整呈现每一步中三个 PC 字段与寄存器/内存的真实演变：

| 步号 | `s->pc` | 机器码 | 原生指令 | `s->snpc` | `s->dnpc` | 架构状态更新 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | `0x80000000` | `0x00000413` | `addi s0, zero, 0` | `0x80000004` | `0x80000004` | `s0 = 0x00000000`（`_start` 清零帧指针） |
| 2 | `0x80000004` | `0x00009117` | `auipc sp, 0x9` | `0x80000008` | `0x80000008` | `sp = 0x80000004 + 0x9000 = 0x80009004` |
| 3 | `0x80000008` | `0xffc10113` | `addi sp, sp, -4` | `0x8000000c` | `0x8000000c` | `sp = 0x80009000`（对齐 `_stack_pointer`） |
| 4 | `0x8000000c` | `0x00c000ef` | `jal ra, +12` | `0x80000010` | **`0x80000018`** | `ra = 0x80000010`，跳入 `_trm_init` |
| 5 | `0x80000018` | `0xff010113` | `addi sp, sp, -16` | `0x8000001c` | `0x8000001c` | `sp = 0x80008ff0`（开辟栈帧） |
| 6 | `0x8000001c` | `0x00000517` | `auipc a0, 0x0` | `0x80000020` | `0x80000020` | `a0 = 0x8000001c` |
| 7 | `0x80000020` | `0x01c50513` | `addi a0, a0, 28` | `0x80000024` | `0x80000024` | `a0 = 0x80000038`（`mainargs` 首地址） |
| 8 | `0x80000024` | `0x00112623` | `sw ra, 12(sp)` | `0x80000028` | `0x80000028` | `pmem[0x80008ffc] = 0x80000010` |
| 9 | `0x80000028` | `0xfe9ff0ef` | `jal ra, -24` | `0x8000002c` | **`0x80000010`** | `ra = 0x8000002c`，进入 `main` |
| 10 | `0x80000010` | `0x00000513` | `addi a0, zero, 0` | `0x80000014` | `0x80000014` | `a0 = 0`（注：`wrong` 在此为 `0x00100513`，`a0 = 1`） |
| 11 | `0x80000014` | `0x00008067` | `jalr zero, 0(ra)` | `0x80000018` | **`0x8000002c`** | `R(0)` 写后清零，返回 `_trm_init` |
| 12 | `0x8000002c` | `0x00050513` | `addi a0, a0, 0` | `0x80000030` | `0x80000030` | `a0` 保持 `0`（`nemu_trap(ret)` 参数装入） |
| 13 | `0x80000030` | `0x00100073` | `ebreak` | `0x80000034` | `0x80000034` | `NEMUTRAP(0x80000030, a0=0)` -> `NEMU_END` |

观察第 4、9、11 拍即可看清 `s->snpc` 与 `s->dnpc` 分离的价值：若只有单一 `pc` 寄存器，当 `jal` 在取指后把 `pc` 推进到 `pc + 4`，计算跳转目标 `s->pc + imm` 时基址会被误移 4 字节；分离后 `s->pc` 始终钉住本条指令地址、`s->snpc` 始终保存链接返回地址、`s->dnpc` 专职承载下一拍去向。

#### 2. 小端访存字节布局与局部写哨兵验证
NEMU 底层 `host_read(addr, len)` 按小端顺序返回 `uint8_t`/`uint16_t`/`uint32_t` 零扩展值，因此 `lbu`/`lhu`/`lw` 直接写回 `R(rd)`，而 `lb`/`lh` 必须分别套用 `SEXT(..., 8)` 与 `SEXT(..., 16)`。在 `edge_rv32im.S:137-166` 中通过两组字节哨兵实测验证：

- **读扩展验证**：向 `s0 = 0x80010000` 写入 `0xdeadbeef`，小端内存中 `[0x80010000..0x80010003]` 依次为 `ef | be | ad | de`：
  - `lb t1, 0(s0)` 读 `0xef` -> `SEXT(0xef, 8) = 0xffffffef`；`lbu` 得 `0x000000ef`；
  - `lh t1, 0(s0)` 读 `0xbeef` -> `SEXT(0xbeef, 16) = 0xffffbeef`；`lhu` 得 `0x0000beef`。
- **局部写不破坏相邻字节验证**：向 `s0 + 8` 写入整字 `0x11223344`（内存字节 `44 | 33 | 22 | 11`）：
  - 执行 `sb 0xaa, 9(s0)` 仅改写偏移 `+1` 字节，内存中变为 `44 | aa | 22 | 11`，整字读回 **`0x1122aa44`**；
  - 再执行 `sh 0x55667788, 10(s0)` 仅截取低 16 位 `0x7788` 写入偏移 `+2..+3`，内存中变为 `44 | aa | 88 | 77`，整字读回 **`0x7788aa44`**。

#### 3. 移位低 5 位截断与 `jalr` 重叠保护
- **比较**。在 `signed_lt32` 中，符号不同则负数更小，同号直接按无符号位串比较。例如 0xfffffffd 和 0xffffffff 同为负，先者按两种解释都更小。SLT、SLTI、BLT 用这个谓词，BGE 取反。
- **移位**。`sra32` 先将移位量限制到 0…31。零移位原样返回，避免构造左移 32 位的填充掩码。对 0x80000000 右移 4，逻辑结果 0x08000000，填充 0xf0000000 后为 0xf8000000。参考实现采用有符号右移，正式版明确规定了符号填充。
- **`jalr` 奇地址清零与 `rd == rs1`**：规范要求 `jalr` 将 `(rs1 + imm)` 的最低位清零（`& ~(word_t)1`），且当 `rd == rs1` 时写回 `s->snpc` 不得覆盖计算跳转目标所需的旧 `rs1`。因为 `decode_operand()` 已提前将 `R(rs1)` 拷贝到局部变量 `src1`，执行体先写 `s->dnpc = (src1 + imm) & ~(word_t)1;` 再写 `R(rd) = s->snpc;`。在 `edge_rv32im.S:220-231` 中用 `jalr t0, 1(t0)` 同时触发奇数偏移和源目的重叠，确认跳入对齐目标且 `t0` 准确保存返回地址 `jalr_ret`。

---

### 3.4 M 扩展 64 位补码数学证明与宿主 C 陷阱隔离

RISC-V M 扩展的 8 条指令全部定义为**无异常指令**，在 x86-64 宿主 C 环境下有两类高危陷阱：

#### 1. 高半乘积 `mulh` / `mulhsu` / `mulhu` 的 64 位补码推导
令客户机 32 位寄存器值记为无符号整数 $u_1, u_2 \in [0, 2^{32}-1]$，对应的 32 位补码有符号整数记为 $s_1, s_2 \in [-2^{31}, 2^{31}-1]$：

- **`mulh`（有符号 × 有符号，取高 32 位）**：
  精确积 $s_1 \cdot s_2 \in [-2^{62} + 2^{31}, +2^{62}] \subset [-2^{63}, 2^{63}-1]$，在 `int64_t` 中严格无溢出。为消除 C 语言中对负 `int64_t` 右移的实现定义风险，先强转为 `uint64_t` 再做逻辑右移 32 位：
  ```c
  (word_t)((uint64_t)((int64_t)(sword_t)src1 * (int64_t)(sword_t)src2) >> 32)
  ```
- **`mulhsu`（有符号 × 无符号，取高 32 位）**：
  最易踩坑之处是误把 `src2` 也转成 `int64_t(sword_t)`。以 `src1 = 0xffffffff`（`-1`）、`src2 = 0xffffffff`（`2^32 - 1`）为例：
  - 正确数学积：$(-1) \times (2^{32} - 1) = -2^{32} + 1 = \text{0xffffffff\_00000001}$，高 32 位为 **`0xffffffff`**；
  - 若误把 `src2` 符号扩展为 `-1`：$(-1) \times (-1) = +1 = \text{0x00000000\_00000001}$，高 32 位错算为 `0x00000000`。
  一般地，精确积 $s_1 \cdot u_2 \in [-2^{63} + 2^{31},\; 2^{63} - 2^{31} - 2^{32} + 1] \subset [-2^{63}, 2^{63}-1]$，完整落在 64 位补码可表示区间内。将 $s_1$ 符号扩展为 64 位补码并视为无符号数 $A \equiv s_1 \pmod{2^{64}}$，将 $u_2$ 零扩展为 $B = u_2$，则模 $2^{64}$ 无符号积 $(A \cdot B) \bmod 2^{64}$ 的 64 位比特模式与真实补码 $s_1 \cdot u_2$ 逐位完全相同，且 `uint64_t >> 32` 无任何 UB 或实现定义行为：
  ```c
  (word_t)(((uint64_t)(int64_t)(sword_t)src1 * (uint64_t)(word_t)src2) >> 32)
  ```
- **交叉验算恒等式**：对于任意正数 $a = \text{0x12345678}$ 与最高位为 1 的 $b = \text{0x9abcdef0}$（有符号值 $b - 2^{32}$），有 $a \cdot (b - 2^{32}) = a \cdot b - a \cdot 2^{32}$，因此高 32 位必满足 $\text{mulh}(a, b) \equiv \text{mulhu}(a, b) - a \pmod{2^{32}}$。代入实测向量：`0x0b00ea4e - 0x12345678 = 0xf8cc93d6`，与 `edge_rv32im.S:245-248` 完全吻合。

#### 2. 除法与求余的宿主 `SIGFPE` 拦截
x86-64 的 `idiv`/`div` 指令遇到除数为 `0` 或有符号 `INT32_MIN / -1`（商 $+2^{31}$ 超出 32 位有符号上限）时会直接向进程投递 `SIGFPE` 信号终止 NEMU。RISC-V 非特权规范第 7 章对全部特例做了如下硬性规定（商向零截断，余数符号与被除数相同）：

| 指令 | 除数为 0（`rs2 == 0`） | 有符号溢出（`rs1 == -2^31 && rs2 == -1`） | 常规情况示例（`-7` 与 `3`） |
| --- | --- | --- | --- |
| `div` | `0xffffffff`（`-1`） | `0x80000000`（`-2^31`） | `-7 / 3 = -2`（`0xfffffffe`） |
| `divu` | `0xffffffff`（`2^32 - 1`） | 无溢出 | `0xffffffff / 0x80000000 = 1` |
| `rem` | `rs1`（被除数本身） | `0` | `-7 % 3 = -1`（`0xffffffff`），`7 % -3 = +1` |
| `remu` | `rs1`（被除数本身） | 无溢出 | `0xffffffff % 0x80000000 = 0x7fffffff` |

`div32` 与 `rem32` 先拦截除零和最小负数除以 −1，再进行宿主有符号运算。无符号 DIVU、REMU 只需检查零除数。

---

### 3.5 AM 裸机退出协议与反假绿显式验证架构

#### 1. 为什么不能直接使用上游 `am-kernels/tests/cpu-tests/Makefile`
RTFSC 核查上游构建与运行脚本时发现三处直接导致误判的缺陷：

1. **交互模式阻塞**：`abstract-machine/scripts/platform/nemu.mk:15,30` 的 `NEMUFLAGS` 只传了 `-l <log>` 而未传 `-b`，直接运行 `make run` 会掉进 SDB 交互提示符等待标准输入。
2. **管道静默假绿**：`am-kernels/tests/cpu-tests/Makefile:28` 原文如下：
   ```makefile
   @grep -q "FAIL" $(RESULT) | grep -v "wrong\]"; FAIL=$$?; rm $(RESULT); test $$FAIL -ne 0
   ```
   因为 `grep -q` 命中后静默不向标准输出打印任何字节，管道右侧的 `grep -v "wrong\]"` 永远读到空输入并返回退出码 `1`，导致 `FAIL=1`、`test 1 -ne 0` 恒真。即使 36 个用例全部失败，外层 `make run` 依然返回退出码 `0`。
3. **`CONFIG_TRACE_END = 10000` 截断日志**：`nemu/src/utils/log.c:33-36` 将文件日志写入门控在 `g_nr_guest_inst <= 10000`。超过 10,000 条指令的长用例（`crc32` 16,349 条、`narcissistic` 10,080 条）在 `--log` 文件末尾不会记录 `HIT GOOD TRAP`，只打印到 stdout。

#### 2. 调试输出不能改变 CPU 的停机原因

`INV` 先将状态置为 NEMU_ABORT。随后 `exec_once` 仍会请求反汇编。Capstone 可能解不出指令、解出多条，或只消费输入的一部分。只有条数为一且长度等于取指长度时才使用助记符。其余情况记录原始字节和 `<undecodable>`。这只说明日志格式化失败，合法性仍由译码器决定。成功分配的结果按实际数量释放。

调试表达式同样要区分检查和执行。左值为零时，右子树沿用原递归解析器检查结构、数字范围和寄存器名，禁止解引用及算术执行。当前寄存器查询会读取寄存器以确认名称，查询本身无副作用。监视点建立前也经过这条路径。

---

## 4. 数据结构与接口契约总表

### 4.1 核心数据结构、类型与宏契约

| 符号与定义位置 | 类型 / 签名 | 物理含义、取值范围与不变量 |
| --- | --- | --- |
| `Decode`<br>(`include/cpu/decode.h:21-27`) | `struct { vaddr_t pc, snpc, dnpc; ISADecodeInfo isa; char logbuf[128]; }` | 单指令执行上下文；`snpc == pc + 4`（RV32 定宽）；`dnpc` 初始为 `snpc`，分支/跳转时改写 |
| `CPU_state cpu`<br>(`src/cpu/cpu-exec.c:31`) | `{ word_t gpr[32]; vaddr_t pc; }` | 客户架构状态；复位 `pc = 0x80000000`；不变量 `cpu.gpr[0] == 0` 每拍结束强制成立 |
| `word_t` / `sword_t`<br>(`include/common.h:38-39`) | `uint32_t` / `int32_t`（RV32 下） | 目标机定宽无符号/有符号字类型，隔离宿主 LP64 宽整型差异 |
| `BITS(x, hi, lo)` / `SEXT(x, len)`<br>(`include/macro.h:87-88`) | 位段提取与位域符号扩展宏，返回 `uint64_t` | `hi >= lo`；`SEXT` 用 `int64_t n : len` 扩展后转 `uint64_t`，保证后续左移无 UB |
| `decode_operand(...)`<br>(`inst.c:102–117`) | `static void (Decode *s, int *rd, word_t *src1, word_t *src2, word_t *imm, int type)` | 统一抽取 `rs1`/`rs2`/`rd`，按 `TYPE_R/I/S/B/U/J/N` 读取寄存器与立即数；非法 `type` 立即 `panic` |
| `decode_exec(Decode *s)`<br>(`inst.c:119–210`) | `static int (Decode *s)` | 顺序匹配 46 条 `INSTPAT` + 兜底 `inv`，结尾执行 `R(0) = 0`，返回 `0` |
| `isa_exec_once(Decode *s)`<br>(`inst.c:212–215`) | `int (Decode *s)` | 取指 4 字节推进 `s->snpc`，委托 `decode_exec(s)` 完成译码执行 |

### 4.2 全部 46 条 RV32IM + `ebreak` 指令编码与执行语义总表（`inst.c:133–203`）

| 行号 | 指令 | 格式 | `funct7`(或 `imm12`) / `funct3` / `opcode` | 执行体与架构语义 | 关键规范边界 |
| --- | --- | --- | --- | --- | --- |
| 133 | `lui` | U | `--- / --- / 0110111` | `R(rd) = imm` | 低 12 位恒补 0 |
| 134 | `auipc` | U | `--- / --- / 0010111` | `R(rd) = s->pc + imm` | 基址为当前 `s->pc`，非 `s->snpc` |
| 184 | `jal` | J | `--- / --- / 1101111` | `R(rd) = s->snpc; s->dnpc = s->pc + imm` | 21 位有符号偶偏移，链接写入 `s->snpc` |
| 185 | `jalr` | I | `--- / 000 / 1100111` | `s->dnpc = (src1 + imm) & ~(word_t)1; R(rd) = s->snpc` | 目标最低位清零；`rd == rs1` 不互相覆盖 |
| 176 | `beq` | B | `--- / 000 / 1100011` | `s->dnpc = (src1 == src2) ? s->pc + imm : s->snpc` | 相等跳转，13 位有符号偶偏移 |
| 177 | `bne` | B | `--- / 001 / 1100011` | `s->dnpc = (src1 != src2) ? s->pc + imm : s->snpc` | 不等跳转 |
| 178 | `blt` | B | `--- / 100 / 1100011` | `s->dnpc = signed_lt32(src1, src2) ? s->pc + imm : s->snpc` | 有符号小于 |
| 179 | `bge` | B | `--- / 101 / 1100011` | `s->dnpc = !signed_lt32(src1, src2) ? s->pc + imm : s->snpc` | 有符号大于等于 |
| 180 | `bltu` | B | `--- / 110 / 1100011` | `s->dnpc = (src1 < src2) ? s->pc + imm : s->snpc` | 无符号小于 |
| 181 | `bgeu` | B | `--- / 111 / 1100011` | `s->dnpc = !(src1 < src2) ? s->pc + imm : s->snpc` | 无符号大于等于 |
| 137 | `lb` | I | `--- / 000 / 0000011` | `R(rd) = SEXT(Mr(src1 + imm, 1), 8)` | 1 字节读 + 符号扩展至 32 位 |
| 138 | `lh` | I | `--- / 001 / 0000011` | `R(rd) = SEXT(Mr(src1 + imm, 2), 16)` | 2 字节小端读 + 符号扩展至 32 位 |
| 139 | `lw` | I | `--- / 010 / 0000011` | `R(rd) = Mr(src1 + imm, 4)` | 4 字节小端字读 |
| 140 | `lbu` | I | `--- / 100 / 0000011` | `R(rd) = Mr(src1 + imm, 1)` | 1 字节读 + 零扩展 |
| 141 | `lhu` | I | `--- / 101 / 0000011` | `R(rd) = Mr(src1 + imm, 2)` | 2 字节小端读 + 零扩展 |
| 144 | `sb` | S | `--- / 000 / 0100011` | `Mw(src1 + imm, 1, src2)` | 仅写低 8 位，相邻字节不变 |
| 145 | `sh` | S | `--- / 001 / 0100011` | `Mw(src1 + imm, 2, src2)` | 仅写低 16 位，相邻字节不变 |
| 146 | `sw` | S | `--- / 010 / 0100011` | `Mw(src1 + imm, 4, src2)` | 写完整 32 位小端字 |
| 149 | `addi` | I | `--- / 000 / 0010011` | `R(rd) = src1 + imm` | 无符号模 $2^{32}$ 回绕加法 |
| 150 | `slti` | I | `--- / 010 / 0010011` | `R(rd) = signed_lt32(src1, imm)` | 有符号比较，结果 0/1 |
| 151 | `sltiu` | I | `--- / 011 / 0010011` | `R(rd) = (src1 < imm)` | 12 位立即数先符号扩展成 32 位再无符号比较 |
| 153 | `xori` | I | `--- / 100 / 0010011` | `R(rd) = src1 ^ imm` | `xori rd, rs1, -1` 等价按位取反 `not` |
| 154 | `ori` | I | `--- / 110 / 0010011` | `R(rd) = src1 \| imm` | 立即数先符号扩展 |
| 155 | `andi` | I | `--- / 111 / 0010011` | `R(rd) = src1 & imm` | 立即数先符号扩展 |
| 157 | `slli` | I | `0000000 / 001 / 0010011` | `R(rd) = src1 << BITS(imm, 4, 0)` | 锁定高 7 位全 0；`shamt` 取低 5 位 |
| 158 | `srli` | I | `0000000 / 101 / 0010011` | `R(rd) = src1 >> BITS(imm, 4, 0)` | 逻辑右移，高补 0 |
| 159 | `srai` | I | `0100000 / 101 / 0010011` | `R(rd) = sra32(src1, BITS(imm, 4, 0))` | 算术右移，高补符号位 |
| 162 | `add` | R | `0000000 / 000 / 0110011` | `R(rd) = src1 + src2` | 无符号模 $2^{32}$ 回绕 |
| 163 | `sub` | R | `0100000 / 000 / 0110011` | `R(rd) = src1 - src2` | 无符号模 $2^{32}$ 回绕 |
| 171 | `sll` | R | `0000000 / 001 / 0110011` | `R(rd) = src1 << BITS(src2, 4, 0)` | 仅取 `src2[4:0]`，防 `>= 32` 移位 UB |
| 164 | `slt` | R | `0000000 / 010 / 0110011` | `R(rd) = signed_lt32(src1, src2)` | 有符号比较 |
| 165 | `sltu` | R | `0000000 / 011 / 0110011` | `R(rd) = (src1 < src2)` | 无符号比较（`sltu rd, x0, rs2` 为 `snez`） |
| 167 | `xor` | R | `0000000 / 100 / 0110011` | `R(rd) = src1 ^ src2` | 按位异或 |
| 172 | `srl` | R | `0000000 / 101 / 0110011` | `R(rd) = src1 >> BITS(src2, 4, 0)` | 逻辑右移，仅取 `src2[4:0]` |
| 173 | `sra` | R | `0100000 / 101 / 0110011` | `R(rd) = sra32(src1, BITS(src2, 4, 0))` | 算术右移，仅取 `src2[4:0]` |
| 168 | `or` | R | `0000000 / 110 / 0110011` | `R(rd) = src1 \| src2` | 按位或 |
| 169 | `and` | R | `0000000 / 111 / 0110011` | `R(rd) = src1 & src2` | 按位与 |
| 188 | `mul` | R | `0000001 / 000 / 0110011` | `R(rd) = src1 * src2` | 乘积低 32 位（有/无符号一致） |
| 189 | `mulh` | R | `0000001 / 001 / 0110011` | `R(rd) = (word_t)((uint64_t)((int64_t)(sword_t)src1 * (int64_t)(sword_t)src2) >> 32)` | 有符号×有符号高 32 位 |
| 190 | `mulhsu` | R | `0000001 / 010 / 0110011` | `R(rd) = (word_t)(((uint64_t)(int64_t)(sword_t)src1 * (uint64_t)(word_t)src2) >> 32)` | 有符号×无符号高 32 位 |
| 191 | `mulhu` | R | `0000001 / 011 / 0110011` | `R(rd) = (word_t)(((uint64_t)src1 * (uint64_t)src2) >> 32)` | 无符号×无符号高 32 位 |
| 193 | `div` | R | `0000001 / 100 / 0110011` | `R(rd) = div32(src1, src2)` | 防宿主 `SIGFPE`，向零截断 |
| 194 | `divu` | R | `0000001 / 101 / 0110011` | `R(rd) = (src2 == 0 ? (word_t)-1 : src1 / src2)` | 防宿主 `SIGFPE` |
| 196 | `rem` | R | `0000001 / 110 / 0110011` | `R(rd) = rem32(src1, src2)` | 余数符号同被除数 |
| 197 | `remu` | R | `0000001 / 111 / 0110011` | `R(rd) = (src2 == 0 ? src1 : src1 % src2)` | 防宿主 `SIGFPE` |
| 200 | `ebreak` | N | `000000000001 (rs1=rd=0) / 000 / 1110011` | `NEMUTRAP(s->pc, R(10))` | 读取 `a0` 作为退出码，置 `NEMU_END` |
| 203 | `inv` | N | 全 `?` 兜底 | `INV(s->pc)` | 未实现/非法编码报错并置 `NEMU_ABORT` |

> 显式延期未实现清单（8 条，落入 `inv`）：`fence`（`opcode=0001111`）、`ecall`（`0x00000073`）、`Zicsr` 6 条指令（`csrrw`、`csrrs`、`csrrc`、`csrrwi`、`csrrsi`、`csrrci`，`opcode=1110011`）。

## 5. 正式仓变更与接口边界

以 `git -C ysyx-workbench diff e502583..5bbb463` 核对。路径均相对正式仓，参考工程的实现说明保留在 StudyLab 历史提交 `50aae05`。

| 提交和文件 | 设计决策 | 改动失效时如何观察 |
| --- | --- | --- |
| 5f8d202 · .gitignore、docs/sources.json、tools/README.md、tools/cpu-images.sh | 固定 am-kernels 来源，用交叉工具链生成 ELF、bin 与 txt；不把独立依赖和产物混入正式仓 | 缺镜像、目标前缀不符、脚本返回非零只说明构建问题 |
| 1826fda · nemu/src/isa/riscv32/inst.c（+146/−9） | 在原有 INSTPAT 链中加入格式、立即数与运算。先快照源寄存器，再算结果和去向，末尾强制清零 x0 | 错误往往早于最终 BAD。用第 3 节轨迹先查执行地址，再看写回宽度和链接寄存器 |
| 5bbb463 · nemu/src/utils/disasm.c（+11/−7） | 先看返回条数，再用短路保护 insn 的访问。检查实际消费长度，用一次 snprintf 格式化，按实际条数释放 | 让一次四字节取指包含两个压缩编码，核对日志和进程码 |
| 5bbb463 · nemu/src/monitor/sdb/expr.c（+21/−15） | eval 增加 execute 标志，从入口 true 递归传递。右侧开关为 execute && val1 != 0，嵌套层不能重新开启执行 | 分别用错误括号、未知寄存器、除零、越界地址验证。创建失败不能占用监视点槽 |

## 6. 运行与诊断

从 Workspace 用 `Tools/wsl-sandbox/sandbox.ps1 -Action Shell -Project ysyx` 进入。以下命令在 ysyx-workbench 下执行，前提是已按 [D3 立项单](../../../Todo/D3-RISC-V指令集与NEMU执行.md) 配置 riscv32、工具链与 Capstone。正式仓提供镜像生成器。下方的解释器运行命令要在 nemu 目录执行，因为共享库由相对路径加载。

```sh
test "$STUDYLAB_PROJECT" = ysyx || exit 2
bash tools/cpu-images.sh --all
make -C nemu -j2
cd nemu
bin=build/riscv32-nemu-interpreter
img=../am-kernels/tests/cpu-tests/build
"$bin" -b -l /tmp/dummy.log "$img/dummy-riscv32-nemu.bin"
"$bin" -b -l /tmp/wrong.log "$img/wrong-riscv32-nemu.bin"
echo "$?"   # 预期 1，同时检查 HIT BAD TRAP
printf '\377\377\377\377' >/tmp/d3-invalid.bin
"$bin" -b -l /tmp/d3-invalid.log /tmp/d3-invalid.bin
echo "$?"   # 预期 1，同时检查 invalid opcode 和 ABORT
"$bin" "$img/dummy-riscv32-nemu.bin"
```

交互中先 `si 4`，查 `p $ra` 与 `p $pc`，应分别是 0x80000010、0x80000018 的十进制值。再 `si 5`，PC 应回到 0x80000010，ra 为 0x8000002c。用 `x 1 0x80008ffc` 查先前保存的链接地址，再 `c`。如果从第一个断点开始查栈，保存动作尚未发生。

遇到失败先保留原始输出。宿主找不到 libcapstone 时查工作目录；设备地址 0xa00003f8 越界时回到调用 putch 的函数；若终止行只出现在标准输出，核对 TRACE_END。对任意非零退出都需分辨客户的 BAD、NEMU 拒绝编码和宿主信号。

## 7. 后续参考模型如何复用

这里的显式指令状态适合与 Spike 一类独立解释器对照。D7 先让 NEMU 作 DUT，把同一镜像、初始 PC 和寄存器送入独立 REF，逐条找首次分歧。D8 才交换角色，NEMU 作为共享库连接 NPC。两侧同源错误可能在第二步被掩盖，所以仍要保留独立期望的手写边界程序。按目标重编镜像，不能用 RV32IM 的动态覆盖代表 RV32E 的覆盖。

## 8. 验证基线与演进

2026-12-20 定稿。36 组 cpu-tests 中 33 组正常、wrong 预期 BAD、2 项延期。36 份 ELF 的静态覆盖和 34 组可核实的运行覆盖各 41/46。另一个边界微程序执行 420 条指令，覆盖 46/46。详见[正式工程实测记录、负向对照及复跑方法](devlog.md)。这些数字仅限当前指令清单，未宣称完整 ISA 合规、独立 DiffTest 或硬件验证完成。
