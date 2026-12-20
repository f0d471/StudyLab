# NEMU 四维追踪体系、Spike 差分测试与双构建 REF 动态库设计

| 属性 | 内容 |
| --- | --- |
| 状态 | **参考工程初稿**，整改基线 `35c4533`。原始实现于 2026-12-20，`ysyx-workbench-ref` 提交 `60813b3`（D7），`d1bd74c`（D8 `nemu/src/isa/riscv32/inst.c` 基础 `FENCE`） |
| 所属子系统域 | `01-sim-infra`（模拟器、调试器、Trace 与 DiffTest 协同基建） |
| 目标架构与依赖 | `rv32im_zicsr / ilp32`；本地构建 `dtc 1.8.1` 与 Spike（`riscv-isa-sim b3cb1ef`）；132 字节 `CPU_state` REF ABI |
| 关联立项单 | [D7-追踪与差分验证.md](../../../Todo/D7-追踪与差分验证.md) |
| 姊妹研发纪实 | [devlog.md](devlog.md) |

---

## 1. 问题背景与需求边界

### 1.1 仅靠最终 `HIT GOOD TRAP / BAD TRAP` 无法定位深层状态分歧

在 D3 与 D5 阶段，回归脚本只能观察客户程序结束时的 `a0` 与退出码。当复杂负载（例如数十万条指令的基准程序或第三方 ISA 测试套件）在运行中途发生寄存器算错、字节掩码写偏或函数异常跳转时，最终退出状态已经距离首个错误现场很远，缺乏可观测性与参考比对机制。

要使 NEMU 既能作为可信的被测模拟器（DUT）接受独立参考模型 Spike 的逐指令检验，又能作为动态库参考模型（REF `.so`）驱动后续 NPC 处理器核，需要解决四个核心工程问题：

1. **观测污染问题**：若直接把 `mtrace` 挂在底层 `paddr_read()` 上，取指（IFetch）以及 SDB 命令（`x`、`p`、`w`）的内存探测都会混入客户数据访存日志，掩盖真实的 Load/Store 序列。
2. **崩溃现场丢失问题**：完整 `itrace` 日志受体积限制无法在长测试中常开，程序异常中止时必须保留最近 16 条指令与崩溃 PC 的高精度上下文。
3. **ELF 符号解析安全性**：`ftrace` 需解析外部 ELF32 符号表，若未对截断文件、越界段偏移或 stripped ELF 做边界防御，调试工具本身会在启动阶段崩溃。
4. **双构建隔离与 ABI 保护**：NEMU 既需要链接 Spike `.so` 的 `DUT` 可执行文件，又需要编译为不含调试器与追踪副作用的 `REF` 动态共享库，两者共用同一 `build/` 目录会导致 `.config` 与目标文件互相覆盖。

### 1.2 交付能力清单与裁剪边界

| 维度 | 本专题交付内容（Goals） | 刻意裁剪与延期边界（Non-Goals & Deferred） |
| --- | --- | --- |
| 四维 Trace | `itrace`、16 槽环形 `iringbuf`、访存源标签隔离 `mtrace`（支持地址区间过滤）、ELF32 符号二分查找 `ftrace`（区分 `CALL/TAIL/RET`）与 `--detect-loop` 热循环早停 | 暂不实现 `dtrace` 与 `etrace`（随 PA2.5 设备与 CTE 异常阶段接入） |
| Spike 差分测试 | 本地编译 `dtc 1.8.1` 与 `riscv32-spike-so`；NEMU-DUT 每拍比对 32 GPR + PC，每次 Store 通过 `last_store` 机制逐字回读校验 RAM | 不使用 Spike 处理平台 `ebreak` 测试退出约定；`ebreak` 前单独核验 `difftest_check_ebreak()` |
| NEMU REF 动态库 | 提供 `nemu/tools/build-nemu-diff.sh` 与 `build-nemu-so.sh`，输出隔离产物 `build-diff/` 与 `build-so/riscv32-nemu-interpreter-so` | REF 模式下不启用 `itrace`/`iringbuf`/`mtrace`/`ftrace`，保证纯参考状态机语义 |
| 内存安全校验 | 独立编写 `test-elf-sym-asan.c` 并在 ASan/UBSan 下测试截断、越界、非 ELF32 与 stripped 样本 | 暂不支持 ELF64 与 DWARF 行号/变量名映射 |

