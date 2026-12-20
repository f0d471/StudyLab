# D6/D8 `NpcCore` 单周期 RV32E 与综合验证研发纪实

**状态：参考工程初稿** | 2026-12-20 | [设计篇](design.md) | [综合与 PPA 子专题](modules/synthesis-and-ppa.md) | [D6 立项单](../../../Todo/D6-RTL仿真与综合.md) | [D8 立项单](../../../Todo/D8-RV32E处理器.md)

## 1. 立项元信息与双仓基线

| 项 | 值 |
| --- | --- |
| 关联阶段 | E5 RTL、D6（RTL 仿真与综合）、D8（RV32E 处理器、T16 综合与 T17 总审计） |
| 正式工程基线 | `ysyx-workbench` 保持 `master`（D3 定稿 `5bbb463`）零改动 |
| 参考工程提交 | `9356c3d`（E5）、`0d1ae0e`（D6）、`d1bd74c`（D8） |
| 工具版本 | Chisel `7.16.0`、`firtool 1.160.0`、Verilator `5.052`、Yosys `0.52`、Icarus Verilog `12.0`、`riscv64-unknown-elf-gcc 14.2.0`、iEDA（`iSTA`/`iPA`） |
| 关键产物 SHA256（`T17`） | `minirv_npc_core_sv`: `fae1b709923de312de10012e6ebf7fe4068e9a3728941292775e8a54660bf879`；`riscv32e_npc_core_sv`: `c9b7b588d27e053409d4bd87b733390b3be8bee869061c41634f7eda4f9e1fc9`；`edge_rv32e_bin`: `8cd496fe011da10ac7b0ef31755b8ea35be8ec2aa1fd443fcd37af226ded8d65` |

## 2. RTFSC 源码调研与分析

1. **`npc/chisel/src/main/scala/npc/Generate.scala` 与 `NpcCore.scala`**
   - 源码分析：E5 阶段 `NpcCore` 无条件导出 `dbgGpr[16]`；在 D6 需要量化“调试观测端口是否影响综合面积与关键路径”。
   - 结论：在 `CoreConfig` 新增 `exportDbgGpr: Boolean = true` 与 `Generate.scala` 的 `core-nodbg` 模式，支撑带/不带观测端口的同源对比综合。
2. **`riscv-arch-test` 目录布局核查**
   - 源码分析：上游 `riscv-test-suite` 并不将 RV32E 基础整数测试放在 `rv32e_m/I/`，而是单独位于 `rv32e_m/E/src/*.S`（共 37 个测试文件）。
   - 结论：修正 `nemu/tests/pa2/check-isa-suites.py` 中的 `target_exts = ("E",)`，否则 RV32E 官方测试套件将被全部跳过。
3. **PDK 与综合依赖定位**
   - 源码分析：离线环境 `/workspace` 剩余空间有限（约 3-4 GiB），完整安装大型 PDK 会耗尽卷空间。
   - 结论：在 `/workspace/cache/d6-deps/yosys-sta/`（Git 仓外）部署 `yosys-sta`、`iEDA`、`pdk/nangate45` 与精简稀疏的 `ICsprout55` `SC9T_BASIC_{HVT,SVT,LVT}` 库，满足全部综合、STA、PPA 与多阈值库审计需求。

## 3. 架构决策记录（ADR）

- **ADR-01：保持单周期顺序核与 `shareAdder=true` 默认值**
  - 背景约束：D8 目标是建立语义清晰、可验证、可综合的单周期 RV32E 基准核。
  - 备选方案：A) `direct` 独立加减比较器；B) `shared` 33 位共享加减比较器。
  - 最终决定：选 B。32 位 ALU 综合实测 `shared` 较 `direct` 减少 `119` 个单元、`75.012 um^2` 面积（`-5.9%`），且 10,040 向量等价性 0 失配。
- **ADR-02：硬件拒绝非自然对齐访存，保持 `unalign.c` 编译器降级事实透明**
  - 背景约束：规范要求默认拒绝非对齐访存并触发 `cause=4`。
  - 最终决定：不在 RTL 添加跨周期拆分状态机；如实记录 GCC 14 ILP32E 将 `cpu-tests/unalign.c` 降级为字节 `lbu`/`sb` 而通过，并另用汇编微程序 `neg_misalign_{lh,sh,lw,sw}.bin` 直接实证硬件 `cause=4` 拦截。
