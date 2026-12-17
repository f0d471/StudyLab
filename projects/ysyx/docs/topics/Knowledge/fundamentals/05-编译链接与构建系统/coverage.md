# 05-编译链接与构建系统：原始资料覆盖审查

    首次审查    2026-12-13
    本轮复核    2026-12-18
    学科定位    研究源码如何经编译驱动、前端、中端优化、后端代码生成、汇编器、链接器、装载器与构建系统
                （GNU Make / Kconfig）转化为可运行二进制镜像，覆盖 GCC/Binutils 工具链、ELF 格式与链接脚本
    实测基准    WSL2 沙箱 Ubuntu 26.04 LTS、gcc 15.2.0、riscv64-linux-gnu-gcc 15.2.0、GNU Binutils 2.46、GNU Make 4.4.1

## 1 已归档原始资料清单

| 资料编号 | 归档路径 | 版本与规模 | 说明 |
| --- | --- | --- | --- |
| GCC15 | `docs/sources/gcc-manual-15.2/` | GCC 15.2.0 手册 8 页（Overall / Preprocessor / Directory / Warning / Debugging / Optimize / Instrumentation / Link） | 登记于 `gcc-manual-source.json` |
| BINU | `docs/sources/binutils-manual/` | GNU Binutils 手册 3 页（`nm`、`objdump`、`readelf`） | 登记于 `binutils-manual-source.json` |
| GLIBC | `docs/sources/glibc-2.43/` | glibc 2.43 启动与动态链接源码节选 8 文件（`libc-start.c`、`start.S`、`dl-init.c`、`dl-machine.h` 等） | 登记于 `glibc-source.json` |
| LINUX | `docs/sources/linux-6.6/fs/binfmt_elf.c` | Linux v6.6 ELF 装载器源码（58 KB） | 登记于 `linux-source.json` |
| PSABI | `docs/sources/riscv/riscv-abi.pdf` | RISC-V ABIs Specification v1.0（ELF 与链接器松弛条款 5–9） | 与 `06-指令集与计算机体系结构` 交叉覆盖 |

## 2 GCC 15.2 / Binutils / ELF 与装载器资料覆盖审查

