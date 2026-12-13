# 01-数字电路仿真：原始资料覆盖审查

    审查日期    2026-12-13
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
| Ch.2 Examples (2.1–2.4) | Binary / C++ / SystemC 示例 | 教程 E/04 第 01 章、[02-Verilator模型与eval](02-Verilator模型与eval.md) | 已消化入正文 | Binary 与 C++ 已实测；SystemC 归入下表待深入队列 |
| Ch.3–4 Installation / CMake | 源码编译、Docker、CMake 集成 | 平台构建脚本 `tools/build-verilator.sh` | 暂不纳入范围 | 属环境安装运维，非仿真原理 |
| Ch.5.1–5.2 Verilating & Binding | 生成模式、模块查找与顶层绑定 | [02-Verilator模型与eval](02-Verilator模型与eval.md)、[03-Verilator命令行选项速查](03-Verilator命令行选项速查.md) | 已消化入正文 | 已实测 `--top` 与 `DECLFILENAME` 行为 |
| Ch.5.3 Hierarchical Verilation | 层次化分块编译 | 规划专题：Verilator 编译管线与优化 | 已立索引待深入 | 大型 CPU/SoC 缩短编译时间的关键机制 |
| Ch.5.4 Cross Compilation | 交叉编译仿真模型 | 无直接需求 | 暂不纳入范围 | 当前仿真均在宿主机运行 |
| Ch.5.5 Multithreading | `--threads` 多线程分区与锁步同步 | 规划专题：多线程仿真与性能分析 | 已立索引待深入 | 后续 NPC/SoC 长回归核心加速手段 |
| Ch.5.6–5.8 GNU Make / CMake / Summary | 构建生成与汇总报告 | [03-Verilator命令行选项速查](03-Verilator命令行选项速查.md) | 已立索引待深入 | Make 机制本身归 `05-编译链接与构建系统` |
| Ch.6.1–6.2, 6.4, 6.7–6.8 Model & C++ API | 模型三层对象、端口位宽、`eval` 循环、`VerilatedContext` | [02-Verilator模型与eval](02-Verilator模型与eval.md) | 已消化入正文 | `check.sh` 91 PASS 实测覆盖对象层次、位宽与逐区轨迹 |
| Ch.6.3 Connecting to SystemC | SystemC 模块接口与协同 | 规划专题：SystemC 集成 | 已立索引待深入 | 涉及系统级建模，按需在后续阶段展开 |
| Ch.6.5 Direct Programming Interface (DPI) | DPI-C import/export 与 C/RTL 互调 | 规划专题：DPI-C 与 VPI 外部接口 | 已立索引待深入 | 后续 NPC 接入内存模型与 DiffTest 的必经接口（Wave 3 核心优先） |
| Ch.6.6 Verification Procedural Interface (VPI) | VPI 层次遍历与动态信号访问 | 规划专题：DPI-C 与 VPI 外部接口 | 已立索引待深入 | 与 DPI-C 对照，阐明编译期静态绑定与运行期反射的代价差异 |
| Ch.7.1–7.2, 7.4–7.6, 7.8 Profiling & PGO | 仿真基准、代码/执行剖析、ccache、PGO | 规划专题：多线程仿真与性能分析 | 已立索引待深入 | `ccache` 实测已在教程 E/04；执行剖析与 PGO 后续补齐 |
| Ch.7.3 Coverage Analysis | 代码/行/翻转/表达式覆盖与 `verilator_coverage` | `03-数字系统验证` + 规划专题：断言与覆盖收集 | 已立索引待深入 | 开关已核对 man 页，尚未实跑覆盖收集与合并分析 |
| Ch.7.7 Save/Restore | 仿真快照保存与恢复（`--savable`） | 规划专题：模型保存恢复与调试 | 已立索引待深入 | 后续长仿真（如启动 Linux）断点复现的高阶能力 |
| Ch.7.9 Runtime Debugging | `--runtime-debug`、`+verilator+debug`、边界检查 | [02-Verilator模型与eval](02-Verilator模型与eval.md) | 已消化入正文 | 实测端口越界拦截与 `+verilator+debug` 逐区日志 |
| Ch.8–9 Contributing / FAQ | 报错最小化、波形与 FST 常见问答 | [01-波形格式与GTKWave](01-波形格式与GTKWave.md) | 已消化入正文 | VCD/FST 体积与格式对比已实测；社区贡献流程暂不纳入正文 |
| Ch.10 Input Languages (10.1–10.4) | 标准支持、时间与 `--timing`、二值/四值、语言限制 | [00-两种范式与工具谱系](00-两种范式与工具谱系.md)、[02-Verilator模型与eval](02-Verilator模型与eval.md) | 已立索引待深入 | `--timing` 与二值/四值已有基础实测；完整语言支持与限制清单需成文（Wave 3 核心优先） |
| Ch.11–12 Extensions & Control Files | 内联 pragma（`public_flat` 等）与 `.vlt` 控制文件 | [02-Verilator模型与eval](02-Verilator模型与eval.md) | 已立索引待深入 | 仅覆盖 `public`/`public_flat`；`.vlt` 规则与 lint 豁免文件列入 Wave 3 |
| Ch.13 Executable & Argument Reference | `verilator` / `verilator_coverage` / `verilator_gantt` / 运行时参数 | [03-Verilator命令行选项速查](03-Verilator命令行选项速查.md) | 已消化入正文 | 5.052 man 页 259 行全量分组核对 + 5 条探针；`gantt`/`profcfunc` 列入性能专题 |
| Ch.14 Errors and Warnings (14.1–14.3) | 警告抑制、格式与全量警告目录 | [03-Verilator命令行选项速查](03-Verilator命令行选项速查.md)、教程 E/04 | 已立索引待深入 | 仅实测了 `DECLFILENAME`/`UNOPTFLAT`/`WIDTH`/`LATCH`/`STMTDLY`；需系统分类整理 |
| Ch.15–21 Files / Env / History / Copyright | 仓库文件布局、环境变量、变更史与许可 | 无 | 暂不纳入范围 | 版本变更史与版权条款不作学科正文 |

