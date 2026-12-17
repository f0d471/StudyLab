# 02-硬件描述语言与RTL设计：原始资料覆盖审查

    首次审查    2026-12-13
    本轮复核    2026-12-18
    学科定位    研究可综合硬件描述语言（Verilog / SystemVerilog）的语义模型与 RTL 设计纪律，
                覆盖组合逻辑与时序逻辑建模、赋值语义、位宽与有符号运算、层次化与参数化设计
    实测基准    WSL2 沙箱 Verilator 5.052、Icarus Verilog 12.0

## 1 已归档原始资料清单

| 资料编号 | 归档路径 | 版本与规模 | 说明 |
| --- | --- | --- | --- |
| SV1800 | `docs/sources/systemverilog/sv-1800-2017.pdf` | IEEE Std 1800-2017，1,315 页 | 聚焦 Part One（数据、过程、赋值、运算符、语句）与 Part Two（模块、接口、包、generate）的可综合子集 |
| VG | `docs/sources/verilator/verilator-guide.pdf` | Release 5.054，314 页 | Ch.10 语言支持与 Ch.14 综合/RTL 相关静态检查警告 |

## 2 IEEE 1800-2017 可综合 RTL 相关条款覆盖审查

| 条款 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Clause 3.1–3.13 | Design elements、Modules、Interfaces、Packages、Elaboration | 规划专题：模块层次、参数化与 Generate | 已立索引待深入 | 仅在教程 E/04 中使用了基础 `module` 实例化 |
| Clause 4 | Scheduling semantics | [01-数字电路仿真/coverage.md](../01-数字电路仿真/coverage.md) | 归属其他学科 | 调度机制主体归数字电路仿真；赋值语义由此导出 |
| Clause 5 | Lexical conventions（词法、数字字面量、位宽与进制） | 规划专题：RTL 数据类型与位宽规则 | 已立索引待深入 | 字面量位宽扩展与未定宽截断是高频硬件缺陷来源 |
| Clause 6 (6.1–6.25) | Data types（`wire`/`reg`/`logic`、向量、枚举、结构体、`typedef`） | 规划专题：RTL 数据类型与位宽规则 | 已立索引待深入 | 当前仅零散出现 `wire`/`reg`；需系统辨析网线与变量、压缩/非压缩数组 |
| Clause 7 (7.1–7.4) | Aggregate data types（Structs、Unions、Packed/Unpacked arrays） | 规划专题：RTL 数据类型与位宽规则 | 已立索引待深入 | 动态数组/队列/关联数组（7.5–7.12）属验证建模，归 `03-数字系统验证` |
| Clause 8 | Classes（面向对象建模） | `03-数字系统验证` | 归属其他学科 | 不可综合，属验证语言特性 |
| Clause 9 (9.1–9.3) | Structured procedures（`always`、`always_comb`、`always_ff`、`always_latch`） | 教程 E/04 第 04 章、规划专题：组合与时序电路建模 | 已立索引待深入 | 已有锁存器反例；`always_comb`/`always_ff` 语义保障需独立成文 |
| Clause 10 (10.1–10.11) | Continuous & Procedural assignments（`assign`、阻塞 `=` 与非阻塞 `<=`、位宽扩展截断） | [00-Reg与MuxKey模板逐行拆](00-Reg与MuxKey模板逐行拆.md)、规划专题：赋值语义与锁存器 | 已立索引待深入 | 模板逐行已实测；阻塞/非阻塞在组合与时序块中的完整规则需系统补齐 |
| Clause 11 (11.1–11.8) | Operators, Expression bit lengths, Signed expressions | 规划专题：RTL 位宽推导与有符号运算 | 已立索引待深入 | 自定宽/上下文定宽表达式位宽规则极易引发隐蔽算术错，后续 CPU ALU 必用 |
| Clause 12 (12.1–12.7) | Procedural statements（`if-else`、`case`/`unique`/`priority`、循环） | 教程 E/04 第 04 章、规划专题：组合与时序电路建模 | 已立索引待深入 | 覆盖不完备分支推出锁存器的实测；`unique`/`priority` 与综合优先级树待补 |
| Clause 13 | Tasks and functions（可综合组合函数） | 规划专题：模块层次、参数化与 Generate | 已立索引待深入 | 聚焦无副作用组合函数与自动生命周期 |
| Clause 22 | Compiler directives（`` `define ``、`` `include ``、`` `default_nettype ``） | 规划专题：RTL 工程纪律 | 已立索引待深入 | 尤其 `` `default_nettype none `` 防止拼错信号名自动生 1 位线网 |
| Clause 23, 25, 26, 27 | Modules hierarchy、Interfaces、Packages、Generate constructs | [00-Reg与MuxKey模板逐行拆](00-Reg与MuxKey模板逐行拆.md)（部分涉及 `generate`）、规划专题 | 已立索引待深入 | `MuxKeyInternal` 已实测 `generate for`；`interface`/`modport`/`package` 在总线与 NPC 阶段展开 |
| Clause 28–29 | Gate-level / Switch-level / UDPs | 无 | 暂不纳入范围 | 现代处理器设计以 RTL 为主，门级/开关级建模不作主线重点 |
| Clause 33–34 | Configurations / Protected envelopes | 无 | 暂不纳入范围 | 属商业 IP 封装与库管理流程 |

## 3 缺口汇总与后续补齐规划

1. **已消化入正文**。[01 从握手条件推导寄存器与旁路](01-从握手条件推导寄存器与旁路.md)与 E4 第 04、07 篇结合。当前独立实验覆盖单时钟下两个缓存的寄存保持、非阻塞更新、许可组合传播和数据连接，逐拍核对后交付 5、3、6。空槽直通仅按规格推演。旁路 RTL、时序收敛和锁存器的物理实现尚未验证。
2. **D6/D8 前置**：补齐「RTL 数据类型、位宽推导与有符号运算」以及「参数化、Generate、Interface 与 Package 层次化设计」，直接支撑总线与处理器 RTL 开发。
