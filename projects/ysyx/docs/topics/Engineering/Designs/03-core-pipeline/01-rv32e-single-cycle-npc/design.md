# 参数化单周期 RV32E / minirv 处理器核（NpcCore）微架构设计

| 属性 | 内容 |
| --- | --- |
| 状态 | **参考工程初稿**，2026-12-20，`ysyx-workbench-ref` 提交 `9356c3d`（E5），`0d1ae0e`（D6），`d1bd74c`（D8 RV32E / T16 / T17） |
| 所属子系统域 | `03-core-pipeline`（处理器核微架构） |
| 工具与配置 | Chisel `7.16.0` + `firtool 1.160.0`；`e5-minirv` / `minirv-npc` / `riscv32e-npc`；纯可综合顶层（512 DFFs） |
| 关联立项单 | [D6-RTL仿真与综合.md](../../../Todo/D6-RTL仿真与综合.md)、[D8-RV32E处理器.md](../../../Todo/D8-RV32E处理器.md)、[NPC-微架构与接口规范.md](../../../Todo/NPC-微架构与接口规范.md) |
| 子模块与姊妹篇 | [综合、门级仿真与 PPA 子专题](modules/synthesis-and-ppa.md)，[devlog.md](devlog.md) |

---

## 1. 问题背景与需求边界

### 1.1 从 `minirv` 到完整 RV32E 单周期核的架构演进需求

E5 构建的 `minirv` 最小指令集核仅支持 8 条计算/访存/跳转指令与平台 `ebreak`。虽然它足以跑通 AM 与复杂基准（如 `202.llama2`），但缺少 `sub`、比较、位逻辑、移位、条件分支、`jal`、`auipc` 以及字节/半字有符号访存，编译器必须将大量常规运算展开成数十条替代指令，导致 `coremark`、`202.llama2` 等程序指令数膨胀 `10x` 至 `22x`。

本专题以单一参数化 Chisel 源码同时服务 `e5-minirv`、`minirv-npc` 与 `riscv32e-npc` 三档配置，并确保 `NpcCore` 与仿真外设完全物理隔离，可直接送入 Yosys 逻辑综合、`iverilog` 门级仿真以及 iEDA 静态时序/功耗分析（详见 [modules/synthesis-and-ppa.md](modules/synthesis-and-ppa.md)）。

### 1.2 交付能力清单与裁剪边界

| 维度 | 本专题交付内容（Goals） | 刻意裁剪与延期边界（Non-Goals & Deferred） |
| --- | --- | --- |
| 配置与 ISA | `CoreConfig` 三档统一生成；`minirv` 9 条、`rv32e` 40 条（37 条常规指令 + `fence` + `ecall` 显式拦截 + `ebreak`）；ILP32E 16 寄存器与软件乘除 | 无硬件乘除（M 扩展）、无压缩指令（C 扩展）、无 CSR/特权态/中断、无流水线与分支预测 |
| 纯可综合边界 | `NpcCore` 零 DPI-C、零 BlackBox、512 个 DFF（32 位 PC + 15x32 位寄存器堆）；`exportDbgGpr` 可选剥离 | 无内部 Cache 或多周期等待握手；外部 IMem/DMem 组合返回 |
| 精确故障模型 | 6 级 `PriorityMux` 故障仲裁（`cause=1..6`），`preMemFault` 屏蔽下游访存，`isValid` 门控 PC 与 GPR 写使能 | 不支持跨字节硬件非对齐访存；硬件拒绝非自然对齐 `LH/SH/LW/SW` 与非 4 字节对齐取指 |
| 观测契约 | 单向 `Commit v1` 接口（无效字段严格清零），禁止任何观测信号反向反馈入核心 | 不在核心内嵌仿真打印或覆盖统计逻辑 |

---

## 2. 系统全局架构与运行全链路

### 2.1 `NpcCore` 单周期数据通路与故障门控

![NpcCore 参数化单周期 RV32E / minirv 微架构数据通路与故障优先级图](fig/01-npccore-rv32e-datapath.svg)

`NpcCore`（`npc/chisel/src/main/scala/npc/NpcCore.scala:9-204`）由 7 个组合/时序功能区构成：

