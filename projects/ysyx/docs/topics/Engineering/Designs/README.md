# Designs：核心技术设计与研发专题库

D3–D8 参考工程 · [空目录复跑、负例和验收结果](reference-validation.md) · [阶段变更与代码行号](reference-changes.md) · [RV32E 实测译码表](03-core-pipeline/01-rv32e-single-cycle-npc/modules/decode-hits.md)


本目录按芯片与系统工程的子系统分域，收录本项目的核心技术点文档。这套结构同时作为通用研发工程文档母版，不绑定特定课程阶段代号。

每个独立的高技术含量机制设立一个专题目录，采用**「双文件分离（`design.md` + `devlog.md`）」**体例，兼顾外部技术读者的专业可读性与内部研发全过程的完整留痕。

## 1. 目录组织与拆篇原则

```text
Designs/
├── 01-sim-infra/             模拟器、调试器、Trace 与 DiffTest 协同基建
├── 02-isa-and-runtime/       指令集状态机、AM 裸机运行时、klib、加载器与系统软件
├── 03-core-pipeline/         处理器核微架构（数据通路、流水线、冒险转发、分支预测、异常、算术单元）
├── 04-bus-and-soc/           片上总线协议、仲裁器、存储控制器与 SoC 外设集成
└── 05-memory-hierarchy/      存储层次、性能建模探索、Cache 微架构、突发传输与形式验证
```

拆篇与更新规则：

1. **目录层级澄清（子系统域 vs 专题）**：`01-sim-infra/` 等 5 个一级目录是**子系统域（Domain）**，不是单篇文档；每个域下可按 `01-`、`02-`、`03-` 同级扩展多个独立专题。例如 `01-sim-infra/` 下未来可陆续扩展：
   - `01-nemu-sdb-and-watchpoint/`（PA1：NEMU 简易调试器、表达式求值与监视点）
   - `02-trace-and-difftest/`（D7 / PA2.4：四维 Trace、Spike 差分与双构建 REF 动态库）
   - `03-npc-sim-harness-and-devices/`（E5/E6/D8：NPC Verilator C++17 仿真驱动、MMIO 外设与双 REF 锁步）
2. **按核心技术含量拆篇与大专题二次拆分**：具有独立理论模型、复杂状态机/算法或关键微架构权衡的技术点单独建专题目录（命名 `NN-<英文短名>/`）；简单胶水层合并入所属基础设施篇。借鉴 `XiangShan-Design-Doc` 多层拆法，若单个专题内部包含多个复杂子模块、写进单篇会过长或被迫缩水，可在专题目录下增设 `modules/<sub-module>.md`，由主 `design.md` 承担系统总览、全局数据通路与接口契约串联。
3. **老专题微小增量原地补记**：后续阶段若对已定稿模块做增量扩展或局部修改（如 PA2 在 `sdb.c` 中新增命令、微调地址掩码），不另建碎篇，直接在原专题 `design.md` 正文同步最新设计并补充「演进账本（Changelog）」条目，同时在对应 `devlog.md` 追加带日期、关联提交（Commit）与实测证据的变更记录。
4. **一次性过渡练习不入库**：如双控开关、流水灯、8 位玩具 `sCPU/sEMU` 等不进入主干架构演进的练习，不在此建档。

## 2. 专题内部结构

每个专题目录固定包含姊妹篇及可选配图目录：

```text
NN-<topic-slug>/
├── design.md     面向外部技术读者：把技术点原理、工业对标、软硬对偶架构与本工程实现彻底讲透
├── devlog.md     面向工程溯源复盘：完整记录立项边界、调研探针、方案权衡、实施推进、排障与验收
└── fig/          本专题配图：复杂架构 SVG、WaveDrom 时序源码(.json)与导出矢量图(.svg)
```

### 2.1 `design.md`（系统原理与代码全量说明书）

对标 `XiangShan-Design-Doc`（数据结构与微架构细节）、OpenTitan `Design Spec`（功能清单、使用指南与验证矩阵）、BOOM / `rustc-dev-guide`（源码全链路导读）与 Google Design Doc（边界与权衡）。阐述原理时从底层物理事实与具体数值实例出发，先讲清机制本身再附带专业术语，避免空洞摘要与术语堆砌：

