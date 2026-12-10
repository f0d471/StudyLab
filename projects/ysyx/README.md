# YSYX 学习项目

本目录是 StudyLab 中的 RISC-V、组成原理与体系结构学习项目。主工程沿官方 OSCPU/ysyx-workbench 框架推进，二周目以讲义主线为准；资料结构与维护标准见 [docs README](docs/README.md)，学习记录（教程/基础/实验/工程文档）的组织见 [topics README](docs/topics/README.md)。

## 工程与资料

| 位置 | 用途 |
| --- | --- |
| ysyx-workbench/ | 新主工程；原 Main 于 2026-10-16 原地改名，保留 Git 与 tracer-ysyx |
| rt-thread-am/ | 讲义指定的 NJU-ProjectN/rt-thread-am，master 分支；与主工程并列的独立 Git 仓 |
| raw/ | 两份旧工程与原有历史，供查阅与复盘 |
| docs/ | 离线讲义、学习记录（topics/ 下的 Engineering 与 Knowledge）、来源登记与资料核对记录；入口见 [资料目录](docs/README.md) |
| tools/、cache/、logs/ | 专用工具、源码与构建缓存、迁移前原始证据 |

RT-Thread 来源与版本集中登记在 [rt-thread-source.json](docs/registry/rt-thread-source.json)。主工程初始来源见 [sources.json](ysyx-workbench/docs/sources.json)。独立 RTT 源码由自身 Git 管理，不纳入平台仓；无需再次运行主工程 init.sh 的 rt-thread 子命令。

## 当前进度

更新：2026-12-10。