- **ADR-03：纯可综合顶层 `NpcCore` 与仿真顶层 `SimTop` 严格解耦**
  - 背景约束：综合工具不支持 DPI-C 与仿真专用 BlackBox。
  - 最终决定：`NpcCore` 内禁止任何 BlackBox/DPI，并由 `check-synth-boundary.sh`（`V12`）在 `minirv-npc` 与 `riscv32e-npc` 上强制核验精确 `512` DFF 与三类不可综合变异拦截。

## 4. 分阶段开发与验证时间线

| 阶段 | 仓库与提交 | 核心改动 | 实测结果 |
| --- | --- | --- | --- |
| E5 RTL | `ysyx-workbench-ref` `9356c3d` | `Config/Bundles/Alu/Decode/RegFile/NpcCore/SimTop/Generate.scala` | `check-e5.sh` `21/21`、`mutate-e5.sh` `9/9 OK` |
| D6 | `ysyx-workbench-ref` `0d1ae0e` | `exportDbgGpr` 开关与 `npc/synth/*` 全套脚本 | T1 事件队列、T2 `512` FF + 3 变异、T3 6 阶段 + `GLS_PASS`、T4 ALU 4/8/16/32b、T5-T6 `minirv-npc` `Fmax 580.684 MHz`、T7 PDK 审计全绿 |
| D8 T16 | `ysyx-workbench-ref` `d1bd74c` | `riscv32e-npc` 综合与 STA 扫描 | `5,849` cells、`8,691.550 um^2`、`500 MHz WNS=+0.131 ns`、`Fmax=535.031 MHz`、`2.8650 mW` |
| D8 Phase B | `ysyx-workbench-ref` `d1bd74c` | `edge_rv32e.S`、`soft_muldiv.c`、`check-d8.sh`、`audit-rv32e-elf.py`、`coverage-rv32e.py` | `TOTAL=67, PASS=51, EXPECTED_FAIL=16, FAIL=0`；`rv32e_m/E` `37/37 PASS`；`rv32ui` `38/38 PASS` |
| D8 T17 | `ysyx-workbench-ref` `d1bd74c` | `final-audit-d8.sh`（干净目录 `/tmp/npc-final-audit-build`） | `D8_T17_FINAL_AUDIT PASS`（`runId: studylab-ysyx-ref-20261220T082441-c760705c`） |

## 5. 完整缺陷与排障尸检档案（Bug Postmortems）

### 5.1 D8 `check-d8.sh` 中 `sed` 未转义 `&` 导致构建参数损坏

- **现象与最小复现**：在检查 D4 ABI ILP32E 4 字节栈对齐时，`sed 's/& 0xfu/& 0x3u/g'` 把原匹配串 `& 0xfu` 反向引用展开成了 `& 0xfu 0x3u`。
- **修复方案**：改为转义替换 `sed 's/& 0xfu/\& 0x3u/g'`。
- **防呆规律**：`sed` 替换串中包含字面量 `&` 时必须转义为 `\&`，或改用 Python 显式字符串替换。

### 5.2 `riscv-arch-test` `rv32e_m/E` 死区 `.align` 填充字误触发 ELF 审计拒收

- **现象与最小复现**：修复 `target_exts = ("E",)` 后，`audit-rv32e-elf.py` 对 `rv32e_m/E` 二进制报错：在 `main` 的 `ret`（`0x80000018`）与 `rvtest_entry_point`（`0x80000020`）之间出现 `0x0000` 编码。
- **底层病理根因**：汇编 `.align` 指令在函数末尾到入口标签之间插入了一段永不执行的 `.insn 2, 0x0000` 零填充半字。
- **修复方案**：在 `audit-rv32e-elf.py` 引入受控选项 `--allow-dead-unimp`，仅将位于死区的 `0x0000` 标注为 `dead_pad` 放行，仍严格拦截所有可到达路径上的 M/CSR/FENCE.I/非法编码。
- **防呆规律**：静态编码审计器应精确区分“可达指令违例”与“链接对齐死区零填充”，且必须用独立测试验证可达非法指令依然会被拦截。

