# 03-数字系统验证：原始资料覆盖审查

    首次审查    2026-12-13
    本轮复核    2026-12-18
    学科定位    研究如何系统证明硬件设计满足规格，覆盖验证计划与架构、激励与参考模型、
                差分测试、断言（SVA）、代码与功能覆盖率、约束随机、形式验证与工业方法学（UVM）
    实测基准    WSL2 沙箱 Verilator 5.052（含 `verilator_coverage`）、`sv-1800-2017.pdf` 书签核对

## 1 已归档原始资料清单

| 资料编号 | 归档路径 | 版本与规模 | 说明 |
| --- | --- | --- | --- |
| BT1 | `docs/sources/testbenches/bergeron-testbenches-1st.pdf` | Janick Bergeron《Writing Testbenches》第 1 版（2000），带可检索文本层 | 逐章覆盖审查主文本 |
| BT2 | `docs/sources/testbenches/bergeron-testbenches-2nd.pdf` | 同书第 2 版，255 页 | 扫描版 PDF（无文本层），作补充对照 |
| SV1800 | `docs/sources/systemverilog/sv-1800-2017.pdf` | IEEE Std 1800-2017，1,315 页 | 聚焦验证核心条款（Clause 14–19, 24, 39–40） |

## 2 Bergeron《Writing Testbenches》（BT1）逐章覆盖审查

| 章节 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Ch.1 What is Verification? | 重收敛模型、等价/性质形式验证、黑/白/灰盒验证、设计可验证性 | [00-验证方法学总览](00-验证方法学总览.md) | 已消化入正文 | 形式验证两分法与验证目标定义已入总览；重收敛模型在 Wave 3 深化 |
| Ch.2 Verification Tools | Lint、事件/周期仿真器、协同仿真、波形、代码覆盖与"100% 覆盖的意义"、验证语言 | [00-验证方法学总览](00-验证方法学总览.md)、[01-数字电路仿真/00](../01-数字电路仿真/00-两种范式与工具谱系.md) | 已消化入正文 | 覆盖率局限（完整性不等于正确性）与仿真器分类已核对入库 |
| Ch.3 The Verification Plan | 验证计划、从规格到特性到用例、验证层级、验证 testbench 本身（注错） | 教程 E/04（注错实验）、规划专题：测试平台与验证计划 | 已立索引待深入 | 注错（变异验证）已在各 lab 落地；从规格拆解验证计划需独立成文 |
| Ch.4 Behavioral HDLs | 行为级 vs RTL、并发与竞争条件（Read/Write、Write/Write、Init races） | [01-数字电路仿真/00](../01-数字电路仿真/00-两种范式与工具谱系.md) | 归属其他学科 | 竞争条件与 delta 周期已归数字电路仿真 |
| Ch.5 Stimulus and Response | 简单/复杂激励、自检 testbench、Golden Vector、参考模型与输出预测 | [00-验证方法学总览](00-验证方法学总览.md)、规划专题：参考模型与差分验证 | 已立索引待深入 | 参考模型概念已入总览；变延迟响应、总线监视器与 DiffTest 架构列入后续专题 |
| Ch.6 Architecting Testbenches | 可复用验证组件、BFM、自主激励与错误注入、可配置测试台 | 规划专题：测试平台架构与 BFM | 已立索引待深入 | 后续总线（AXI4）与 SoC 验证的核心模式 |
| Ch.7 Simulation Management | 行为级模型、复位建模、Pass/Fail 判定、大规模回归管理 | 规划专题：回归体系与假阳性防范 | 已立索引待深入 | 与总路线地雷图中的"测试假阳性"防范一脉相承 |
| Appendix A | HDL 编码规范 | `02-硬件描述语言与RTL设计` | 归属其他学科 | 归入 RTL 工程纪律 |

## 3 IEEE 1800-2017 验证条款覆盖审查

| 条款 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Clause 8, 14, 15, 24 | Classes、Clocking blocks、进程同步（Semaphore/Mailbox）、Program 块 | 规划专题：SystemVerilog 验证语言特性 | 已立索引待深入 | 工业级测试台与 UVM 的语言基础 |
| Clause 16 (16.1–16.18) | Assertions（立即断言 16.3、延迟断言 16.4、并发断言 16.5、序列 16.7、性质 16.12） | [00-验证方法学总览](00-验证方法学总览.md)（索引）、规划专题：断言（SVA）原理与实战 | 已立索引待深入 | 条款已在总览经书签核对；具体 SVA 语法与 Verilator 断言实测尚未展开 |
| Clause 17 | Checkers | 无 | 暂不纳入范围 | 属高阶封装特性，先以基础 SVA 为主 |
| Clause 18 (18.1–18.17) | Constrained random value generation | [00-验证方法学总览](00-验证方法学总览.md)（索引） | 已立索引待深入 | 18 章书签已核对；待结合随机指令流测试展开 |
| Clause 19 (19.1–19.11) | Functional coverage（`covergroup` 19.3、`coverpoint` 19.5、`cross` 19.6） | [00-验证方法学总览](00-验证方法学总览.md)（索引） | 已立索引待深入 | 19.3/19.5 书签已核对；待在处理器与总线验证阶段展开实测 |
| Clause 39–41 | Assertion API / Coverage API / Data read API | 无 | 暂不纳入范围 | 属 EDA 工具底层 C API，非当前主线需求 |
| IEEE 1800.2 (UVM) / SystemC | Accellera 站点标准与框架 | [00-验证方法学总览](00-验证方法学总览.md) | 受环境限制未实测 | Accellera 站点存在人机验证未直接抓取，且 UVM 在独立学习线展开 |

## 4 缺口汇总与后续补齐规划

1. **已消化入正文**。[01 记分板、覆盖率与首个分歧](01-记分板、覆盖率与首个分歧.md)建立容量为一的列表参考模型，沿用 E4 第 07 篇的 576 个目标组合，分别检测错误字段、截断、乱序与虚假有效位。覆盖是 Python 中的抽象状态与激励集合，未用 SystemVerilog covergroup。归纳部分为手工推理，未作工具形式证明。
2. **D7/C4/B4 阶段深化**：随 NPC DiffTest、AXI4 总线与流水线验证推进，依次展开「参考模型与差分验证架构」「SVA 断言与覆盖率实测」「总线 BFM 与回归防假阳性体系」。
