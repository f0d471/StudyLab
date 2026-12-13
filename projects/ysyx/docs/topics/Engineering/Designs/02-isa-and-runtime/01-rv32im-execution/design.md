# NEMU RV32IM 指令译码、执行与显式验证架构设计

| 属性 | 内容 |
| --- | --- |
| 状态 | **参考工程初稿**（锚定参考工程 `ysyx-workbench-ref` 提交 `5b37d5f`，2026-12-13；相对 PA1 基线 `fc97f94`） |
| 所属子系统域 | `02-isa-and-runtime`（指令集状态机、AM 裸机运行时、`klib`、加载器与系统软件） |
| 目标配置与内存布局 | `rv32im_zicsr / ilp32`（`CONFIG_MBASE = 0x80000000`，`CONFIG_MSIZE = 0x8000000`，128 MiB 线性物理内存 `[0x80000000, 0x87ffffff]`） |
| 关联立项单 | [D3-RISC-V指令集与NEMU执行.md](../../../Todo/D3-RISC-V指令集与NEMU执行.md) |
| 姊妹研发纪实 | [devlog.md](devlog.md) |

---

## 1. 问题背景与需求边界

### 1.1 为什么现有骨架无法运行任何真实 RV32 客户程序

PA1 阶段结束时，NEMU 的调试器和监视点基础设施已经完备，但 `nemu/src/isa/riscv32/inst.c` 仅包含内置 5 字镜像所需的 4 条指令（`auipc`、`lbu`、`sb`、`ebreak`），且操作数译码仅覆盖 `TYPE_I`、`TYPE_U`、`TYPE_S` 与 `TYPE_N`。一旦接入 Abstract Machine（AM）生成的真实客户镜像 `dummy-riscv32-nemu.bin`，入口 `0x80000000` 处的第一条指令 `0x00000413`（`addi s0, zero, 0`）就会落入兜底项 `inv` 并触发 `ABORT`（退出码 `1`）。

要让 NEMU 成为后续 AM 运行时、差分测试（DiffTest）与硬件处理器核（NPC）的指令级参考模型，本阶段必须同时解决三个工程问题：

1. **指令译码与状态更新闭环**：补全 RV32I 全部 6 种编码格式（`R/I/S/B/U/J`）与 37 条计算/访存/分支/跳转指令、8 条 M 扩展乘除指令及平台停机指令 `ebreak`，使每条指令对 `(pc, gpr[0..31], pmem)` 的状态迁移严格服从 RISC-V 非特权规范。
2. **宿主 C 语义与目标 ISA 边界隔离**：在 x86-64 宿主机上用 C 语言模拟 32 位定宽整数时，移位宽度大于等于 32、64 位混合符号高半乘积、除零以及 `INT32_MIN / -1` 在宿主侧均属于未定义行为或硬件 `SIGFPE` 陷阱，而 RISC-V 规范对这些边界全部定义了确定性结果，必须在执行体中显式隔离。
3. **测试真伪判定与覆盖诚实性**：上游 `am-kernels/tests/cpu-tests/Makefile` 的批量回归规则存在 `grep -q` 管道假绿缺陷，且 `cpu-tests` 全部 36 个用例经 GCC 编译后仅覆盖 41/46 条目标指令（`lb`、`slti`、`ori`、`slt`、`mulhsu` 从未生成）。因此必须建立独立显式批处理回归、定向汇编边界微测试与三清单覆盖审计。

### 1.2 交付能力清单与刻意裁剪边界

