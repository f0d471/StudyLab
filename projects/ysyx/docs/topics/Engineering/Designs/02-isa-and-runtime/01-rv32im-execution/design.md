# NEMU RV32IM 指令译码、执行与显式验证架构设计

| 属性 | 内容 |
| --- | --- |
| 状态 | **参考工程初稿**（锚定参考工程 `ysyx-workbench-ref` 提交 `5b37d5f`，2026-12-13；相对 PA1 基线 `fc97f94`，主实现 `9c6c9a4` + 审查加固 `5b37d5f`） |
| 所属子系统域 | `02-isa-and-runtime`（指令集状态机、AM 裸机运行时、`klib`、加载器与系统软件） |
| 目标架构与内存布局 | `rv32im_zicsr / ilp32`（`CONFIG_MBASE = 0x80000000`，`CONFIG_MSIZE = 0x8000000`，即 128 MiB 线性物理内存 `[0x80000000, 0x87ffffff]`） |
| 关联立项单 | [D3-RISC-V指令集与NEMU执行.md](../../../Todo/D3-RISC-V指令集与NEMU执行.md) |
| 姊妹研发纪实 | [devlog.md](devlog.md) |

---

## 1. 问题背景与需求边界

### 1.1 为什么 PA1 完成后的 NEMU 仍无法执行任何真实 RV32 客户程序

PA1 阶段收官时，NEMU 的交互调试器、表达式求值引擎和监视点系统已经就位，但 `nemu/src/isa/riscv32/inst.c` 仍停留在最初的 78 行骨架：仅定义了 `TYPE_I`、`TYPE_U`、`TYPE_S`、`TYPE_N` 四种操作数格式，仅实现了内置 5 字镜像用到的 4 条指令（`auipc`、`lbu`、`sb`、`ebreak`）和兜底规则 `inv`。

当接入 Abstract Machine（AM）与 `am-kernels`（`ics2026`, `9c433f7`），将最简单的客户程序 `dummy-riscv32-nemu.bin`（120 字节）装载到 `0x80000000` 并以批处理模式运行，NEMU 在第一拍即触发异常终止（沙箱实测 `studylab-ysyx-ref-20261213T164008-214fd2d4`）：

```text
invalid opcode(PC = 0x80000000):
    13 04 00 00 17 91 00 00 ...
    00000413 00009117...
[src/cpu/cpu-exec.c:128 cpu_exec] nemu: ABORT at pc = 0x80000000
OLD_NEMU_DUMMY_RC=1
```

入口 `0x80000000` 处的 4 个小端字节 `13 04 00 00` 组成机器码 `0x00000413`，对应 `start.S` 第一条指令 `addi s0, zero, 0`（反汇编别名 `li s0, 0` / `mv s0, zero`）。因为 `inst.c` 中尚未登记 `addi`，匹配链一路穿透到兜底规则 `inv`，调用 `INV(s->pc)` 将 `nemu_state.state` 置为 `NEMU_ABORT` 并以退出码 `1` 终止。

要将 NEMU 建设成后续 AM 运行时、差分测试（DiffTest）和硬件处理器核（NPC）的可信软件参考模型，本阶段必须同时解决三个工程问题：

1. **补齐 RV32IM 译码与状态迁移闭环**：覆盖 RV32I 全部 6 种指令格式（`R/I/S/B/U/J`）、37 条计算/访存/分支/跳转指令、8 条 M 扩展乘除指令以及平台退出指令 `ebreak`，使 `(pc, gpr[0..31], pmem)` 的每拍状态迁移严格对齐 RISC-V 非特权规范。
2. **隔离宿主 C 语义与目标 ISA 的边界分歧**：在 x86-64 Linux 宿主机上用 C 语言模拟 32 位定宽整数时，移位量大于等于 32、64 位混合符号高半乘积、整数除零以及 `INT32_MIN / -1` 在宿主侧分别属于未定义行为（UB）、实现定义行为或直接触发硬件 `SIGFPE` 崩溃；而 RISC-V 规范对这些边界全部定义了无异常的确定性结果，必须在执行体中显式防护。
3. **建立反假绿的显式验证与三清单覆盖体系**：上游 `am-kernels/tests/cpu-tests/Makefile:28` 存在 `grep -q` 管道假绿缺陷，且 GCC 在 `rv32im_zicsr / ilp32` 下编译全部 36 个 `cpu-tests` 后从未生成 `lb`、`slti`、`ori`、`slt`、`mulhsu` 五条指令（静态与动态覆盖均止步于 `41/46`）。因此必须建设独立显式批处理测试器、纯汇编定向边界微测试、负向变异自检与三清单覆盖审计脚本。

### 1.2 交付能力清单与刻意裁剪边界

| 维度 | 本专题交付内容（Goals） | 刻意裁剪与延期边界（Non-Goals & Deferred） |
| --- | --- | --- |
| **指令译码与格式** | 补全 `TYPE_R`、`TYPE_B`、`TYPE_J` 操作数类型与 `immB()`（13 位）、`immJ()`（21 位）位重排宏；锁定移位与 R 型指令的 `funct7` 全部 7 位掩码 | 不支持压缩指令扩展（RVC 16 位定长），所有指令固定 4 字节步进 |
| **指令执行语义** | 实现 RV32I 37 条非系统指令、RV32M 8 条乘除指令与 `ebreak` 停机，共 46 条指令；保持末尾 `R(0) = 0` 硬连线零兜底 | `fence`、`ecall` 与 `Zicsr` 6 条指令（`csrrw/csrrs/csrrc/csrrwi/csrrsi/csrrci`）显式不实现，命中后落入 `inv` 报错，留待 CTE 异常、特权级与缓存一致性阶段 |
| **平台退出与访存约定** | 维持 AM `rv32im_zicsr / ilp32` 配置，通过 `ebreak` 读取 `a0`（`R(10)`）传回退出码 | `ebreak` 携带退出码仅是 NEMU 平台测试约定，不等价于 RISC-V 规范的断点异常；非对齐访存由宿主小端 `host_read`/`host_write` 透传，不触发地址非对齐异常 |
| **构建、验证与审计** | 新增离线 `am-kernels` 接入与 36 组镜像构建脚本 `tools/cpu-images.sh`；显式批处理 `check-pa2.sh`；78 断言纯汇编微测试 `edge_rv32im.S`；8 项带编译守卫变异脚本 `mutate-pa2.sh`；三清单审计 `coverage-audit.py` | `string` 与 `hello-str` 依赖尚未实现的 `klib` 字符串函数，按 PA 2.2 显式标记为 `DEFERRED` 交 D5 补验；`iringbuf`/DiffTest 基础设施交 D7 搭建 |

---

## 2. 系统全局架构与运行全链路

### 2.1 单指令执行数据通路与 NPC 硬件接口对偶

![NEMU RV32IM 单条指令执行数据通路与 NPC 硬件接口对偶](fig/01-rv32im-exec-datapath.svg)

NEMU 的单条指令解释执行围绕局部上下文 `Decode s` 组织，由 4 个严格解耦的阶段构成闭环：

1. **取指阶段（IF）**：`exec_once()` 将当前架构程序计数器 `cpu.pc` 同时赋给 `s->pc` 与 `s->snpc`，调用 `isa_exec_once(s)`；后者调用 `inst_fetch(&s->snpc, 4)` 从 `pmem` 读入 4 字节小端指令存入 `s->isa.inst`，并顺带把 `s->snpc` 推进为 `s->pc + 4`。
2. **模式匹配与操作数译码阶段（ID）**：`decode_exec(s)` 先默认设定 `s->dnpc = s->snpc`，再进入 `INSTPAT` 模式链。每个 `INSTPAT` 通过 `always_inline` 函数 `pattern_decode()` 在编译期将 32 位模式串常量折叠为 `(key, mask, shift)`，运行时只需一次移位、掩码与相等判断。命中后调用 `decode_operand()` 统一抽取 `rs1`/`rs2`/`rd` 并按 6 种格式读取寄存器源操作数与符号扩展立即数。
3. **执行与访存阶段（EX / MEM）**：在命中的动作体中分流至 4 类功能路径：RV32I 算术逻辑与移位（21 条）、加载存储 `Mr`/`Mw` 与符号扩展（8 条）、分支跳转更新 `s->dnpc`（8 条）、RV32M 64 位乘法与带边界保护除法（8 条）；平台停机 `ebreak` 调用 `NEMUTRAP(s->pc, R(10))`，未识别编码落入 `inv` 调用 `INV(s->pc)`。
4. **提交与写回阶段（WB）**：`INSTPAT_END()` 之后统一执行 `R(0) = 0` 保证 `x0` 恒为零；返回 `exec_once()` 后将 `s->dnpc` 写入 `cpu.pc`；随后 `execute()` 递增 `g_nr_guest_inst` 并调用 `trace_and_difftest()` 执行反汇编日志、`CONFIG_WATCHPOINT` 监视点扫描与后续 DiffTest 比对。