- **fundamentals 07 章定稿，D1-D2 知识资产线全部收官（2026-12-10）**：[00-GDB全景](docs/topics/Knowledge/fundamentals/07-调试工具/00-GDB全景.md) 完成写作与独立审稿加两轮复核签收（首轮问题单 12 错 7 缺 8 风全量修复，复审 11 条与终验 1 格清零），覆盖 GDB 六命令族实测（断点/单步/监视点/栈帧/表达式/内存检查，含 watch 的 Old/New 成对输出与求值历史 $n）、starti 停在动态链接器、qemu gdbstub 加 gdb-multiarch 的 RV32 远程调试（断点、寄存器与内存读取、detach 全走 remote 协议）、x 命令读未初始化栈残渣的教学点、与 SDB 命令一一对照表。实验 `labs/fundamentals/07-调试工具/00-GDB全景/` 实测 `check.sh` `31 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` `6 OK / 0 BAD`。
- **fundamentals 06 章第二篇定稿（2026-12-10）**：[01-调用约定与psABI](docs/topics/Knowledge/fundamentals/06-RISC-V规范/01-调用约定与psABI.md) 完成写作与独立审稿加一轮复核签收（首轮问题单 8 错 3 缺 3 风全量修复，复审 4 条机械残留清零），覆盖寄存器保存责任三列实测（t/a 系被踩、s 系 callee 保全、坏 callee 静默损坏对照）、八参数寄存器用满后栈传参实测（sum10 十参数求和 55）、2×XLEN 寄存器对低位在小号寄存器、sp 16 字节对齐断言、返回值走 a0；psABI 七处条款锚点逐一对行。实验 `labs/fundamentals/06-RISC-V规范/01-调用约定与psABI/` 实测 `check.sh` `15 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` `7 OK / 0 BAD`。
- **fundamentals 06 章首篇定稿（2026-12-10）**：[00-RV32编程模型与指令编码](docs/topics/Knowledge/fundamentals/06-RISC-V规范/00-RV32编程模型与指令编码.md) 完成写作与独立审稿加两轮复核签收（首轮问题单 6 错 7 缺 3 风全量修复，复审 8 项与终验 2 项残余清零），覆盖 32 通用寄存器与硬连线零实测（累加退出码 240、写 x0 无效）、ABI 名表与反汇编混排、六种指令格式的字段切分（配图按真实位宽绘制）、手织机器码与合法汇编双路径对照（同字节判据）、rd 位段错位翻车实录（退出码 131 变 23，错位版构建与 qemu in_asm 转储固化为可复现判据）、B/J 立即数剪开重拼的行为验证（负偏移循环 + jal 链接 + 陷阱未踩）、死区机器码经 `-b binary` 绕过 mapping symbol 读回指令名、访存与指令双小端（`E=007856780113` 一行三证）、伪指令展开与 ecall 返回值覆盖 a0 的实测口径；配图一张（RV32I 六种指令格式，按真实位宽）。实验 `labs/fundamentals/06-RISC-V规范/00-RV32编程模型与指令编码/` 实测 `check.sh` `34 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` `11 OK / 0 BAD`。
- **fundamentals 05 章第三篇定稿（2026-12-10）**：[02-C库函数解析](docs/topics/Knowledge/fundamentals/05-C语言与编译工具链/02-C库函数解析.md) 完成写作与独立审稿加一轮定向复核签收（首轮问题单 6 错 10 缺 5 风全量修复，复审 4 残余清零），覆盖 SDB 前置六个库函数的契约与出错约定：strtok 的原串改写（逐字节实测）与静态状态不可重入（交错切分丢失实证）、strtol 三步检查（errno 置零/endptr 停点/ERANGE 钳位，含 0b 二进制与 atoi 无错误通道对比）、sscanf 返回值三态与 `%n` 记位（含 format 空白语义）、printf 转换说明表与 -Wformat 最早信号、readline 管道模式三态（含提示符走 stdout 实证）、getopt_long 五组实测（optind 精确值、未知选项与缺参的 '?' 通道、`--` 分界）；坑 6 条；man-pages 七页入库（[man-pages-source.json](docs/registry/man-pages-source.json)，printf(3) 复审纠错重抽）。实验 `labs/fundamentals/05-C语言与编译工具链/02-C库函数解析/` 实测 `check.sh` `58 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` `10 OK / 0 BAD`。
- **fundamentals 05 章第二篇定稿（2026-12-10）**：[01-GCC与Binutils选项及Sanitizer全景](docs/topics/Knowledge/fundamentals/05-C语言与编译工具链/01-GCC与Binutils选项及Sanitizer全景.md) 完成写作与独立审稿加一轮定向复核签收（首轮问题单 6 错 8 缺 5 风全量修复，复审 3 残余清零），覆盖编译四阶段的进程链（cc1/as/collect2 三进程；`-E` 也是 cc1 换预处理模式单跑，独立 cpp 不存在；Ubuntu 发行版默认加固旗标与上游差异辨析）、停点选项总表、警告分级阶梯（`-Q --help=warnings` 计数 116/170/190/197）与三档覆盖差实测（`-Wsign-compare` 在 C 归 `-Wextra`）、`-g` 档位的 `.loc`/`.file` 计数实测、`-fsanitize` 选项族与链接行运行时库（`libasan_preinit.o`/`-lasan`/`-lubsan` 与 `--no-as-needed` 包裹的必要性；`halt_on_error` 两家默认值相反）、nm/objdump -t/readelf -s 符号三视图与 strip 三重效应；配图一张（编译四阶段的进程链）。实验 `labs/fundamentals/05-C语言与编译工具链/01-GCC与Binutils选项及Sanitizer全景/` 实测 `check.sh` `50 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` `9 OK / 0 BAD`。同批入库 GCC 15.2 手册八页与 Binutils 手册 objdump/nm/readelf 三页离线文本，登记 [gcc-manual-source.json](docs/registry/gcc-manual-source.json) 与 [binutils-manual-source.json](docs/registry/binutils-manual-source.json)。
- **fundamentals 新标准首篇定稿（2026-12-10）**：[00-整数类型、转换规则与不确定行为全目录](docs/topics/Knowledge/fundamentals/05-C语言与编译工具链/00-整数类型、转换规则与不确定行为全目录.md) 完成写作与独立审稿加一轮定向复核签收（首轮问题单 18 错 6 缺 3 风全量修复，复审 4 残余定向复核清零），覆盖 `<limits.h>` 宽度契约与 C99/C11/C23 三版符号表示（C23 钉死补码）、编译期警告分级实况、整数提升 16 行实测与位阶排序、通常算术转换五步决策配 11 类型 121 行实测矩阵（LP64/ILP32 第五步分叉）、转换取值四规则（无符号取模/实现定义窄化/朝零截断/浮点转整越界）、6.5 逐运算符 UB 目录（含 gcc 把 `x / -1` 编译成取负的 UBSan 双报错现场）、附录 J.2 三版地形逐条点数（191/203/221 条）与整数相关条目对照表、五级检测器矩阵；配图一张（通常算术转换五步决策）。实验 `labs/fundamentals/05-C语言与编译工具链/00-整数类型、转换规则与不确定行为全目录/` 实测 `check.sh` `108 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` `11 OK / 0 BAD`。
- **D2 第三篇教程定稿（2026-12-10）**：[03-调试器机制：监视点、断点与Sanitizer](docs/topics/Knowledge/tutorials/D/02-简易调试器/03-调试器机制：监视点、断点与Sanitizer.md) 完成写作与独立审稿加三轮复核签收（各轮问题单全量修复，终验仅余一处依据表溯源口径已按归档日志修齐），覆盖软件断点的 int3 字节替换与摘除/重插机制（gdb 停机期 `x` 显示原始字节、运行中的 inferior 自读见 `cc`）、Intel SDM 口径的 INT3 前缀语义与中字节补丁实验、Fault/Error/Failure 三概念与 `fef_chain` 四变体（`-Wall` 警告 / `-Werror` 编译拒 / assert 拦截退出 134 / 修复后 0）、ASan 只读越界/野指针/UAF/泄漏四模式与 LSan 盘点、监视点两级检查体代价实测（纯比较 ratio 1.04 在噪声带、重求值 5.67 起显著）；配图一张（断点的字节替换）。实验 `labs/D/02-简易调试器/03-调试器机制：监视点、断点与Sanitizer/` 实测 `check.sh` `50 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` `11 OK / 0 BAD`。D2 主线三篇至此齐备，`fundamentals/05~07` 待按立项清单接续推进。
- **D2 第二篇教程定稿（2026-12-10）**：[02-词法正则与递归下降求值原理](docs/topics/Knowledge/tutorials/D/02-简易调试器/02-词法正则与递归下降求值原理.md) 完成写作、独立审稿与两轮复核签收（问题单 6 错 11 缺 4 风格全量修复），用独立的位运算小语法演示 POSIX 正则词法、括号三态判别、主运算符递归下降、减号单双目消歧与随机差分三方对照（两栈求值器 vs 宿主 gcc vs 递归下降，5000 例 0 失配、100 例 gcc 逐值一致）；配图一张（主运算符递归分裂）。实验 `labs/D/02-简易调试器/02-词法正则与递归下降求值原理/` 实测 `check.sh` `43 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` `12 OK / 0 BAD`。
- **D2 第一篇教程定稿（2026-12-10）**：[01-状态机视角与模拟器骨架](docs/topics/Knowledge/tutorials/D/02-简易调试器/01-状态机视角与模拟器骨架.md) 完成写作、两轮独立审稿与修复（问题单 9 错 15 缺 1 风格全量修复并复核通过），覆盖 TRM 最小部件、`(PC, R, M)` 状态机视角、Kconfig 配置链与 `IFDEF`/`MUXDEF` 四跳探针宏（含单跳反面教材）、客户机内存映射与越界保护、宿主/客户两套停机机制、`cpu_exec(-1)` 的 C99 裁定；配图两张（一次求和循环的状态转移、探针宏的四跳展开）。实验 `labs/D/02-简易调试器/01-状态机视角与模拟器骨架/` 实测 `check.sh` `52 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` `14 OK / 0 BAD`。