1. **IFU**：持有唯一架构程序计数器 `pc = RegInit(cfg.resetPc.U(32.W))`，计算 `snpc = pc + 4.U`，检测 `pc(1, 0) =/= 0.U` 并驱动 `imem.valid := !isReset && !pcMisalign`。
2. **IDU**：单一声明式指令表 `DecodeTable.entriesFor(cfg.isa)` 生成全部控制信号与统一 `I/S/B/U/J` 立即数；在生成期执行两两互斥静态检查 `checkNoOverlap()`，在仿真期断言 `PopCount(hits) <= 1.U`。
3. **RegFile**：16x32 位同步复位寄存器堆，两组合读口与一上升沿写口，`x0` 恒零且写使能被抑制。
4. **EXU + `NpcAlu`**：参数化 ALU（默认 `shareAdder=true`），复用单一 33 位加减法器完成 `ADD`、`SUB`、`SLT` 与 `SLTU`。
5. **Branch & NextPC**：6 种分支比较器、`JALR` 低位清零 `(rs1Val + imm) & ~1.U` 与 `pc + imm` 目标选择，仅在 `takeTarget` 为真时检查目标 4 字节对齐。
6. **LSU**：计算有效字节地址 `ea`、字对齐地址 `ea & ~3.U`、字节选通 `baseMask << ea(1, 0)`、写数据左移及读数据右移符号/零扩展。即使 `rd == x0` 的 Load 仍发出 `dmem.valid` 并响应总线故障。
7. **WBU 与 `Commit v1`**：在 `aluOut`、`loadData`、`snpc` 中选择写回值，统一由 `isValid = !isReset && !isTrap && !isFault` 门控 `pc` 与 `rf.wen`。

### 2.2 单拍核心信号流与调用层次

```text
SimTop [SimTop.scala]
 ├── core = Module(new NpcCore(cfg)) [NpcCore.scala]
 │    ├── idu = Module(new Idu(cfg.isa)) [Decode.scala]   (minirv: 9 条 / rv32e: 40 条)
 │    ├── rf  = Module(new RegFile) [RegFile.scala]       (16x32, x0 硬连线 0)
 │    └── alu = Module(new NpcAlu(32, cfg.shareAdder)) [Alu.scala]
 └── bridge = Module(new SimMemBridge) [SimMemBridge.sv]  (仅仿真包裹，综合顶层为 NpcCore)
```

### 2.3 NEMU 软件参考模型与 `NpcCore` 硬件微架构对偶表

| 机制 | NEMU（`nemu/src/isa/riscv32/inst.c`） | `NpcCore`（`npc/chisel/src/main/scala/npc/`） |
| --- | --- | --- |
| 译码单真源 | `INSTPAT` 模式宏链 | `DecodeTable` + 编译期 `checkNoOverlap()` |
| RV32E 寄存器限制 | 32 GPR（RV32IM） | 16 GPR，仅在实际使用 `rs1/rs2/rd` 时检查 `bit4` |
| 有符号比较 / 右移 | `signed_lt32` / `sra32` C 辅助 | `NpcAlu` 共享 33b 减法器 `slt` / `(a.asSInt >> shamt).asUInt` |
| 乘除法 | 硬件 M 扩展语义（8 条） | 无硬件乘除，RV32E 由 `libgcc` 6 个软函数实现 |
| `FENCE` | 顺序空操作（D8 补齐） | 声明式条目顺序空操作退休 |
| `ECALL` | 当前未实现落入 `inv` | 显式置 `isEcall=true` 触发 `FAULT cause=2` |
| 访存对齐 | 宿主小端透传 | 硬件严格检查 `ea[0]`/`ea[1:0]`，违规报 `FAULT cause=4` |

---

## 3. 核心子模块原理解析

### 3.1 `Decode.scala` 编译期互斥证明与 RV32E 高寄存器精准拦截

- **静态无交叠检查**：`checkNoOverlap()`（`Decode.scala:93-104`）遍历指令表中全部 `(i, j)` 对，计算 `commonMask = a.mask & b.mask` 与 `diffBits = (a.value ^ b.value) & commonMask`，要求 `diffBits != 0`。若两模式存在任何可同时命中的 32 位编码，Chisel 生成阶段直接抛出异常中止，避免优先级遮蔽隐蔽缺陷。
- **RV32E `bit4` 精准检查**：`NpcCore.scala:39` 仅在实际消耗该寄存器字段时检查最高位：
  ```scala
  val regIllegal = (dec.usesRs1 && rs1Raw(4)) || (dec.usesRs2 && rs2Raw(4)) || (dec.writesRd && rdRaw(4))
  ```
  数值实例：`addi t1, t1, -1346`（机器码 `0xabe30313`）的 `imm[4]` 即 `inst[24]` 为 `1`，但 `dec.usesRs2 = false`，不会被误判为非法寄存器 `x27`；而编码为 `addi x16, x0, 1` 的指令因 `dec.writesRd = true && rdRaw(4) == 1` 被精准拦截为 `cause=2`（`V02a`/`V02b` 双向验证）。