### 2.2 从入口到进程退出的完整调用树

下述调用树锚定参考工程 `ysyx-workbench-ref` 提交 `5b37d5f`，`[D3 核心/新增]` 标出了本专题全部代码落点：

```text
main()                                              [nemu/src/nemu-main.c:23]
 ├── init_monitor(argc, argv)                       [nemu/src/monitor/monitor.c:99]
 │    ├── parse_args(argc, argv)                    解析 -b(批处理) / --log=<file> / 镜像路径
 │    ├── init_log(log_file)                        打开日志文件，受 CONFIG_TRACE_END=10000 门控 [log.c:23]
 │    ├── init_mem()                                初始化 128 MiB pmem（默认 CONFIG_MEM_RANDOM=y 随机填充）[paddr.c:44]
 │    ├── init_isa()                                复位 cpu.pc = 0x80000000, cpu.gpr[0] = 0 [init.c:37]
 │    ├── load_img()                                将 cpu-tests/*.bin 或 edge_rv32im.bin 载入 0x80000000
 │    ├── init_sdb() / init_disasm()                初始化正则、监视点池与 Capstone 相对路径库
 │    └── welcome()
 │
 ├── engine_start()                                 [nemu/src/engine/interpreter/init.c:20]
 │    └── sdb_mainloop()                            [nemu/src/monitor/sdb/sdb.c:270]
 │         └── [批处理 -b]: cmd_c(NULL) -> cpu_exec(-1)  [nemu/src/cpu/cpu-exec.c:108]
 │              └── execute(n)                      [nemu/src/cpu/cpu-exec.c:82]
 │                   ├── exec_once(&s, cpu.pc)      [nemu/src/cpu/cpu-exec.c:51]
 │                   │    ├── s->pc = pc; s->snpc = pc;
 │                   │    ├── isa_exec_once(&s)     [nemu/src/isa/riscv32/inst.c:138]
 │                   │    │    ├── inst_fetch(&s->snpc, 4)    [include/cpu/ifetch.h:20]
 │                   │    │    │    └── vaddr_ifetch -> paddr_read(pc, 4); snpc += 4
 │                   │    │    └── decode_exec(&s)  [nemu/src/isa/riscv32/inst.c:55]   <-- [D3 核心]
 │                   │    │         ├── s->dnpc = s->snpc
 │                   │    │         ├── INSTPAT 链 (46 条指令 + inv) [inst.c:66-131]   <-- [D3 新增]
 │                   │    │         │    └── decode_operand() 6 种格式 [inst.c:38-53]  <-- [D3 新增]
 │                   │    │         └── R(0) = 0    [inst.c:133]
 │                   │    ├── cpu.pc = s->dnpc      [cpu-exec.c:55]
 │                   │    └── [CONFIG_ITRACE]       格式化 s->logbuf + Capstone 反汇编
 │                   ├── g_nr_guest_inst++
 │                   ├── trace_and_difftest(&s, cpu.pc)       [cpu-exec.c:38]
 │                   │    ├── ITRACE_COND -> log_write (受 log_enable() 窗口门控)
 │                   │    ├── IFDEF(CONFIG_DIFFTEST, difftest_step)
 │                   │    └── CONFIG_WATCHPOINT -> wp_difftest_check(dnpc)
 │                   └── if (nemu_state.state != NEMU_RUNNING) break
 │
 └── return is_exit_status_bad()                    [nemu/src/utils/state.c:20]
      (仅当 (NEMU_END && halt_ret == 0) || NEMU_QUIT 时返回 0；BAD TRAP/ABORT 均返回 1)
```

### 2.3 软件参考模型（NEMU）与硬件微架构（NPC）对偶关系

本阶段在 `inst.c` 中固化下来的每一条数据通路边界，在后续 D8/C 阶段编写 Chisel/Verilog 处理器核（NPC）时都存在一一对应的硬件结构：

| 抽象机制 | NEMU 软件状态机形态（本专题 D3 / PA2.1） | NPC 硬件微架构对偶形态（后续 D8 / C 阶段） |
| --- | --- | --- |
| **三类 PC 分离** | `s->pc` 保存当前指令地址；`s->snpc = s->pc + 4` 供顺序执行与 `jal`/`jalr` 写回链接地址；`s->dnpc` 经由跳转/分支改写并最终赋给 `cpu.pc` | IFU 输出 `pc_reg` 与 `snpc = pc_reg + 4`；EXU/BRU 计算 `dnpc`；PC 触发器在时钟上升沿由 `pc_next` 多路选择器锁存 |
| **指令模式译码** | `INSTPAT` 宏把 32 位模式串在编译期折叠为 `(key, mask, shift)` 顺序比较并跳转至 `INSTPAT_END` | IDU 组合逻辑（Chisel `ListLookup` / `BitPat` 或 Verilog `casez`）并行产出 `alu_op`、`mem_wen`、`br_type` 等控制信号 |
| **立即数生成** | `decode_operand()` 按 6 种格式调用 `immI`/`immU`/`immS`/`immB`/`immJ` 拼接并 `SEXT` | `ImmGen` 纯组合电路：多路选择器按格式重排 `inst[31:7]` 各固定位段，高位全部复用 `inst[31]` 扇出 |
| **访存宽度与字节对齐** | `Mr(addr, 1/2/4)` 配合 `SEXT(..., 8/16)`；`Mw(addr, 1/2/4, src2)` 按宿主小端写入局部字节 | LSU 写路径按 `addr[1:0]` 将写数据和 `wmask`（`0001`/`0011`/`1111`）左移对齐总线字；读路径按 `addr[1:0]` 右移截取字节/半字并做符号或零扩展 |
| **M 扩展乘除单元** | 64 位乘法取高低 32 位；除法前显式三元分支拦截除零与 `INT32_MIN / -1` | 多周期 Booth 乘法器与不恢复余数除法器，前端特例检测逻辑在 1 拍内直接旁路返回 `-1`/`src1`/`INT32_MIN`/`0` |
| **硬连线零寄存器** | `decode_exec()` 结尾无条件执行 `R(0) = 0` | 寄存器堆写使能门控 `rf_wen && (rd != 5'd0)`，组合读口 `rs == 0 ? 32'd0 : rf[rs]` |
| **平台停机与差分对齐** | `ebreak` 调用 `NEMUTRAP(s->pc, R(10))` 结束解释循环 | 译码识别 `ebreak` 后通过 DPI-C 调用 `npc_trap(gpr[10])`，每条指令提交时由 DiffTest 逐拍核对 `pc` 与 `gpr[0..31]` |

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

以真实指令 `addi`（`inst.c:96`）与 `srai`（`inst.c:104`）和兜底规则 `inv`（`inst.c:130`）为例，手工推演展开结果：

| 指令 | 模式串（32 位，去除空格） | 折叠后 `key` | 折叠后 `mask` | 折叠后 `shift` | 代入 `0x00000413` (`addi s0, zero, 0`) 的判定结果 |
| --- | --- | --- | --- | --- | --- |
| `addi` | `?????????????????000?????0010011` | `0x00000013` | `0x0000707f` | `0` | `((0x00000413 >> 0) & 0x0000707f) == 0x00000013`（命中） |
| `srai` | `0100000??????????101?????0010011` | `0x40005013` | `0xfe00707f` | `0` | `((0x00000413 >> 0) & 0xfe00707f) == 0x00000013 != 0x40005013`（跳过） |
| `inv` | `????????????????????????????????` | `0x00000000` | `0x00000000` | `32` | `((0x00000413 >> 32) & 0) == 0`（恒真兜底） |

因为 `pattern` 是编译期字符串常量且 `pattern_decode` 强制内联，GCC 在 `-O2` 下将整个字符串循环彻底常量折叠，运行时每条 `INSTPAT` 只剩下 1 次位与和 1 次比较。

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