- **D1 第三篇教程定稿（2026-12-09）**：[03-C标准四类不确定行为与ABI](docs/topics/Knowledge/tutorials/D/01-从C到二进制/03-C标准四类不确定行为与ABI.md) 完成写作、两轮独立审稿与修复，覆盖四类行为分类（未指定、实现定义、区域特定、未定义）、副作用与序列点、C11 前序于关系、可观测行为契约、`f(i++, i++)` 与越界读和有符号溢出的实测表现、编译警告与 UBSan/ASan 的能力边界、RISC-V psABI 的数据模型、浮点 ABI 与 `e_flags` 合并规则；新增两张配图（[07-标准约束从强到弱](docs/topics/Knowledge/tutorials/D/01-从C到二进制/fig/07-标准约束从强到弱.svg)、[08-两次读i的去向](docs/topics/Knowledge/tutorials/D/01-从C到二进制/fig/08-两次读i的去向.svg)）。实验 `labs/D/01-从C到二进制/03-C标准四类不确定行为与ABI/` 实测 `check.sh` `160 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` `17 OK / 0 BAD`。D1 主线三篇至此齐备，D2 主线与 `fundamentals/05~06` 待按立项清单接续推进。
- **D1 第二篇教程定稿（2026-12-09）**：[02-汇编链接与程序真起点](docs/topics/Knowledge/tutorials/D/01-从C到二进制/02-汇编链接与程序真起点.md) 完成写作、独立审稿与复审修复，覆盖汇编编码与重定位项、符号解析与链接器松弛、crt 文件、静态与动态链接（PLT/GOT）、`execve` 到 `_start` 的内核与动态链接器路径、`main` 返回后的 `exit` 清理与 `exit_group`；新增三张配图（04 重定位填空与调用松弛、05 启动与退出调用链、06 进程初始栈布局）。实验 `labs/D/01-从C到二进制/02-汇编链接与程序真起点/` 实测 `check.sh` `226 PASS / 0 FAIL`、`mutate.sh` `17 OK / 0 BAD`。新登记 glibc 2.43 与 Linux v6.6 源码节选（[glibc-source.json](docs/registry/glibc-source.json)、[linux-source.json](docs/registry/linux-source.json)）。
- **D1-D2 知识资产线规范重塑与首篇重写定稿（2026-12-08）**：进一步升级 [Knowledge README](docs/topics/Knowledge/README.md) 与 [生产指南](docs/topics/Knowledge/生产指南.md)，确立“70% 平凡主干打透 + 30% 边界自然长出”、先动作后术语的清晰写作要求及新版出版级视觉制图规范（渲染 PNG 肉眼复检）；扩充 `D/01-从C到二进制/01-预处理编译与优化边界` 基础实验（新增 `prep_basic.c`、`demo_math.h`、`expr_ast.c`），废除旧文字框图并重绘三张结构演变图（[01-编译形态演变.svg](docs/topics/Knowledge/tutorials/D/01-从C到二进制/fig/01-编译形态演变.svg)、[02-控制流与SSA汇合.svg](docs/topics/Knowledge/tutorials/D/01-从C到二进制/fig/02-控制流与SSA汇合.svg)、[03-栈帧往返与寄存器直算.svg](docs/topics/Knowledge/tutorials/D/01-从C到二进制/fig/03-栈帧往返与寄存器直算.svg)）；首篇教程 [01-预处理编译与优化边界](docs/topics/Knowledge/tutorials/D/01-从C到二进制/01-预处理编译与优化边界.md) 完成彻底重写与二轮独立审稿（15 项问题全量修复），`check.sh` 实测 `69 PASS / 0 FAIL / 0 SKIP`、`mutate.sh` 实测 `8 OK / 0 BAD`。D1 后续篇目（`02-汇编链接与程序真起点`、`03-C标准四类不确定行为与ABI`）、D2 主线教程与 `fundamentals/05~06` 待按立项清单接续推进。
- **正式工程 D2 / PA1（NEMU 简易调试器）完工与定稿（2026-12-06）**：正式工程 `ysyx-workbench/nemu` 分 6 轮完成 PA1-T1~T7 全部代码并提交 `e502583`（9 个受控文件净增 `+636 / -44`）：修复 `cmd_q` 退出码；实现 `si`/`info r`/`x N EXPR`；建成 `tokens[65536]` POSIX 正则词法与递归下降求值器（`0x`、`$`/`$0`/`$pc`、`==`/`!=`/`&&` 短路、单目 `-` 与物理内存解引用 `*`）；实现双缓冲无符号随机生成器 `tools/gen-expr/gen-expr.c`；建成 32 槽静态池双链表监视点（`w`/`info w`/`d`）与 `CONFIG_WATCHPOINT` 开关及 `Makefile count`（实测 `src+include` `5,397` 总行 / `4,655` 非空行）。WSL 沙盒 `-Project ysyx` 终验：`gen-expr` `100/100 PASS (0 mismatches)`（`studylab-ysyx-20261205T224427-f2314577`）、`CONFIG_WATCHPOINT=y/n` 双态零警告编译与 `w $pc` 跨 `ebreak` 保持 `NEMU_END`（`224318-4f5580b6`）、`w *0x80000010` 精准捕获 `sb` 字节改写 `0xdeadbeef -> 0xdeadbe00`（`224022-44699dea`）。同日升级 [Designs 规范](docs/topics/Engineering/Designs/README.md) 并将专题 [01-nemu-sdb-and-watchpoint](docs/topics/Engineering/Designs/01-sim-infra/01-nemu-sdb-and-watchpoint/design.md) 及其研发纪实 [devlog.md](docs/topics/Engineering/Designs/01-sim-infra/01-nemu-sdb-and-watchpoint/devlog.md) 升格为「正式工程定稿」，同步更新 [Architecture.md](docs/topics/Engineering/Architecture.md) 与 [D1-D2 立项单](docs/topics/Engineering/Todo/D1-D2-编译链与NEMU调试器.md)。下一步正式工程进入 **路径 B 第二站 D3 / PA2.1（RV32I 指令集与 `cpu-tests`）**。

