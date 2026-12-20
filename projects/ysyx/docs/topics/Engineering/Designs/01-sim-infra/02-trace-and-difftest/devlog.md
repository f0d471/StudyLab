# D7 追踪与差分验证研发纪实

**状态：参考工程初稿** | 2026-12-20 | [设计篇](design.md) | [D7 立项单](../../../Todo/D7-追踪与差分验证.md)

## 1. 立项元信息与双仓基线

| 项 | 值 |
| --- | --- |
| 关联阶段 | D7（追踪与差分验证，对应 PA2.4 至阶段 2 结束） |
| 正式工程基线 | `ysyx-workbench` 保持 `master`（D3 定稿 `5bbb463`）零改动 |
| 参考工程提交 | `60813b3`（25 文件，`+1777 / -80`） |
| 外部依赖版本 | `dtc 1.8.1`（本地构建）、Spike `riscv-isa-sim b3cb1ef` |
| 交付边界 | 四维追踪（`itrace`/`iringbuf`/`mtrace`/`ftrace`）、`--detect-loop`、NEMU-DUT 对接 Spike REF、独立 `build-so/` REF 动态库 |

## 2. RTFSC 源码调研与分析

1. **`nemu/src/memory/paddr.c`（原始骨架）**
   - 源码分析：取指 `inst_fetch()` 与客户访存、SDB `expr.c` 内存解引用共用同一 `paddr_read()`，越界直接触发 `panic()`。
   - 结论：必须在 `paddr.c` 中分离 `paddr_ifetch()`、`paddr_peek()` 与客户 `paddr_read()`/`paddr_write()`，既杜绝 `mtrace` 污染，又让调试器安全探测非法地址。
2. **`nemu/src/cpu/difftest/dut.c` 与 `ref.c`（原始骨架）**
   - 源码分析：`dut.c` 仅包含基本 `dlopen()` 与寄存器对比框架，缺乏启动阶段双向回环检查、`ebreak` 前最终态校验和 `compared/skipped` 统计。
   - 结论：补齐双向回环读回断言和 `last_store` RAM 校验，保证一旦 `.so` 缺失、方向参数写反或发生静默 Store 丢失，均在首处分歧立即中止。
3. **`nemu/tools/spike-diff/Makefile` 与 `difftest.cc`**
   - 源码分析：在无网络沙箱下构建 Spike 缺少 `dtc`（device tree compiler），且默认配置未对齐 `rv32im_zicsr` 参考选项。
   - 结论：在缓存区离线编译安装 `dtc 1.8.1` 并产出 `riscv32-spike-so`，独立隔离构建目录。

## 3. 架构决策记录（ADR）

- **ADR-01：使用独立 `build-diff/` 与 `build-so/` 双目录隔离**
  - 背景约束：NEMU 既需要作为带追踪与 Spike DiffTest 的可执行 DUT，也需要作为无追踪副作用的共享库 REF 供 NPC 加载。
  - 备选方案：A) 单目录频繁切换 `.config` 重编；B) 新建 `build-nemu-diff.sh` 与 `build-nemu-so.sh`，分别输出至 `build-diff/` 与 `build-so/`。
  - 最终决定：选 B。否决 A 的原因在于单目录重编极易导致旧目标文件混用或被 D8 回归脚本误调用错误形态的二进制。
  - 影响：D7 与 D8 可同时引用两份互不干扰的稳定产物。
- **ADR-02：独立纯 C `elf_sym.{h,c}` 供 NEMU 与 NPC 共用**
  - 背景约束：两者都需要解析 ELF32 `STT_FUNC` 符号支持 `ftrace`。
  - 备选方案：A) 在 C++ 里调用外部 `nm`/`objdump` 子进程；B) 编写零外部进程依赖、经过 ASan/UBSan 严格审计的 C 模块 `elf_sym.{h,c}`。
  - 最终决定：选 B。否决 A 的原因在于外部进程启动慢且依赖宿主命令输出格式。
  - 影响：NPC `trace_sdb.hpp` 直接复用同一份 `elf_sym.o`，保证双仓符号查询语义完全一致。
- **ADR-03：增加单拍 `last_store` 机制逐次校验 RAM**
  - 背景约束：仅比对寄存器与 PC 无法立即捕获“算对了地址但漏写内存或写错字节掩码”的故障。
  - 备选方案：A) 每条指令对比全部 128 MiB 内存（不可接受）；B) 在 `paddr_write()` 记录本拍写地址与长度，指令提交后仅对该地址调用 `ref_difftest_memcpy()` 回读校验。
  - 最终决定：选 B。否决 A 的原因在于时间复杂度与仿真吞吐量完全不可行。
  - 影响：每拍额外开销为 O(1)，即可在首个错误 Store 处精准报出 `Store RAM mismatch`。

## 4. 分阶段开发与验证时间线