| 格式 | `inst.c` 宏定义（`inst.c:32-36`） | 有效位宽与对齐 | 真实指令机器码推演 |
| --- | --- | --- | --- |
| `immI` | `SEXT(BITS(i, 31, 20), 12)` | 12 位有符号 `[-2048, +2047]` | `dummy` `0x80000008`: `0xffc10113` (`addi sp, sp, -4`) -> `BITS(i,31,20) = 0xffc` -> `SEXT(0xffc, 12) = 0xfffffffc` (`-4`) |
| `immU` | `SEXT(BITS(i, 31, 12), 20) << 12` | 高 20 位，低 12 位补 0 | `dummy` `0x80000004`: `0x00009117` (`auipc sp, 0x9`) -> `BITS(i,31,12) = 0x00009` -> `<< 12` 得 `0x00009000` |
| `immS` | `(SEXT(BITS(i, 31, 25), 7) << 5) \| BITS(i, 11, 7)` | 12 位有符号 `[-2048, +2047]` | `dummy` `0x80000024`: `0x00112623` (`sw ra, 12(sp)`) -> 高 7 位 `0x00`、低 5 位 `0x0c` -> `0x0000000c` (`+12`) |
| `immB` | `(SEXT(BITS(i, 31, 31), 1) << 12) \| (BITS(i, 7, 7) << 11) \| (BITS(i, 30, 25) << 5) \| (BITS(i, 11, 8) << 1)` | 13 位有符号偶数 `[-4096, +4094]` | `edge_rv32im.S` `bwd_loop` 回跳 `-8` 字节：`bit[31]=1`、`bit[7]=1`、`bit[30:25]=0x3f`、`bit[11:8]=0xc` -> `0xfffff000 \| 0x800 \| 0x7e0 \| 0x18 = 0xfffffff8` (`-8`) |
| `immJ` | `(SEXT(BITS(i, 31, 31), 1) << 20) \| (BITS(i, 19, 12) << 12) \| (BITS(i, 20, 20) << 11) \| (BITS(i, 30, 21) << 1)` | 21 位有符号偶数 `[-1 MiB, +1 MiB - 2]` | `dummy` `0x80000028`: `0xfe9ff0ef` (`jal ra, -24`) -> `bit[31]=1`、`bit[19:12]=0xff`、`bit[20]=1`、`bit[30:21]=0x3f4` -> `0xfff00000 \| 0xff000 \| 0x800 \| 0x7e8 = 0xffffffe8` (`-24`) |

---

### 3.3 三 PC 协同、小端访存扩展、移位掩码与 `jalr` 源目的重叠

#### 1. `s->pc`、`s->snpc` 与 `s->dnpc` 的完整 13 拍流转（`dummy` 实测轨迹）
`dummy-riscv32-nemu.bin` 从启动到 `HIT GOOD TRAP` 恰好执行 **13 条动态指令**（沙箱实测 `insts=13`）。下表完整呈现每一拍中三个 PC 字段与寄存器/内存的真实演变：

| 拍号 | `s->pc` | 机器码 | 原生指令 | `s->snpc` | `s->dnpc` | 架构状态更新 |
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
- **移位掩码**：RV32I 规定移位量仅取低 5 位（`0..31`）。若直接写 `src1 << src2`，当 `src2 = 32` 时在 C 语言中属于未定义行为。代码统一以 `BITS(imm, 4, 0)` / `BITS(src2, 4, 0)` 截断移位量，并在 `srai`/`sra` 前将 `src1` 转为 `sword_t`（`int32_t`，依赖 GCC 在 x86-64 下文档明确保证的有符号数算术右移语义）。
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

代码中在执行任何宿主 C `/`、`%` 运算符之前，用三元条件短路拦截上述全部特例（`inst.c:123-126`）。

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

#### 2. 显式批处理、纯汇编定向测试与变异自检三层防线
本工程在不修改独立仓库 `am-kernels` 的前提下，于 `nemu/tests/pa2/` 建立三层独立验证体系：
- **显式批处理层（`check-pa2.sh`）**：每个用例在 `timeout 30` 下以 `-b --log=<log>` 独立执行，分别校验退出码（正例 `rc == 0`、`wrong` `0 < rc < 128`）、日志文件非空（`-s "$log"` 防缺日志）、stdout 精确命中 `HIT GOOD TRAP` / `HIT BAD TRAP` 且 stdout 与 log 均无 `ABORT`/`invalid opcode`，并断言分区总数严格等于 `33 + 1 + 2 = 36`。
- **纯汇编定向边界层（`edge_rv32im.S`）**：采用 `.option norvc` 禁止压缩指令并手写 78 项边界断言，运行前先用 `riscv64-unknown-elf-objdump -d -M no-aliases` 断言全部 46 条目标助记符确实存在于 ELF 中（防止工具链改写或遗漏）。
- **负向变异自检层（`mutate-pa2.sh`）**：6 项源码变异 + 2 项镜像级框架变异，并在 `expect_red_stage` 中强制断言 `[PASS] NEMU builds cleanly`，防止变异误破坏编译导致假阳通过。

---

## 4. 数据结构与接口契约总表

### 4.1 核心数据结构、类型与宏契约

| 符号与定义位置 | 类型 / 签名 | 物理含义、取值范围与不变量 |
| --- | --- | --- |
| `Decode`<br>(`include/cpu/decode.h:21-27`) | `struct { vaddr_t pc, snpc, dnpc; ISADecodeInfo isa; char logbuf[128]; }` | 单指令执行上下文；`snpc == pc + 4`（RV32 定宽）；`dnpc` 初始为 `snpc`，分支/跳转时改写 |
| `CPU_state cpu`<br>(`src/cpu/cpu-exec.c:31`) | `{ word_t gpr[32]; vaddr_t pc; }` | 客户架构状态；复位 `pc = 0x80000000`；不变量 `cpu.gpr[0] == 0` 每拍结束强制成立 |
| `word_t` / `sword_t`<br>(`include/common.h:38-39`) | `uint32_t` / `int32_t`（RV32 下） | 目标机定宽无符号/有符号字类型，隔离宿主 LP64 宽整型差异 |
| `BITS(x, hi, lo)` / `SEXT(x, len)`<br>(`include/macro.h:87-88`) | 位段提取与位域符号扩展宏，返回 `uint64_t` | `hi >= lo`；`SEXT` 用 `int64_t n : len` 扩展后转 `uint64_t`，保证后续左移无 UB |
| `decode_operand(...)`<br>(`inst.c:38-53`) | `static void (Decode *s, int *rd, word_t *src1, word_t *src2, word_t *imm, int type)` | 统一抽取 `rs1`/`rs2`/`rd`，按 `TYPE_R/I/S/B/U/J/N` 读取寄存器与立即数；非法 `type` 立即 `panic` |
| `decode_exec(Decode *s)`<br>(`inst.c:55-136`) | `static int (Decode *s)` | 顺序匹配 46 条 `INSTPAT` + 兜底 `inv`，结尾执行 `R(0) = 0`，返回 `0` |
| `isa_exec_once(Decode *s)`<br>(`inst.c:138-141`) | `int (Decode *s)` | 取指 4 字节推进 `s->snpc`，委托 `decode_exec(s)` 完成译码执行 |

### 4.2 全部 46 条 RV32IM + `ebreak` 指令编码与执行语义总表（`inst.c:68-130`）