---

## 2. 系统全局架构与运行全链路

### 2.1 四维追踪与双方向 DiffTest 架构

![NEMU 四维追踪体系、Spike 差分测试与双构建 REF 动态库架构图](fig/01-trace-and-difftest-arch.svg)

整套基础设施由三个协作子平面组成：左侧 A 面板是 NEMU 主循环中的访存源标签隔离与追踪事件汇聚；右侧 B 面板是 ASan/UBSan 验证的 `elf_sym` 符号解析器与 `difftest/dut.c` 锁步比对器；底部 C 面板是严格目录隔离的 `build/`、`build-diff/`、`build-so/` 三套产物以及独立外部参考库 `riscv32-spike-so`。

### 2.2 单拍执行与 DiffTest 调用树

```text
execute(n)                                           [nemu/src/cpu/cpu-exec.c]
 └── exec_once(&s, cpu.pc)
      ├── trace_clear_last_store()                   [nemu/src/utils/trace.c]       <-- 清除上一拍 Store
      ├── trace_set_current_pc(pc)                   [nemu/src/utils/trace.c]
      ├── isa_exec_once(&s)
      │    ├── inst_fetch -> paddr_ifetch()          [nemu/src/memory/paddr.c]      <-- 不记入 mtrace
      │    └── decode_exec(&s)
      │         ├── Load  -> paddr_read()            [nemu/src/memory/paddr.c]      <-- 记入 mtrace
      │         └── Store -> paddr_write()           [nemu/src/memory/paddr.c]      <-- 记入 mtrace + last_store
      └── cpu.pc = s.dnpc
 └── trace_and_difftest(&s, cpu.pc)                  [nemu/src/cpu/cpu-exec.c]
      ├── trace_iringbuf_push(seq, pc, inst, disasm) [nemu/src/utils/trace.c]       <-- 16 槽环形覆盖
      ├── trace_ftrace_step(pc, dnpc, inst)          [nemu/src/utils/trace.c]       <-- CALL/TAIL/RET
      ├── difftest_step(pc, dnpc)                    [nemu/src/cpu/difftest/dut.c]
      │    ├── ref_difftest_exec(1)
      │    ├── ref_difftest_regcpy(&ref_r, TO_DUT)
      │    ├── checkregs(&ref_r, pc)                 [失配则 dump iringbuf 并 ABORT]
      │    └── trace_take_last_store() -> ref_difftest_memcpy 回读比对 RAM
      └── [--detect-loop] 检测连续同 PC 空转并提前中止
```

### 2.3 NEMU 与 NPC 的追踪/差分对偶关系

| 维度 | NEMU（D7） | NPC（E5/E6/D8 复用与对偶） |
| --- | --- | --- |
| 符号表解析器 | `nemu/src/utils/elf_sym.{h,c}` | NPC `trace_sdb.hpp` 直接 `#include` 并链接 `elf_sym.o` 复用 |
| 环形缓冲 `iringbuf` | 16 槽静态数组 `g_iring[16]` | 16 槽静态数组 `iring_[16]`，故障时同格式打印并标记 `-->` |
| 访存隔离 | `paddr_ifetch()` / `paddr_peek()` / `paddr_read()` | `imem_read()` / `peek_word()` / `dmem_read()` 与 `side_effect_eval_` |
| REF 后端 | `riscv32-spike-so`（独立外部参考） | `minirvEMU` 或 `nemu/build-so/riscv32-nemu-interpreter-so` |
| Store 内存校验 | `trace_take_last_store()` + `ref_difftest_memcpy()` | `CommitSnap` 含 `mem_addr/wmask/wdata` + 每次 Store 逐字回读 |

