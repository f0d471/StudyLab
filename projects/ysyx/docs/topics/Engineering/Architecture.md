# 系统总体架构与演进总览

本文是工程侧唯一的全局空间活文档，随核心模块落地同步更新，用来提供整套软硬件系统的鸟瞰地图、子系统边界、全局契约与量化性能/PPA 演进基线。各核心技术点的深度原理解析与研发过程见 [Designs/](Designs/) 下对应专题。

## 1. 全栈架构与软硬对偶视图

本项目采用「参考模拟器软件模型（NEMU）↔ 硬件微架构实现（NPC + ysyxSoC）」双层同构演进架构，上承 Abstract Machine（AM）裸机运行时与操作系统负载，下接指令级/访存级差分验证（DiffTest）与追踪基础设施（Trace）。

```mermaid
flowchart TB
    subgraph SW["上层软件与运行时"]
        Apps["测试集 / 基准程序 / 应用 / RT-Thread"]
        AM["Abstract Machine (AM) 裸机运行时 + klib<br/>trm / ioe / cte / vme / mpe"]
        Apps --> AM
    end

    ISA["RISC-V ISA 与软硬件接口契约<br/>RV32IM / RV32E + 特权级 CSR + MMIO 地址空间"]
    AM --> ISA

    subgraph Dual["软硬双层对偶实现"]
        NEMU["软件参考模型：NEMU (C)<br/>指令状态机 / 设备模型 / cachesim / branchsim"]
        NPC["硬件微架构：NPC (Chisel -> Verilog)<br/>IFU / IDU / EXU / LSU / WBU + ICache + BPU"]
        SoC["片上系统：ysyxSoC<br/>AXI4 Xbar / MROM / Flash(SPI-XIP) / PSRAM / SDRAM / UART / GPIO / VGA"]
        NPC <-->|"AXI4-Lite / AXI4"| SoC
    end

    ISA --> NEMU
    ISA --> NPC

    subgraph Infra["协同调试与验证基建"]
        SDB["简易调试器 sdb<br/>单步 / 表达式求值 / 监视点"]
        Trace["多维追踪 Trace<br/>itrace / mtrace / ftrace / dtrace / etrace"]
        Diff["动态差分测试 DiffTest<br/>DUT(NPC) vs REF(libnemu.so)"]
    end

    NEMU <--> Infra
    NPC <--> Infra
```

## 2. 子系统分域与代码地图

工程技术专题按子系统域归入 [Designs/](Designs/)，不绑定课程阶段编号：

| 子系统域 | 工程源码落点 | 核心职责 | 专题目录 |
| --- | --- | --- | --- |
| `01-sim-infra` | `nemu/src/monitor/`、`nemu/src/utils/`、`npc/csrc/` | 调试器 `sdb`、词法与递归下降表达式求值、监视点、`itrace/mtrace/ftrace/dtrace/etrace`、Verilator+Chisel 仿真桥、动态库 DiffTest 框架 | `Designs/01-sim-infra/` |
| `02-isa-and-runtime` | `nemu/src/isa/riscv32/`、`abstract-machine/`、`rt-thread-am/` | RISC-V 指令集参考状态机、`klib` 基础库、AM 各抽象层（TRM/IOE/CTE）、ELF 加载与 Bootloader、RT-Thread 移植适配 | `Designs/02-isa-and-runtime/` |
| `03-core-pipeline` | `npc/` 处理器核源码 | 单周期/多周期数据通路、CSR 与精确异常、五级流水线切分、数据冒险转发与阻塞、控制冒险冲刷与分支预测、硬件乘除法器 | `Designs/03-core-pipeline/` |
| `04-bus-and-soc` | `npc/` 总线接口、`ysyxSoC/` | SimpleBus 到 AXI4-Lite/AXI4 协议实现、多主设备仲裁器、ysyxSoC 集成、SPI Flash/XIP、QPI PSRAM、SDRAM 控制器与 MMIO 外设 | `Designs/04-bus-and-soc/` |
| `05-memory-hierarchy` | `npc/` 缓存模块、探索模型工具 | 性能计数器架构、`cachesim` 设计空间探索、指令缓存 `icache`、形式化验证、AXI 突发传输（Burst）、缓存一致性 `fence.i` | `Designs/05-memory-hierarchy/` |

## 3. 全局地址空间与接口契约（随阶段补齐）

| 区域 | 地址范围 | 适用环境 | 说明 |
| --- | --- | --- | --- |
| 物理内存基址（独立仿真） | `0x8000_0000 ~ 0x87ff_ffff` | NEMU / NPC 独立环境 | 默认复位 PC 为 `0x8000_0000`，128 MiB 线性内存模型 |
| MROM / Flash / PSRAM / SDRAM / 外设 | 待 C5 接入 `ysyxSoC` 时按实测契约登记 | NPC + ysyxSoC 环境 | SoC 模式下复位取指与二级加载映射在此同步维护 |

## 4. 里程碑量化演进总账

每次完成关键架构节点后追加一行，记录功能状态、性能指标（周期数、IPC、基准分数）与硬件综合指标（频率、面积）：

| 日期 | 里程碑 | 架构形态（NEMU / NPC） | 验证覆盖 | IPC / 基准表现 | 综合频率 / 面积（PPA） | 关联专题 |
| --- | --- | --- | --- | --- | --- | --- |
| 2026-11-28 | 初始基线 | `NEMU` 内置 4 指令（`auipc/sb/lbu/ebreak`）；`NPC` 初始空骨架 | `HIT GOOD TRAP` 环境冒烟通过 | — | — | 路径 B 起点：待入 D2（PA1） |
| 2026-11-30 | D2 / PA1（参考工程初稿 `fc97f94`） | `NEMU` SDB 交互调试器、完整 BNF + 单目消歧表达式引擎、32 槽静态池监视点与 `CONFIG_WATCHPOINT` | `check-pa1.sh` 29/29 通过；`gen-expr` 10,000 随机表达式 0 误差；`mutate-pa1.sh` 6/6 变异拦截 | 万级随机生成+求值对账 `~20.0 s` | — | [01-nemu-sdb-and-watchpoint](Designs/01-sim-infra/01-nemu-sdb-and-watchpoint/design.md) |
| 2026-12-06 | D2 / PA1（正式工程定稿 `e502583`） | 正式仓 `ysyx-workbench/nemu` 完成 SDB（`q`/`si`/`info r/w`/`x`/`p`/`w`/`d`）、`tokens[65536]` + 短路 `&&` + 单目 `-`/`*`、32 槽头插静态池监视点、`CONFIG_WATCHPOINT` 与 `Makefile count`（9 文件 `+636/-44`） | `gen-expr` 100/100 差分 0 误差；`CONFIG_WATCHPOINT=y/n` 双态零警告编包；`w *0x80000010` 捕获 `sb` 改写、`w $pc` 跨 `ebreak` 保持 `NEMU_END`；`make count` `5,397` 总行 / `4,655` 非空行 | 编译与正负向回归全绿 | — | [01-nemu-sdb-and-watchpoint](Designs/01-sim-infra/01-nemu-sdb-and-watchpoint/design.md) |