| 行号 | 指令 | 格式 | `funct7`(或 `imm12`) / `funct3` / `opcode` | 执行体与架构语义 | 关键规范边界 |
| --- | --- | --- | --- | --- | --- |
| 68 | `lui` | U | `--- / --- / 0110111` | `R(rd) = imm` | 低 12 位恒补 0 |
| 69 | `auipc` | U | `--- / --- / 0010111` | `R(rd) = s->pc + imm` | 基址为当前 `s->pc`，非 `s->snpc` |
| 72 | `jal` | J | `--- / --- / 1101111` | `s->dnpc = s->pc + imm; R(rd) = s->snpc` | 21 位有符号偶偏移，链接写入 `s->snpc` |
| 73 | `jalr` | I | `--- / 000 / 1100111` | `s->dnpc = (src1 + imm) & ~(word_t)1; R(rd) = s->snpc` | 目标最低位清零；`rd == rs1` 不互相覆盖 |
| 76 | `beq` | B | `--- / 000 / 1100011` | `if (src1 == src2) s->dnpc = s->pc + imm` | 相等跳转，13 位有符号偶偏移 |
| 77 | `bne` | B | `--- / 001 / 1100011` | `if (src1 != src2) s->dnpc = s->pc + imm` | 不等跳转 |
| 78 | `blt` | B | `--- / 100 / 1100011` | `if ((sword_t)src1 < (sword_t)src2) s->dnpc = s->pc + imm` | 有符号小于 |
| 79 | `bge` | B | `--- / 101 / 1100011` | `if ((sword_t)src1 >= (sword_t)src2) s->dnpc = s->pc + imm` | 有符号大于等于 |
| 80 | `bltu` | B | `--- / 110 / 1100011` | `if (src1 < src2) s->dnpc = s->pc + imm` | 无符号小于 |
| 81 | `bgeu` | B | `--- / 111 / 1100011` | `if (src1 >= src2) s->dnpc = s->pc + imm` | 无符号大于等于 |
| 84 | `lb` | I | `--- / 000 / 0000011` | `R(rd) = SEXT(Mr(src1 + imm, 1), 8)` | 1 字节读 + 符号扩展至 32 位 |
| 85 | `lh` | I | `--- / 001 / 0000011` | `R(rd) = SEXT(Mr(src1 + imm, 2), 16)` | 2 字节小端读 + 符号扩展至 32 位 |
| 86 | `lw` | I | `--- / 010 / 0000011` | `R(rd) = Mr(src1 + imm, 4)` | 4 字节小端字读 |
| 87 | `lbu` | I | `--- / 100 / 0000011` | `R(rd) = Mr(src1 + imm, 1)` | 1 字节读 + 零扩展 |
| 88 | `lhu` | I | `--- / 101 / 0000011` | `R(rd) = Mr(src1 + imm, 2)` | 2 字节小端读 + 零扩展 |
| 91 | `sb` | S | `--- / 000 / 0100011` | `Mw(src1 + imm, 1, src2)` | 仅写低 8 位，相邻字节不变 |
| 92 | `sh` | S | `--- / 001 / 0100011` | `Mw(src1 + imm, 2, src2)` | 仅写低 16 位，相邻字节不变 |
| 93 | `sw` | S | `--- / 010 / 0100011` | `Mw(src1 + imm, 4, src2)` | 写完整 32 位小端字 |
| 96 | `addi` | I | `--- / 000 / 0010011` | `R(rd) = src1 + imm` | 无符号模 $2^{32}$ 回绕加法 |
| 97 | `slti` | I | `--- / 010 / 0010011` | `R(rd) = ((sword_t)src1 < (sword_t)imm)` | 有符号比较，结果 0/1 |
| 98 | `sltiu` | I | `--- / 011 / 0010011` | `R(rd) = (src1 < imm)` | 12 位立即数先符号扩展成 32 位再无符号比较 |
| 99 | `xori` | I | `--- / 100 / 0010011` | `R(rd) = src1 ^ imm` | `xori rd, rs1, -1` 等价按位取反 `not` |
| 100 | `ori` | I | `--- / 110 / 0010011` | `R(rd) = src1 \| imm` | 立即数先符号扩展 |
| 101 | `andi` | I | `--- / 111 / 0010011` | `R(rd) = src1 & imm` | 立即数先符号扩展 |
| 102 | `slli` | I | `0000000 / 001 / 0010011` | `R(rd) = src1 << BITS(imm, 4, 0)` | 锁定高 7 位全 0；`shamt` 取低 5 位 |
| 103 | `srli` | I | `0000000 / 101 / 0010011` | `R(rd) = src1 >> BITS(imm, 4, 0)` | 逻辑右移，高补 0 |
| 104 | `srai` | I | `0100000 / 101 / 0010011` | `R(rd) = (sword_t)src1 >> BITS(imm, 4, 0)` | 算术右移，高补符号位 |
| 107 | `add` | R | `0000000 / 000 / 0110011` | `R(rd) = src1 + src2` | 无符号模 $2^{32}$ 回绕 |
| 108 | `sub` | R | `0100000 / 000 / 0110011` | `R(rd) = src1 - src2` | 无符号模 $2^{32}$ 回绕 |
| 109 | `sll` | R | `0000000 / 001 / 0110011` | `R(rd) = src1 << BITS(src2, 4, 0)` | 仅取 `src2[4:0]`，防 `>= 32` 移位 UB |
| 110 | `slt` | R | `0000000 / 010 / 0110011` | `R(rd) = ((sword_t)src1 < (sword_t)src2)` | 有符号比较 |
| 111 | `sltu` | R | `0000000 / 011 / 0110011` | `R(rd) = (src1 < src2)` | 无符号比较（`sltu rd, x0, rs2` 为 `snez`） |
| 112 | `xor` | R | `0000000 / 100 / 0110011` | `R(rd) = src1 ^ src2` | 按位异或 |
| 113 | `srl` | R | `0000000 / 101 / 0110011` | `R(rd) = src1 >> BITS(src2, 4, 0)` | 逻辑右移，仅取 `src2[4:0]` |
| 114 | `sra` | R | `0100000 / 101 / 0110011` | `R(rd) = (sword_t)src1 >> BITS(src2, 4, 0)` | 算术右移，仅取 `src2[4:0]` |
| 115 | `or` | R | `0000000 / 110 / 0110011` | `R(rd) = src1 \| src2` | 按位或 |
| 116 | `and` | R | `0000000 / 111 / 0110011` | `R(rd) = src1 & src2` | 按位与 |
| 119 | `mul` | R | `0000001 / 000 / 0110011` | `R(rd) = src1 * src2` | 乘积低 32 位（有/无符号一致） |
| 120 | `mulh` | R | `0000001 / 001 / 0110011` | `R(rd) = (word_t)((uint64_t)((int64_t)(sword_t)src1 * (int64_t)(sword_t)src2) >> 32)` | 有符号×有符号高 32 位 |
| 121 | `mulhsu` | R | `0000001 / 010 / 0110011` | `R(rd) = (word_t)(((uint64_t)(int64_t)(sword_t)src1 * (uint64_t)(word_t)src2) >> 32)` | 有符号×无符号高 32 位 |
| 122 | `mulhu` | R | `0000001 / 011 / 0110011` | `R(rd) = (word_t)(((uint64_t)src1 * (uint64_t)src2) >> 32)` | 无符号×无符号高 32 位 |
| 123 | `div` | R | `0000001 / 100 / 0110011` | 拦截 `src2 == 0 -> -1` 与 `INT32_MIN/-1 -> INT32_MIN`，否则 `(sword_t)src1 / (sword_t)src2` | 防宿主 `SIGFPE`，向零截断 |
| 124 | `divu` | R | `0000001 / 101 / 0110011` | 拦截 `src2 == 0 -> 0xffffffff`，否则 `src1 / src2` | 防宿主 `SIGFPE` |
| 125 | `rem` | R | `0000001 / 110 / 0110011` | 拦截 `src2 == 0 -> src1` 与 `INT32_MIN/-1 -> 0`，否则 `(sword_t)src1 % (sword_t)src2` | 余数符号同被除数 |
| 126 | `remu` | R | `0000001 / 111 / 0110011` | 拦截 `src2 == 0 -> src1`，否则 `src1 % src2` | 防宿主 `SIGFPE` |
| 129 | `ebreak` | N | `000000000001 (rs1=rd=0) / 000 / 1110011` | `NEMUTRAP(s->pc, R(10))` | 读取 `a0` 作为退出码，置 `NEMU_END` |
| 130 | `inv` | N | 全 `?` 兜底 | `INV(s->pc)` | 未实现/非法编码报错并置 `NEMU_ABORT` |

> 显式延期未实现清单（8 条，落入 `inv`）：`fence`（`opcode=0001111`）、`ecall`（`0x00000073`）、`Zicsr` 6 条指令（`csrrw`、`csrrs`、`csrrc`、`csrrwi`、`csrrsi`、`csrrci`，`opcode=1110011`）。

### 4.3 验证脚本与构建接口契约