| 阶段 | 仓库与提交 | 核心改动 | 实测结果 |
| --- | --- | --- | --- |
| D7.1 | `ysyx-workbench-ref` `60813b3` | 构建 `dtc 1.8.1` 与 `riscv32-spike-so`（`riscv-isa-sim b3cb1ef`） | 产出动态库，支持 `rv32im_zicsr` |
| D7.2 | `ysyx-workbench-ref` `60813b3` | 新增 `elf_sym.{h,c}` 与 `test-elf-sym-asan.c` | ASan + UBSan 零报错，截断/越界/非 ELF32 全拒收，stripped 优雅返回 |
| D7.3 | `ysyx-workbench-ref` `60813b3` | 新增 `trace.{h,c}`，改造 `paddr.c`、`cpu-exec.c`、`monitor.c`、`dut.c`、`ref.c`、`build-nemu-{diff,so}.sh` | `check-d7.sh` `TOTAL=51, PASS=47, EXPECTED_FAIL=4, FAIL=0`；`mutate-d7.sh` `5/5 OK` |
| D8 联调 | `ysyx-workbench-ref` `d1bd74c` | `nemu/src/isa/riscv32/inst.c` 补齐基础 `FENCE` | `rv32i_m/I/fence-01` 在 NEMU + Spike 双端转绿 |

## 5. 完整缺陷与排障尸检档案（Bug Postmortems）

### 5.1 REF `.so` 编译期混入追踪符号导致链接或行为偏差

- **现象与最小复现**：早期将 `trace.c` 无条件加入 `filelist.mk` 后，以 `CONFIG_TARGET_SHARE=y` 编译 REF 动态库会引用 `log_fp`、`g_nr_guest_inst` 等主程序独有符号。
- **底层病理根因**：共享库模式下不含 monitor 与日志文件句柄，也不应携带任何调试打印副作用。
- **修复方案**：在 `nemu/src/utils/trace.c:19` 使用 `#ifndef CONFIG_TARGET_SHARE` 隔离全部追踪状态与函数体，仅保留静态配置结构定义。
- **防呆规律**：所有可观测性代码在面向 `TARGET_SHARE` 裁剪时应显式以编译宏物理隔离。

### 5.2 SDB 表达式与取指操作污染 `mtrace`

- **现象与最小复现**：若在底层 `paddr_read()` 无条件打印日志，每次取指和 SDB 执行 `x`/`p`/`w` 均会产生大量无关访存条目。
- **修复方案**：拆分 `paddr_ifetch()` 与 `paddr_peek()`，仅客户显式 Load/Store 路径记录 `mtrace`。
- **防呆规律**：模拟器的观测读取与客户架构访存必须在函数签名层面分离。

### 5.3 整改复盘 · 把诊断错误和客户错误分开

1. 旧版 D4 优化样例会把两次合法尾跳归为异常返回。先对照 O0 和 O2 的链接后符号，找到上表两条跳转，再修改帧的所有者并保留原返回地址。`35c4533` 的 NEMU 输出 `43 calls / 43 rets / 2 tails / 0 mismatches`，RV32E 重编样例为 `55 / 55 / 0 mismatches`。两份二进制的 ABI 和支持函数不同，不能按调用总数互相作断言。
2. 另一个缺陷发生在客户执行非法编码时。原 `disassemble` 遇到 Capstone 返回零条指令会命中宿主断言，使客户的非法指令停止点丢失。现在数量或长度不符时输出 `<undecodable>`，由执行器裁定是否合法。D3 M8 仍检查错误停止能否被上层拒收。
3. 在 `check-return.sh` 的两组结果中分别要求一次调用、一次返回、0 或 1 个失配，并核对错误地址。仅检查日志里出现过 ret 会同时放过两组。原 D7 的栈下溢探针继续检查没有可弹出帧时的行为。

详见[逐文件改动与源码位置](../../reference-changes.md)及[同批次验收记录](../../reference-validation.md)。

## 6. 正式工程 vs 参考工程对照审计与全量验收账本

| 对比维度 | 正式工程 `ysyx-workbench` | 参考工程 `ysyx-workbench-ref` |
| --- | --- | --- |
| 当前进度 | D3 定稿（`5bbb463`），尚未开启 `CONFIG_DIFFTEST` | D7 已全量通过并产出独立 `build-diff/` 与 `build-so/` |
| `elf_sym` 与四维 Trace | 仅基础 `itrace` | 四维齐全且经 ASan/UBSan 审计 |
| Spike 对照 | 尚未构建 | 已建 `riscv32-spike-so` 并完成 51 项回归与 5 项变异 |

全量验收账本：

- `check-d7.sh`：`TOTAL=51, PASS=47, EXPECTED_FAIL=4, FAIL=0, SKIP=0`（`verdict.py summary --strict` 退出码 `0`）。
- `mutate-d7.sh`：`5/5 OK`。
- D8 `fence-01` 联调：NEMU + Spike 双端 `PASS`。
