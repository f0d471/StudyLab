# 06-指令集与计算机体系结构：原始资料覆盖审查

    首次审查    2026-12-13
    本轮复核    2026-12-18
    学科定位    研究指令集架构（ISA）的软硬件契约、编程模型、编码规则、调用约定与 ABI、
                内存一致性模型、特权级与异常/中断/虚拟内存机制，以 RISC-V 为主研究对象并对照 x86-64
    实测基准    WSL2 沙箱 riscv64-linux-gnu-gcc 15.2.0（`-march=rv32i`/`rv32im` `-mabi=ilp32` 与 RV64）、
                GNU Binutils 2.46、`qemu-riscv32` 用户模式模拟器

## 1 已归档原始资料清单

| 资料编号 | 归档路径 | 版本与规模 | 说明 |
| --- | --- | --- | --- |
| RV-SPEC | `docs/sources/riscv/riscv-spec.pdf` | The RISC-V Instruction Set Manual, Version 20261015-intermediate，909 页（合订 Vol.I 非特权 + Vol.II 特权 + Vol.III Profiles） | 登记于 `riscv-spec-source.json` |
| RV-ABI | `docs/sources/riscv/riscv-abi.pdf` | RISC-V ABIs Specification, Version 1.0 (Ratified)，56 页 | 登记于 `riscv-psabi-source.json` |

## 2 RISC-V Instruction Set Manual（RV-SPEC）逐卷覆盖审查

### 2.1 Volume I: Unprivileged Architecture

| 章节 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Vol.I Ch.1 (1.1–1.7) | 硬件平台术语、EEI 与 Hart、ISA 概览、内存小端、指令长度编码、异常/陷阱、UNSPECIFIED | [00-RV32编程模型与指令编码](00-RV32编程模型与指令编码.md) | 已消化入正文 | 已实测双小端与 EEI 退出行为；异常/陷阱与执行环境契约在 D3 扩展深化 |
| Vol.I Ch.2.1 | RV32I Base Integer Instruction Set（寄存器、六种格式、全部基础整数指令） | [00-RV32编程模型与指令编码](00-RV32编程模型与指令编码.md)（编码框架）、规划专题：RV32I 逐指令语义与边界表 | 已立索引待深入 | 编程模型、六格式位段与 B/J 立即数重拼已 34 PASS 实测；逐条指令完整语义、对齐与边界测试归 D3 专题 |
| Vol.I Ch.2.2–2.3 | RV64I 与 RV32E/RV64E 基础整数集 | 教程 D/01（RV64 示例）、D8 阶段（RV32E 16 寄存器裁剪） | 已立索引待深入 | RV64 在 D1 已做代码生成对照；RV32E 与 `ilp32e` ABI 在 D8 NPC 阶段深化 |
| Vol.I Ch.3 (3.1–3.2) | RISC-V Memory Models（RVWMO 与 Ztso） | 规划专题：内存访问、对齐与 RVWMO 一致性模型 | 已立索引待深入 | 后续缓存、多核与并发同步的体系结构基座 |
| Vol.I Ch.4.1–4.4 | `Zifencei`、`Zicsr`、`Zicntr`、`Zihpm` | 规划专题：CSR 与执行环境（D3/C3/B1） | 已立索引待深入 | AM 默认配置含 `zicsr`，CSR 指令编码与语义随 D3/B1 补齐 |
| Vol.I Ch.4.5–4.6 | M Extension（整数乘除与 `Zmmul`） | 规划专题：M 扩展语义与边界（D3/A 阶段） | 已立索引待深入 | 含高低位乘积、除零与 `INT_MIN / -1` 规范约定，D3 立项单已排期 |
| Vol.I Ch.4.7–4.20 | `Zicond`/`Zilsd`/`Zimop`/CFI/CMO 等标量扩展 | 无 | 暂不纳入范围 | 非基础教学与当前核心研发目标，按需在后续扩展阶段检索 |
| Vol.I Ch.5 (5.1–5.10) | A Extension（LR/SC、AMO 原子指令） | 规划专题：原子指令与多核同步 | 已立索引待深入 | 留待操作系统多核与自旋锁阶段 |
| Vol.I Ch.6 (6.1–6.8) | F / D / Q / Zfh / Zfinx 标量浮点扩展 | 规划专题：IEEE 754 与 RISC-V 浮点扩展 | 已立索引待深入 | 延后至浮点单元与软硬浮点 ABI 深化阶段 |
| Vol.I Ch.7 (7.1–7.10) | C / Zca / Zcb / Zce 压缩指令扩展 | 无 | 暂不纳入范围 | 当前 NEMU/NPC 主线固定 32 位定长指令；后续代码密度优化时再纳入 |
| Vol.I Ch.8 (8.1–8.9) | B 位操作扩展（`Zba`/`Zbb`/`Zbs` 等） | 教程 D/01 第 01 章（实测了 `Zba` `sh2add` 指令） | 已立索引待深入 | D1 已实测 RVA23 默认启用 `Zba` 带来的指令差异；完整位操作扩展按需展开 |
| Vol.I Ch.9–12 | Vector (V) / Packed SIMD / Cryptography / Matrix 扩展 | 后续 GPU/加速器方向 | 已立索引待深入 | 向量架构（Ch.9）与后续 SIMD/GPU 研发直接相关，单列远期专题 |
| Vol.I Appendix A–E | RV32/64G 指令总表、RVWMO 形式化补充、扩展命名规范 | [00-RV32编程模型与指令编码](00-RV32编程模型与指令编码.md) | 已立索引待深入 | Appendix A 编码总表作为 D3 逐指令语义表的直接核对源 |

