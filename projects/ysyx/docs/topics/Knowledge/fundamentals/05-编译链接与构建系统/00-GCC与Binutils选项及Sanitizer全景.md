# 00 GCC 与 Binutils 选项及 Sanitizer 全景

    实验    labs/fundamentals/05-编译链接与构建系统/00-GCC与Binutils选项及Sanitizer全景/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，gcc 15.2.0，GNU Binutils 2.46
            本章命令输出均于 2026-12-10 在上述沙箱环境实测取得
    手册    GCC 15.2.0 官方手册选项族八页与 Binutils 官方手册 objdump/nm/readelf 三页
            （离线文本 docs/sources/gcc-manual-15.2/ 与 binutils-manual/，registry 登记）

---

**读前须知**：

- 读过 `D/01` 的 `01-预处理编译与优化边界`：编译四阶段的概念框架、`-I` 搜索顺序实验、优化档位与优化边界实验都在那里。本章给的是**选项全景表**与行为探针，不重做那些实验。
- 读过 `D/01` 的 `02-汇编链接与程序真起点`：crt 文件与启动链、`objdump -d` 的反汇编比对实验在那里。
- 读过 `07-程序调试与分析/04-Sanitizer插桩与运行时检测原理`：ASan 红区与影子内存的底层结构、LSan 泄漏盘点与 UBSan 能力边界在那里拆解。
- 读过 [00-整数类型、转换规则与不确定行为全目录](../04-C语言与程序语义/00-整数类型、转换规则与不确定行为全目录.md)：警告分级"看实现不按该不该"的实测与五级检测器矩阵在那里。

**这一篇在知识体系里的位置**：主线教程按需引选项，本篇把 GCC 与 Binutils 的**选项体系**做成查表手册：一条编译命令背后是哪几个进程、每个阶段怎么单独跑、警告怎么分级、`-g` 给了什么、`-fsanitize` 改了什么、Binutils 三工具各自从哪个视角看同一个目标文件。每族选项配一台实测探针，表格里的每个行为都有沙箱输出背书。

## 0 起点：三个现象

现象一。`gcc -v stage_probe.c -o stage` 的日志里，编译只开了**三个**进程：`cc1`、`as`、`collect2`。讲义里的"预处理、编译、汇编、链接"四阶段，物理上找不到第四个进程；预处理内建在 cc1 里，连 `-E` 单独预处理也是 cc1 换个模式再跑一遍，整条链上找不到独立的 `cpp`（第 1 节）。

现象二。同一份 `warn_probe.c`，`-Wall` 踩 1 条警告，加 `-Wextra` 变 2 条，再加 `-Wconversion` 变 3 条。`-Wall` 是一档精心挑过的子集；在 C 里它不含 `-Wsign-compare`，计数阶梯见第 3 节。

现象三。`strip` 之后，`nm` 直接报 `no symbols`，可 `objdump -d` 照样把 `.text` 反汇编出来，`readelf -h` 照样完整。符号表和段信息是两套独立的记录（第 6 节）。

本章按顺序回答六个问题：

1. 一条 gcc 命令背后是哪几个进程，四阶段怎么落盘查看（第 1 节）？
2. 选项按阶段怎么分组，`-E/-S/-c` 各停在哪一步，`-I/-L/-l` 差在哪（第 2 节）？
3. 警告系统怎么分级，`-Wall/-Wextra/-Wconversion` 的覆盖差实测多大（第 3 节）？
4. `-g` 系列往汇编里塞了什么，`-g3` 多出的那条 `.file` 是什么（第 4 节）？
5. `-fsanitize` 选项改了编译行也改了链接行，运行时库是怎么被拉进来的（第 5 节）？
6. nm、objdump -t、readelf -s 三张符号视图差在哪，strip 到底动了什么（第 6 节）？

**实验进入方式**：在 Workspace 根目录启动沙箱，进入本章实验目录运行 `check.sh`，即可把全文用到的产物全部生成到 `build/` 下：

```powershell
& .\Tools\wsl-sandbox\sandbox.ps1 -Action Shell -Project ysyx
cd /workspace/docs/topics/Knowledge/labs/fundamentals/05-编译链接与构建系统/00-GCC与Binutils选项及Sanitizer全景
./check.sh
```

## 1 编译四阶段：一条命令背后的进程链

`gcc -v` 把它实际调用的每个进程打在标准错误上。一行 printf 的编译，全链摘出来是这样：