| 维度 | 本专题交付内容（Goals） | 刻意裁剪与延期边界（Non-Goals & Deferred） |
| --- | --- | --- |
| **指令集实现** | 完整实现 RV32I 37 条非系统指令（算术/逻辑/移位/比较/访存/分支/跳转）、RV32M 8 条乘除指令与 `ebreak` 停机，共 46 条指令；补齐 `TYPE_R`、`TYPE_B`、`TYPE_J` 与 `immB()`、`immJ()` | `fence`、`ecall` 与 `Zicsr` 6 条 CSR 指令（`csrrw/csrrs/csrrc/csrrwi/csrrsi/csrrci`）暂不实现，保持落入 `inv` 报错，留待 CTE 异常与特权级阶段补齐 |
| **执行环境与退出协议** | 保持 AM `rv32im_zicsr / ilp32` 编译配置；通过 `ebreak` 读取 `a0`（`R(10)`）传回退出码并置 `NEMU_END` | `ebreak` 携带退出码仅是 NEMU 平台测试协议，不等价于 RISC-V 规范的调试断点异常；非对齐访存仍由宿主小端访存透传，不触发地址非对齐异常 |
| **验证与覆盖审计** | 显式批处理脚本 `check-pa2.sh`（逐项检查退出码、日志文件与终止原因）；纯汇编 78 断言定向边界测试 `edge_rv32im.S`；8 项负向变异自检 `mutate-pa2.sh`；三清单覆盖审计 `coverage-audit.py` | `string` 与 `hello-str` 依赖尚未实现的 `klib` 字符串函数，按 PA 2.2 显式登记为暂缓，交 D5 补验；正式追踪环（`iringbuf`）与 DiffTest 链路交 D7 搭建 |

---

## 2. 系统全局架构与运行全链路

### 2.1 单指令执行数据通路与软硬对偶

![NEMU RV32IM 单条指令执行数据通路与 NPC 硬件接口对偶](fig/01-rv32im-exec-datapath.svg)

NEMU 的单条指令模拟围绕 `Decode s` 结构体展开，将静态顺序下一地址 `s->snpc` 与动态实际下一地址 `s->dnpc` 明确分离：

1. **取指（IF）**：`exec_once()` 将当前 `cpu.pc` 同时写入 `s->pc` 与 `s->snpc`，调用 `isa_exec_once(s)`；内部 `inst_fetch(&s->snpc, 4)` 从 `pmem` 读出 4 字节小端机器码到 `s->isa.inst`，同时把 `s->snpc` 推进为 `s->pc + 4`。
2. **模式匹配与译码（ID）**：`decode_exec(s)` 先默认设 `s->dnpc = s->snpc`，随后进入 `INSTPAT` 模式链。每个 `INSTPAT` 通过 `always_inline` 函数 `pattern_decode()` 在编译期把字符串常量折叠为 `(key, mask, shift)` 三个整数常量，运行时仅做 `((inst >> shift) & mask) == key` 判定。命中后调用 `decode_operand()` 按指令格式抽取 `rs1`/`rs2`/`rd` 并计算符号扩展后的 `imm`。
3. **执行与访存（EX / MEM）**：按匹配到的动作体计算 ALU 结果、调用 `Mr`/`Mw` 读写内存，或在跳转/分支成立时改写 `s->dnpc`。
4. **提交与写回（WB）**：`INSTPAT_END()` 之后统一执行 `R(0) = 0` 保证 `x0` 硬连线零语义，`exec_once()` 再将 `s->dnpc` 写回 `cpu.pc`，随后由 `trace_and_difftest()` 执行 `itrace`、监视点检查与后续 DiffTest 钩子。

### 2.2 从启动到客户退出的完整调用树

下述调用树锚定参考仓 `ysyx-workbench-ref` 提交 `5b37d5f`，`[D3 修改/新增]` 标出了本专题全部落点：

```text
main()                                              [nemu/src/nemu-main.c:23]
 ├── init_monitor(argc, argv)                       [nemu/src/monitor/monitor.c:99]
 │    ├── parse_args()                              解析 -b(批处理) / -l(日志) / 镜像路径
 │    ├── init_mem() / init_isa() / load_img()      装载 cpu-tests .bin 到 0x80000000
 │    └── init_sdb() / init_disasm()                初始化 SDB 与 Capstone 反汇编器
 │
 ├── engine_start() -> sdb_mainloop()               [nemu/src/monitor/sdb/sdb.c:270]
 │    └── [批处理 -b]: cmd_c(NULL) -> cpu_exec(-1)  [nemu/src/cpu/cpu-exec.c:108]
 │         └── execute(n)                           [nemu/src/cpu/cpu-exec.c:82]
 │              ├── exec_once(&s, cpu.pc)           [nemu/src/cpu/cpu-exec.c:51]
 │              │    ├── isa_exec_once(&s)          [nemu/src/isa/riscv32/inst.c:138]
 │              │    │    ├── inst_fetch(&s->snpc, 4)
 │              │    │    └── decode_exec(&s)       [nemu/src/isa/riscv32/inst.c:55]  <-- [D3 核心]
 │              │    │         ├── decode_operand() 6 种格式 R/I/S/B/U/J 与 imm* 宏   <-- [D3 新增]
 │              │    │         ├── INSTPAT 46 条    RV32I(37) + RV32M(8) + ebreak     <-- [D3 新增]
 │              │    │         ├── inv              未命中则 INV(s->pc) 置 NEMU_ABORT
 │              │    │         └── R(0) = 0         每条指令结束后强制清零 x0
 │              │    └── cpu.pc = s->dnpc           更新架构 PC
 │              ├── g_nr_guest_inst++
 │              ├── trace_and_difftest(&s, cpu.pc)  [nemu/src/cpu/cpu-exec.c:38]
 │              └── if (nemu_state.state != NEMU_RUNNING) break
 │
 └── return is_exit_status_bad()                    [nemu/src/utils/state.c:20]
      (仅 (NEMU_END && halt_ret == 0) || NEMU_QUIT 返回 0)
```

