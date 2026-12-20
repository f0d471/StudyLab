# ysyx-ref：讲义任务线的参考工程

本目录是沙箱项目 ysyx-ref，存放讲义任务线使用的参考工程 ysyx-workbench-ref。参考工程已并入 StudyLab 主仓统一跟踪纯源码，与 `projects/ysyx/ysyx-workbench`（独立仓库）物理隔离，不向正式工程写入任何内容。约定见 [学习与项目路线](../ysyx/docs/topics/Engineering/Todo/学习与项目路线.md) 的「讲义任务线」一节；E4 任务清单见 [E4-仿真与验证](../ysyx/docs/topics/Engineering/Todo/E4-仿真与验证.md) 的「讲义任务清单」节。

## 项目文件

| 项 | 值 |
| --- | --- |
| 状态 | 已完成 E4（T1-T9）、D2/PA1（`fc97f94`）、D3/PA2.1（`5b37d5f`）、D4/D5（`69b0a4d`）、D7（`60813b3`）、E5（`9356c3d`）、E6（`b1c0c48`、`426524d`）、D6（`0d1ae0e`）与 D8 `riscv32e-npc`（`d1bd74c`、盲审加固 `7e5b3ab`，`V01-V12` `21 OK / 0 BAD`、`T17` `D8_T17_FINAL_AUDIT PASS`）。 |
| 建立 | 2026-11-24 |
| 来源 | 正式工程 ysyx-workbench 的 master 分支，提交 0e7bd5b |
| 入口 | Tools/wsl-sandbox/sandbox.ps1 -Action Shell -Project ysyx-ref |
| 工程位置 | ysyx-workbench-ref/，沙箱内为 /workspace/ysyx-workbench-ref |

## 要解决什么

讲义要求落实到 ysyx-workbench 的内容有两类：让仿真、板卡和测试跑起来的管线，以及讲义写着"实现 X"的设计任务。本工程由 AI 把两类任务按讲义顺序各做一遍，用来提前排除管线风险，提供不依赖被测程序的判据，并在用户完成自己的实现之后作为对照。

## 前置条件

1. 平台卷已挂载，`sandbox.ps1 -Action Doctor -Project ysyx-ref` 通过。
2. Verilator 5.052 由平台只读共享，位置是 `/toolchains/verilator-5052`，已加入 PATH。其余工具是 WSL 系统包：git 2.53.0、GNU Make 4.4.1、g++ 15.2.0、Python 3.14、GTKWave、Icarus Verilog、OpenJDK 17。
3. 环境变量 YSYX_HOME、NEMU_HOME、AM_HOME、NPC_HOME、NVBOARD_HOME 由 project.json 注入，全部指向 `/workspace/ysyx-workbench-ref` 下的对应目录。
4. 沙箱默认不通网。需要新依赖时先从正式工程离线复制；确需联网时显式加 `-Network`。

## 来源版本

| 部件 | 来源 | 提交 |
| --- | --- | --- |
| ysyx-workbench-ref | 最初离线克隆自正式工程 `ysyx-workbench` master（`0e7bd5b`），演进至 `5b37d5f` 后移除内层 `.git` 并入 StudyLab 统一跟踪纯源码，并禁用参考工程 `Makefile` 中的 `git_commit` | 0e7bd5b -> 5b37d5f（并入 StudyLab） |
| nvboard | 本地克隆正式工程内的 NVBoard 仓库，克隆后删除 remote | b5f49b6 |
| nemu/tools/capstone/repo | 原样复制正式工程内的上游 Capstone 及其编译产物；该目录被 NEMU 的 .gitignore 挡在主仓之外 | 5.0.6（accf4df） |
| am-kernels | 本地离线独立克隆正式工程内的 am-kernels（`--no-hardlinks`），检出后删除 remote；由根 `.gitignore` 忽略 | ics2026（9c433f7） |

## 已验证范围（2026-11-24）

| 检查 | 结果 | 证据 |
| --- | --- | --- |
| Doctor | 通过，工作目录为 ysyx-workbench-ref | 命令只打印不落盘 |
| 项目内探查 | STUDYLAB_PROJECT 为 ysyx-ref；默认目录与环境变量全部指向 -ref 路径；git、make、g++、python3、verilator、gtkwave、iverilog 在位 | logs/ysyx-ref/studylab-ysyx-ref-20261124T153228-9b5853bb.json |
| bash init.sh npc | NPC_HOME 写入本项目 HOME 的 .bashrc | 同上 |
| NEMU 内置镜像 | HIT GOOD TRAP，4 条指令 | studylab-ysyx-ref-20261124T153938-3355035e |
| Verilator 官方示例 | 构建成功，输出 Hello World! | studylab-ysyx-ref-20261124T154155-7a5424df |
| NVBoard 上游示例 | 构建成功，Verilator 报告 8 个模块；无界面运行到 280 秒时限后被终止，日志无报错 | studylab-ysyx-ref-20261124T154300-d3c6887b；完整输出在 cache/nvboard-example.log |
| 追踪机制 | 参考工程的 tracer-ysyx 分支新增 4 条记录：compile NEMU 两条，run NEMU 一条，sim RTL 一条 | studylab-ysyx-ref-20261124T154918-248dd708 及此前两条 |
| 参考工程起点 | master 仍为 0e7bd5b，工作区干净，没有 remote；4 条追踪记录的内容树与 master 相同 | Windows 侧 git status 与 git log |

2026-11-24 建立参考工程时，正式工程在操作前后的对照值相同：master 为 0e7bd5b，tracer-ysyx 为 a02ec5a，未提交改动 5 行。参考工程整体占 136 MiB，其中 Capstone 约 123 MiB。

## E4 运行入口

