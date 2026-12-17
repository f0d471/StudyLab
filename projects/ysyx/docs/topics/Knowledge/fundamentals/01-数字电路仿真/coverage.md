# 01-数字电路仿真：原始资料覆盖审查

    首次审查    2026-12-13
    本轮复核    2026-12-18
    学科定位    研究数字电路如何被计算机离散仿真执行，涵盖仿真数学模型、IEEE 1800 事件调度语义、
                时间与值集语义、波形格式，以及编译型仿真器 Verilator 的编译管线、生成模型、运行时与扩展接口
    实测基准    WSL2 沙箱 Verilator 5.052（2026-09-05 rev 5.052-983a06a）、Icarus Verilog 12.0、g++ 15.2.0

## 1 已归档原始资料清单

| 资料编号 | 归档路径 | 版本与规模 | 版本差异说明 |
| --- | --- | --- | --- |
| VG | `docs/sources/verilator/verilator-guide.pdf` | Release 5.054（2026-11-01），314 页 | 高于沙箱安装版 5.052，行为与选项以 5.052 man 页和实测为准 |
| SV1800 | `docs/sources/systemverilog/sv-1800-2017.pdf` | IEEE Std 1800-2017，1,315 页 | 书签摘录核对目录；条款号以 PDF 页面为准 |
| VL-MAN | `/workspace/tools/verilator-5.052/share/man/man1/verilator.1` | Verilator 5.052 随工具链安装 | 本机选项全集与默认开关的直接依据 |
| BT1 | `docs/sources/testbenches/bergeron-testbenches-1st.pdf` | Janick Bergeron (2000) 第 1 版 | 第 2、4 章涵盖事件驱动/周期仿真与竞争条件原理 |

## 2 Verilator User's Guide（VG 5.054）逐章覆盖审查