| 脚本 / 目标 | 输入参数与环境变量 | 退出码与输出后置条件 |
| --- | --- | --- |
| `tools/cpu-images.sh [NAMES \| --all]` | 强校验 `STUDYLAB_PROJECT == ysyx-ref`、`AM_HOME/Makefile` 存在；内部固定 `CFLAGS=-ffreestanding`、`CROSS_COMPILE=riscv64-unknown-elf-` | 每个用例均产出非空 `.elf`/`.bin`/`.txt` 并输出 `BUILT ...` 与 `TOTAL_BUILT=N`；任一失败立即以非零码终止 |
| `nemu/tests/pa2/check-pa2.sh [STAGE]` | `STAGE` 取 `t1\|t2\|t3\|t4\|edge\|t5\|pa1\|all`；可选 `PA2_IMG_DIR`（默认 `am-kernels/.../build`）、`PA2_TIMEOUT_SEC`（默认 `30`） | 仅当 `FAIL == 0` 返回 `0`；输出 `Summary: <P> PASS / <F> FAIL / <D> DEFERRED` |
| `nemu/tests/pa2/mutate-pa2.sh` | 强校验 `STUDYLAB_PROJECT == ysyx-ref`；无参数 | 退出时 `trap restore_all EXIT` 自动恢复 `inst.c` 并重编干净 NEMU；仅当 `BAD == 0` 返回 `0` |
| `nemu/tests/pa2/coverage-audit.py` | 强校验 `STUDYLAB_PROJECT == ysyx-ref`；要求 `build/` 已有 36 组 ELF/BIN | 输出 54 行覆盖矩阵与 7 项汇总统计；文件数量不等于 36 时立刻非零退出 |

---

## 5. 仓库全量代码改动总账与逐文件深度解析

参考工程 `ysyx-workbench-ref` 提交区间 `fc97f94..5b37d5f`（主实现 `9c6c9a4` + 独立盲审加固 `5b37d5f`）共修改或新建 **9 个受控文件，累计 `+1,064` 行、`-3` 行**（其中生产代码仅 `nemu/src/isa/riscv32/inst.c` 一处 `+65 / -2`）。以下先列全量总账，再逐一对全部 9 个文件按「改前原貌 -> 改后清单与核心代码 -> 逐段逻辑与含义 -> 反事实检验」完整拆解。

| 序号 | 文件路径（相对参考仓根） | 精确 diff（Before -> After 行数） | 角色定位 |
| --- | --- | --- | --- |
| 1 | `nemu/src/isa/riscv32/inst.c` | `+65 / -2`（78 -> 141 行） | RV32IM 译码格式、立即数宏与 46 条指令执行体（唯一生产代码文件） |
| 2 | `nemu/Makefile` | `+4 / -1`（82 -> 85 行） | 新增 `pa2-check` 伪目标接入全量显式回归 |
| 3 | `.gitignore` | `+1 / -0`（22 -> 23 行） | 忽略独立上游仓库 `/am-kernels`，防主仓误跟踪嵌套 Git 目录 |
| 4 | `nemu/.gitignore` | `+2 / -0`（13 -> 15 行） | 白名单放行 `nemu/` 下的 `.py` 与 `.S` 测试脚本及汇编微测试源码 |
| 5 | `tools/cpu-images.sh` | `+45 / -0`（0 -> 45 行） | 沙箱 `ysyx-ref` 专用 36 组 RV32 镜像构建脚本 |
| 6 | `nemu/tests/pa2/edge_rv32im.S` | `+358 / -0`（0 -> 358 行） | `.option norvc` 纯汇编 78 断言定向边界微测试 |
| 7 | `nemu/tests/pa2/check-pa2.sh` | `+277 / -0`（0 -> 277 行） | 分段与全量显式批处理测试框架（含 PA1 回归） |
| 8 | `nemu/tests/pa2/mutate-pa2.sh` | `+138 / -0`（0 -> 138 行） | 8 项带编译守卫的负向变异与框架假绿自检脚本 |
| 9 | `nemu/tests/pa2/coverage-audit.py` | `+174 / -0`（0 -> 174 行） | RV32IM + Zicsr 三清单静态/动态指令覆盖审计工具 |

---

### 文件 1：`nemu/src/isa/riscv32/inst.c`（78 -> 141 行，`+65 / -2`）

1. **改前原貌（Before，`fc97f94`）**：仅声明 `TYPE_I, TYPE_U, TYPE_S, TYPE_N` 与 `immI/immU/immS`，`decode_exec()` 内仅有 `auipc`、`lbu`、`sb`、`ebreak` 与兜底 `inv` 五条 `INSTPAT`。
2. **改后代码清单与核心片段（After，`5b37d5f`）**：
   - 操作数格式与立即数宏（`#L25-L36`）：
     ```c
     enum {
       TYPE_R, TYPE_I, TYPE_S, TYPE_B, TYPE_U, TYPE_J,
       TYPE_N, // none
     };
     #define immB() do { *imm = (SEXT(BITS(i, 31, 31), 1) << 12) | (BITS(i, 7, 7) << 11) \
                          | (BITS(i, 30, 25) << 5) | (BITS(i, 11, 8) << 1); } while(0)
     #define immJ() do { *imm = (SEXT(BITS(i, 31, 31), 1) << 20) | (BITS(i, 19, 12) << 12) \
                          | (BITS(i, 20, 20) << 11) | (BITS(i, 30, 21) << 1); } while(0)
     ```
   - `decode_operand()` 完整 6 格式分发（`#L38-L53`）：补齐 `TYPE_R`（`src1R(); src2R();`）、`TYPE_B`（`src1R(); src2R(); immB();`）、`TYPE_J`（`immJ();`）。
   - `decode_exec()` 全部 46 条指令规则（`#L67-L130`）与 `R(0) = 0;`（`#L133`），核心边界防护片段（`#L73, #L119-L126`）：
     ```c
     INSTPAT("??????? ????? ????? 000 ????? 11001 11", jalr   , I, s->dnpc = (src1 + imm) & ~(word_t)1; R(rd) = s->snpc);
     ...
     INSTPAT("0000001 ????? ????? 001 ????? 01100 11", mulh   , R, R(rd) = (word_t)((uint64_t)((int64_t)(sword_t)src1 * (int64_t)(sword_t)src2) >> 32));
     INSTPAT("0000001 ????? ????? 010 ????? 01100 11", mulhsu , R, R(rd) = (word_t)(((uint64_t)(int64_t)(sword_t)src1 * (uint64_t)(word_t)src2) >> 32));
     INSTPAT("0000001 ????? ????? 100 ????? 01100 11", div    , R, R(rd) = (src2 == 0 ? (word_t)-1 : ((sword_t)src1 == INT32_MIN && (sword_t)src2 == -1) ? (word_t)INT32_MIN : (word_t)((sword_t)src1 / (sword_t)src2)));
     INSTPAT("0000001 ????? ????? 110 ????? 01100 11", rem    , R, R(rd) = (src2 == 0 ? src1 : ((sword_t)src1 == INT32_MIN && (sword_t)src2 == -1) ? 0 : (word_t)((sword_t)src1 % (sword_t)src2)));
     ```
3. **逐段逻辑与含义**：按功能域（U 型、无条件跳转、条件分支、加载、存储、I 型 ALU、R 型 ALU、RV32M、平台停机与兜底）分块排布，使每一条指令的位掩码、格式枚举和状态转移单行对应、便于逐条对照 RISC-V 非特权手册审计；所有 `R(rd)` 写入后统一由第 133 行 `R(0) = 0;` 保证 `x0` 零寄存器不变量。
4. **反事实检验**：以下 6 类错误已全部在 `mutate-pa2.sh` M1~M6 中实测验证可被捕获：将 `immJ` 的 `BITS(i,30,21) << 1` 错移为 `<< 2`（`dummy` 跳飞）、`srai` 漏 `(sword_t)`（算术右移变逻辑右移）、`lb` 漏 `SEXT(..., 8)`（负数变正数）、`jalr` 漏 `& ~(word_t)1`（奇地址跳转失败）、`mulhsu` 误将 `src2` 符号扩展（`(-1)*0xffffffff` 错算为 `0`）、`div` 除零错返 `0` 或去掉分支（返回错值或宿主 `SIGFPE`）。

---

### 文件 2：`nemu/Makefile`（82 -> 85 行，`+4 / -1`）

1. **改前原貌（Before）**：末尾仅定义 `count` 与 `pa1-check` 两个工程辅助伪目标（`#L69-L82`）。
2. **改后代码清单（After，`nemu/Makefile:79-85`）**：
   ```makefile
   pa1-check:
   	@bash $(NEMU_HOME)/tests/pa1/check-pa1.sh all

   pa2-check:
   	@bash $(NEMU_HOME)/tests/pa2/check-pa2.sh all

   .PHONY: count pa1-check pa2-check
   ```