- 正式工程在 2026-11-25 已有 T1/T2 的本地提交 27af8f3、9c9505a。T1 实测 7/0，T2 已有 FST 和 sim RTL 追踪 f18f2d4。NEMU 已有 auipc、lbu、sb、ebreak；本轮参考工程工作未写入正式工程。
- E4 学习线历史记录（2026-11-28）：主工程的 T3 双控开关已构建，绑定为 SW2、SW3、LD2，追踪为 ee49c2c。学员确认 NVBoard GUI 表现符合预期。
- 主工程整理与范围定案（2026-11-28）：定下正式工程只做持续积累内容（`nemu`、`npc`、`abstract-machine` 等核心组件），不再手工做双控开关、流水灯、数电实验、sCPU/sEMU 等讲义一次性练习；提交 `a6a400e` 已将正式工程 `npc/` 恢复到 E4 前的 `eea14bd` 初始骨架，此前未提交练习归档于 Git stash `58bd862`。主工程推进起点定为 D2（PA1：NEMU 简易调试器），沿 D2 → D3 → D5 → D7 建成 NEMU 与 AM/klib 真源后再回 `npc/` 由 E5 下半节直通 D8 `RV32E`；讲义 E4 全量练习继续由讲义任务线在参考工程 `ysyx-ref` 完成。
- 改名后通过平台 Doctor；Windows PowerShell 5.1 入口完成 NEMU 四指令 GOOD TRAP 和 Verilator 官方示例检查，PowerShell 7 入口完成 NVBoard 5 秒图形启动。证据集中登记在 logs/workbench-rename.json。
- RT-Thread 已完成克隆、Git 连通性与干净状态核对；本轮未新增依赖（环境已有 scons）；未执行 make init、未编译或运行。context.c 中课程要求填写的断言占位保留。
- 2026-10-19（2026-11-29 升级架构）：建立并定型二周目文档体系——`docs/topics/` 下分 `Engineering`（`Architecture.md` 全局活架构 / `Todo` 跨线立项 / `Designs` 双文件技术与研发专题 / `Bugs` 未决缺陷）与 `Knowledge`（`tutorials` 主线教程 / `fundamentals` 基础与完备手册库 / `labs` 实验），总路线在 `Engineering/Todo/学习与项目路线.md`；RISC-V 官方手册（合并版 `riscv-spec.pdf`）已存 `docs/sources/riscv/` 并登记来源。
- E4（仿真与验证）：环境四查完成（2026-11-12，记录在 docs/topics/Knowledge/labs/E/04-仿真与验证/00-环境四查.md）。首轮核心资产定稿（2026-11-13）：教程第 01 章「Verilator 把电路变成程序」check.sh 82 PASS / 0 FAIL / 0 SKIP、mutate.sh 25 OK / 0 BAD；`fundamentals/02-Verilator/00`「Verilator 模型与 eval」check.sh 91 PASS / 0 FAIL / 0 SKIP、mutate.sh 16 OK / 0 BAD。第 01 章整章学习检验待收尾。
- E4 资产线 2026-11-14 批量推进：教程第 02 章（波形一键仿真与另一种仿真器，check 13 / 0、mutate 10 OK）、第 03 章（接入NVBoard流水灯与静态检查，check 20 / 0、mutate 11 OK）、第 04 章（描述电路的纪律与两个模板，check 6 / 0、mutate 7 OK）；`fundamentals` 新增五篇：`01-仿真器/00`（11 / 0、7 OK）、`01-仿真器/01`（6 / 0、5 OK）、`02-Verilator/01`（17 / 0、6 OK）、`03-描述电路/00`（12 / 0、9 OK）、`04-验证方法学/00`（地图型引用核对制，21 / 0、6 OK）。旧整篇教程与全部素材稿已删除，RTL 仿真段资产齐备。
- E4 资产线 2026-11-16 收官（2026-11-30 调整章内编号从 `00` 起算）：七篇新资产全部走完独立审稿并修复（每篇由未参与写作的审稿子代理交问题单，共 89 项发现全部逐条处理；修复涉及的判据改动已复跑，t04 的 LATCH 无 -Wall 判据改为真实无 -Wall 实跑、`04-验证方法学/00` 的 Accellera 判据补"未能核对"条件，复跑后基线不变），七篇在 tutorials/fundamentals README 改标"定稿 2026-11-16"。同日完成章内 apparatus 清除（验证装置只在 labs，章内零判据清单与注错说明；labs 判据与基线未动）与教程尾节裁撤；2026-11-30 将 `fundamentals` 各章内部编号统一调整为每章从 `00` 开始递增，`labs/fundamentals/` 镜像迁移并复跑全部 check.sh 全绿。
- E4 学习线 2026-11-16 开课推进：教程第 01 章按渐退制逐段对话带做，C++ 零基础第一课（类与对象、new、指针）自测全过；2.1 收货全对，2.2 示范段对账完成，接续点为 touch our.v 对照实验收货后进 2.3。三类检验与 npc 内独立复现未开始。详见 E4 spec 第九节日志。
- E4 学习线 2026-11-16～17 补充实测：学员亲手运行第 01 章 §4 的普通版与调试版 eval 探针，已正确解释“改 b 后立即读 f 仍为旧值，eval 后按新输入计算”；调试版的一位端口越界输入被拦截，无 P5、退出码 1。检查触发位置的口答待收货，整章学习检验与 npc 内独立实现继续待做；过程见 E4 spec 第九节。
- E4 学习线 2026-11-17 接续：用户已确认理解构建时添加 `--runtime-debug` 与运行时执行检查的区别。采用学习驱动的专题安排，下一小课题从 P4 仿真时间为 0 开始，依次分清求值、时间推进与时钟边沿，再进入检查与故意改坏实验。已有 §2.2 构建对照待收货项保留；整章检验、专题迁移与 npc 内独立实现继续待做。
- 讲义任务线 2026-11-24 建立（方案二，双工程）：AI 按讲义顺序直接实现讲义要求的工程任务，放在独立的参考工程里。参考工程环境已建并通过验证：沙箱项目 ysyx-ref，起点为正式工程 master 的 0e7bd5b，零改动。T1、T2 已完成（2026-11-24~25，参考工程 db1f524、daa37cc：双控开关与 testbench、FST 波形与 make sim 一键仿真，判据分别 6/0 与 12/0，均含改坏必红；正式工程未动）。约定见 [学习与项目路线](docs/topics/Engineering/Todo/学习与项目路线.md) 的「讲义任务线」一节，E4 任务清单见 [E4-仿真与验证](docs/topics/Engineering/Todo/E4-仿真与验证.md) 的「讲义任务清单」节。
- 讲义任务线 2026-11-25～28：参考工程已完成 E4 全部工程任务 T1–T9（T3/T4 为 `a90e244`、`2288ecc`，T5–T9 数电五连、Chisel 桥接、Logisim 原型、sCPU/sEMU 及逐指令 DiffTest 为 `e1a1f11`、`d336f79`，`make -C npc e4-check` 自动验收通过并留存 Linux GUI 窗口证据；Windows 侧显示留待现场按需复验）。
- D1-D2 立项与讲义任务线 PA1 收官（2026-11-30）：完成阶段立项单 [D1-D2-编译链与NEMU调试器](docs/topics/Engineering/Todo/D1-D2-编译链与NEMU调试器.md)；参考工程 `ysyx-workbench-ref/nemu` 完成 PA1 全部工程任务 T1–T7（提交 `fc97f94`，`make -C nemu pa1-check` 29 PASS / 0 FAIL 含 10,000 条随机无符号表达式差分 0 误差，`mutate-pa1.sh` 6 OK / 0 BAD），并在 [01-nemu-sdb-and-watchpoint](docs/topics/Engineering/Designs/01-sim-infra/01-nemu-sdb-and-watchpoint/design.md) 产出首套技术设计与研发纪实参考初稿。正式工程 `ysyx-workbench` 保持 `a6a400e` 零改动，进入正式工程分轮带做。
- 完整 CPU、NPC 差分链路、操作系统和后续课程单元尚未完成；旧工程的验收不能计入本工程进度。