| 原始资料与章节 | 原始资料主题 | 本仓落点 | 覆盖状态 | 核查与实测说明 |
| --- | --- | --- | --- | --- |
| GCC15 Overall Options | 驱动进程链（`cc1`/`as`/`collect2`）、停点 `-E/-S/-c`、`--save-temps`、`-v` | [00-GCC与Binutils选项及Sanitizer全景](00-GCC与Binutils选项及Sanitizer全景.md) | 已消化入正文 | 50 PASS 实测覆盖进程链与 Ubuntu 默认加固旗标差异 |
| GCC15 Preprocessor & Directory Options | `-I`/`-D`/`-U`/`-no-integrated-cpp`、头文件搜索顺序与 `-L`/`-l` | [00-GCC与Binutils选项及Sanitizer全景](00-GCC与Binutils选项及Sanitizer全景.md)、教程 D/01 第 01 章 | 已消化入正文 | `-I` 截胡顺序与预定义宏计数（414/436）已实测 |
| GCC15 Warning Options | 警告分级阶梯（默认/`-Wall`/`-Wextra`/`-Wconversion`/`-Wpedantic`/`-Werror`） | [00-GCC与Binutils选项及Sanitizer全景](00-GCC与Binutils选项及Sanitizer全景.md) | 已消化入正文 | `-Q --help=warnings` 精确计数 116/170/190/197 与覆盖差实测 |
| GCC15 Optimize Options | `-O0/-Og/-O1/-O2/-O3/-Os/-Ofast` 优化档位与 pass 体系 | 教程 D/01 第 01 章、第 02 章 | 已消化入正文 | 实测 7 档 pass 计数、GIMPLE/SSA/PHI 汇合、向量化与运行耗时 |
| GCC15 Debugging Options | `-g`/`-g0`/`-g1`/`-g3` 与 `.loc`/`.file` 调试指令 | [00-GCC与Binutils选项及Sanitizer全景](00-GCC与Binutils选项及Sanitizer全景.md)、`07-程序调试与分析` | 已消化入正文 | 选项计数在本篇实测；DWARF 内部结构归 `07-程序调试与分析` 深化 |
| GCC15 Instrumentation Options | `-fsanitize=address,undefined` 选项族与运行时库链接机制 | [00-GCC与Binutils选项及Sanitizer全景](00-GCC与Binutils选项及Sanitizer全景.md)（选项与链接）、`07-程序调试与分析`（原理） | 已消化入正文 | 已实测 `--no-as-needed` 与 `libasan_preinit.o`；Sanitizer 影子内存/插桩深层原理归 `07` |
| GCC15 Link Options & RISC-V Options | `-static`/`-shared`/`-pie`/`-T` 链接脚本、`-march`/`-mabi`/`-mcmodel` 交叉选项 | 教程 D/01 第 02 章、规划专题：链接脚本与交叉编译工具链 | 已立索引待深入 | 静态/动态链接与 `-march/-mabi` 已有基础实测；链接脚本（`.ld`）与 RISC-V 专用选项在 D3/C1 补齐 |
| BINU `nm` / `objdump` / `readelf` | 符号表三视图、`strip` 三重效应、反汇编与重定位检视 | [00-GCC与Binutils选项及Sanitizer全景](00-GCC与Binutils选项及Sanitizer全景.md)、教程 D/01 第 02 章 | 已消化入正文 | 已实测符号三视图与重定位对比；`objdump -M no-aliases` 与裸二进制反汇编在 D3 补强 |
| GLIBC + LINUX `binfmt_elf.c` | `execve` 装载、初始栈（`argc`/`argv`/`envp`/`auxv`）、`crt*.o`、`_start -> main -> exit_group` | 教程 D/01 第 02 章 | 已消化入正文 | 226 PASS 实测覆盖启动与退出全链；独立 ELF 格式与动态链接器深拆归入 C1 专题 |
| PSABI Ch.5–9 (ELF & Relaxation) | 代码模型（`medlow`/`medany`）、ELF 节/段/重定位类型、链接器松弛（Call/GP/LUI） | 教程 D/01 第 02 章（部分）、规划专题：ELF 格式、重定位与链接脚本 | 已立索引待深入 | 已实测 `R_RISCV_CALL_PLT` 松弛；完整重定位计算与链接脚本在 C1 展开 |
| GNU Make Manual & Linux Kconfig | Make 变量求值（`=`/`:=`/`?=`）、隐式规则、依赖追踪与增量构建；Kconfig 配置树与 `autoconf.h` | 规划专题：GNU Make 与 Kconfig 构建系统 | 已立索引待深入 | D3 立项单已登记；归档原始手册后在 D3 阶段优先开篇 |

### D1 新实验的覆盖边界

大类仍有未讲内容时保留待深入状态。下表列出可以单独复核的子项。

| 依据 | 子问题 | 正文 | 证据范围 |
| --- | --- | --- | --- |
| ELF gABI §7.1 | PT_LOAD 段内地址换算 | [手工定位 ELF 中的变量](01-手工定位ELF中的变量.md) | ELF64 小端非 PIE 的文件初值和段尾补零已验证，重定位加载与自定义脚本另列。 |
| GNU Make §4.14、GCC Preprocessor Options | 自动依赖与增量构建 | [重建依赖与静态库选择](02-重建依赖与静态库选择.md) §1–2 | 单头文件变化和未依赖对象复用已验证。Kconfig、递归工程尚未展开。 |
| GNU ld Options | 归档按需抽取 | 同篇 §3 | 两种输入顺序，单个归档。多库循环仅解释。 |

## 3 缺口汇总与后续补齐规划

1. **D3 阶段最先补齐（已写入 D3 立项单）**：**GNU Make 与 Kconfig 构建系统**（变量来源、递归构建、时间戳依赖、`menuconfig` 到 `autoconf.h` 与编译宏的完整链路），直接打通 NEMU 与 AM 的构建体系。
2. **D3/C1 阶段补齐**：**ELF 格式、重定位、链接脚本与裸机镜像装载**（覆盖 `ld` 链接脚本、VMA/LMA 分离、`medlow`/`medany` 代码模型、交叉工具链 RISC-V 选项与 `objcopy` 生成裸 `.bin`），直接服务于 AM 裸机运行与自制操作系统加载。