### 3.2 `NpcAlu` 33 位共享加减比较器

当 `shareAdder = true`（`Alu.scala:20-30`）时，核心仅例化一个 33 位加法器：
- `isSub = op === SUB || op === SLT || op === SLTU`
- `sumExt = (a +& Mux(isSub, ~b, b)) + isSub.asUInt`
- **有符号小于（`SLT`）**：若 `a[31] != b[31]`，直接取 `a[31]`（负数恒小于非负数，规避减法溢出）；否则取差值符号位 `sum[31]`。
- **无符号小于（`SLTU`）**：在补码减法 `a + ~b + 1` 中，借位发生等价于进位输出 `sumExt[32] == 0`，因此 `sltu = !carry`。

### 3.3 6 级精确故障仲裁优先级

`NpcCore.scala:114-168` 采用严格链式屏蔽与 `PriorityMux`：
1. `cause=1` `ifetchFault`：地址为 `pc`，`inst` 归零；
2. `cause=2` `illegalFault`（非法编码、RV32E 高寄存器或 `ecall`）：地址为 `pc`；
3. `cause=3` `targetMisalign`（仅在 `takeTarget` 为真时检 `nextPcRaw[1:0]`）：地址为 `nextPcRaw`；
4. `cause=4` `dataMisalignFault`（`LH/LHU/SH` 检 `ea[0]`，`LW/SW` 检 `ea[1:0]`）：地址为 `ea`；
5. `cause=5` `loadBusFault`（越界或非法 MMIO 读，含 `rd=x0`）：地址为 `ea`；
6. `cause=6` `storeBusFault`（越界或忙状态/只读 MMIO 写）：地址为 `ea`。

当 `preMemFault`（`isReset || cause 1..4`）或 `isTrap` 成立时，`dmem.valid` 被强制拉低；任何故障或 trap 均使 `isValid = false`，冻结 `pc` 并禁止 `rf.wen`（`V06b` 验证 `POST_FAULT_T1=0x00000055` 完好保留，而变异版被篡改为 `0x00000000`）。

### 3.4 LSU 字节选通与小端移位推演

假设基址字 `0x807f2211` 位于字地址 `A`：
- `LB A+3`：`lane=3`，右移 `24` 位得 `0x80`，符号扩展至 `0xffffff80`；
- `SB A+1`（源 `0x123456ab`）：`baseMask=0001` 左移 `1` 得 `mask=0010`，`wdata=0x0000ab00`，写后字变为 `0x807fab11`；
- `SH A+2`（源 `0x123456ab`）：`baseMask=0011` 左移 `2` 得 `mask=1100`，`wdata=0x56ab0000`，写后字变为 `0x56ab2211`。

---

## 4. 数据结构与接口契约总表

| 类型 / 模块 | 文件与位置 | 端口 / 参数定义 | 不变量 |
| --- | --- | --- | --- |
| `CoreConfig` | `npc/chisel/src/main/scala/npc/Config.scala:7-16` | `profileName, resetPc, isa, shareAdder=true, exportDbgGpr=true` | `resetPc` 位于 32 位范围且 4 字节对齐 |
| `ImemPort` | `Bundles.scala:5-10` | `out: valid(1), addr(32); in: inst(32), fault(1)` | 复位或 `pcMisalign` 时 `valid=0` |
| `DmemPort` | `Bundles.scala:12-20` | `out: valid(1), write(1), addr(32), mask(4), wdata(32); in: rdata(32), fault(1)` | `addr` 为 4 字节对齐字地址；`preMemFault` 时 `valid=0` |
| `CommitV1` | `Bundles.scala:22-42` | `valid/trap/fault`、`pc/inst/nextPc`、`rd*`、`mem*`、`trapCode`、`faultCause/Addr` | `valid+trap+fault <= 1`；无效控制位对应数据为 `0` |
| `FaultCause` | `Bundles.scala:44-52` | `none=0, ifetch=1, illegal=2, targetMisalign=3, dataMisalign=4, loadFault=5, storeFault=6` | 严格按 `1..6` 优先级仲裁 |

---

## 5. 仓库全量代码改动总账与逐文件深度解析

### 5.1 锚定提交增删总账

