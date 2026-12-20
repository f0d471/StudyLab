# E5/E6/D8 Phase A NPC 仿真宿主与外设研发纪实

**状态：参考工程初稿** | 2026-12-20 | [设计篇](design.md) | [E5 立项单](../../../Todo/E5-minirv与NPC.md) | [E6 立项单](../../../Todo/E6-NPC运行时环境.md)

## 1. 立项元信息与双仓基线

| 项 | 值 |
| --- | --- |
| 关联阶段 | E5（宿主桥与 `minirvEMU`）、E6（MMIO 设备与 AM 运行时）、D8 Phase A（SDB/Trace/双 REF/`V11`） |
| 正式工程基线 | `ysyx-workbench` 保持 `master`（D3 定稿 `5bbb463`）零改动 |
| 参考工程提交 | `9356c3d`（E5）、`b1c0c48`（E6）、`426524d`（垫片）、`d1bd74c`（D8 收官） |
| 工具版本 | Verilator `5.052`（`rev 5.052-983a06a`）、`g++` `15.2.0`、`python3` `3.14.4` |
| 终验 `runId` | `mutate-npc.sh`: `studylab-ysyx-ref-20261220T081900-4fc427a4`；`final-audit-d8.sh`: `studylab-ysyx-ref-20261220T082441-c760705c` |

## 2. RTFSC 源码调研与分析

1. **`npc/vsrc/dpi/SimMemBridge.sv` 与 Verilator 调度行为**
   - 源码分析：Verilator 对 `always @(...)` 组合块按信号变化多次求值。当 `sim_main.cpp` 将 `clock` 置 `1` 后，PC 与 RegFile 跳变至下一拍指令地址，若 `dmem_read` 无门控，下一条指令对 UART 状态的读操作会提前发生在当前拍上升沿后。
   - 结论：必须在宿主驱动器侧显式维护 `side_effect_eval_` 门控，仅在沿前低电平阶段开启副作用锁存，并由 `cycle_id` 保证同拍内重复组合求值返回同一值。
2. **`nemu/build-so/riscv32-nemu-interpreter-so` 导出接口**
   - 源码分析：RV32IM NEMU 的 `CPU_state` 包含 32 个 `uint32_t` GPR 与 1 个 `uint32_t` PC，总计 `132` 字节；而 `riscv32e-npc` 只有 16 个 GPR。
   - 结论：在 `DiffTestHost` 中使用 `GuardedNemuCtx` 保留完整 32 槽空间并填充 `0xdead0010..0xdead001f` 高寄存器哨兵与首尾 64B `0xa5` 金丝雀，启动时必须完成 `memcpy`/`regcpy` 双向回环校验。
3. **`npc/.gitignore` 与测试汇编文件跟踪**
   - 源码分析：原 `npc/.gitignore` 第 2 行忽略 `*`，第 6 行仅写了 `!*.[cSh]`。在 Windows Git（`core.ignorecase=true`）下 `[cSh]` 未放行大写 `.S` 文件 `npc/tests/edge_rv32e.S`。
   - 结论：显式追加 `!*.S`，保证全部汇编边界测试随仓库入库，避免更换环境后缺失测试源码。

## 3. 架构决策记录（ADR）

- **ADR-01：单一写入口（`always @(posedge clock)`）+ 组合写前检查**
  - 背景约束：需保证故障 Store 与忙状态 UART 写绝不修改客户内存或输出字节。
  - 备选方案：A) 在组合块直接写内存；B) 拆分 `dmem_check_write()`（组合只读）与 `dmem_write()`（仅上升沿执行且受 `!dmem_fault` 门控）。
  - 最终决定：选 B。否决 A 的原因在于反复 `eval()` 或故障拍会导致内存多重写入。
  - 影响：彻底消除幽灵写存，并通过 `V01b`、`V07` 验证。
- **ADR-02：独立 NPC MMIO 地址空间（`0x10000000` / `0x20000000`）**
  - 背景约束：NPC 需独立于 NEMU 定义清晰的串口数据、串口状态与 64 位定时器寄存器。
  - 最终决定：采用 `0x10000000`（UART TX）、`0x10000004`（UART 状态）、`0x20000000`/`0x20000004`（64 位微秒定时器），在 `mem_device.hpp` 以及 AM 的 `am/src/riscv/npc/trm.c:13-14`（`SERIAL_PORT`/`SERIAL_STATUS`）与 `timer.c:4-5`（`RTC_LO_ADDR`/`RTC_HI_ADDR`）同步固化。
  - 影响：在测试脚本或外设变异中必须引用 `kUartStatusAddr` 等常量，防止误写为 NEMU 地址 `0xa00003fc`。