| 阶段 | 实际进程 | 输入 | 输出 | 本章实证 |
| --- | --- | --- | --- | --- |
| 预处理 + 编译 | `/usr/libexec/gcc/x86_64-linux-gnu/15/cc1` | `stage_probe.c` | `/tmp/ccXXXX.s` | `-v` 日志 cc1 行 |
| 汇编 | `/usr/bin/x86_64-linux-gnu-as` | 临时 `.s` | 临时 `.o` | 日志 as 行（GNU assembler 2.46） |
| 链接 | `/usr/libexec/.../collect2`（再调 `ld`） | 临时 `.o` + crt 件 + 库 | `build/stage` | 日志 collect2 行 |

![一条 gcc 命令背后的进程链](fig/00-编译四阶段的进程链.svg)

两个值得停一下的细节。第一，**预处理在 cc1 里面**：cc1 一条命令同时吃 `.c` 吐 `.s`；`-E` 时 gcc 还是只调 cc1，以预处理模式单独跑一遍（手册 Preprocessor Options 一节的 -no-integrated-cpp 条写明：预处理默认与词法分析集成，拆开跑也是 cc1 跑两次）。讲义按概念分四阶段，进程链只有三跳。第二，链接行里排着 `Scrt1.o crti.o crtbeginS.o ... crtendS.o crtn.o` 一串 crt 件和 `-lgcc -lgcc_s -lc`，这行的解剖在 `D/01` 02 章第 2.4 节做过，这里只提醒它在 `-v` 日志里看得到。

这一行 cc1 参数里还混进了几个你没写的选项：`-fstack-protector-strong`、`-Wformat -Wformat-security`、`-fcf-protection`、`-fzero-init-padding-bits=all`。这是 Ubuntu 发行版给 gcc 打的默认加固补丁，不是上游 gcc.gnu.org 的行为。**对照手册读实测时要记住发行版差异**：上游未默认启用的选项，发行版补丁可能默认开启。

`--save-temps` 把每个阶段的中间件落盘，一次拿到三样：

```text
stage_st-stage_probe.i    预处理后的翻译单元
stage_st-stage_probe.s    汇编文件
stage_st-stage_probe.o    目标文件
```

文件名带 `stage_st-` 前缀是 `-dumpdir` 的产物（输出名派生）。`.i` 里能看到头文件展开后的完整翻译单元，`.s` 里能数 `.loc` 调试指令（第 4 节的计数就用它）。

## 2 选项总表：按"停在哪一步"分组

GCC 选项的第一分法是**停在哪**（手册 Overall Options 一节）：

| 选项 | 停在哪一步 | 产物 | 典型用途 |
| --- | --- | --- | --- |
| `-E` | 预处理 | 展开后的翻译单元（默认 stdout） | 查宏展开、头文件冲突；cc1 以预处理模式单独跑 |
| `-S` | 编译 | `.s` 汇编文件 | 看代码生成结果（`D/01` 01 章的 SSA 与优化实验全用它） |
| `-c` | 汇编 | `.o` 目标文件 | 只编不链，库与模块化构建的基本件 |
| 无 | 全程 | 可执行文件 | 默认；四阶段一气呵成 |
| `-o file` | 不单独停步 | 指定输出名 | 与上面任意档组合 |
| `--save-temps` | 不单独停步 | 全部中间件落盘 | 教学与排查（第 1 节实测） |
| `-v` | 不单独停步 | 进程链与搜索路径日志 | 看链上每个进程的真实参数 |

第二分法是**作用在哪一侧**：`-I` 是编译期头文件搜索目录，`-L` 是链接期库搜索目录，`-l` 是链接期拉入的库名。`-I` 的搜索顺序实验在 `D/01` 01 章第 1.2 节（fake_inc 截胡实测）；三者的常见错误是把 `-L` 写成 `-l` 或把 `-I` 用于链接期，报错形态分别是"找不到头文件"与"找不到 -l 引用"。

## 3 警告系统：阶梯与覆盖差

警告档位是**子集叠加**关系。用 `-Q --help=warnings` 能把每个档位实际启用的警告逐项列出（`[enabled]/[disabled]` 标记），本机计数：

| 档位 | 启用项数 | 禁用项数 |
| --- | --- | --- |
| 默认 | 116 | 144 |
| `-Wall` | 170 | 95 |
| `-Wall -Wextra` | 190 | 75 |
| `-Wall -Wextra -Wconversion -Wpedantic` | 197 | 68 |