- **Commit `9356c3d`（E5 RTL）**：`Config.scala`、`Bundles.scala`、`Alu.scala`、`Decode.scala`、`RegFile.scala`、`NpcCore.scala`、`SimTop.scala`、`Generate.scala`。
- **Commit `0d1ae0e`（D6）**：12 文件，净增 `+869 / -5`（新增 `exportDbgGpr` 生成选项、`npc/synth/*` 全套综合/STA/ALU/GLS/PDK 脚本）。
- **Commit `d1bd74c`（D8）**：14 文件，净增 `+2080 / -5`（新增 `edge_rv32e.S`、`soft_muldiv.c`、`check-d8.sh`、`audit-rv32e-elf.py`、`coverage-rv32e.py`、`mutate-npc.sh`、`final-audit-d8.sh`，并更新 `check-isa-suites.py` 支持 `rv32e_m/E` 与 `riscv32e-npc.mk`）。

### 5.2 核心 RTL 与 D8 工具文件解析

1. **`npc/chisel/src/main/scala/npc/NpcCore.scala`（204 行）**：纯可综合单周期核，内建 4 条硬件/仿真断言（复位无提交无访存、三态互斥、非 valid 禁写 RegFile、`rdWrite` 时 `rdAddr != 0`）。
2. **`npc/chisel/src/main/scala/npc/Decode.scala`（177 行）**：`minirvEntries`（9 条）+ `rv32eExtraEntries`（31 条，含 `fence` 与 `ecall`），共 40 条，含 `checkNoOverlap()` 与统一 `immI/S/B/U/J` 位重排。
3. **`npc/chisel/src/main/scala/npc/Alu.scala`（57 行）**：同时支持 `shareAdder=true` 与 `shareAdder=false` 参数化位宽（4/8/16/32 位），服务 D6 面积等价性对比。
4. **`npc/chisel/src/main/scala/npc/RegFile.scala`（32 行）**：16x32 位寄存器堆，`x0` 恒零断言保护。
5. **`npc/tests/edge_rv32e.S`（312 行）与 `npc/tests/soft_muldiv.c`（44 行）**：覆盖全部 37 条 RV32E 常规操作、`fence`、`ebreak`、6 种分支双向（208 条指令）、15 个故障微程序、未采纳非对齐目标及 6 个 `libgcc` 软乘除助手（`__divsi3`/`__modsi3`/`__muldi3`/`__mulsi3`/`__udivsi3`/`__umodsi3`）。
6. **`npc/tools/audit-rv32e-elf.py`（115 行）与 `coverage-rv32e.py`（134 行）**：检查 `EF_RISCV_RVE=0x8`、零 M/CSR/FENCE.I 编码；`--allow-dead-unimp` 精确放行 `riscv-arch-test` 对齐产生的死区 `.insn 2, 0x0000` 填充字（`dead_pad`）。
7. **`nemu/tests/pa2/check-isa-suites.py`**：将 RV32E 基础整数套件路径修正为 `rv32e_m/E`（37 条测试全数解锁）。

---

## 6. 实战使用与调试指南

```bash
# 生成并 lint 三档配置 RTL
make -C /workspace/ysyx-workbench-ref/npc npc-lint PROFILE=riscv32e-npc

# 运行 D8 Phase B 全量 67 项验证 (B0/T9-T15)
bash /workspace/ysyx-workbench-ref/npc/tests/check-d8.sh

# 运行 D6/D8 综合与 Nangate45 STA/PPA 扫描
bash /workspace/ysyx-workbench-ref/npc/synth/check-synth-boundary.sh riscv32e-npc
bash /workspace/ysyx-workbench-ref/npc/synth/run-synth.sh riscv32e-npc
```

常见误区说明：

1. 在 `rv32e_zicsr / ilp32e` 下，GCC 14 会把 `cpu-tests/tests/unalign.c` 的未对齐字访问拆成 4 条字节级 `lbu`/`sb`，因此 `unalign` 正常通过并不代表硬件支持非对齐 `lw/sw`；硬件非对齐拦截由独立汇编用例 `neg_misalign_{lh,sh,lw,sw}.bin` 直接验证。
2. 不可将 `SimTop.sv` 送入 Yosys 综合流程，综合顶层始终为纯 RTL 的 `NpcCore.sv`。

---

## 7. 工业界原型对标与架构取舍

| 子模块 | 工业界原型 | 本项目保留的核心机制 | 工程裁剪 |
| --- | --- | --- | --- |
| `DecodeTable` | Rocket-Chip `DecodeLogic` / XiangShan 译码表 | 声明式单真源 + 生成期模式无交叠证明 | 线性 `PopCount` 断言而非 Espresso 布尔最小化 |
| `NpcAlu` | 经典 32 位共享加减比较 ALU | `ADD/SUB/SLT/SLTU` 复用单一 33 位加法器 | 无先行进位手工原语，依赖 Yosys ABC 工艺映射 |
| `NpcCore` | 经典教科书单周期 RV32E 核心 | 严格故障优先级与零副作用写门控 | 单周期顺序执行，不切分流水级，留待后续多周期/流水线专题 |