### 2.3 软件状态机（NEMU）与硬件微架构（NPC）对偶关系

| 抽象阶段 | NEMU 软件状态机实现（`inst.c` / `cpu-exec.c`） | NPC 硬件微架构对偶形态（D8 / C 阶段） |
| --- | --- | --- |
| **顺序 PC 与跳转 PC** | `s->snpc = s->pc + 4` 保持静态下一地址，`s->dnpc` 默认等于 `s->snpc`，跳转/分支时改写 | IFU 组合计算 `snpc = pc_reg + 4`，EXU/BRU 产出 `dnpc`，PC 寄存器在时钟上升沿由多路选择器锁存 |
| **指令译码与立即数** | `INSTPAT` 编译期折叠掩码匹配 + `decode_operand` 6 类 `imm*` 宏 | IDU 组合真值表（或 Chisel `BitPat` / `ListLookup`）生成控制信号 + `ImmGen` 组合位重排电路 |
| **访存宽度与字节对齐** | `Mr(addr, 1/2/4)` 加 `SEXT(..., 8/16)`；`Mw(addr, 1/2/4, src2)` 按小端写入 | LSU 生成按 `addr[1:0]` 移位后的字节写掩码 `wmask[3:0]`，读回 32 位字经移位与符号扩展多路器输出 |
| **乘除法运算** | 64 位整数乘积取高/低 32 位；除法前显式判除零与 `INT32_MIN / -1` | 多周期 Booth 乘法器与恢复/不恢复余数除法器，前端旁路或状态机直接拦截除零与有符号溢出特例 |
| **硬连线零寄存器** | `decode_exec()` 结尾无条件执行 `R(0) = 0` | 寄存器堆写使能门控 `rf_wen && (rd != 5'd0)`，读端口 `rs == 0` 直接多路选通 `32'd0` |

---

## 3. 核心子模块原理解析

### 3.1 `INSTPAT` 编译期模式匹配与优先级顺序

`nemu/include/cpu/decode.h:30-60` 中的 `pattern_decode()` 使用 `macro64` 递归宏展开遍历模式串中的 `0`、`1`、`?` 与空格：

- 遇到 `0` 或 `1` 时，将该位分别压入 `__key`（对应 `0` 或 `1`）与 `__mask`（置 `1`），并把尾部连续通配符计数 `__shift` 清零。
- 遇到 `?` 时，将 `0` 压入 `__key` 和 `__mask`，并将 `__shift` 加 `1`。
- 循环结束后把 `__key` 和 `__mask` 右移 `__shift` 位。由于 `pattern_decode` 带有 `__attribute__((always_inline))` 且入参全是字符串字面量，GCC 在 `-O2` 下将整个解析循环常量折叠为单条移位、按位与和比较指令。

每个 `INSTPAT` 命中执行后通过 GCC 标签地址扩展 `goto *(__instpat_end)` 立刻跳出匹配链。因此**更具体的模式必须排在更宽泛的模式之前**：兜底规则 `inv`（32 位全 `?`）必须位于 `INSTPAT_END()` 之前最后一行；`slli`/`srli`/`srai` 在 RV32I 下严格锁定 `bit[31:25]` 为 `0000000` 或 `0100000`，确保 `bit[25] == 1` 的非法 RV32 移位编码不会误匹配，而是准确落入 `inv`。