### 2.2 Volume II: Privileged Architecture & Volume III: Profiles

| 章节 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Vol.II Ch.1–2 | 特权级（M/S/U）、Debug Mode、CSR 地址映射与字段规范 | 规划专题：特权级与异常中断机制（B1/PA3） | 已立索引待深入 | PA1.7 涉及 `mstatus` 查手册；完整 CSR 体系留待 CTE 异常与中断阶段 |
| Vol.II Ch.3 (3.1–3.7) | Machine-Level ISA（`mstatus`/`mtvec`/`mepc`/`mcause`、复位、PMA、PMP） | 规划专题：M 模式异常、中断与内存属性（B1/A） | 已立索引待深入 | 与 `ecall`/`mret` 和操作系统内核直接相关 |
| Vol.II Ch.4 (4.1–4.6) | Supervisor-Level ISA 与页式虚存（Sv32/Sv39/Sv48/Sv57） | 规划专题：S 模式与 Sv32/Sv39 虚拟内存（B1/PA4/A） | 已立索引待深入 | 支撑 PA4 虚存、xv6 与 Linux 启动 |
| Vol.II Ch.5–9 | Hypervisor (H) 与 Sm/Sv/Ss/Sh 进阶扩展 | 无 | 暂不纳入范围 | 属虚拟化与高阶服务器扩展，当前处理器研发不涉及 |
| Vol.III Ch.1–6 | RVI20 / RVA20 / RVA22 / RVA23 / RVB23 Profiles | 教程 D/01 第 01 章（提及 gcc 15 默认 RVA23） | 已立索引待深入 | 后续选定目标芯片 Profile 配置时作标准对照 |

## 3 RISC-V ABIs Specification（RV-ABI v1.0）逐章覆盖审查

| 章节 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| Ch.1 (1.1–1.3) | Register Convention（整数/浮点/向量寄存器保存责任） | [01-调用约定与psABI](01-调用约定与psABI.md) | 已消化入正文 | 整数寄存器三列分工与坏 callee 对照已 15 PASS 实测；浮点与向量寄存器待对应扩展阶段补齐 |
| Ch.2 (2.1–2.5) | Procedure Calling Convention（整数传参、2×XLEN 寄存器对、栈对齐、Named/Default ABIs） | [01-调用约定与psABI](01-调用约定与psABI.md)、教程 D/01 第 03 章 | 已消化入正文 | 实测 `sum10` 栈传参、`sp` 16 字节对齐、寄存器对与 Named ABIs；`ilp32e`（2.3）留待 D8 |
| Ch.3 | Calling Convention for System Calls | 规划专题：系统调用与陷阱约定（C1/B1） | 已立索引待深入 | D1/f06-00 已实测 Linux `ecall` 返回值落 `a0`；完整系统调用 ABI 在 PA3/B1 展开 |
| Ch.4 & Appendix A | C/C++ type sizes, alignments, representations, `va_list`, Linux-specific ABI | 教程 D/01 第 03 章、[01-调用约定与psABI](01-调用约定与psABI.md) | 已消化入正文 | 数据模型（ILP32/LP64）与对齐已覆盖；`va_list` 机制留待 D5 实现 `printf` |
| Ch.5–9 | Code models、Dynamic linking、ELF 文件头/重定位、Linker Relaxation | [05-编译链接与构建系统/coverage.md](../05-编译链接与构建系统/coverage.md) | 归属其他学科 | ELF 与链接器松弛归入编译链接学科统筹 |
| Ch.10–11 | RISC-V DWARF Debugging Format & DWARF Register Numbers | [07-程序调试与分析/coverage.md](../07-程序调试与分析/coverage.md) | 归属其他学科 | DWARF 寄存器编号映射归入程序调试与分析学科 |

### D1 新实验的覆盖边界

大类仍有未讲内容时保留待深入状态。下表列出可以单独复核的子项。

| 依据 | 子问题 | 正文 | 证据范围 |
| --- | --- | --- | --- |
| psABI §2.1 | 整数聚合返回、隐含地址 | [从结构体传参到隐藏返回地址](02-从结构体传参到隐藏返回地址.md) | 两字段与三字段结果经 RV32 程序检查，寄存器位置按规范与反汇编对照。 |
| psABI §2.1 | 栈传参 | 同篇 §3 | 十参数总和与末项注错，参数顺序还要结合调用点检查。 |

## 4 缺口汇总与 D3 直接衔接队列

1. **D3 阶段核心补齐（已对齐 D3 立项单）**：
   - **RV32I 与 M 扩展逐指令语义、编码约束与边界行为表**（Vol.I Ch.2.1, Ch.4.5, Appendix A）：涵盖全部指令格式、符号扩展、移位掩码、除零与溢出约定及独立参考模型（QEMU/Spike）校验向量。
   - **访存对齐、小端与执行环境接口（EEI）**（Vol.I Ch.1.2–1.6, Ch.3.1, Ch.4.2）：理清未对齐访存、MMIO、`ebreak`/`ecall` 在不同执行环境（Linux 用户态 vs NEMU/AM 裸机）下的差异。
2. **中后期主线队列**：RV32E 与 `ilp32e`（D8）、M/S 特权级与异常中断（B1/PA3）、Sv32/Sv39 虚拟内存（PA4/A）、A 扩展与 RVWMO（多核阶段）。