计数随版本变（这是 gcc 15.2.0 的数字），但阶梯形状不变：`-Wall` 是挑过的子集，`-Wextra` 往上加约 20 项，`-Wconversion -Wpedantic` 再加 7 项。

计数只是骨架，覆盖差要看实测。`warn_probe.c` 三个函数各踩一类，三档跑下来：

| 警告 | 触发点 | 默认 | -Wall | -Wextra | -Wconversion |
| --- | --- | --- | --- | --- | --- |
| `-Wunused-variable`（静态未用变量） | `static int unused_var` | 否 | 是 | 是 | 是 |
| `-Wsign-compare`（有符号无符号混比） | `a < b`，int 对 unsigned | 否 | **否** | 是 | 是 |
| `-Wconversion`（隐式窄化） | `short t = x * 1000` | 否 | 否 | 否 | 是 |

表里有两处值得注意。其一，`-Wall` 档只踩 1 条：静态未用变量在 `-Wall` 里，**有符号无符号混比不在**：`-Wsign-compare` 属于 `-Wextra`，这是 C 的分组；C++ 的 `-Wall` 含它，跨语言照搬旗标会得出错误结论。其二，`-Wconversion` 是唯一抓隐式窄化的档（f05/00 第 2 节的窄化警告全靠它），日常工程建议 `-Wall -Wextra` 起步、新代码加 `-Wconversion`。

两个纪律性提醒，实测见 f05/00：显式 cast 不触发 `-Wconversion`（窄化责任随显式 cast 转给作者）；警告分级看实现的分类不按"该不该"（常量 300 装不进 unsigned char 报 `-Woverflow`，200 装不进 signed char 却报 `-Wconversion`）。

## 4 -g 系列：调试信息的档位

`-g` 往汇编里塞 DWARF 调试指令（DWARF 是 ELF 生态通用的调试信息格式），`-S` 产物一数便知：

| 档位 | `.loc` 行数 | `.file` 行数 | 语义 |
| --- | --- | --- | --- |
| `-g0` | 0 | 1 | 无调试信息（那条 `.file` 是源文件名的常规声明，不是调试） |
| `-g`（即 `-g2`） | 8 | 3 | 行号表：报错能指到源文件行号（`D/02` 03 章的 ASan 报告靠它） |
| `-g3` | 8 | **4** | 在 -g 之上加宏信息节，多出的 `.file` 条目就是它 |

`.loc` 是行号映射（生成的每段汇编对应源码哪一行），`-g` 一开就有 8 条；`-g3` 的额外价值是**宏展开可查**（gdb 里 `info macro` 能看到 `ANSWER` 是 42）。没有 `-g` 的二进制照样跑，只是调试器与 Sanitizer 报告退化成纯地址。

## 5 Sanitizer 全景：-fsanitize 的选项体系

`-fsanitize=` 是一个选项族，逗号并列多个检查器。常用子项与归属：

| 子项 | 抓什么 | 首查手段 | 本章姐妹篇 |
| --- | --- | --- | --- |
| `address` | 越界、悬垂、非法释放（红区与影子内存结构归 `D/01` 03 章第 6.3 节） | ASan 报告 | `D/02` 03 章第 3 节（报告解读与开销） |
| `undefined` | 整数溢出、移位越界、除零等一族（`float-cast-overflow` 与 `float-divide-by-zero` 不随它打包，需单独列出） | UBSan `runtime error` | f05/00 第 8 节（逐项检测矩阵） |
| `leak` | 堆泄漏盘点（LSan） | ASan 退出报告 | `D/02` 03 章第 3.2 节 |
| `pointer-overflow` | 指针算术回绕 | UBSan 报告 | f05/00 第 7 节条目表 |
| `integer-divide-by-zero`、`shift` 等 | `undefined` 的单项拆分 | 同上 | 手册 Instrumentation 一节全表 |

选项同时改**两行命令**。`-v -fsanitize=address,undefined` 的链接行里多出三样：`libasan_preinit.o`（ASan 的预初始化对象）、`-lasan` 与 `-lubsan` 两个运行时库，而且这两库被 `--push-state --no-as-needed ... --pop-state` 包着。包裹是必要的：默认的 `--as-needed` 会把"没有被引用到的库"从链接里丢掉，而 ASan 的符号插入靠的就是这层库，不能丢。自己手工拼链接命令时丢了这个包裹，是 Sanitizer 构建静默失效的经典原因。