### 3.2 六种指令格式与 B/J 立即数位重排

![RV32 六种指令格式固定位段对齐与 B/J 立即数重排映射](fig/02-rv32-imm-bit-reconstruction.svg)

RISC-V 将 `rs1[19:15]`、`rs2[24:20]`、`rd[11:7]`、`opcode[6:0]` 固定在相同位段，同时把符号位恒定放在 `inst[31]`，目的是让硬件在译码完成前就能并行读取寄存器堆和提前驱动符号扩展扇出。代价是 B 型和 J 型立即数的位段被打散：

- **`immB()`（13 位有符号字节偏移，最低位恒为 0）**：
  `inst[31]` 映射到 `imm[12]`、`inst[7]` 映射到 `imm[11]`、`inst[30:25]` 映射到 `imm[10:5]`、`inst[11:8]` 映射到 `imm[4:1]`。代码中通过 `SEXT(BITS(i, 31, 31), 1) << 12` 将符号位铺满 `[63:12]`，再按位或拼入低 11 位。
- **`immJ()`（21 位有符号字节偏移，最低位恒为 0）**：
  `inst[31]` 映射到 `imm[20]`、`inst[19:12]` 映射到 `imm[19:12]`、`inst[20]` 映射到 `imm[11]`、`inst[30:21]` 映射到 `imm[10:1]`。以 `dummy` 在 `0x80000028` 处调用 `main` 的真实机器码 `0xfe9ff0ef` 为例：`bit[31]=1`、`bit[30:21]=0x3f4`、`bit[20]=1`、`bit[19:12]=0xff`，拼出 `0xfff00000 | 0xff000 | 0x800 | 0x7e8 = 0xffffffe8`（`-24`），从而 `dnpc = 0x80000028 - 24 = 0x80000010`（`<main>`），同时 `ra = s->snpc = 0x8000002c`。

### 3.3 访存扩展、移位掩码与 `jalr` 源目的重叠

1. **有符号与无符号访存**：`host_read()` 按长度返回 `uint8_t`/`uint16_t`/`uint32_t` 零扩展值，因此 `lbu`/`lhu`/`lw` 直接赋值即可；`lb` 与 `lh` 必须分别调用 `SEXT(Mr(addr, 1), 8)` 与 `SEXT(Mr(addr, 2), 16)` 补齐高 24/16 位符号位。
2. **移位量低 5 位截断**：RV32I 规范规定移位指令仅使用第二操作数的低 5 位（`0..31`）。C 语言中对 32 位整型移位大于等于 32 属于未定义行为，且 `srai`/`sra` 需要算术右移。代码中统一用 `BITS(..., 4, 0)` 截断移位量，并在算术右移前将 `src1` 转为 `sword_t`（`int32_t`，依赖 GCC 在 x86-64 下文档明确保证的有符号数算术右移语义）。
3. **`jalr` 目标对齐与 `rd == rs1` 重叠**：规范要求 `jalr` 将 `(rs1 + imm)` 的最低位清零（`& ~(word_t)1`），并且当 `rd == rs1` 时，写回链接地址 `s->snpc` 不得破坏用于计算目标地址的 `rs1` 旧值。由于 `decode_operand()` 先把 `R(rs1)` 读入局部变量 `src1`，随后先计算 `s->dnpc = (src1 + imm) & ~(word_t)1` 再写 `R(rd) = s->snpc`，天然规避重叠覆盖。

### 3.4 M 扩展的宿主 C 未定义行为隔离

RISC-V M 扩展对 64 位乘积高半部与除法特例给出了无异常的确定性语义，与 x86-64 宿主 C 语义存在四处关键分歧：