---

## 3. 核心子模块原理解析

### 3.1 访存源标签隔离与 `last_store` 单拍快照

在 `nemu/src/memory/paddr.c` 中，所有物理访问按调用者意图拆分为三条互不干扰的入口：

1. `paddr_ifetch(paddr_t addr, int len)`：仅服务取指路径，绕过 `trace_mtrace_record()`。
2. `paddr_peek(paddr_t addr, int len, word_t *out)`：服务 SDB `x`、`p`、`w` 与 DiffTest 启动回读，越界返回 `false` 而非触发 `panic()`，且绝不写入 `mtrace`。
3. `paddr_read()` / `paddr_write()`：仅服务客户指令显式发起的 Load/Store，唯一调用 `trace_mtrace_record()`；写操作额外调用 `trace_record_last_store(addr, len, data)`，供本拍结束时 DiffTest 执行 RAM 回读对账。

### 3.2 `elf_sym.{h,c}` 边界防御与区间二分查找

`elf_sym_load()` 首先验证文件长度至少 52 字节（ELF32 头），使用 `range_ok(total, off, len)` 以减法防溢出形式（`off <= total && len <= total - off`）逐段核对节头表、符号表与字符串表偏移，仅接纳 32 位小端 `STT_FUNC` 符号。加载完成后按 `(addr asc, size desc)` 执行 `qsort()`；查询函数 `elf_sym_find()` 在排序数组上二分定位 `addr`，支持匹配半开区间 `[sym.addr, sym.addr + sym.size)` 或 `size == 0` 时的精确相等。当 ELF 经 `strip` 剥离符号表后，返回 `0` 并置 `tbl->stripped = 1`，避免工具崩溃。

### 3.3 `ftrace` 跳转分类与调用栈深度追踪

对于 `JAL` 或 `JALR` 指令，按 RISC-V psABI 约定进行分类：

- 若目的寄存器 `rd` 为 `x1`（`ra`）或 `x5`（`t0`），判定为 `CALL`，压入目标函数名并递增调用深度；
- 若为 `JALR` 且 `rd == 0`、`rs1 == x1`、`imm == 0`（标准 `ret` 伪指令），判定为 `RET`，弹出栈顶并核对栈顶函数名和返回地址（失配则累计 `g_cnt_ftrace_mismatches`）；
- 若目标落入不同函数的入口地址且非上述两种模式，判定为尾调用 `TAIL`。

### 3.4 132 字节 `CPU_state` ABI 与双阶段回环核验

`init_difftest()`（`nemu/src/cpu/difftest/dut.c:51-100`）在通过 `dlopen()` 与 `dlsym()` 加载五个必需符号后，执行两项强制启动回环检查，杜绝方向参数传反（`DIFFTEST_TO_REF` vs `DIFFTEST_TO_DUT`）或结构体布局错位：

1. 将初始镜像写入 REF 后立即以 `DIFFTEST_TO_DUT` 读回 `RESET_VECTOR` 首 4 字节，断言 `dut_w0 == ref_w0`；
2. 将 `cpu` 写入 REF 后立即读回 `CPU_state rb`，断言 `rb.pc == cpu.pc`。

此外，针对平台退出 `ebreak`，新增 `difftest_check_ebreak(pc)`（`dut.c:110-131`）：在程序停机前最后一次比较 `ref_r.pc` 与全部通用寄存器，防止最后一条指令之前的隐性分歧被 `GOOD TRAP` 掩盖。

---

## 4. 数据结构与接口契约总表