---

## 8. 验证体系、量化基线与演进账本（Changelog）

### 8.1 D8 功能、外部套件与基准指令缩减量化基线

| 测试维度 | 实测结果 |
| --- | --- |
| `check-d8.sh`（Phase B） | `TOTAL=67, PASS=51, EXPECTED_FAIL=16, FAIL=0, SKIP=0` |
| `edge_rv32e` 与故障微测试 | 37/37 常规指令 + `fence` + `ebreak` + 6/6 分支双向（208 条）；15/15 负向故障微程序（`cause=2..6`）；`pos_untaken_misalign` PASS |
| `soft_muldiv` | 0 条 M 扩展指令，验证 6 个 `libgcc` 软乘除助手 + `ftrace` + NEMU `.so` 锁步 |
| D4 ABI 回归 | `O0`: `ftrace_calls=64, rets=64, mismatches=0`；`O2`: `calls=55, rets=55, mismatches=2`（真尾调用优化） |
| `klib-tests` | `1,111,240` 比对指令、`151,986` Store RAM 校验 PASS |
| `cpu-tests`（36/36） | `35 PASS` + `1 EXPECTED_FAIL`（`wrong`）+ `0 FAIL` |
| 外部 ISA 套件 | `riscv-arch-test/rv32e_m/E`: `37/37 PASS`；`riscv-tests/isa/rv32ui`: `38/38 PASS, 2 SKIP`（`fence_i`, `ma_data`）；总计 `PASS=75, SKIP=2126, FAIL=0` |

`minirv-npc` vs `riscv32e-npc` 基准指令数对比（全部 `HIT GOOD TRAP`）：

| 基准负载 | `minirv-npc` 退休指令 / 宿主耗时 | `riscv32e-npc` 退休指令 / 宿主耗时 | 指令缩减倍数 |
| --- | --- | --- | --- |
| `dhrystone` | `4,963,287` / `1.685 s` | `497,168` / `0.209 s` | `9.98x` |
| `coremark` | `35,976,177` / `12.223 s` | `1,602,370` / `0.639 s` | `22.45x` |
| `microbench` (`test`) | `8,125,588` / `2.809 s` | `530,545` / `0.216 s` | `15.32x` |
| `archbench` `202.llama2` (`test`) | `60,784,618` / `20.096 s` | `2,846,226` / `1.123 s` | `21.36x` |
| `archbench` `test` 综合 | `6/6 PASS`（补齐垫片后） | `6/6 PASS`（`geomean=626.68`） | - |
| `archbench` `train` 综合 | - | `3/3 PASS`（`000.hello` `19,948` / `102.queen` `6,357,680` / `106.qsort` `9,818,334`，`geomean=92.95`） | - |

### 8.2 Nangate45 综合 PPA 摘要（详见 [modules/synthesis-and-ppa.md](modules/synthesis-and-ppa.md)）

| 配置（`dbgGpr` 启用） | 单元数 | 面积（`um^2`） | 500 MHz WNS（`ns`） | 估算 `Fmax`（`MHz`） | 500 MHz 总功耗（`mW`） |
| --- | --- | --- | --- | --- | --- |
| `minirv-npc` | `3,745` | `6,124.118` | `+0.278` | `580.684` | `1.9510` |
| `riscv32e-npc` | `5,849` | `8,691.550` | `+0.131` | `535.031` | `2.8650` |

### 8.3 演进账本（Changelog）

| 日期 | 提交 | 变更内容 |
| --- | --- | --- |
| 2026-12-20 | `9356c3d` | 完成参数化 `NpcCore`/`Decode`/`Alu`/`RegFile` 与 E5 验收 |
| 2026-12-20 | `0d1ae0e` | 完成 D6 事件队列、512 FF 综合边界、GLS、ALU 共享研究与 `minirv-npc` STA/PPA |
| 2026-12-20 | `d1bd74c` | 完成 D8 `riscv32e-npc` 全套 67 项验证、`rv32e_m/E` 37/37、`V01-V12` 21/21、T16 综合与 `T17` 干净目录总审计 |
| 2026-12-20 | `7e5b3ab` | 盲审加固：`check-d8.sh` 补齐 `microbench` RV32E 静态 ELF 审计（`7,312` 条指令、`eflags=0x8` 通过），`final-audit-d8.sh` 补 `input.sha256` 校验 |