### 5.3 GCC 14 ILP32E 自动将 `unalign.c` 拆分为字节访问

- **现象与最小复现**：`cpu-tests/tests/unalign.c` 在 `riscv32e-npc` 上未触发预期的 `FAULT cause=4`，而是返回 `HIT GOOD TRAP`（`retired=168`）。
- **排查过程**：反汇编目标 ELF 确认 GCC 14 在 `-march=rv32e_zicsr -mabi=ilp32e` 下将 `*((volatile unsigned *)(buf + 3))` 编译为四条 byte 级 `lbu`/`sb`。
- **修复方案**：在 `check-d8.sh` 如实记录 `unalign` 为 `PASS`（编译器降级），硬件非对齐拦截由纯汇编 `neg_misalign_{lh,sh,lw,sw}.bin` 覆盖并验证 `FAULT cause=4`。
- **防呆规律**：高级语言测试结果依赖编译器lowering，硬件异常测试必须保留纯汇编负向微程序。

### 5.4 D6 `run-alu-study.sh` 的 ABC `delay_ps` 正则未命中

- **现象与最小复现**：`t4-alu/alu_summary.csv` 中所有行 `cells`、`area_um2`、`equiv_vectors`、`mismatches` 均正确采集，但 `delay_ps` 列为 `0`。
- **底层病理根因**：`yosys -q` 配合 `abc -D 2000` 的静默日志未按脚本正则输出 `Delay = ... ps`。
- **处理与防呆**：工程文档中仅如实报告实测的单元数、面积与 0 失配等价向量，不编造 `delay_ps`；后续可移除 `-q` 或改由 `iSTA` 对独立 `NpcAlu` 采集组合路径延迟。

### 5.4 整改复盘 · 抓到故障后为何整个矩阵仍红

第一次全跑得到 20 OK、1 BAD。V03a 给 ADDI 的第二操作数加一。原断言要求在 `0x80000004` 失败，真实指令序列却是 `80010437`、`deadc2b7`、`eef28293`。前两条均为 LUI。第三条把 `0xdeadc000` 加上 -0x111，参考值应为 `0xdeadbeef`。变异得到 `0xdeadbef0`，首错位于 `0x80000008` 且目的为 x5。因而更新测试为同时核对位置、机器字、寄存器和两端值，保留原失败日志与第二次整套执行。

V06b 的负例把非对齐读错误地写入寄存器。干净模型保持 t1=0x55，错误模型在主循环触发终止事件改变状态的检查。此时主机拒绝继续，不能要求它再走正常故障输出。两类问题分别对应错误位置断言和停止优先级，均不能仅凭非零退出算作检出。

详见[逐文件改动与源码位置](../../reference-changes.md)及[同批次验收记录](../../reference-validation.md)。

## 6. 正式工程 vs 参考工程对照审计与全量验收账本

| 对比维度 | 正式工程 `ysyx-workbench` | 参考工程 `ysyx-workbench-ref` |
| --- | --- | --- |
| 当前进度 | D3 定稿（`5bbb463`） | D3 至 D8 全链路收官，通过干净目录终验 `T17` |
| RTL / 综合 | 尚未进入 NPC 实现 | `minirv-npc` 与 `riscv32e-npc` 均完成综合、边界检查与 STA/PPA 扫描 |
| 已知未完成 / 跳过 | 后续按路线推进 | `fceux-am`（已验证链接，交互未验）、`rv32ui` 中 `fence_i` 与 `ma_data`（`SKIP`）、PA2.5 完整 NEMU IOE / E7 总线与 SoC / E8 后端 / D9+ 留待后续阶段 |

旧版审计记录（`final-audit-summary.json`，`runId: studylab-ysyx-ref-20261220T082441-c760705c`）：

- `d8_phase_a`: `PASS=8, EXPECTED_FAIL=5, TOTAL=13, FAIL=0`
- `d8_phase_b`: `PASS=51, EXPECTED_FAIL=16, TOTAL=67, FAIL=0`
- `d8_mutations_v01_v12`: `PASS=1, EXPECTED_FAIL=20, TOTAL=21, FAIL=0`
- `d8_isa_suites`: `PASS=75, SKIP=2126, TOTAL=2201, FAIL=0`
- `incremental_rebuild_ok=true`, `profile_isolation_ok=true`