| 章节 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Ch.1 Overview | Verilator 编译型定位与五步流程 | [02-Verilator模型与eval](02-Verilator模型与eval.md)、教程 E/04 | 已消化入正文 | 实测 `--cc --exe --build` 与生成源码结构 |
| Ch.2 Examples (2.1–2.4) | Binary / C++ 示例 | 教程 E/04 第 01 章、[02-Verilator模型与eval](02-Verilator模型与eval.md) | 已消化入正文 | Binary 与 C++ 已实测 |
| Ch.2 SystemC | SystemC 示例 | 见后续队列 | 已立索引待深入 | 尚未建立 SystemC 内核与模型协同调度的实验 |
| Ch.3–4 Installation / CMake | 源码编译、Docker、CMake 集成 | 平台构建脚本 `tools/build-verilator.sh` | 暂不纳入范围 | 属环境安装运维，非仿真原理 |
| Ch.5.1–5.2 Verilating & Binding | 生成模式、模块查找与顶层绑定 | [02-Verilator模型与eval](02-Verilator模型与eval.md)、[03-Verilator命令行选项速查](03-Verilator命令行选项速查.md) | 已消化入正文 | 已实测 `--top` 与 `DECLFILENAME` 行为 |
| Ch.5.3 Hierarchical Verilation | 层次化分块编译 | [04-Verilator编译管线、内部优化与语言边界](04-Verilator编译管线、内部优化与语言边界.md) | 已消化入正文 | 阐明 `hier_block` 分块编译权衡与适用规模 |
| Ch.5.4 Cross Compilation | 交叉编译仿真模型 | 无直接需求 | 暂不纳入范围 | 当前仿真均在宿主机运行 |
| Ch.5.5 Multithreading | `--threads` 多线程分区与锁步同步 | [08-多线程仿真、性能剖析与覆盖率收集](08-多线程仿真、性能剖析与覆盖率收集.md) | 已消化入正文 | 实测 `--threads 2 --stats` 切分 2 MTask 与 `verilator_gantt` 同步开销对比 |
| Ch.5.6–5.8 GNU Make / CMake / Summary | 构建生成与汇总报告 | [03-Verilator命令行选项速查](03-Verilator命令行选项速查.md)、教程 E/04 第 03 章 | 已立索引待深入 | Make 机制本身归 `05-编译链接与构建系统` |
| Ch.6.1–6.2, 6.4, 6.7–6.8 Model & C++ API | 模型三层对象、端口位宽、`eval` 循环、`VerilatedContext` | [02-Verilator模型与eval](02-Verilator模型与eval.md) | 已消化入正文 | `check.sh` 91 PASS 实测覆盖对象层次、位宽与逐区轨迹 |
| Ch.6.3 Connecting to SystemC | SystemC 模块接口与协同 | 规划专题：SystemC 集成 | 已立索引待深入 | 涉及系统级建模，按需在后续阶段展开 |
| Ch.6.5 Direct Programming Interface (DPI) | DPI-C import/export 与 C/RTL 互调 | [06-DPI-C与VPI外部编程接口](06-DPI-C与VPI外部编程接口.md) | 已消化入正文 | 实测 `Vdpi_top__Dpi.h` 原型生成、双向调用与 `svSetScope` 契约 |
| Ch.6.6 Verification Procedural Interface (VPI) | VPI 层次遍历与动态信号访问 | [06-DPI-C与VPI外部编程接口](06-DPI-C与VPI外部编程接口.md) | 已消化入正文 | 实测 `--vpi` 与 `public_flat_rd` 可见性边界（有/无标注对照） |
| Ch.7.1–7.2, 7.4–7.6, 7.8 Profiling & PGO | 仿真基准、代码/执行剖析、ccache、PGO | [08-多线程仿真、性能剖析与覆盖率收集](08-多线程仿真、性能剖析与覆盖率收集.md) | 已立索引待深入 | 实测 `--prof-exec` + `verilator_gantt` 剖析；阐述 `ccache`/`--output-split`/PGO 调优路径 |
| Ch.7.3 Coverage Analysis | 代码/行/翻转/表达式/FSM 覆盖与 `verilator_coverage` | [08-多线程仿真、性能剖析与覆盖率收集](08-多线程仿真、性能剖析与覆盖率收集.md)、教程 E/04 第 05 章 | 已立索引待深入 | 实测 `--coverage`、单轮缺口 `%000000` 与多轮 `--write` 合并达 `100.0%` 行覆盖 |
| Ch.7.7 Save/Restore | 仿真快照保存与恢复（`--savable`） | [08-多线程仿真、性能剖析与覆盖率收集](08-多线程仿真、性能剖析与覆盖率收集.md) | 已立索引待深入 | 实测 `VerilatedSave`/`VerilatedRestore` 回档（`3 -> 7 -> 3`）及与 `--coverage` 互斥报错 |
| Ch.7.9 Runtime Debugging | `--runtime-debug`、`+verilator+debug`、边界检查 | [02-Verilator模型与eval](02-Verilator模型与eval.md)、教程 E/04 第 01 章 | 已消化入正文 | 实测端口越界拦截与 `+verilator+debug` 逐区日志 |
| Ch.8–9 Contributing / FAQ | 报错最小化、波形与 FST 常见问答 | [01-波形格式与GTKWave](01-波形格式与GTKWave.md)、教程 E/04 第 03 章 | 已消化入正文 | VCD/FST 体积与格式对比已实测；社区贡献流程暂不纳入正文 |
| Ch.10 Input Languages (10.1–10.4) | 标准支持、时间与 `--timing`、二值/四值、语言限制 | [04-Verilator编译管线、内部优化与语言边界](04-Verilator编译管线、内部优化与语言边界.md)、[05-SystemVerilog调度语义、时间与延迟模型](05-SystemVerilog调度语义、时间与延迟模型.md) | 已消化入正文 | 实测 DFG/常量折叠、二值随机初值 vs 四值 `x`、`--no-timing` vs `--timing` 及完整支持边界表 |
| Ch.11–12 Extensions & Control Files | 内联 pragma（`public_flat` 等）与 `.vlt` 控制文件 | [04-Verilator编译管线、内部优化与语言边界](04-Verilator编译管线、内部优化与语言边界.md)、[07-Verilator诊断、警告体系与静态检查纪律](07-Verilator诊断、警告体系与静态检查纪律.md) | 已消化入正文 | 实测行级 `.vlt` 精准豁免与 `public_flat_rd`/`split_var` 标注规则 |
| Ch.13 Executable & Argument Reference | `verilator` / `verilator_coverage` / `verilator_gantt` / 运行时参数 | [03-Verilator命令行选项速查](03-Verilator命令行选项速查.md)、[08-多线程仿真、性能剖析与覆盖率收集](08-多线程仿真、性能剖析与覆盖率收集.md) | 已立索引待深入 | 5.052 man 页全量核对 + `verilator_coverage` / `verilator_gantt` 实跑 |
| Ch.14 Errors and Warnings (14.1–14.3) | 警告抑制、格式与全量警告目录 | [07-Verilator诊断、警告体系与静态检查纪律](07-Verilator诊断、警告体系与静态检查纪律.md) | 已立索引待深入 | 重建 P0–P3 风险分级体系，实测 8 类高频警告与 `-Wno-fatal` vs `.vlt` 治理对照 |
| Ch.15–21 Files / Env / History / Copyright | 仓库文件布局、环境变量、变更史与许可 | 无 | 暂不纳入范围 | 版本变更史与版权条款不作学科正文 |

## 3 IEEE 1800-2017（SV1800）仿真相关条款覆盖审查