## 学习方式

2026-11-17 定案：本会话主要负责学习线。以 YSYX 为任务目标与问题入口，围绕问题系统学习原理、标准、实现及学术和工业方法。tutorials 与 fundamentals 都通过对话和亲手实验带学，小课题学完后反补两类知识资产。具体方法与来源见[总路线](docs/topics/Engineering/Todo/学习与项目路线.md)，仿真与验证专题及接续见 [E4 spec](docs/topics/Engineering/Todo/E4-仿真与验证.md)。

## 讲义任务线

2026-11-24 定案：新增讲义任务线，采用双工程。正式工程 ysyx-workbench 仍由用户亲手实现；AI 按讲义要求搭建的内容放在沙箱项目 ysyx-ref 的参考工程里，两边互不写入。工程完成、资产定稿与学员掌握分别登记。约定见[学习与项目路线](docs/topics/Engineering/Todo/学习与项目路线.md) 的「讲义任务线」一节；E4 任务清单见 [E4-仿真与验证](docs/topics/Engineering/Todo/E4-仿真与验证.md) 的「讲义任务清单」节。

## 日常入口

从 Workspace 根目录执行：

```powershell
& .\Tools\wsl-sandbox\sandbox.ps1 -Action Shell -Project ysyx
```

默认进入 /workspace/ysyx-workbench，AM_HOME 等由 project.json 注入。RTT 适配目录位于 ../rt-thread-am/bsp/abstract-machine；编译、仿真、调试均在该隔离环境中进行。

现行环境见 [平台开发环境](../../docs/通用学习平台.md)，开发环境与日常用法见 [主工程开发环境](ysyx-workbench/docs/开发环境.md)。当前运行日志由平台写入 StudyLab/logs/ysyx/；迁移前的项目 logs/ 保留原文。