1. **一、问题背景与需求边界**：用具体痛点与反例说明缺失该机制时的工程问题，明确交付能力清单（Features）与非目标裁剪边界（Non-Goals）。
2. **二、系统全局架构与运行全链路**：提供白底语义化 SVG 全局架构图、从入口函数到最底层钩子的完整调用树（标明本专题改动落在整棵树的哪些节点），以及跨层研发时的「软件参考模型（NEMU）↔ 硬件微架构（NPC）」对偶关系表。
3. **三、核心子模块原理解析**：按子模块拆解状态机、算法不变量、数据结构的物理内存表示与编译期解耦机制，关键机制配具体数值或地址推演实例。
4. **四、数据结构与接口契约总表**：逐字段列出核心结构体、关键全局静态状态与模块间公共函数签名（类型、物理含义、取值范围与不变量）。
5. **五、仓库全量代码改动总账与逐文件深度解析**：先列出锚定正式 Commit 的全量修改文件清单与增删行数总账；再**逐个文件无遗漏展开**：改前原貌（Before）-> 改后函数/符号清单（精确行号与核心逻辑代码段）-> 逐段逻辑与含义（How & Why）-> 反事实检验（删掉或改错会引发什么具体故障）。
6. **六、实战使用与调试指南**：命令/接口速查表、常见误区提醒、可直接复现的端到端实操流程、配置开关与自动化测试命令。
7. **七、工业界原型对标与架构取舍**：将各子模块逐一对标真实工业/开源原型（如 GDB/`ptrace`、Clang/GCC、Linux Slab/Kconfig、QEMU、Csmith/OSS-Fuzz、香山/BOOM 等），讲清工业原型机制及本项目保留的本质与裁剪。
8. **八、验证体系、量化基线与演进账本（Changelog）**：正向回归、随机差分、负向自检、编译警告与代码规模实测指标，以及面向后续增量改动的演进账本表。

### 2.2 `devlog.md`（开发监控与研发复盘纪实）

按工程过程监控与 ADR（Architecture Decision Records）标准组织，完整记录开发调研、仓库变更决策与排障验证过程：

1. **一、立项元信息与双仓基线**：关联 `Todo/` 阶段条目、正式工程与参考工程基线/目标 Commit、交付目标与刻意简化范围。
2. **二、RTFSC 源码调研与分析**：按执行链路逐个解剖动工前看到的原始骨架文件（精确到路径与行号），按「源码分析 + 结论」记录隐含机制、边界约束与对实现路径的直接约束。
3. **三、架构决策记录（ADR 风格）**：将关键技术选型逐条独立编号为 `ADR-01, ADR-02, ...`，固定记录：背景约束 -> 备选方案 -> 最终决定与被否决方案的具体死因 -> 影响与后续可改进点。
4. **四、分阶段开发与验证时间线**：按时间顺序逐轮记录仓库改动与验证闭环证据——包含所属阶段、对应仓库与改动者、改了哪些文件、执行了哪类检查或沙盒测试命令、实测输出与沙盒 `runId`，直到最终 Git 提交。
5. **五、完整缺陷与排障尸检档案（Bug Postmortems）**：按「现象与最小复现 -> 排查弯路与误判 -> 底层病理根因 -> 修复方案 -> 防呆规律」归档实战踩坑、验证脚本缺陷及深层机制暗坑；暂时无法解决的硬伤转入 [../Bugs/](../Bugs/) 并留链。
6. **六、正式工程 vs 参考工程对照审计 & 全量验收账本**：如实对比双仓实现差异（写清各自优劣与后续可选重构点），汇总全量验证 `runId` 证据与思考题/必答题核定结论。

## 3. 图表、代码与验证准则

