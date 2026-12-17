# 04-C语言与程序语义：原始资料覆盖审查

    首次审查    2026-12-13
    本轮复核    2026-12-18
    学科定位    研究 ISO C 抽象机语义、类型与转换体系、求值顺序与未定义行为、对象生命周期与内存模型，
                以及标准库与 POSIX 常用函数的契约与出错约定
    实测基准    WSL2 沙箱 Ubuntu 26.04 LTS、gcc 15.2.0（默认 `-std=gnu23`）、glibc 2.43、GNU readline 8.2

## 1 已归档原始资料清单

| 资料编号 | 归档路径 | 版本与规模 | 说明 |
| --- | --- | --- | --- |
| C99 | `docs/sources/c-standard/n1256.pdf` | ISO/IEC 9899:1999 (TC3) 草案 | 讲义传统参考基准；与 C11/C23 逐条对照演进 |
| C11 | `docs/sources/c-standard/n1570.pdf` | ISO/IEC 9899:2011 草案 | 引入 `sequenced-before` 与多线程内存模型 |
| C23 | `docs/sources/c-standard/n3220.pdf` | ISO/IEC 9899:2024 草案，759 页 | 沙箱 gcc 15.2.0 默认标准；钉死二进制补码表示 |
| MAN | `docs/sources/man-pages-excerpts/` | 7 页（`strtok`/`strtol`/`sscanf`/`printf`/`readline`/`getopt`/`getopt_long`） | 登记于 `man-pages-source.json` |

## 2 ISO/IEC 9899（以 C23 N3220 结构为基准，对照 C99/C11）逐章覆盖审查

| 条款 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Clause 1–4 | Scope、Terms（行为四分类 3.4/3.5）、Conformance | 教程 D/01 第 03 章、[00-整数类型、转换规则与不确定行为全目录](00-整数类型、转换规则与不确定行为全目录.md) | 已消化入正文 | 四类行为（未指定/实现定义/区域特定/未定义）定义与实测对照完整 |
| Clause 5.1.1 | Translation environment（翻译阶段 1–8） | 教程 D/01 第 01 章、第 02 章 | 已消化入正文 | 预处理与翻译单元边界已实测覆盖 |
| Clause 5.1.2 | Execution environments（抽象机、可观测行为、`volatile`、序列点/sequenced-before） | 教程 D/01 第 01 章与第 03 章、[00-整数类型、转换规则与不确定行为全目录](00-整数类型、转换规则与不确定行为全目录.md) | 已消化入正文 | 覆盖 `-O0/-O1`/`volatile` 实测与 C99/C11 语义对照；多线程数据竞争（5.1.2.4）归入待深入队列 |
| Clause 5.2 | Character sets、Signals、Environmental limits（`<limits.h>`） | [00-整数类型、转换规则与不确定行为全目录](00-整数类型、转换规则与不确定行为全目录.md) | 已消化入正文 | `<limits.h>` 宽度契约已实测；多字节/宽字符暂不作主线重点 |
| Clause 6.2.1–6.2.4 | Scopes、Linkages（`static`/`extern`）、Name spaces、Storage durations | 教程 D/01 第 01/02 章（部分涉及 `static`）、规划专题：动态对象与作用域补充 | 已立索引待深入 | 静态与自动对象对照见下表，动态分配与释放后访问待补 |
| Clause 6.2.5–6.2.8 | Types、Representations（补码、对齐、填充位）、Compatible types | [00-整数类型、转换规则与不确定行为全目录](00-整数类型、转换规则与不确定行为全目录.md)（整数部分） | 已立索引待深入 | 整数表示与三版演进已完备实测；结构体布局见下表，兼容类型待补 |
| Clause 6.3 (6.3.1–6.3.2) | Conversions（整数提升、通常算术转换、窄化、数组/函数退化、指针转换） | [00-整数类型、转换规则与不确定行为全目录](00-整数类型、转换规则与不确定行为全目录.md)（6.3.1 完整） | 已消化入正文 | 6.3.1 实测 121 行矩阵（108 PASS）；6.3.2 指针转换与严格别名列入指针与内存专题 |
| Clause 6.4 | Lexical elements（关键字、常量后缀、字符串字面量、注释） | 教程 D/01 第 01 章、[00-整数类型、转换规则与不确定行为全目录](00-整数类型、转换规则与不确定行为全目录.md) | 已消化入正文 | 覆盖预处理词法与整型常量推导 |
| Clause 6.5 (6.5.1–6.5.18) | Expressions（求值顺序、有效类型/严格别名 6.5p7、逐运算符 UB） | [00-整数类型、转换规则与不确定行为全目录](00-整数类型、转换规则与不确定行为全目录.md)（整数运算符） | 已立索引待深入 | 整数运算符 UB 已逐条核对实测；别名规则见下表，指针运算全表与位域运算后续补充 |
| Clause 6.6–6.9 | Constant expressions、Declarations（`const`/`volatile`/`restrict`/`inline`）、Statements、External definitions | 教程 D/01（涉及 `volatile`/`static inline`）、规划专题：声明语法与限定符语义 | 已立索引待深入 | `restrict`、类型限定符与复杂声明解析待系统整理 |
| Clause 6.10 | Preprocessing directives（`#include`、宏替换、两阶段展开、`#`/`##`、C23 `#embed`） | 教程 D/01 第 01 章、教程 D/02 探针宏实验 | 已消化入正文 | 普通宏、保护宏与二阶粘贴宏均已实测；C23 `#embed`（6.10.4）标注版本演进 |
| Clause 7.1–7.33 | Standard Library（`<stdio.h>`、`<stdlib.h>`、`<string.h>`、`<stdint.h>`、`<limits.h>`、`<errno.h>` 等） | [01-C库函数解析](01-C库函数解析.md)（6 个高频解析函数） | 已立索引待深入 | 已实测 `strtok`/`strtol`/`sscanf`/`printf` + GNU Readline 的 `readline` 与 GNU 长选项扩展 `getopt_long`（POSIX 接口为 `getopt`）（58 PASS）；后续随 AM `klib`（D5）补齐 `memcpy`/`memmove`/`strcmp`/`malloc` 契约 |
| Clause 7.3, 7.6, 7.12, 7.27, 7.30–7.32 | 复数、浮点环境、数学库、宽字符/Unicode | 无 | 暂不纳入范围 | 非当前系统软件与处理器开发主干；浮点 IEEE 754 将在 F/D 扩展阶段单列 |
| Clause 7.17, 7.28 | Atomics `<stdatomic.h>` & Threads `<threads.h>` | 规划专题：C 内存模型与并发原子操作 | 已立索引待深入 | 后续对接 RISC-V RVWMO 与 A 扩展（原子指令）的软件侧基座 |
| Annex C, I, J | Sequence points、Common warnings、Portability issues（J.1–J.5） | [00-整数类型、转换规则与不确定行为全目录](00-整数类型、转换规则与不确定行为全目录.md) | 已消化入正文 | 完整点数 C99/C11/C23 附录 J.2（191/203/221 条）并归类整数相关条目 |
| Annex F, G, H, K, L | ISO/IEC 60559 浮点、边界检查接口 Annex K、可分析性 Annex L | 无 | 暂不纳入范围 | Annex K/L 工业界采用极少；Annex F 延后至浮点专题 |