| 指令 | 潜在宿主 C 陷阱 | `inst.c` 防护写法与数学依据 |
| --- | --- | --- |
| `mulh` | 32 位直接相乘会丢失高 32 位；有符号负数右移属实现定义行为 | `(word_t)((uint64_t)((int64_t)(sword_t)src1 * (int64_t)(sword_t)src2) >> 32)`。极值 `(-2^31)*(-2^31) = 2^62 < 2^63-1`，`int64_t` 内无溢出，转 `uint64_t` 后逻辑右移 32 位 |
| `mulhsu` | 若误将 `src2` 符号扩展为 `int64_t`，`(-1) * 0xffffffff` 会错算为 `+1`（高字 `0`）而非 `-0xffffffff`（高字 `0xffffffff`） | `(word_t)(((uint64_t)(int64_t)(sword_t)src1 * (uint64_t)(word_t)src2) >> 32)`。`src1` 符号扩展、`src2` 零扩展后真实积落于 `[-2^63+2^31, 2^63-2^31-2^32+1]`，在模 $2^{64}$ 无符号 64 位乘法下与精确 64 位补码逐位一致 |
| `div` / `rem` | 宿主 x86-64 `idiv` 遇到 `src2 == 0` 或 `INT32_MIN / -1` 会直接抛出 `SIGFPE` 终止模拟器进程 | 显式三元分支：`src2 == 0` 时 `div` 返回 `(word_t)-1`、`rem` 返回 `src1`；`src1 == INT32_MIN && src2 == -1` 时 `div` 返回 `(word_t)INT32_MIN`、`rem` 返回 `0` |
| `divu` / `remu` | 宿主 `div` 遇到 `src2 == 0` 触发 `SIGFPE` | 显式分支：`src2 == 0` 时 `divu` 返回 `(word_t)-1`（`0xffffffff`）、`remu` 返回 `src1` |

---

## 4. 数据结构与接口契约总表

| 符号 / 文件 | 类型或签名 | 物理含义、取值范围与不变量 |
| --- | --- | --- |
| `Decode` (`include/cpu/decode.h:21`) | `struct { vaddr_t pc, snpc, dnpc; ISADecodeInfo isa; ... }` | 单条指令执行上下文；`snpc == pc + 4`（RV32 定宽）；`dnpc` 初值等于 `snpc`，仅分支/跳转改写 |
| `CPU_state cpu` (`src/cpu/cpu-exec.c:31`) | `{ word_t gpr[32]; vaddr_t pc; }` | 客户架构寄存器堆与程序计数器；复位值 `pc = 0x80000000`；不变量 `cpu.gpr[0] == 0` 恒成立 |
| `word_t` / `sword_t` (`include/common.h:38`) | `uint32_t` / `int32_t`（RV32 下） | 目标机无符号/有符号字类型；用于隔离宿主 LP64 宽整型差异 |
| `SEXT(x, len)` (`include/macro.h:88`) | 位域宏，返回 `uint64_t` | 对 `len` 位有符号位域做符号扩展并转 `uint64_t`；赋值 `word_t` 时截断为低 32 位补码 |
| `decode_operand(...)` (`inst.c:38`) | `static void (Decode *s, int *rd, word_t *src1, word_t *src2, word_t *imm, int type)` | 按 `TYPE_R/I/S/B/U/J/N` 抽取寄存器源操作数与立即数；未识别 `type` 立即 `panic` |
| `isa_exec_once(Decode *s)` (`inst.c:138`) | `int (Decode *s)` | 取指 4 字节并调用 `decode_exec(s)` 完成单条指令执行，返回 `0` |

---

## 5. 仓库全量代码改动总账与逐文件深度解析

锚定参考工程 `ysyx-workbench-ref` 提交区间 `fc97f94..5b37d5f`（主实现 `9c6c9a4` + 盲审加固 `5b37d5f`）：