- **配图分级**：复杂数据通路与模块框图采用 **SVG 矢量图**（白底、语义配色有图例、提交前渲染核对无重叠裁切）；总线握手与流水周期时序采用 **WaveDrom**（`fig/<名>.json` 留存可编辑源码，同时导出同名 `fig/<名>.svg` 嵌入 Markdown）；状态转移与流程拓扑采用 **Mermaid 或 SVG**；仅极简局部结构使用代码块 **ASCII 图**。
- **验证归位**：自动化测试、随机生成器与负向注错直接作为工程仓自身的测试资产维护，文档引用真实运行结果，不为工程文档文本另写字句校验脚本。

## 4. 双工程两阶段演进约定（YSYX 适用）

YSYX 采用参考工程（`ysyx-ref`）与正式工程（`ysyx-workbench`）双轨并行。核心技术专题按两阶段演进：

1. **阶段一：参考工程初稿**（标 `状态：参考工程初稿`）
   参考工程 `ysyx-ref` 独立完成核心模块并验证全绿后，先以 `ysyx-ref` 实现为蓝本撰写 `design.md` + `devlog.md`（沉淀规范调研、工业界对标、架构配图、参考实现解析与探路排障）。在正式工程完成同一模块之前，正式开发线不读取 `Designs/` 初稿中的参考代码实现。
2. **阶段二：正式工程定稿**（标 `状态：正式工程定稿`）
   正式工程 `ysyx-workbench` 独立完成同一核心模块并验收后，将 `design.md` 中的代码路径、核心片段、接口细节与量化指标同步替换为正式工程真源，并将正式工程开发中的关键排障过程合入 `devlog.md`，同时更新 [../Architecture.md](../Architecture.md)。

## 5. 已建专题索引

| 子系统域 | 专题 | 设计篇 | 研发纪实 | 当前状态 |
| --- | --- | --- | --- | --- |
| `01-sim-infra` | NEMU 简易调试器（SDB）、算符求值引擎与静态池监视点 | [design.md](01-sim-infra/01-nemu-sdb-and-watchpoint/design.md) | [devlog.md](01-sim-infra/01-nemu-sdb-and-watchpoint/devlog.md) | 正式工程定稿（`e502583`，2026-12-20 短路修订 `5bbb463`） |
| `02-isa-and-runtime` | NEMU RV32IM 指令译码、执行与显式验证（PA2.1） | [design.md](02-isa-and-runtime/01-rv32im-execution/design.md) | [devlog.md](02-isa-and-runtime/01-rv32im-execution/devlog.md) | 正式工程定稿（2026-12-20，`1826fda`、`5bbb463`） |
| `02-isa-and-runtime` | AM 分层裸机运行时、klib 标准库与多目标 ABI（D4/D5） | [design.md](02-isa-and-runtime/02-am-runtime-and-klib/design.md) | [devlog.md](02-isa-and-runtime/02-am-runtime-and-klib/devlog.md) | 参考工程初稿（2026-12-20，`69b0a4d`、`b1c0c48`、`426524d`、`7e5b3ab`） |
| `01-sim-infra` | NEMU 四维追踪体系、Spike 差分测试与双构建 REF 动态库（D7） | [design.md](01-sim-infra/02-trace-and-difftest/design.md) | [devlog.md](01-sim-infra/02-trace-and-difftest/devlog.md) | 参考工程初稿（2026-12-20，`60813b3`、`d1bd74c`） |
| `01-sim-infra` | NPC Verilator C++17 仿真驱动、DPI-C 桥接、MMIO 外设与双 REF（E5/E6/D8） | [design.md](01-sim-infra/03-npc-sim-harness-and-devices/design.md) | [devlog.md](01-sim-infra/03-npc-sim-harness-and-devices/devlog.md) | 参考工程初稿（2026-12-20，`9356c3d`、`b1c0c48`、`d1bd74c`、`7e5b3ab`） |
| `03-core-pipeline` | 参数化单周期 RV32E / minirv 处理器核（NpcCore）与综合 PPA（E5/D6/D8） | [design.md](03-core-pipeline/01-rv32e-single-cycle-npc/design.md) | [devlog.md](03-core-pipeline/01-rv32e-single-cycle-npc/devlog.md) | 参考工程初稿（2026-12-20，`9356c3d`、`0d1ae0e`、`d1bd74c`、`7e5b3ab`） |