### D1 新实验的覆盖边界

大类仍有未讲内容时保留待深入状态。下表列出可以单独复核的子项。

| 依据 | 子问题 | 正文 | 证据范围 |
| --- | --- | --- | --- |
| C11 §6.2.1、6.2.2、6.2.4 | 名称、链接与存储期 | [对象身份](02-对象身份、生命周期与别名.md) §1，D1/05 | 同一静态对象重复访问已验证。堆释放和多线程存储另立范围。 |
| C11 §6.2.6、6.2.8、7.24.2.1 | 对象表示、对齐和复制 | 同篇 §2–3 | 本机布局与四字节往返有两档优化实验，不能推广固定偏移。 |
| C11 §6.5 p6–7、6.7.3.1 | 有效类型与 restrict | 同篇 §3–4 | 根据规则推演，未把违反契约的结果当作固定输出。 |

## 3 缺口汇总与后续补齐规划

1. **高优先专题（支撑 D3/D4/D5 与系统编程）**：
   - **作用域、链接属性、存储期与对象生命周期**（Clause 6.2.1–6.2.4, 6.7）：把 `static`/`extern`/`inline`、头文件声明与定义分离、栈/堆生命周期与悬空指针讲透。
   - **指针语义、数组退化、对齐与严格别名规则**（Clause 6.2.8, 6.3.2, 6.5）：直接支撑裸机 MMIO 访问、结构体内存布局、编译器别名优化与 D4 机器级表示。
   - **内存与字符串核心库函数契约**（Clause 7.24.3, 7.26）：为 D5 亲手实现 `klib`（`memcpy`/`memmove`/`memset`/`strlen`/`strcmp`/`sprintf`）建立严谨契约对照。
2. **中长期专题（支撑多核与并发阶段）**：C11/C23 原子操作与内存序（Clause 5.1.2.4, 7.17），对接 `06-指令集与计算机体系结构` 的 RVWMO 内存一致性模型。