在参考项目沙箱中，从 `ysyx-workbench-ref` 执行 `make -C npc e4-check`。此目标构建 Chisel RTL 和板卡程序，运行五项数电验收、Logisim 求和模型、sEMU 和逐指令差分，并核对预期失败。

- 首次配环境时，用 `-Network` 进入参考沙箱并运行 `make -C npc e4-tools` 和 `make -C npc e4-rtl`。工具放在参考项目缓存内，版本为 sbt 1.11.7、Chisel 7.16.0、Logisim Evolution 3.8.0。
- 在 `-Gui` 会话执行 `make -C npc e4-sim TOP=E4Cpu` 查看求和结果。其他顶层为 `E4Encoder`、`E4Alu`、`E4Shift`、`E4Keyboard`、`E4Vga`，可以加 `ARGS=--preview` 显示样例。

## PA1（D2 NEMU 简易调试器）运行入口

在参考项目沙箱中，从 `ysyx-workbench-ref` 执行：

- 正向全量验收（含 10,000 条随机无符号表达式差分）：`make -C nemu pa1-check`
- 负向变异与 Kconfig 启闭自检：`bash nemu/tests/pa1/mutate-pa1.sh`
- 代码行数增量统计：`make -C nemu count`

## PA2.1（D3 RV32IM 指令执行）运行入口

在参考项目沙箱中，从 `ysyx-workbench-ref` 执行：

- 36 组 `cpu-tests` 镜像构建（`riscv64-unknown-elf-gcc 14.2.0` + `-ffreestanding`）：`bash tools/cpu-images.sh --all`
- 显式批处理全量验收（78 项定向边界断言 + 33 正例 + `wrong` 预期失败 + 2 暂缓 + PA1 29 项回归）：`make -C nemu pa2-check`
- 8 项负向变异与框架假绿自检：`bash nemu/tests/pa2/mutate-pa2.sh`
- RV32IM + Zicsr 三清单指令覆盖审计：`python3 nemu/tests/pa2/coverage-audit.py`

## D4-D8 全链路验证与综合入口

在参考项目沙箱（`-Project ysyx-ref`）中，从 `/workspace/ysyx-workbench-ref` 执行：

- D4 ABI 对照与变异：`bash tests/d4-abi/check-d4.sh`
- D5 `klib` 三态验证与变异：`bash tests/klib-tests/check-d5.sh`、`bash tests/klib-tests/mutate-d5.sh`
- D7 追踪、Spike 差分与双构建：`bash nemu/tools/build-nemu-diff.sh`、`bash nemu/tools/build-nemu-so.sh`、`bash nemu/tests/pa2/check-d7.sh`、`bash nemu/tests/pa2/mutate-d7.sh`
- E5 `minirvEMU` 与 `e5-minirv`：`bash npc/tests/check-e5.sh`、`bash npc/tests/mutate-e5.sh`
- E6 `minirv-npc` MMIO 与基准：`bash npc/tests/check-e6.sh`、`bash npc/tests/check-e6-bench.sh`
- D6 综合边界、GLS、ALU 共享与 STA/PPA：`bash npc/synth/check-d6.sh minirv-npc`、`bash npc/synth/run-synth.sh riscv32e-npc`
- D8 `riscv32e-npc` 验收、变异与干净目录总审计：`bash npc/tests/check-d8-phase-a.sh`、`bash npc/tests/check-d8.sh`、`bash npc/tests/mutate-npc.sh`、`bash npc/tests/final-audit-d8.sh`

## 未完成与已知限制

1. `ysyx-ref` 已推进至 D8 `riscv32e-npc` 并通过 `T17` 干净目录总审计；PA2.5 完整 NEMU IOE 外设、E7 总线/SoC、E8 后端流片与 D9 及以后阶段属后续范围，不在本轮完成清单内。
2. `fceux-am` 源码目录已存在，但因缺乏 `.nes` ROM 且无头沙箱无 GPU/音频/X11，登记 `SKIP`；`riscv-tests` 中 `fence_i` 与 `ma_data` 按单周期无缓存与硬件非对齐拒收设计登记 `SKIP`。
3. E4（T1-T9）、D2（PA1，`fc97f94`）与 D3（PA2 阶段 1 RV32IM，`5b37d5f`）历史证据保留；D4-D8 四套参考工程初稿专题见 `projects/ysyx/docs/topics/Engineering/Designs/` 索引。
4. NVBoard、GTKWave 已在 Linux GUI 会话取证。Windows 端显示和学员现场操作属于后续现场复验。
5. Chisel 使用 sbt 构建，工具和依赖由参考沙箱管理。
6. nemu/src/isa/riscv64 在本工程是普通文件，内容为 riscv32。正式工程里它是指向 riscv32 的符号链接，创建符号链接需要管理员权限，本轮没有做。默认构建用 riscv32，不受影响；启用 RV64 之前要恢复链接。
7. tools/first-run.py 的 Verilator 部分写死了 ysyx 项目的工具链路径 /workspace/tools/verilator-5.052，在本项目只能用 --component nemu。Verilator 官方示例本轮用同等命令手动跑通。
8. 复制 Capstone 时，tests/libcapstone.so 原本是符号链接，在本工程是普通文件副本。NEMU 链接的是 repo/libcapstone.so.5，不受影响。
9. NVBoard 示例被 timeout 终止后，返回值这次是 0 而不是 124，原因没有查。
10. `ysyx-workbench-ref` 纯源码已并入 StudyLab 统一跟踪；`nvboard`、`am-kernels` 与 `nemu/tools/capstone/repo` 及各类构建产物仍由 `.gitignore` 排除在云端之外，更换环境后按上方「来源版本」表重新拉取或构建即可。
11. `navy-apps` 等后续讲义依赖尚未初始化，到用到的阶段再处理。
