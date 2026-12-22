# 系统总体架构与演进总览

本文是工程侧唯一的全局空间活文档，随核心模块落地同步更新，用来提供整套软硬件系统的鸟瞰地图、子系统边界、全局契约与量化性能/PPA 演进基线。各核心技术点的深度原理解析与研发过程见 [Designs/](Designs/) 下对应专题。

## 1. 全栈架构与软硬对偶视图

本项目采用「参考模拟器软件模型（NEMU）↔ 硬件微架构实现（NPC + ysyxSoC）」双层同构演进架构，上承 Abstract Machine（AM）裸机运行时与操作系统负载，下接指令级/访存级差分验证（DiffTest）与追踪基础设施（Trace）。

![测试镜像、NEMU 与规划中的 NPC 和差分接口](fig/01-system.svg)

图中硬件和差分接口为演进目标。正式 NEMU 已执行 RV32IM 阶段用例。当前装载地址 0x80000000，128 MiB PMEM，EBREAK 取 a0 传递结果。完整系统指令与设备不在这次验收内，执行边界见 [D3 立项单](Todo/D3-RISC-V指令集与NEMU执行.md)。

## 2. 子系统分域与代码地图

工程技术专题按子系统域归入 [Designs/](Designs/)，不绑定课程阶段编号：

| 子系统域 | 工程源码落点 | 核心职责 | 专题目录 |
| --- | --- | --- | --- |
| `01-sim-infra` | `nemu/src/monitor/`、`nemu/src/utils/`、`npc/csrc/` | 调试器 `sdb`、词法与递归下降表达式求值、监视点、`itrace/mtrace/ftrace/dtrace/etrace`、Verilator+Chisel 仿真桥、动态库 DiffTest 框架 | `Designs/01-sim-infra/` |
| `02-isa-and-runtime` | `nemu/src/isa/riscv32/`、`abstract-machine/`、`am-kernels/tests/cpu-tests/`、`rt-thread-am/` | RISC-V 指令集参考状态机、`klib` 基础库、AM 各抽象层（TRM/IOE/CTE）、ELF 加载与 Bootloader、RT-Thread 移植适配 | `Designs/02-isa-and-runtime/` |
| `03-core-pipeline` | `npc/` 处理器核源码 | 单周期/多周期数据通路、CSR 与精确异常、五级流水线切分、数据冒险转发与阻塞、控制冒险冲刷与分支预测、硬件乘除法器 | `Designs/03-core-pipeline/` |
| `04-bus-and-soc` | `npc/` 总线接口、`ysyxSoC/` | SimpleBus 到 AXI4-Lite/AXI4 协议实现、多主设备仲裁器、ysyxSoC 集成、SPI Flash/XIP、QPI PSRAM、SDRAM 控制器与 MMIO 外设 | `Designs/04-bus-and-soc/` |
| `05-memory-hierarchy` | `npc/` 缓存模块、探索模型工具 | 性能计数器架构、`cachesim` 设计空间探索、指令缓存 `icache`、形式化验证、AXI 突发传输（Burst）、缓存一致性 `fence.i` | `Designs/05-memory-hierarchy/` |

## 3. 全局地址空间与接口契约（随阶段补齐）

| 区域 | 地址范围 | 适用环境 | 说明 |
| --- | --- | --- | --- |
| 物理内存基址（独立仿真） | `0x8000_0000 ~ 0x87ff_ffff` | NEMU / NPC 独立环境 | 默认复位 PC 为 `0x8000_0000`，128 MiB 线性内存模型（`e5-minirv` 使用 `0x0000_0000` 基址） |
| NPC UART 串口（参考工程） | `0x1000_0000`（TX 数据）/ `0x1000_0004`（状态） | `ysyx-ref` NPC 独立仿真 | TX 写仅限 `mask=0x1` 且就绪；状态读支持 `--uart-seq` 与 PRNG |
| NPC 定时器（参考工程） | `0x2000_0000`（Lo）/ `0x2000_0004`（Hi） | `ysyx-ref` NPC 独立仿真 | 64 位只读微秒时钟（`mask=0xf`），支持 `host`/`cycle` 双模式 |
| MROM / Flash / PSRAM / SDRAM / 外设 | 待 C5 接入 `ysyxSoC` 时按实测契约登记 | NPC + ysyxSoC 环境 | SoC 模式下复位取指与二级加载映射在此同步维护 |

## 4. 里程碑量化演进总账

每次完成关键架构节点后追加一行，记录功能状态、性能指标（周期数、IPC、基准分数）与硬件综合指标（频率、面积）：