| 文件路径 | 改动统计 | 角色分类 | 核心内容 |
| --- | --- | --- | --- |
| `nemu/src/isa/riscv32/inst.c` | `+65 / -2` | 生产代码 | 新增 `TYPE_R/B/J`、`immB/immJ` 与 42 条 RV32IM 指令（连同原有 4 条共 46 条） |
| `nemu/Makefile` | `+4 / -1` | 构建入口 | 新增 `pa2-check` 伪目标调用 `tests/pa2/check-pa2.sh all` |
| `.gitignore` / `nemu/.gitignore` | `+1` / `+2` | 仓库配置 | 忽略独立仓库 `/am-kernels`；放行 `nemu/` 下的 `.py` 与 `.S` 测试源码 |
| `tools/cpu-images.sh` | `+45` | 镜像构建 | 在 `ysyx-ref` 沙箱以 `riscv64-unknown-elf-` + `-ffreestanding` 逐项构建 36 组 RV32 镜像 |
| `nemu/tests/pa2/edge_rv32im.S` | `+358` | 定向验证 | 纯汇编 78 断言微测试，显式覆盖全部 46 条 RV32IM 指令及 M 扩展/移位/`jalr`/`x0` 边界 |
| `nemu/tests/pa2/check-pa2.sh` | `+277` | 显式批处理 | 逐项验证 33 正例 + `wrong`（`rc < 128`）+ 2 暂缓 + `edge` + PA1 回归，规避上游假绿 Bug |
| `nemu/tests/pa2/mutate-pa2.sh` | `+138` | 负向自检 | 8 项注错变异（带编译成功守卫：6 项指令语义缺陷 + 正例破坏 + `wrong` 非法指令中止） |
| `nemu/tests/pa2/coverage-audit.py` | `+174` | 覆盖审计 | 统计规范全集、36 镜像静态指令、34 运行动态指令与 `edge` 补集三清单矩阵 |

### 5.1 `nemu/src/isa/riscv32/inst.c`（生产代码核心）

- **改前原貌（`fc97f94`）**：仅定义 `TYPE_I/U/S/N` 四个枚举值与 `immI/U/S` 三个宏，`decode_exec` 中只有 `auipc`、`lbu`、`sb`、`ebreak` 与兜底 `inv` 五条规则（共 78 行）。
- **改后结构（`5b37d5f`，共 141 行）**：
  - 第 25-36 行：扩展 `enum` 为完整 6 格式 `TYPE_R, TYPE_I, TYPE_S, TYPE_B, TYPE_U, TYPE_J, TYPE_N`，补齐 `immB()` 与 `immJ()` 位拼接宏。
  - 第 38-53 行：`decode_operand()` 补齐 `TYPE_R`（读 `src1`/`src2`）、`TYPE_B`（读 `src1`/`src2`/`immB`）、`TYPE_J`（读 `immJ`）。
  - 第 67-130 行：按功能分组编排 46 条 `INSTPAT` 规则：高位立即数（2 条）、无条件跳转（2 条）、条件分支（6 条）、加载（5 条）、存储（3 条）、I 型 ALU（9 条）、R 型 RV32I ALU（10 条）、R 型 RV32M（8 条）、平台停机 `ebreak`（1 条）与兜底 `inv`。
  - 第 133 行：保留 `R(0) = 0;` 统一清零 `x0`。
- **反事实检验**：
  - 将 `immJ()` 的 `BITS(i, 30, 21) << 1` 改为 `<< 2`：`dummy` 启动跳转偏移翻倍，立即跳飞至非法地址（`mutate-pa2.sh` M1 拦截）。
  - 去掉 `srai` 中的 `(sword_t)` 转型：负数算术右移退化为逻辑右移，最高位补 0 而非符号位（M2 拦截）。
  - 去掉 `lb` 的 `SEXT(..., 8)`：读取字节 `0xef` 得到 `0x000000ef` 而非 `0xffffffef`（M3 拦截）。
  - 去掉 `jalr` 的 `& ~(word_t)1`：奇数偏移跳转产生非对齐 PC（M4 拦截）。
  - 将 `mulhsu` 中 `(uint64_t)(word_t)src2` 改为 `(int64_t)(sword_t)src2`：`(-1) * 0xffffffff` 错算为 `0` 而非 `0xffffffff`（M5 拦截）。
  - 去掉 `div` 除零或 `INT32_MIN / -1` 分支：执行到对应指令时触发宿主机 `SIGFPE` 崩溃或返回错值（M6 拦截）。

### 5.2 `tools/cpu-images.sh` 与 `nemu/tests/pa2/*`（构建与验证管线）