## 3 IEEE 1800-2017（SV1800）仿真相关条款覆盖审查

| 条款 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Clause 3.14 | Simulation time units and precision | 规划专题：仿真时间与延迟模型 | 已立索引待深入 | 含 `` `timescale ``、时间单位与精度换算 |
| Clause 4 (4.1–4.10) | Stratified event scheduler、参考算法、确定性与竞争 | [00-两种范式与工具谱系](00-两种范式与工具谱系.md)、[02-Verilator模型与eval](02-Verilator模型与eval.md) | 已消化入正文 | 4.4/4.5/4.7 核对书签并实测 Verilator 逐区轨迹；Observed/Reactive 细节在 Wave 3 深化 |
| Clause 6.3 | Value set（四值 `0/1/x/z` 与二值） | [00-两种范式与工具谱系](00-两种范式与工具谱系.md) | 已消化入正文 | 已实测 `iverilog` 四值 `x` 传播与 Verilator 两值对比 |
| Clause 9.4 | Procedural timing controls（`#delay`、`@event`、`wait`） | [02-Verilator模型与eval](02-Verilator模型与eval.md) | 已立索引待深入 | 仅覆盖 `#10` 与 `--timing` 协程机制，事件控制与延迟模型在 Wave 3 展开 |
| Clause 21.7 | Value change dump (VCD) files | [01-波形格式与GTKWave](01-波形格式与GTKWave.md) | 已消化入正文 | 覆盖头部、声明段、时间戳与值变行实测；扩展 VCD 语法暂不展开 |
| Clause 30–32 | Specify blocks / Timing checks / SDF 反标 | 后端时序仿真阶段 | 暂不纳入范围 | 属门级后仿真与 STA 域，延后至综合/后端阶段 |
| Clause 35–38 | DPI / PLI / VPI 对象模型与例程 | 规划专题：DPI-C 与 VPI 外部接口 | 已立索引待深入 | Wave 3 优先补齐 DPI-C（Clause 35），VPI（36–38）建立架构对照 |

## 4 缺口汇总与 Wave 3 核心优先补齐队列

按「支撑处理器/SoC 研发」的紧迫度排序，本学科下一批重点补齐 4 至 5 篇高价值专题：

1. **Verilator 编译管线、内部优化与语言边界**（覆盖 VG Ch.5.3, Ch.10, Ch.11–12）：把 Verilog AST 经过哪些 pass 静态调度与优化成 C++、二值/四值语义偏差、语言支持边界与 `.vlt` 控制文件讲透。
2. **SystemVerilog 调度语义、时间与延迟模型深化**（覆盖 SV1800 Clause 3.14, 4, 9.4 与 VG Ch.10.2）：把 Active/Inactive/NBA/Observed/Reactive 全区语义、竞争条件根因、时间精度与 `--timing` 协程调度成体系讲清。
3. **DPI-C 与 VPI 外部编程接口**（覆盖 SV1800 Clause 35–38 与 VG Ch.6.5–6.6）：直接服务于 NPC 仿真器调用 C++ 内存/设备模型与 DiffTest。
4. **Verilator 诊断、警告体系与静态检查纪律**（覆盖 VG Ch.14）：按语义风险（组合环、锁存器、位宽截断、多驱动、未驱动、时序竞争）重建警告分类与处理准则。
5. **多线程仿真、性能剖析与覆盖率收集**（覆盖 VG Ch.5.5, Ch.7.2–7.8）：面向大规模 SoC 回归的性能分析工具链（`verilator_gantt`、`verilator_coverage`、`--threads`）。