| 日期 | 里程碑 | 架构形态（NEMU / NPC） | 验证覆盖 | IPC / 基准表现 | 综合频率 / 面积（PPA） | 关联专题 |
| --- | --- | --- | --- | --- | --- | --- |
| 2026-11-28 | 初始基线 | `NEMU` 内置 4 指令（`auipc/sb/lbu/ebreak`）；`NPC` 初始空骨架 | `HIT GOOD TRAP` 环境冒烟通过 | — | — | 路径 B 起点：待入 D2（PA1） |
| 2026-11-30 | D2 / PA1（参考工程初稿 `fc97f94`） | `NEMU` SDB 交互调试器、完整 BNF + 单目消歧表达式引擎、32 槽静态池监视点与 `CONFIG_WATCHPOINT` | `check-pa1.sh` 29/29 通过；`gen-expr` 10,000 随机表达式 0 误差；`mutate-pa1.sh` 6/6 变异拦截 | 万级随机生成+求值对账 `~20.0 s` | — | [01-nemu-sdb-and-watchpoint](Designs/01-sim-infra/01-nemu-sdb-and-watchpoint/design.md) |
| 2026-12-06 | D2 / PA1（正式工程定稿 `e502583`） | 正式仓 `ysyx-workbench/nemu` 完成 SDB（`q`/`si`/`info r/w`/`x`/`p`/`w`/`d`）、`tokens[65536]` + 短路 `&&` + 单目 `-`/`*`、32 槽头插静态池监视点、`CONFIG_WATCHPOINT` 与 `Makefile count`（9 文件 `+636/-44`） | `gen-expr` 100/100 差分 0 误差；`CONFIG_WATCHPOINT=y/n` 双态零警告编包；`w *0x80000010` 捕获 `sb` 改写、`w $pc` 跨 `ebreak` 保持 `NEMU_END`；`make count` `5,397` 总行 / `4,655` 非空行 | 编译与正负向回归全绿 | — | [01-nemu-sdb-and-watchpoint](Designs/01-sim-infra/01-nemu-sdb-and-watchpoint/design.md) |
| 2026-12-20 | D3 / PA2 阶段 1 正式定稿 | `1826fda` 指令执行、`5bbb463` 反汇编与短路检查 | 33 GOOD、wrong BAD、2 延至 D5。34 份程序轨迹覆盖 41/46，边界程序 46/46 | 79,539 条客户指令，另测 420 条边界指令 | — | [RV32IM 设计](Designs/02-isa-and-runtime/01-rv32im-execution/design.md) · [实测](Designs/02-isa-and-runtime/01-rv32im-execution/devlog.md) |
| 2026-12-20 | D4-D5（参考工程初稿 `69b0a4d`、`b1c0c48`、`426524d`） | `ysyx-ref` `d4-abi` 夹具、AM/klib `string/stdio/stdlib` 与 RV32 freestanding `ramdisk_stdio` 垫片 | `check-d4.sh` 5/3/0；`check-d5.sh` 43/43（零 GLIBC 符号导入，36/36 `cpu-tests`）；`mutate-d5.sh` 6/6；`pa2-check` 42/0/0 | `d4-abi` O0 1,586 / O2 799 条；`klib-tests` 1,074,227 条 | - | [参考验收](Designs/reference-validation.md) |
| 2026-12-20 | D7（参考工程初稿 `60813b3`） | `ysyx-ref` 四维追踪（`itrace`/`iringbuf`/`mtrace`/`ftrace`）、`elf_sym`（ASan/UBSan）、Spike REF 与 `build-diff`/`build-so` 双构建隔离 | `check-d7.sh` 51/51（`47 PASS / 4 EXPECTED_FAIL / 0 FAIL`）；`mutate-d7.sh` 5/5 | 132B `CPU_state` ABI 与逐 Store RAM 回读校验 | - | [02-trace-and-difftest](Designs/01-sim-infra/02-trace-and-difftest/design.md) |
| 2026-12-20 | E5-E6（参考工程初稿 `9356c3d`、`b1c0c48`） | `ysyx-ref` `minirvEMU`、Chisel 单周期 `e5-minirv`/`minirv-npc`、`SimMemBridge.sv`、MMIO 门控与基准测试套件 | `check-e5.sh` 21/21；`mutate-e5.sh` 9/9；`check-e6.sh` 50/50；`rv32ui` 38/38；`archbench test` 6/6 | `dhrystone` 4.96M / `coremark` 35.98M / `microbench` 8.13M / `202.llama2` 60.78M 条 | `minirv-npc`: 3,745 cells, 6,124.118 `um^2`, `Fmax` 580.684 MHz, 1.9510 mW | [03-npc-sim-harness-and-devices](Designs/01-sim-infra/03-npc-sim-harness-and-devices/design.md) |
| 2026-12-20 | D6-D8（参考工程初稿 `0d1ae0e`、`d1bd74c`、`7e5b3ab`） | `ysyx-ref` `riscv32e-npc`、Yosys 6 阶段与 GLS、ALU 共享研究、`V01-V12` 变异、`T17` 总审计与盲审加固 | `d8-phase-a` 13/13；`d8-phase-b` 67/67；`rv32e_m/E` 37/37；`rv32ui` 38/38；`V01-V12` 21/21；`T17` `PASS` | `dhrystone` 497k（9.98x）/ `coremark` 1.60M（22.45x）/ `microbench` 531k（15.32x）/ `202.llama2` 2.85M（21.36x） | `riscv32e-npc`: 5,849 cells, 8,691.550 `um^2`, `Fmax` 535.031 MHz, 2.8650 mW | [01-rv32e-single-cycle-npc](Designs/03-core-pipeline/01-rv32e-single-cycle-npc/design.md) |
| 2026-12-23 | D5 正式工程 `10018bf`、`a8612c9` | AM 裸机运行时、klib、基础 FENCE、追踪返回检查 | 36 GOOD + wrong BAD，ISA 94，klib 6 项与 D3 6 项变异均检出 | 37 项共 86,625 条，edge 另计 420 条 | — | [设计](Designs/02-isa-and-runtime/02-am-runtime-and-klib/design.md) · [复验](Designs/02-isa-and-runtime/02-am-runtime-and-klib/devlog.md) |

## D3–D8 参考工程复验

`35c4533` 将宿主调试命令、表达式与 Trace 分开。单周期核仍由一个执行循环驱动。先冻结沿前请求，后核对沿后状态，MMIO 在参考侧独立解码。D4 的尾跳继承返回地址，D5 的两个旧挂起程序已经执行。D6 仅有综合、GLS、STA 与站点估算。D8 的判据和结果以[本次复验](Designs/reference-validation.md)为准，早期数据保留为阶段历史。正式工程与学习进度不随本次变化。