| 条款 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Clause 3.14 | Simulation time units and precision | [05-SystemVerilog调度语义、时间与延迟模型](05-SystemVerilog调度语义、时间与延迟模型.md) | 已消化入正文 | 实测 `` `timescale 1ns/1ps `` 舍入与 `$realtime` (`1235`) vs `$time` (`3000`) |
| Clause 4 (4.1–4.10) | Stratified event scheduler、参考算法、确定性与竞争 | [00-两种范式与工具谱系](00-两种范式与工具谱系.md)、[02-Verilator模型与eval](02-Verilator模型与eval.md)、[05-SystemVerilog调度语义、时间与延迟模型](05-SystemVerilog调度语义、时间与延迟模型.md) | 已消化入正文 | 全区流转、Active/Inactive/NBA 同槽实测、Preponed/Observed 区分与阻塞竞争复现 |
| Clause 6.3 | Value set（四值 `0/1/x/z` 与二值） | [00-两种范式与工具谱系](00-两种范式与工具谱系.md)、[04-Verilator编译管线、内部优化与语言边界](04-Verilator编译管线、内部优化与语言边界.md) | 已消化入正文 | 实测 `iverilog` 四值 `xx` 与 Verilator `--x-initial unique` 三档初值对照 |
| Clause 9.4 | Procedural timing controls（`#delay`、`@event`、`wait`） | [02-Verilator模型与eval](02-Verilator模型与eval.md)、[05-SystemVerilog调度语义、时间与延迟模型](05-SystemVerilog调度语义、时间与延迟模型.md) | 已立索引待深入 | 实测 `--no-timing` 报 `STMTDLY` 与 `--timing` 协程推进 |
| Clause 21.7 | Value change dump (VCD) files | [01-波形格式与GTKWave](01-波形格式与GTKWave.md)、教程 E/04 第 03 章 | 已立索引待深入 | 覆盖头部、声明段、时间戳与值变行实测；扩展 VCD 语法暂不展开 |
| Clause 30–32 | Specify blocks / Timing checks / SDF 反标 | 后端时序仿真阶段 | 暂不纳入范围 | 属门级后仿真与 STA 域，延后至综合/后端阶段 |
| Clause 35–38 | DPI / PLI / VPI 对象模型与例程 | [06-DPI-C与VPI外部编程接口](06-DPI-C与VPI外部编程接口.md) | 已立索引待深入 | 实测 DPI-C（Clause 35）双向调用与 `svScope`，以及 VPI（36–38）动态查找边界 |

## 4 首轮实验、后续修订与未验证范围

Wave 3 已全部完成以下 5 篇核心专题并经沙箱实验（合计 66 PASS / 35 OK）与独立盲审定稿：

1. [04-Verilator编译管线、内部优化与语言边界](04-Verilator编译管线、内部优化与语言边界.md)（15 PASS / 7 OK）
2. [05-SystemVerilog调度语义、时间与延迟模型](05-SystemVerilog调度语义、时间与延迟模型.md)（14 PASS / 7 OK）
3. [06-DPI-C与VPI外部编程接口](06-DPI-C与VPI外部编程接口.md)（8 PASS / 7 OK）
4. [07-Verilator诊断、警告体系与静态检查纪律](07-Verilator诊断、警告体系与静态检查纪律.md)（13 PASS / 7 OK）
5. [08-多线程仿真、性能剖析与覆盖率收集](08-多线程仿真、性能剖析与覆盖率收集.md)（16 PASS / 7 OK）

## 5 端口观察与调度的复核

[09 从 VCD 恢复边沿前后的状态](09-从VCD恢复边沿前后的状态.md)补上了导出以后如何重建事件的问题。实验逐个核对 1670 个上升沿左右两组端口，旧状态与新状态错位都能被发现。以下按子题区分实测与索引。

| 子题 | 已核查范围 | 留待深入 |
| --- | --- | --- |
| VCD | 本模型持续转储的标量、向量、作用域、时间桶 | 同时间槽多次时钟变化、别名全集、暂停与恢复、扩展 VCD |
| 多线程与性能 | 第 08 篇的线程分区、执行剖析 | PGO、系统化性能实验与跨主机复验 |
| 保存与恢复 | 计数器对象恢复读数 | 有外部设备和随机状态的系统级确定性回放 |
| DPI 与 VPI | 双向调用、作用域及信号查找 | VPI 回调完整生命周期、复合数据类型、跨工具兼容 |
| 调度 | 本节链接实验的稳定采样、NBA 与边沿 | 全部事件区组合、并发断言与时钟块采样 |
| 构建与诊断 | GNU Make、选定选项与高频警告 | CMake、其余警告和每一项扩展参数的独立行为试验 |
| SystemC | 仅有方法索引 | 系统级模型连接与时间协调 |