3. **逐段逻辑与含义**：提供与 `pa1-check` 对称的一键回归入口 `make -C nemu pa2-check`，通过 `$(NEMU_HOME)` 定位脚本并声明为 `.PHONY` 伪目标，保证在工作台根目录或 `nemu/` 目录下调用行为一致。
4. **反事实检验**：若省略 `.PHONY` 中的 `pa2-check`，一旦目录出现同名文件将跳过回归；若省略该入口则需每次手工拼装完整脚本路径。

---

### 文件 3：`.gitignore`（22 -> 23 行，`+1 / -0`）

1. **改前原貌（Before）**：第 13-14 行忽略独立仓库 `/fceux-am` 与 `/nvboard`，不含 `/am-kernels`。
2. **改后代码清单（After，`.gitignore:13-15`）**：
   ```gitignore
   /fceux-am
   /nvboard
   /am-kernels
   ```
3. **逐段逻辑与含义**：`am-kernels` 作为独立 Git 仓库离线克隆至参考工作台根目录，在 `.gitignore` 中将其显式忽略，既防止参考主仓把嵌套仓库登记为 gitlink/未跟踪目录，又与上游 `init.sh` 及 `/nvboard` 的隔离管理方式一致。
4. **反事实检验**：若不加 `/am-kernels`，`git status` 会持续报告未跟踪嵌套仓库或诱导误执行 `git add am-kernels` 污染主仓历史。

---

### 文件 4：`nemu/.gitignore`（13 -> 15 行，`+2 / -0`）

1. **改前原貌（Before）**：采用全忽略 + 白名单模式（`*.*`、`*`），仅放行 `Makefile`、`*.mk`、`*.[cSh]`、`*.cc`、`*.sh`、`.gitignore`、`README.md`、`Kconfig`。
2. **改后代码清单（After，`nemu/.gitignore:8-11`）**：
   ```gitignore
   !*.sh
   !*.py
   !*.S
   !.gitignore
   ```
3. **逐段逻辑与含义**：补充放行 `.py`（覆盖审计脚本 `coverage-audit.py`）和显式大写 `.S`（定向汇编微测试 `edge_rv32im.S`），避免在大小写策略或白名单组合规则下被 `git add` 拒绝（实测见 `devlog.md` Bug R3）。
4. **反事实检验**：未增补这两行时，提交 `9c6c9a4` 前执行 `git add nemu/tests/pa2/*` 直接以退出码 `1` 报错并拒收 `coverage-audit.py` 与 `edge_rv32im.S`。

---

### 文件 5：`tools/cpu-images.sh`（0 -> 45 行，`+45 / -0`）

1. **改前原貌（Before）**：参考仓此前无 RV32 `cpu-tests` 批量构建脚本。
2. **改后代码清单与关键逻辑（After，`tools/cpu-images.sh:1-45`）**：
   - 沙箱与环境变量门禁（`#L6-L10`）：校验 `STUDYLAB_PROJECT == ysyx-ref` 且 `$AM_HOME/Makefile` 存在，防误在宿主机或其他项目触发构建。
   - 工具链与独立编译模式配置（`#L12-L15`）：设置 `LC_ALL=C`、`CFLAGS=-ffreestanding`、`prefix=riscv64-unknown-elf-` 并打印编译器首行版本。
   - 参数展开与顺序构建循环（`#L17-L45`）：缺省构建 `dummy add wrong`，`--all` 时按 `LC_ALL=C` 排序遍历全部 36 个 `tests/*.c`；用临时 Makefile 驱动 `make -s -f "$mk" ARCH=riscv32-nemu CROSS_COMPILE="$prefix" image`，逐项验证 `.elf`/`.bin`/`.txt` 均非空并累计输出 `TOTAL_BUILT=36`。
3. **逐段逻辑与含义**：将「镜像构建」与「模拟器执行」彻底解耦，并绕开 `abstract-machine/scripts/isa/riscv.mk` 默认 `riscv64-linux-gnu-` 在沙箱中缺少 `gnu/stubs-ilp32.h` 的阻断问题。
4. **反事实检验**：若直接调用上游 `cpu-tests/Makefile` 而不改 `CROSS_COMPILE` 和 `-ffreestanding`，首次编译即在 `gnu/stubs-ilp32.h` 处失败；若不校验 `.elf/.bin/.txt` 非空，局部链接失败的空产物会被掩盖。

---

### 文件 6：`nemu/tests/pa2/edge_rv32im.S`（0 -> 358 行，`+358 / -0`）

1. **改前原貌（Before）**：无定向汇编 ISA 边界微测试。
2. **改后结构清单（After，`edge_rv32im.S:1-358`）**：
   - 指令宽度锁定与断言宏（`#L12-L27`）：`.option norvc` 强制 32 位定宽指令；`LOAD32` 通过 `%hi`/`%lo` 加载任意 32 位常量；`CHECK_EQ reg, exp_val, err_code` 不等时将编号写入 `a0` 并执行 `ebreak` 触发带精确故障码的 `HIT BAD TRAP`。
   - 11 组定向测试段共 **78 项断言**（`#L33-L345`）：
     1. `x0` 硬连线零写入保护（`#L33-L38`，断言 1）；
     2. `lui` / `auipc` PC 相对偏移（`#L40-L50`，断言 2-3）；
     3. `addi` / `add` / `sub` 极值 `-2048`/`+2047`、`0x80000000 - 1` 与 `rd == rs1` 重叠（`#L52-L64`，断言 4-8）；
     4. `slti` / `sltiu`（含 `-1` 符号扩展再无符号比较） / `slt` / `sltu`（`#L66-L85`，断言 9-16）；
     5. `xori` / `ori` / `andi` / `xor` / `or` / `and` 位运算（`#L87-L101`，断言 17-22）；
     6. `slli`/`srli`/`srai`（`shamt = 0, 1, 31`）与 `sll`/`srl`/`sra`（`rs2 = 32, 33, -1` 掩码截断）（`#L103-L134`，断言 23-35）；
     7. `lw`/`lh`/`lhu`/`lb`/`lbu` 符号/零扩展（正负最高位）与 `sb`/`sh`/`sw` 局部写相邻字节哨兵及负偏移访存（`#L136-L171`，断言 36-45）；
     8. 全部 6 条分支 `beq`/`bne`/`blt`/`bge`/`bltu`/`bgeu` 取与不取双向及 `bwd_loop` 负偏移循环（`#L173-L213`，断言 46）；
     9. `jal` 子程序往返、`jalr t0, 1(t0)` 源目的重叠 + LSB 清零校验、`jalr x0, 0(t0)`（`#L215-L238`，断言 47-49）；
     10. `mul`/`mulh`/`mulhsu`/`mulhu` 64 位高半极值，含 `(-1) * 0xffffffff`、`0x80000000 * 0xffffffff`、`0x12345678 * 0x9abcdef0`（`#L240-L284`，断言 50-60）；
     11. `div`/`divu`/`rem`/`remu` 四象限朝零截断、除零、有符号溢出 `INT32_MIN / -1` 与无符号高位极值（`#L286-L341`，断言 61-78）。
3. **逐段逻辑与含义**：专门弥补 `cpu-tests` 由 C 编译器生成时的天然盲区（覆盖其从未生成的 `lb`/`slti`/`ori`/`slt`/`mulhsu` 5 条指令以及所有宿主 C 危险边界），并以 `err_code = 1..78` 精确定位任意单条断言失败位置。
4. **反事实检验**：若改用 C 语言编写，`-O2` 会把常数运算在编译期折叠消除；若省略 `.option norvc`，开启压缩扩展的工具链可能改写指令格式。本文件在 `check-pa2.sh` 中额外配合 `objdump -d -M no-aliases` 断言全部 46 条目标助记符存在。

---

### 文件 7：`nemu/tests/pa2/check-pa2.sh`（0 -> 277 行，`+277 / -0`）