- **`tools/cpu-images.sh`**：显式检验 `STUDYLAB_PROJECT == ysyx-ref`，以 `CROSS_COMPILE=riscv64-unknown-elf-` 与 `CFLAGS=-ffreestanding` 逐项调用 `$(AM_HOME)/Makefile` 的 `image` 目标，校验每个用例 `.elf`/`.bin`/`.txt` 均非空并输出 `TOTAL_BUILT=36`。
- **`nemu/tests/pa2/check-pa2.sh`**：规避了 `platform/nemu.mk` 缺少 `-b` 以及上游 `cpu-tests/Makefile:28` 的 `grep -q` 管道假绿 Bug；每个用例在 `timeout 30` 下执行 `riscv32-nemu-interpreter -b --log=<log> <bin>`，同时校验退出码、日志文件非空（`-s "$log"`）以及 stdout/log 终止标记（解决超过 `CONFIG_TRACE_END=10000` 指令数的 `crc32`/`narcissistic` 日志截断问题）。
- **`nemu/tests/pa2/edge_rv32im.S`**：使用 `.option norvc` 强制生成 32 位标准指令，汇编后由 `check-pa2.sh` 通过 `objdump -d -M no-aliases` 验证全部 46 条目标指令确实存在且未被优化掉，执行 420 条动态指令覆盖 78 项边界断言。
- **`nemu/tests/pa2/mutate-pa2.sh`**：使用 `trap restore_all EXIT` 确保无论成败自动还原 `inst.c` 并重编干净版本；通过 `PA2_IMG_DIR` 覆盖镜像目录，在不污染原镜像的前提下注入正例损坏（M7）与 `wrong` 非法指令中止（M8）。
- **`nemu/tests/pa2/coverage-audit.py`**：以 `objdump -d -M no-aliases` 剥离全部伪指令别名，按 PC 精确映射 `itrace` 日志，输出规范全集（54 条）、36 镜像静态频次、34 运行动态频次与 `edge_rv32im` 动态频次对照表。

---

## 6. 实战使用与调试指南

以下命令均在参考沙箱 `-Project ysyx-ref` 的 `/workspace/ysyx-workbench-ref` 目录下运行：

```bash
# 1. 构建全部 36 组 RV32 cpu-tests 镜像（产物位于 am-kernels/tests/cpu-tests/build/）
bash tools/cpu-images.sh --all

# 2. 运行全量显式批处理回归（78 项边界断言 + 36 项 cpu-tests + PA1 29 项回归）
make -C nemu pa2-check

# 3. 单独运行某一阶段（支持 t1 / t2 / t3 / t4 / edge / t5 / pa1 / all）
bash nemu/tests/pa2/check-pa2.sh edge

# 4. 运行 8 项负向变异与框架假绿自检
bash nemu/tests/pa2/mutate-pa2.sh

# 5. 生成三清单指令覆盖审计矩阵
python3 nemu/tests/pa2/coverage-audit.py
```

使用注意事项：

1. **工作目录约束**：运行 `riscv32-nemu-interpreter` 时当前目录必须位于 `nemu/` 下，否则 `disasm.c` 相对路径 `dlopen("tools/capstone/repo/libcapstone.so.5")` 会失败。
2. **工具链切换清理**：若曾用其他 `CROSS_COMPILE` 编过 AM 或 `klib` 归档，切换为 `riscv64-unknown-elf-` 前需清理 `abstract-machine/am/build/` 与 `abstract-machine/klib/build/`，防止混链旧目标文件。
3. **长用例日志截断**：默认 `CONFIG_TRACE_END = 10000`，当客户程序指令数超过 10,000（如 `crc32` 的 16,349 条、`narcissistic` 的 10,080 条）时，`--log` 文件在满 10,000 条后停止写入，`HIT GOOD TRAP` 仍由 stdout 完整输出。

---

## 7. 工业界原型对标与架构取舍

| 子模块 | 工业界 / 开源原型 | 原型核心机制 | 本工程保留的本质与裁剪取舍 |
| --- | --- | --- | --- |
| **指令译码引擎** | QEMU TCG `decodetree.py`、Spike `riscv-opcodes` 生成器 | 用声明式 `.decode` 文本文件在构建期自动生成多级 `switch` 决策树与立即数提取函数，避免手工掩码碰撞 | NEMU 用 C 宏 `INSTPAT` + `always_inline` 常量折叠保留了「声明式位模式 -> 零运行时解析开销」的本质，同时免去引入 Python 代码生成构建链的复杂度 |
| **功能参考模型** | RISC-V 官方 Spike (`riscv-isa-sim`)、Sail RISC-V 形式化规范 | 完整建模特权级 CSR、MMU、精确异常、物理内存属性与多种扩展 | 本阶段保留单核非特权/裸机执行状态机 `(pc, gpr, pmem)`，将 `fence`/`ecall`/CSR 显式留空并在覆盖表中单列，与课程渐进路径对齐 |
| **ISA 合规与边界验证** | `riscv-tests`、`RISCOF` + `riscv-arch-test` | 按扩展拆分定向汇编测试向量，与独立参考模型比对内存签名，规避编译器优化盲区 | 本工程除运行课程 `cpu-tests` 外，引入纯汇编 `edge_rv32im.S` 补齐 GCC 未生成的 5 条指令及 M 扩展/移位/`jalr` 边界，并辅以负向变异测试检验判据本身有效性 |