运行期行为由环境变量调：`halt_on_error` 的默认值两家不同，UBSan 与 TSan 默认 0（报告后继续跑），ASan 默认 1（当场中止），可用 `ASAN_OPTIONS=halt_on_error=0` 反转；`detect_leaks=1` 是 LSan 开关；`UBSAN_OPTIONS=print_stacktrace=1` 给报告加回溯。f05/00 第 8 节矩阵里"UBSan 默认不停机"的口径就出自这里。开销口径与工程开关落点归 `D/02` 03 章第 3.2 节。

## 6 Binutils 三工具：符号的三张视图

`sym_probe.c` 故意放了四种符号：全局函数 `exported`、静态函数 `hidden`、全局变量 `global_used`、静态变量 `static_used`。三个工具看同一个可执行文件：

| 符号 | nm | objdump -t | readelf -s（.symtab） |
| --- | --- | --- | --- |
| `exported`（全局函数） | `T exported` | `g F .text` 大小 0x18 | `FUNC GLOBAL DEFAULT 14` size 24 |
| `hidden`（静态函数） | `t hidden` | `l F .text` 大小 0x10 | `FUNC LOCAL DEFAULT 14` size 16 |
| `global_used`（全局变量） | `D global_used` | `g O .data` | `OBJECT GLOBAL DEFAULT 25` size 4 |
| `static_used`（静态变量） | `d static_used` | `l O .data` | `OBJECT LOCAL DEFAULT 25` size 4 |

三张视图的分工：**nm 是一字母速查视图**（地址 + 一字母类型，`T/t` 文本符号、`D/d` 数据、`U` 未定义引用），大小排序用 `nm -S --size-sort`；**objdump -t 按节组织**，每个符号带所属节（`.text/.data`）与定义它的源文件（`sym_probe.c` 的 `df *ABS*` 条目）；**readelf -s 是原生格式**，直接列 `.dynsym`（动态符号表 7 条，除 0 号空项全是外部导入：libc 接口与运行时弱桩）与 `.symtab`（完整符号表，41 条），Type/Bind/Vis/Ndx 四列是链接器视角的原始字段。`D/01` 02 章的重定位实验用的就是这套字段。

`strip` 的三重效应，实测：

| 检查 | strip 前 | strip 后 |
| --- | --- | --- |
| `nm` | 列出 35 个符号 | 报 `no symbols` |
| `readelf -h` | ELF 头完整（DYN：地址无关可执行文件 PIE，`D/01` 02 章第 2.4 节有现成解释） | **仍在**，但节头表缩短（摘掉的节不再占节头条目） |
| `objdump -d` | 带函数名标签的反汇编 | 照样反汇编，标签退化成 `<.text>` |

结论：strip 只摘**符号表**（.symtab），段头表与节内容都在，所以反汇编与调试器的裸地址视图照常工作，只是名字没了。发布版去符号、调试版留符号，同一条链上两份产物；地址形式断点（如 `D/02` 03 章的 `break *compute`）不依赖符号名，原理同此。

### 为什么 nm 已经看见 total，还要查重定位

在[D1 的三文件实验](../../tutorials/D/01-从C到二进制/05-从源文件追到同一个运行对象.md)中，先看 main.o 与 calc.o 的 U，再看 data.o 的 D。前两项说明这两个目标文件有尚未定义的引用，后一项给出初始化数据的定义。光靠这三个字母还不能回答哪一条指令要用它。

在 calc.o 的 `readelf -rW` 输出里选择作用于代码的重定位节，把条目偏移和 `objdump -dr calc.o` 中的位移字段对齐。若只用 grep 搜名字，调试信息中引用 total 的条目也可能命中。接着看最终可执行文件，用指令末尾的地址加上符号扩展后的 RIP 相对位移，核对所得地址是否等于最终符号值。静态链接时处理完的重定位不必留在运行时动态重定位表。

还剩一个问题。符号的值在可重定位文件、链接映像和运行进程中可能处于不同坐标系。需要核对初值时继续读[段表与文件偏移](01-手工定位ELF中的变量.md)，怀疑看到旧版本则从[依赖重建](02-重建依赖与静态库选择.md)查起。

## 7 已知的坑