1. **改前原貌（Before）**：参考仓仅有 `tests/pa1/check-pa1.sh`，无 PA2 验收脚本。
2. **改后结构清单（After，`check-pa2.sh:1-277`）**：
   - 环境守卫与可注入路径（`#L10-L25`）：校验 `STUDYLAB_PROJECT == ysyx-ref`，暴露 `PA2_IMG_DIR` 与 `PA2_TIMEOUT_SEC` 供变异测试覆写。
   - 正例执行器 `run_case_good()`（`#L49-L83`）与预期失败执行器 `run_case_wrong()`（`#L85-L116`）：
     ```bash
     # run_case_good 核心判定 (check-pa2.sh:68-74)
     if [ ! -s "$log" ]; then bad ...; return; fi
     if [ "$rc" -eq 0 ] && \
        grep -q "HIT GOOD TRAP" "$out" && \
        ! grep -qE "HIT BAD TRAP|nemu: .*ABORT|invalid opcode" "$out" "$log"; then ...
     ```
     `run_case_wrong()` 要求 `rc -ne 0 && rc -lt 128`（排除信号崩溃）、`-s "$log"`、stdout 含 `HIT BAD TRAP` 且双源不含 `HIT GOOD TRAP`/`ABORT`/`invalid opcode`。
   - 分段入口（`#L118-L275`）：`build_nemu()`（`-Wall -Werror` 编译校验）、`run_t1`（`dummy` + `wrong`）、`run_t2`（5 个算术/移位用例）、`run_t3`（10 个访存/控制流用例，经盲审修正为 `max` 与 `narcissistic`）、`run_t4`（7 个 M 扩展相关用例）、`run_edge`（汇编链接 + 46 助记符反汇编校验 + 运行 78 断言）、`run_t5`（自动枚举全部 36 个 `cpu-tests` 并核对 `33 + 1 + 2 = 36` 分区）、`run_pa1`（调用 `check-pa1.sh all`，`PA1_GEN_COUNT=100`）。
3. **逐段逻辑与含义**：逐项执行、逐项判定，彻底绕开上游 `cpu-tests/Makefile` 的 `grep -q` 假绿缺陷；通过同时检验 `-s "$log"` 和 stdout/log 双源标记，兼容指令数超过 `CONFIG_TRACE_END=10000` 的 `crc32` 与 `narcissistic`。
4. **反事实检验**：在旧 NEMU 红轮验证中（`164448-2cfe1355`），`dummy`、`wrong`（遇非法指令 `ABORT`）与 `edge` 均准确判 `FAIL`；在 `mutate-pa2.sh` M7/M8 中分别证实破坏单个正例和让 `wrong` 非法中止都会让总判定转红。

---

### 文件 8：`nemu/tests/pa2/mutate-pa2.sh`（0 -> 138 行，`+138 / -0`）

1. **改前原貌（Before）**：无 PA2 负向变异自检脚本。
2. **改后结构清单（After，`mutate-pa2.sh:1-138`）**：
   - 备份与自动还原钩子（`#L22-L30`）：`trap restore_all EXIT INT TERM` 确保任何异常退出都能还原 `inst.c` 并重编干净二进制。
   - 带编译成功守卫的 `expect_red_stage()`（`#L35-L49`）：
     ```bash
     if env $extra_env bash "$SCRIPT_DIR/check-pa2.sh" "$stage" > "$BK_DIR/mut.log" 2>&1; then
       BAD=$((BAD + 1)) ...
     elif ! grep -q "\[PASS\] NEMU builds cleanly" "$BK_DIR/mut.log"; then
       BAD=$((BAD + 1)) ...
     else
       OK=$((OK + 1)) ...
     fi
     ```
   - 8 项变异用例（`#L53-L135`）：M1 错移 `immJ`（`t1` 捕获）、M2 `srai` 变逻辑右移（`edge` 捕获）、M3 `lb` 去符号扩展（`edge` 捕获）、M4 `jalr` 去 `& ~1`（`edge` 捕获）、M5 `mulhsu` 误符号扩展 `rs2`（`edge` 捕获）、M6 `div` 除零返 `0`（`edge` 捕获）、M7 通过 `PA2_IMG_DIR` 把 `dummy` 替换为 `wrong` 镜像（`t5` 捕获）、M8 把 `wrong` 镜像替换为全零非法指令 `0x00000000`（`t1` 捕获）。
3. **逐段逻辑与含义**：不仅检验 `inst.c` 实现的脆弱边界是否真的被测试覆盖，还直接检验测试框架自身是否会因管道假绿或编译失败而误报通过。
4. **反事实检验**：若 `expect_red_stage` 去掉 `grep -q "\[PASS\] NEMU builds cleanly"` 守卫，某次注入引入语法错误导致 `make` 失败也会被误记为 `[OK]`；加上守卫后保证每一项 `[OK]` 都是编译通过后的真实运行期拦截。

---

### 文件 9：`nemu/tests/pa2/coverage-audit.py`（0 -> 174 行，`+174 / -0`）

1. **改前原貌（Before）**：无自动化三清单指令覆盖审计工具。
2. **改后结构清单（After，`coverage-audit.py:1-174`）**：
   - 规范清单常量（`#L18-L30`）：按 `RV32I_COMPUTE`（37 条）、`RV32I_SYSTEM`（3 条）、`RV32M`（8 条）、`ZICSR`（6 条）定义全部 54 条规范助记符。
   - 反汇编映射 `disasm_elf_map()`（`#L36-L49`）：调用 `riscv64-unknown-elf-objdump -d -M no-aliases` 建立 `pc -> canonical_mnemonic` 精确映射，剥离 `li`/`mv`/`ret`/`j`/`beqz` 等全部伪指令别名。
   - 三清单采集与矩阵输出（`#L52-L171`）：核查 36 个 ELF 静态指令频次与涉及镜像数；在临时目录逐个运行 34 个可运行用例（跳过暂缓的 `string`/`hello-str`）并按 PC 关联 `itrace` 日志统计动态执行次数；同步汇编运行 `edge_rv32im.S` 统计补集频次；正则扫描 `inst.c` 核对已实现清单并输出 54 行对照矩阵与 7 项汇总。
3. **逐段逻辑与含义**：彻底杜绝把「33 个课程用例全绿」混淆为「RV32IM 全指令验证完成」，用机器可复现的数据诚实标出 `cpu-tests` 未覆盖的 5 条指令与明确延期的 8 条系统/CSR 指令。
4. **反事实检验**：若不对 `objdump` 传入 `-M no-aliases`，统计结果会被 `li`/`mv`/`ret`/`nop` 等伪指令污染，无法与 `inst.c` 中的原生助记符对齐。

---

## 6. 实战使用与调试指南

### 6.1 构建与验证命令速查表

所有命令均在参考工程沙箱 `-Project ysyx-ref` 的 `/workspace/ysyx-workbench-ref` 目录下运行：

| 操作目的 | 命令 | 预期判定 |
| --- | --- | --- |
| 构建全部 36 组 RV32 镜像 | `bash tools/cpu-images.sh --all` | 输出 `TOTAL_BUILT=36`，产物位于 `am-kernels/tests/cpu-tests/build/` |
| 构建单个或指定镜像 | `bash tools/cpu-images.sh dummy add wrong` | 输出对应 `BUILT ...bin` 与 `TOTAL_BUILT=3` |
| 全量显式批处理回归 | `make -C nemu pa2-check` | `Summary: 40 PASS / 0 FAIL / 2 DEFERRED` |
| 按工程增量分段验收 | `bash nemu/tests/pa2/check-pa2.sh <t1\|t2\|t3\|t4\|edge\|t5\|pa1>` | 对应阶段 `0 FAIL` |
| 8 项负向变异与框架自检 | `bash nemu/tests/pa2/mutate-pa2.sh` | `Mutation Summary: 8 OK / 0 BAD` |
| 三清单指令覆盖审计 | `python3 nemu/tests/pa2/coverage-audit.py` | 46/46 实现，41/46 `cpu-tests`，46/46 联合覆盖 |
| 查看代码规模增量 | `make -C nemu count` | 输出总行、非空行与相对 `0e7bd5b` 净增 |

### 6.2 高频陷阱与排障速查

| 现象 / 报错 | 根因 | 处置方式 |
| --- | --- | --- |
| 编译 AM 时报 `fatal error: gnu/stubs-ilp32.h: No such file or directory` | `abstract-machine/scripts/isa/riscv.mk` 默认 `CROSS_COMPILE=riscv64-linux-gnu-` 缺少 32 位 multilib 头 | 使用 `tools/cpu-images.sh`（显式 `CROSS_COMPILE=riscv64-unknown-elf-` + `CFLAGS=-ffreestanding`），切换工具链后清理 `am/build` 与 `klib/build` |
| 直接运行 `build/riscv32-nemu-interpreter` 报 Capstone `dlopen` 断言失败 | `src/utils/disasm.c:36` 相对路径加载 `tools/capstone/repo/libcapstone.so.5` | 先 `cd nemu` 再启动可执行文件 |
| 跑完 `make run` 停在 `(nemu)` 提示符不动，或失败了外层仍返回 `0` | `platform/nemu.mk` 未传 `-b` 且 `cpu-tests/Makefile:28` 的 `grep -q` 管道假绿 | 一律使用 `make -C nemu pa2-check` 或显式传 `-b` 逐项检查退出码 |
| `crc32` / `narcissistic` 退出码 `0` 但 `--log` 文件末尾无 `HIT GOOD TRAP` | 两条用例执行超过 `CONFIG_TRACE_END=10000` 条指令，`log_enable()` 停止写文件 | 检查 stdout 的 `HIT GOOD TRAP` 标记，同时确认 `--log` 文件非空且无 `ABORT` |