- **ADR-03：以 `V11` 五态摘要不变性约束全部观测工具**
  - 背景约束：防止 `itrace`/`mtrace`/`ftrace`/FST/SDB 暗中修改设备或处理器状态。
  - 最终决定：以基线、Trace、FST、SDB、DiffTest 五种模式运行同一带 `--uart-seq=0,0,1,0,1` 的 `hello` 镜像，断言 `commit_digest` 与 `uart_hash` 逐比特相等。
  - 影响：实测五态完全一致（`0x63df413a39e6dede` / `0x5cb5eae7c187ce67`）。

## 4. 分阶段开发与验证时间线

| 阶段 | 仓库与提交 | 核心改动 | 实测结果 |
| --- | --- | --- | --- |
| E5 | `ysyx-workbench-ref` `9356c3d` | `npc/emu/*`、`SimMemBridge.sv`、`npc/csrc/npc/*`、`npc/npc.mk`、`check-e5.sh`、`mutate-e5.sh` | `check-e5.sh` `21/21`（`commit=0x92f9068c1e65ddba`）；`mutate-e5.sh` `9/9 OK` |
| E6 | `ysyx-workbench-ref` `b1c0c48` | `set_side_effect_eval()`、`committed_mmio`、AM `trm.c`/`timer.c`、`check-e6*.sh`、`run-archbench.py` | `check-e6.sh` `50/50`；`rv32ui` `38 PASS / 2 SKIP / 0 FAIL`；`dhrystone` `4.96M` / `coremark` `35.98M` / `microbench` `8.13M` |
| E6 垫片 | `ysyx-workbench-ref` `426524d` | `klib/include/freestanding/*`、`ramdisk_stdio.c` | `minirv-npc` `archbench test` `6/6 PASS`（`202.llama2` `60,784,618` 条） |
| D8 | `ysyx-workbench-ref` `d1bd74c` | `check-d8-phase-a.sh`、`gen-commit-wavedrom.py`、`mutate-npc.sh`、`final-audit-d8.sh`、`npc/.gitignore` | Phase A `13/13`；`V01-V12` `21 OK / 0 BAD`；`T17` `D8_T17_FINAL_AUDIT PASS` |

## 5. 完整缺陷与排障尸检档案（Bug Postmortems）

### 5.1 E6 时钟上升沿后组合逻辑 MMIO 读毛刺

- **现象与最小复现**：在带 `--uart-seq=0,0,1,0,1` 轮询序列的 `hello` 程序中，串口读取次数超出预期，与参考模型 `minirvEMU` 失配。
- **排查过程**：在 `mem_device.cpp` 打印 `cycle_id` 与 `clock` 值，发现 `top.clock = 1; top.eval()` 后由于下一条指令为读 `0x10000004`，组合块提前消耗了下一拍的就绪位。
- **底层病理根因**：Verilator 在上升沿同时刷新组合网表，而 C++ 驱动未区分“沿前稳定求值”与“沿后组合传播”。
- **修复方案**：新增 `MemAndDevices::set_side_effect_eval(bool)`，仅在 `clock = 0` 沿前求值开启副作用，并在沿前锁存 `committed_mmio` 交给 DiffTest。
- **防呆规律**：任何含读消费副作用的 DPI 外设必须受显式相位门控保护。

### 5.2 `mutate-npc.sh` 的 `V11` 变异误用 NEMU 地址及 `set -e` 早退