| 类型 / 函数 | 文件与位置 | 关键字段 / 签名 | 约束与不变量 |
| --- | --- | --- | --- |
| `TraceConfig` | `nemu/src/utils/trace.h:6-16` | `mtrace, mtrace_start, mtrace_end, ftrace, iringbuf, iringbuf_dump, itrace_log, detect_loop, elf_path` | 由 `monitor.c` 命令行参数集中填充，默认关闭高开销追踪 |
| `IringEntry` | `nemu/src/utils/trace.c:33-38` | `uint64_t seq; vaddr_t pc; uint32_t inst; char disasm[96];` | 环形容量固定 `IRING_CAP = 16` |
| `ElfFuncSym` / `ElfSymTable` | `nemu/src/utils/elf_sym.h:11-22` | `addr, size, name`; `funcs, count, cap, stripped` | 加载后按 `(addr asc, size desc)` 有序，`elf_sym_free()` 幂等释放 |
| `elf_sym_load` / `find` / `free` | `elf_sym.h:29-37` | 返回 `0` 成功，负 `errno` 失败并填 `errbuf` | 拒绝非 ELF32 小端、截断与越界偏移 |
| `difftest_check_ebreak` | `nemu/src/cpu/difftest/dut.c:110` | `bool difftest_check_ebreak(vaddr_t pc)` | `ebreak` 停机前逐寄存器比对，失配置 `NEMU_ABORT` |
| REF 导出 ABI | `nemu/src/cpu/difftest/ref.c` | `difftest_{init,memcpy,regcpy,exec,raise_intr}` | RV32IM `CPU_state` 严格为 32 GPR + 1 PC = `132` 字节 |

---

## 5. 仓库全量代码改动总账与逐文件深度解析

### 5.1 锚定提交增删总账

- **Commit `60813b3`（D7）**：25 文件，净增 `+1777 / -80`。
- **D8 增量关联**：`nemu/src/isa/riscv32/inst.c` 补齐基础 `FENCE`（`0000????????00000000000000001111` 顺序空操作），使 `riscv-arch-test/rv32i_m/I/fence-01` 在 NEMU 与 Spike 上同步转绿。

### 5.2 核心改动文件解析

1. **`nemu/src/utils/elf_sym.{h,c}`（新增 319 行）**
   - 作用：纯 C 独立 ELF32 符号表解析器，同时服务 NEMU 与 NPC。
   - 反事实检验：将 `range_ok()` 改为普通加法 `off + len <= total` 在 32 位大偏移恶意文件上可引发无符号回绕越界读，ASan 测试用例 `test-elf-sym-asan.c` 专门拦截该漏洞。
2. **`nemu/src/utils/trace.{h,c}`（新增 300 行）**
   - 作用：收敛 `iringbuf`、`mtrace`、`ftrace` 与 `last_store` 单拍缓存；在 `CONFIG_TARGET_SHARE`（即构建 REF `.so`）时通过 `#ifndef CONFIG_TARGET_SHARE` 自动剥离所有调试状态。
   - 反事实检验：若忘记在 `exec_once()` 开头调用 `trace_clear_last_store()`，紧随 Store 之后的非访存指令会重复触发上一拍内存比对。
3. **`nemu/src/memory/paddr.c` 与 `include/memory/paddr.h`（`+42 / -4`）**
   - 作用：拆出 `paddr_ifetch()` 与 `paddr_peek()`，保护 `mtrace` 语义纯净；同时让 SDB `x/p/w` 越界访问返回错误而非崩溃。
   - 反事实检验：若将 `paddr_ifetch()` 合并回 `paddr_read()`，每条指令取指都会淹没 `mtrace` 日志。
4. **`nemu/src/cpu/difftest/dut.c` 与 `ref.c`（`+135 / -35`）**
   - 作用：在 `dut.c` 增加 `dlopen` 缺失拒收、双向回环校验、`difftest_check_ebreak()`、`compared/skipped` 统计；在 `ref.c` 补全与 RV32IM 132 字节布局对齐的复制接口。
   - 反事实检验：若删除缺失 `.so` 断言或绕过 `checkregs()`，DiffTest 将退化为“零比对假绿”。
5. **`nemu/tools/build-nemu-diff.sh`、`build-nemu-so.sh`、`spike-diff/{Makefile,difftest.cc}`**
   - 作用：构建目录彻底分离为 `build-diff/` 与 `build-so/`，修复 Spike `difftest.cc` 初始化和 `rv32im_zicsr` ISA 匹配。