### 6.3 端到端实操剧本（SDB 交互单步跟踪 `dummy` 13 条指令）

进入参考沙箱后，先确保已构建 `dummy` 镜像与 NEMU，随后直接复用 PA1 打造的 SDB 观察 `dummy` 从入口走到 `HIT GOOD TRAP`：

```bash
bash tools/cpu-images.sh dummy
cd "$NEMU_HOME"
make -j2
./build/riscv32-nemu-interpreter ../am-kernels/tests/cpu-tests/build/dummy-riscv32-nemu.bin
```

在 `(nemu)` 提示符下依次输入：

```text
(nemu) x 4 0x80000000       # 查看 _start 前 4 条机器码：00000413 00009117 ffc10113 00c000ef
(nemu) si 4                 # 单步 4 拍，看到 0x8000000c 的 jal 跳至 0x80000018 <_trm_init>
(nemu) info r               # 核对 pc=0x80000018, sp=0x80009000, ra=0x80000010, s0=0
(nemu) w *0x80008ffc        # 监视 _trm_init 保存 ra 的栈槽 12(sp)
(nemu) c                    # 在 0x80000024 执行 sw ra, 12(sp) 后自动暂停，捕获栈槽写入 0x80000010
(nemu) c                    # 跑完剩余指令进入 main -> ret -> ebreak，打印 HIT GOOD TRAP at pc = 0x80000030
(nemu) q                    # 正常退出，返回码 0
```

---

## 7. 工业界原型对标与架构取舍

| 子模块 | 工业界 / 开源原型 | 原型核心机制 | 本工程保留的本质与裁剪取舍 |
| --- | --- | --- | --- |
| **指令译码引擎** | QEMU TCG `decodetree.py`、Spike `riscv-opcodes` 代码生成器 | 用 `.decode` 声明式文本文件在构建期自动生成多级 `switch` 决策树与立即数提取函数，静态检查编码冲突并生成翻译前端 | NEMU 用 C 宏 `INSTPAT` + `always_inline` 常量折叠保留了「声明式位模式 -> 编译期折叠、零运行时解析」的本质；代价是线性匹配链而非最优决策树，在解释执行阶段换取了极简构建依赖和源码可读性 |
| **ISA 黄金参考模型** | RISC-V 官方 Spike（`riscv-isa-sim`）、Sail RISC-V 形式化模型 | Spike 用 C++ 按扩展宏模板生成每条指令执行文件，覆盖完整 M/S/U 特权级、Sv32/Sv39 MMU、精确异常与 PMP；Sail 提供可机检的数学形式化语义真源 | 本专题保留了「单条指令原子状态迁移 `(pc, gpr, pmem)` + 严格 M 扩展无异常边界」的核心模型，将特权级、`fence`/`ecall`/CSR 和虚拟内存延后至后续 PA3/PA4 阶段逐步叠加 |
| **合规验证与边界测试** | `riscv-tests`、`RISCOF` + `riscv-arch-test` | 按扩展组织纯汇编定向测试，将测试结果签名写入内存并与独立参考模型（Spike/Sail）逐字比对，彻底规避 C 编译器优化盲区 | 本工程除运行课程 36 组 `cpu-tests` 外，以纯汇编 `edge_rv32im.S` 复现了「去优化、全指令存在性反汇编断言 + 边值向量」方法论，并增加 `mutate-pa2.sh` 验证测试套自身的缺陷捕获能力 |
| **软硬差分协同** | 香山（XiangShan）`DiffTest`、NEMU `CONFIG_DIFFTEST` 后端 | 以 NEMU/Spike 作为参考模型（REF）编译为动态库，在 RTL 仿真器（DUT）每提交一条指令时同步步进 REF 并比对 `pc`、通用寄存器与 CSR | 本阶段打牢了 REF 侧 RV32IM 全 46 条指令的零误差语义基础，且 `inst.c` 中 `snpc`/`dnpc`、`Mr`/`Mw`、`R(0)=0` 的边界拆分直接为 D7 接入 `difftest_step` 与 D8 NPC 对齐铺平接口 |

---

## 8. 验证体系、量化基线与演进账本

### 8.1 全量量化基线（`ysyx-workbench-ref`，`5b37d5f`）

| 验证项 | 命令入口 | 实测结果 | 沙盒证据 `runId` |
| --- | --- | --- | --- |
| **环境与工具链核查** | `ysyx-ref` 沙箱初始化探查 | `STUDYLAB_PROJECT=ysyx-ref`，`riscv64-unknown-elf-gcc 14.2.0`、`qemu-riscv32` 在位 | `studylab-ysyx-ref-20261213T163847-e5bc2c8c` |
| **36 组镜像构建（T0）** | `bash tools/cpu-images.sh --all` | `TOTAL_BUILT=36`（`.elf`/`.bin`/`.txt` 全齐）；旧 NEMU `dummy` 报 `0x00000413` `ABORT`（`rc=1`） | `studylab-ysyx-ref-20261213T164008-214fd2d4` |
| **判据红轮验证** | 改前 NEMU 运行 `check-pa2.sh t1` & `edge` | `dummy`、`wrong`、`edge` 全部判 `FAIL`（`RED_T1_RC=1`、`RED_EDGE_RC=1`） | `studylab-ysyx-ref-20261213T164448-2cfe1355` |
| **最小启动路径（T1）** | `check-pa2.sh t1` | `3 PASS / 0 FAIL`（`dummy` 13 条指令 `HIT GOOD TRAP`；`wrong` `HIT BAD TRAP` `rc=1`） | `studylab-ysyx-ref-20261213T164607-15aadf76` |
| **分段与全量回归（T1~T5）** | `check-pa2.sh t1..t4` & `make -C nemu pa2-check` | **`40 PASS / 0 FAIL / 2 DEFERRED`**（78 项定向边界全过 + 33 正例全绿 + `wrong` 预期失败 + `string`/`hello-str` 暂缓 + PA1 29/29 回归全绿；`t1..t4` 全绿） | `studylab-ysyx-ref-20261213T170229-7e55445d` |
| **负向变异自检** | `bash nemu/tests/pa2/mutate-pa2.sh` | **`8 OK / 0 BAD`**（带编译守卫：6 项指令缺陷 + 正例破坏总判转红 + `wrong` 异常中止拒收） | `studylab-ysyx-ref-20261213T170229-7e55445d` |
| **三清单覆盖审计（T6）** | `python3 nemu/tests/pa2/coverage-audit.py` | 目标 46 条指令：`inst.c` 实现 `46/46`；36 组 `cpu-tests` 静态/动态覆盖 `41/46`（缺 `lb`/`slti`/`ori`/`slt`/`mulhsu`）；联合 `edge_rv32im` 动态覆盖 **`46/46`**；8 条 `fence`/`ecall`/`Zicsr` 显式单列未实现 | `studylab-ysyx-ref-20261213T164846-083205a9` |
| **代码规模统计** | `make -C nemu count` | C/H 总行 `17,776` / 非空行 `15,610`（相对基线 `0e7bd5b` 净增 `+745` 行；生产代码 `inst.c` 本轮净增 `+63` 行） | `studylab-ysyx-ref-20261213T164846-083205a9` |

### 8.2 演进账本（Changelog）

| 日期 | 阶段状态 | 关联提交 | 变更摘要 |
| --- | --- | --- | --- |
| `2026-12-13` | 参考工程初稿 | `ysyx-workbench-ref` `9c6c9a4` -> `5b37d5f` | 离线接入 `am-kernels`（`9c433f7`），实现 RV32IM 46 条指令与显式批处理/定向边界/变异自检/三清单审计套件，并通过独立盲审加固 |
| 待定 | 正式工程定稿 | 待 `ysyx-workbench` 验收后同步 | 将代码路径、实测数据、排障记录与双仓对比审计替换为正式工程真源，同步 `Architecture.md` 与项目 `README.md` |