- **现象与最小复现**：首轮修订 `mutate-npc.sh` 时 `V11` 报告 `[BAD]`；随后检查脚本第 465 行发现注入代码调用了 NEMU 串口地址 `0xa00003fc`（NPC 中为未映射地址）。改为 `kUartStatusAddr`（`0x10000004u`）后，`itrace` 开启时的变异进程退出码为 `3`（`FAULT`（rc=3）），触发脚本顶部 `set -euo pipefail` 直接终止而未记录 `EXPECTED_FAIL`。
- **底层病理根因**：`kUartStatusAddr` 被 `itrace` 提前消费后，客户 `hello` 写 `0x10000000` 时遭遇 UART 忙拒写故障（`uart_polls` 由 `240` 变为 `28`，`uart_writes` 由 `96` 变为 `0`，`commit` 摘要由 `0xa2354e1211e7a2e5` 变为 `0x04fbb75ebb206e21`），证明污染确实被精准放大；只是脚本缺少 `set +e` 捕获退出码。
- **修复方案**：第 465 行改为 `kUartStatusAddr`，第 473-478 行使用 `set +e ... set -e` 捕获 `rc_off` 与 `rc_on`，同时核验 `uart_polls` 与 `commit_digest` 双重偏移。重跑 `mutate-npc.sh`（`studylab-ysyx-ref-20261220T081900-4fc427a4`）达 `21 OK, 0 BAD`。
- **防呆规律**：负向变异脚本中，允许触发故障退出的被测命令必须显式包裹退出码采集，并优先复用源码常量而非硬编码跨工程地址。

### 5.3 `npc/.gitignore` 在 Windows Git 下漏放行 `edge_rv32e.S`

- **现象与最小复现**：`D8` 收官前执行 `git check-ignore -v` 发现 `npc/tests/edge_rv32e.S` 被 `npc/.gitignore:2:*` 忽略，原 `!*.[cSh]` 规则在大小写不敏感环境中未能命中大写 `.S`。
- **修复方案**：在 `npc/.gitignore` 第 6 行后追加 `!*.S`，确保汇编边界测试完整入库。
- **防呆规律**：提交前应对关键 `.S`、`.ld`、`.py`、`.sh` 测试资产执行 `git check-ignore` 复核。

### 5.4 整改复盘 · 拆开调试状态和执行状态

`Trace`、`Sdb` 原来同时维护反汇编资源、调用栈、监视点和命令解析。修改表达式错误路径也需要穿过输出逻辑。把输入解析、表达式、监视点和追踪按各自的状态拆开后，没有增加第二套执行器。宿主仍由单个循环驱动。拒绝错误 profile 的证据来自模型导出的 rv32e 位和复位 PC，不能从文件名猜测配置。

`106.qsort` 的 train 试跑原来在 120,000,000 周期被截断。对照相同镜像在周期模式下的统计可见，100 MHz 时要 216,783,032 周期。放宽上限并保留超时失败后，host、100 MHz 和 1 GHz 都正常结束。三者的客户指令数略有差异，客户会读时间并格式化输出。计时模式比较须先验证镜像相同，不能要求所有计数逐位一致。

`fceux-am` 的最早障碍发生在构建期。隔离复制上游源文件，用自制 NROM 自环探针生成非空 ROM 表，仅在复制件去掉没有使用数学调用的头文件依赖。最终用 readelf 核对链接产物。此探针没有执行商业游戏，也没有验证交互、画面或音频，不能据此评价实时性能。

详见[逐文件改动与源码位置](../../reference-changes.md)及[同批次验收记录](../../reference-validation.md)。

## 6. 正式工程 vs 参考工程对照审计与全量验收账本

| 对比维度 | 正式工程 `ysyx-workbench` | 参考工程 `ysyx-workbench-ref` |
| --- | --- | --- |
| 当前进度 | D3 定稿（`5bbb463`），`npc/` 保持 E4 前骨架 | E5、E6、D8 宿主与外设全部完成并经干净目录终验 |
| `fceux-am` | 尚未接入 | 已用自制 NROM 探针验证 ELF 链接，画面和音频未验 |
| 隔离核验 | `## master...origin/master [ahead 2]` 零改动 | 所有运行仅在 `-Project ysyx-ref` 沙箱执行 |

旧版审计的历史产物 SHA256（来自 `final-audit-summary.json`，`runId: studylab-ysyx-ref-20261220T082441-c760705c`）：

- `d8_phase_a`：`TOTAL=13, PASS=8, EXPECTED_FAIL=5, FAIL=0`。
- `d8_mutations_v01_v12`：`TOTAL=21, PASS=1, EXPECTED_FAIL=20, FAIL=0`。
- `nemu_ref_so` SHA256：`32f426e9a8acf5a12cd355b7a8f66bd7ff5edb43224ad0c88eea4daea947dd4f`。
- `incremental_rebuild_ok=true`、`profile_isolation_ok=true`。