6. **`nemu/tests/pa2/{check-d7.sh,mutate-d7.sh,test-elf-sym-asan.c}`**
   - 作用：覆盖 `itrace`/`iringbuf`/`mtrace`/`ftrace`/Spike 锁步/ASan/UBSan/`fence-01` 等 51 项正向检查与 5 项负向变异。

---

### 5.3 从两条尾跳复原调用栈

在 `tests/d4-abi` 的 O2 映像中，`dispatch_metric` 有两条出口。用 `grep 'tail ' evidence/d7/ftrace-o2.log` 核对这两次实际转移。

| 执行位置 | 目的地址 | 当前帧如何变化 |
| --- | --- | --- |
| `0x80000440` | `0x800002b8` | 当前被调者从 dispatch_metric 换成 sum_and_scale |
| `0x80000450` | `0x80000340` | 另一次调用走 apply_reduce |

设上层在 P 用 `jal ra,dispatch_metric` 进入函数。此时栈顶应保存 `{dispatch_metric, P+4}`。跳到另一个函数入口时，若指令把链接值写入 x0，硬件不会产生第二个返回地址。新帧应为 `{sum_and_scale, P+4}`，栈深不动。若压栈，最后会多一帧。若任由原帧保持不变，返回时函数名会错。若只比较函数名，函数内破坏 ra 的错误又会漏掉。

`trace_ftrace_step` 根据 pc、dnpc 和原始指令分类。符号表用于回答当前位置属于哪个函数，指令决定是否建立链接，硬件真正给出的下一 PC 用来核对返回目标。函数内的普通跳转不能因为 rd 为零就算尾调用。没有可识别的函数边界时，符号级调用图的信息会减少，不能从无失配推出所有间接调用均已解析。

### 5.4 怎样证明检查仍然有效

`bash npc/tests/check-return.sh` 使用两份共六条指令的程序。`0x80000000` 调用 child，`+4` 是 nop，`+8` 清 a0，`+12` 停机。child 位于 `+16`，只执行 `addi ra,ra,delta` 和 `ret`。对照组 delta=0，故障组 delta=4。两次都走到 `0x8000000c`，进程也均返回 0。故障组在 `0x80000014` 打出下列信息。

```text
ret [child] (mismatch: expected child@0x80000004, got 0x80000008)
```

这解释了为什么三种证据要分开读。GOOD 检查客户约定的终态。两个模型若执行同一份写坏 ra 的程序，仍可能逐指令一致。只有把调用与返回配成一对，才有额外的信息判断控制流违反调用约定。该诊断不应改变客户的退出码。

### 5.5 首错应该落在哪里

假设 RAM 初值为 `0x11223344`，在基址加 1 执行 `sb` 写入 `0xaa`。小端排列由 `44 33 22 11` 变为 `44 aa 22 11`。Store 不改通用寄存器。若仅比较 pc 和寄存器，在 DUT 错把掩码写成 0100 时，此拍仍能通过。等后面有 Load 读回，报告的位置就远离了错误源。写后立即读取对齐字，第一处差异应为 `0x11aa3344` 对 `0x1122aa44`。这一检查覆盖被选中字内的邻接字节，不能证明别处没有额外写入。

复盘时先确认双方使用同一镜像和相同起点，再看最后一条相同的 pc、机器字及下一 pc。若指令本身已不同，先查映像和上一次 Store。若指令相同但目标不同，查分支条件与立即数。若只有内存不同，检查有效地址、对齐地址、掩码及字节复制方向。NEMU 对 Spike 和 NPC 对 NEMU 分两次执行，两条链共享 NEMU 实现，不能把它们算作三个独立模型同时表决。

详见[逐文件改动与源码位置](../../reference-changes.md)及[同批次验收记录](../../reference-validation.md)。

## 6. 实战使用与调试指南