- **cc1 里面才有预处理**。整条链上没有独立 cpp 进程；要单独看预处理结果用 `-E`，cc1 以预处理模式单独跑一遍。
- **发行版旗标混进默认链**。`-v` 日志里 `-fstack-protector-strong -fcf-protection` 等是 Ubuntu 补丁给的默认，上游 gcc 未默认启用；对照手册读实测要分清两边。
- **`-Wall` 的集合在 C 与 C++ 不同**。`-Wsign-compare` 在 C 归 `-Wextra`、在 C++ 归 `-Wall`；跨语言项目别照搬同一组旗标。
- **`-Q --help=warnings` 的计数是版本属性**。116/170/190/197 是 gcc 15.2.0 的数字，升级即变；比阶梯形状，不背具体数字。
- **手工拼链接命令时丢 Sanitizer 运行时库**。默认 `--as-needed` 会丢"没被引用"的库，gcc 用 `--no-as-needed` 包裹保护 `-lasan -lubsan`；自己拼命令丢了包裹，Sanitizer 静默失效。
- **strip 摘的是符号表不是段**。去符号二进制的地址断点、反汇编照常工作；找符号名才需要调试版。

## 8 依据

手册原文（离线文本在 `docs/sources/`，registry 登记 `gcc-manual-source.json` 与 `binutils-manual-source.json`）：

| 结论 / 现象 | 对应小节 | 依据出处与沙箱实测命令 |
| --- | --- | --- |
| 输出类型选项（-E/-S/-c）与总览选项语义 | 2 | GCC 手册 Overall Options（Overall-Options.txt，§3.2 起，第 7 行） |
| 头文件搜索目录选项 | 2 | GCC 手册 Directory Options（Directory-Options.txt）；搜索顺序实验归 `D/01` 01 章第 1.2 节 |
| 警告选项全集与 -Wall/-Wextra 归属 | 3 | GCC 手册 Warning Options（Warning-Options.txt，§3.9 起）；`gcc -Q --help=warnings` 各档计数（`build/warn_*.txt`） |
| 三档实测覆盖差 | 3 | `gcc -Wall[-Wextra][-Wconversion] -c warn_probe.c`（`build/wp_*.log`） |
| 显式 cast 不触发 -Wconversion、警告分级看实现 | 3 | f05/00 第 2 节实测（`labs/fundamentals/04-C语言与程序语义/00-整数类型、转换规则与不确定行为全目录/`） |
| -g 档位与调试指令 | 4 | GCC 手册 Debugging Options（Debugging-Options.txt）；`-S` 产物 `.loc/.file` 计数（`build/dbg_g*.s`） |
| -fsanitize 子项与 address 语义 | 5 | GCC 手册 Program Instrumentation Options（Instrumentation-Options.txt，§3.13 起，-fsanitize=address 段 408 行起） |
| 链接行三样增量与 --no-as-needed 包裹 | 5 | `gcc -v -fsanitize=address,undefined sym_probe.c`（`build/sym_san_v.log`） |
| ASan/UBSan 报告解读与运行期选项行为 | 5 | 归 `D/02` 03 章第 3 节（红区/影子结构归 `D/01` 03 章第 6.3 节）；检测矩阵归 f05/00 第 8 节 |
| nm 一字母类型与 -S --size-sort | 6 | Binutils 手册 nm（nm.txt，第 7 行起）；`build/sym` 的 nm 输出 |
| objdump -t 按节组织与源文件条目 | 6 | Binutils 手册 objdump（objdump.txt，第 7 行起）；`objdump -t build/sym` |
| readelf -s 原生符号表结构 | 6 | Binutils 手册 readelf（readelf.txt，第 7 行起）；`.dynsym` 7 条与 `.symtab` 41 条实测 |
| strip 三重效应 | 6 | `strip` 后 `nm`/`readelf -h`/`objdump -d` 对照（`build/sym_stripped`） |
| crt 件与链接行解剖 | 1 | 归 `D/01` 02 章第 2.4 节 |
| `-E` 时仍是 cc1、日志无独立 cpp | 1 | 手册 Preprocessor Options 一节 -no-integrated-cpp 条（Preprocessor-Options.txt 550–559 行）；`gcc -v -E` 实测（`build/stage_e_v.log`） |

实测环境与工具版本：gcc 15.2.0、GNU Binutils 2.46（Ubuntu 26.04 沙箱）。全部工件在实验目录 `build/` 下，完整运行日志归档于 `cache/asset-scratch/`（`f0501-*.log`）。

伴读篇目：[01-C库函数解析](../04-C语言与程序语义/01-C库函数解析.md)（strtok/strtol/sscanf 等命令解析函数的契约与出错约定）、[00-GDB全景](../07-程序调试与分析/00-GDB全景.md)（配合 `-g` 与 Sanitizer 的现场排查）。