---

## 8. 验证体系、量化基线与演进账本

### 8.1 全量量化基线（`ysyx-workbench-ref`，`5b37d5f`）

| 验证项 | 命令入口 | 实测结果 | 沙盒证据 `runId` |
| --- | --- | --- | --- |
| **36 组镜像构建（T0）** | `bash tools/cpu-images.sh --all` | `TOTAL_BUILT=36`（`.elf`/`.bin`/`.txt` 全齐）；旧 NEMU `dummy` 报 `0x00000413` `ABORT` (`rc=1`) | `studylab-ysyx-ref-20261213T164008-214fd2d4` |
| **判据红轮验证** | `check-pa2.sh t1` & `edge`（改前 NEMU） | `dummy`、`wrong`、`edge` 全部判 `FAIL`（`RED_T1_RC=1`、`RED_EDGE_RC=1`） | `studylab-ysyx-ref-20261213T164448-2cfe1355` |
| **最小启动路径（T1）** | `check-pa2.sh t1` | `3 PASS / 0 FAIL`（`dummy` 13 条指令 `HIT GOOD TRAP`；`wrong` `HIT BAD TRAP` `rc=1`） | `studylab-ysyx-ref-20261213T164607-15aadf76` |
| **全量显式批处理（T1~T5）** | `check-pa2.sh t1/t2/t3/t4` & `make -C nemu pa2-check` | **`40 PASS / 0 FAIL / 2 DEFERRED`**（78 项定向边界全过 + 33 正例全绿 + `wrong` 预期失败 + `string`/`hello-str` 暂缓 + PA1 29/29 回归全绿；分段 `t1..t4` 全部通过） | `studylab-ysyx-ref-20261213T170229-7e55445d` |
| **负向变异自检** | `bash nemu/tests/pa2/mutate-pa2.sh` | **`8 OK / 0 BAD`**（带编译成功守卫：6 项指令缺陷 + 正例损坏总判转红 + `wrong` 异常中止拒收） | `studylab-ysyx-ref-20261213T170229-7e55445d` |
| **三清单覆盖审计（T6）** | `python3 nemu/tests/pa2/coverage-audit.py` | 目标 46 条指令：`inst.c` 实现 `46/46`；36 个 `cpu-tests` 静态/动态覆盖 `41/46`（缺 `lb`/`slti`/`ori`/`slt`/`mulhsu`）；联合 `edge_rv32im` 动态覆盖 **`46/46`**；8 条未实现系统/CSR 指令显式留档 | `studylab-ysyx-ref-20261213T164846-083205a9` |
| **代码规模统计** | `make -C nemu count` | C/H 总行 `17,776` / 非空行 `15,610`（相对基线 `0e7bd5b` 净增 `+745` 行，生产代码 `inst.c` 本轮净增 `+63` 行） | `studylab-ysyx-ref-20261213T164846-083205a9` |

### 8.2 演进账本（Changelog）

| 日期 | 阶段状态 | 关联提交 | 变更摘要 |
| --- | --- | --- | --- |
| `2026-12-13` | 参考工程初稿 | `ysyx-workbench-ref` `9c6c9a4` -> `5b37d5f` | 接入 `am-kernels`（`9c433f7`），完成 RV32IM 46 条指令实现、显式批处理套件、78 项定向边界测试、8 项带编译守卫变异自检与三清单覆盖审计 |
| 待定 | 正式工程定稿 | 待 `ysyx-workbench` 验收后同步 | 将代码路径、实测数据、排障记录与对比审计替换为正式工程真源，并同步 `Architecture.md` 与项目 `README.md` |