```bash
# 构建隔离的 NEMU-DUT (带 Trace + Spike DiffTest) 与 NEMU-REF 动态库
bash /workspace/ysyx-workbench-ref/nemu/tools/build-nemu-diff.sh
bash /workspace/ysyx-workbench-ref/nemu/tools/build-nemu-so.sh

# 运行 D7 全量检查 (51 项) 与 5 项负向变异自检
bash /workspace/ysyx-workbench-ref/nemu/tests/pa2/check-d7.sh
bash /workspace/ysyx-workbench-ref/nemu/tests/pa2/mutate-d7.sh

# 手动启用 ftrace + mtrace 区间 + Spike 锁步调试指定镜像
/workspace/ysyx-workbench-ref/nemu/build-diff/riscv32-nemu-interpreter \
  -b --diff=/workspace/ysyx-workbench-ref/nemu/tools/spike-diff/build/riscv32-spike-so \
  --ftrace --elf=<prog.elf> --mtrace --mtrace-start=0x80000000 --mtrace-end=0x80010000 \
  --detect-loop <prog.bin>
```

常见误区说明：

1. 直接使用默认 `build/riscv32-nemu-interpreter` 时未开启 `CONFIG_DIFFTEST`，应调用 `build-diff/` 产物跑 Spike 锁步。
2. `build-so/riscv32-nemu-interpreter-so` 仅供 DUT 动态加载，禁止直接当普通命令行程序运行。
3. 启用 `--ftrace` 必须同时传入对应的 `--elf=<prog.elf>`，缺失时工具将显式报错退出。

---

## 7. 工业界原型对标与架构取舍

| 子模块 | 工业界原型 | 本项目保留的核心机制 | 工程裁剪 |
| --- | --- | --- | --- |
| `iringbuf` | Linux `ftrace` ring buffer / 内核 oops 现场转储 | 固定容量零动态分配、崩溃时以 `-->` 标出故障 PC | 仅存 16 条指令，不按 CPU 核分片 |
| `elf_sym.c` | `binutils libbfd` / `llvm-symbolizer` | 偏移溢出检查、按地址排序二分、stripped 优雅降级 | 仅解析 ELF32 小端 `STT_FUNC`，不含 DWARF 行号与内联还原 |
| Spike DiffTest | XiangShan `NEMU-REF` 差分协同验证 / `riscv-dv` | 每拍全寄存器 + PC + Store RAM 字节级校验、启动双向回环检查 | 暂未实现多周期异步中断延迟队列与乱序提交缓冲 |
| 双构建目录隔离 | Kbuild `O=<out>` / CMake out-of-tree build | 独立 `build-diff/` 与 `build-so/` 消除配置污染 | 用轻量 shell 封装而非重构整个顶层 Makefile |

---

## 8. 验证体系、量化基线与演进账本（Changelog）

### 8.1 量化验收基线

| 检查套件 | 统计结果 | 说明 |
| --- | --- | --- |
| `check-d7.sh` | `TOTAL=51, PASS=47, EXPECTED_FAIL=4, FAIL=0, SKIP=0` | 覆盖 `itrace`、`iringbuf`、隔离 `mtrace`、`ftrace`、ASan/UBSan ELF 边界、Spike 逐拍锁步与 Store 内存校验、热循环早停与缺失 `.so` 拒收 |
| `mutate-d7.sh` | `5/5 OK` | 验证关闭失配报错、污染 `mtrace`、删去回环检查等变异均被捕获 |
| D8 联调 `fence-01` | `PASS`（NEMU + Spike 双通过） | 补齐基础 `FENCE` 编码后 `riscv-arch-test/rv32i_m/I/fence-01` 转绿 |

### 8.2 演进账本（Changelog）

| 日期 | 提交 | 变更内容 |
| --- | --- | --- |
| 2026-12-20 | `60813b3` | 完成 D7 四维追踪、`elf_sym.{h,c}`、Spike `.so` 构建、双构建目录隔离 `build-diff/` 与 `build-so/` |
| 2026-12-20 | `d1bd74c` | 在 `nemu/src/isa/riscv32/inst.c` 补齐基础 `FENCE` 空操作指令，解锁 `rv32i_m/I/fence-01` |
