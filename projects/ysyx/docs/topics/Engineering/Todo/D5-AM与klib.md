# D5 AM 运行环境与 klib

[执行总纲](D3-D8-参考工程执行总纲.md) · [2607 D5](../../../site/ysyx.oscc.cc/docs/2607/d/5.html) · [PA 2.3](../../../site/ysyx.oscc.cc/docs/ics-pa/2.3.html) · [D3 原始清单](D3-RISC-V指令集与NEMU执行.md) · [后续 D7](D7-追踪与差分验证.md)

## 正式工程验收 · 2026-12-23

工作台 `10018bf`，独立 am-kernels `a8612c9`。T0–T8 证据见[运行时设计](../Designs/02-isa-and-runtime/02-am-runtime-and-klib/design.md)和[逐项验收](../Designs/02-isa-and-runtime/02-am-runtime-and-klib/devlog.md)。原 36 项为 35 GOOD 和 wrong BAD，新增 memtest GOOD。两套 ISA 输入各 47 项通过。资产线段落保留规划时点，正式实现状态以本节为准。

## 范围与设计

以 G0 的 RV32IM NEMU、am-kernels 与 [D4](D4-程序的机器级表示.md) ABI 样例为起点。先读 AM API、架构配置、Makefile、链接脚本、启动汇编、trm 和 klib 头文件。画出 ELF 入口 → 栈初始化 → main(mainargs) → halt → 宿主进程结果。现有实现正确就复用，记录初始化责任属于装载器、镜像还是启动代码。平台负责启动与退出，klib 处理平台无关的数据和格式。只接入本阶段需要的 TRM；完整 NEMU IOE、printf 设备输出与 PA 2.5 另立项。

### 接口语义

- 按实际声明逐个登记函数与调用方。项目目标覆盖 strlen、strcpy、strncpy、strcat、strcmp、strncmp、memset、memcpy、memmove、memcmp，发现框架增减按用途说明。区分课程按需项与项目补强。返回原目的指针、比较结果的符号、无符号字节顺序、终止符和填充均要检查。strncpy 达上限可能没有 NUL。只有 memmove 以重叠拷贝正确为要求；不要把 UB 当参考输出。
- sprintf 最少支持文本、%s、%d，项目补 %%；定义空格式、混合参数、0、负数与 INT_MIN。按 va_list 契约消费参数，不以有符号取负溢出处理最小值。返回实际字符数，不计结尾 NUL。显式记录不支持的格式和报错路径，禁止静默输出错误。测试提供足够缓冲区；snprintf 如实现则单独验证容量 0/1、截断与应写长度。
- 测试期望用手工字节串、独立循环或单独宿主实现。禁用会绕过目标实现的内建替换，结合链接映射和最终反汇编证明调用自写符号；不能让同名 libc 充当被测对象。比较器和失败输出不依赖正在测试的库函数。

## 任务与验收

| 编号 | 实施 | 正例和故障对照 |
| --- | --- | --- |
| T0 | 固定工具链与 ARCH，跟踪 dummy 的编译、链接、装载 | 列入口、各段、栈顶、首条指令与退出地址；换错 ELF 时拒绝归因 |
| T1 | 复用 PA 批处理链，检查各层退出码 | dummy 成功、wrong 精确 BAD；非法指令、假零退出、超时均不能冒充预期失败 |
| T2 | 盘点 PA 推荐的 riscv-tests-am、riscv-arch-test-am 与已有 cpu-tests | 固定版本和适用子集，记录每项构建、执行、退出；排除其他扩展必须给编码依据 |
| T3 | 字符串函数 | 空串、前缀、首尾差异、0x80/0xff、n=0、刚好与不足，故意漏 NUL 或错误补零检出 |
| T4 | 内存函数 | 长度 0 至小缓冲区上限，枚举合法起止与前后哨兵；重叠两方向、相同地址测 memmove，故意颠倒拷贝方向 |
| T5 | 格式化核心和 sprintf | 混合多参数、INT_MIN、空串、返回长度、末尾 NUL 和尾哨兵；破坏返回长度应失败 |
| T6 | 固定输入做宿主对照，建立供 D7 native 使用的夹具 | 核对整块缓冲区和返回值；确认故障在自写实现中被检出，保存最小输入 |
| T7 | 分别重建 string、hello-str 与全部原始清单 | 原版 36 项目标 35 个正常成功和 wrong 预期失败。按实际版本逐项对账，仍有延期不得宣称全绿 |
| T8 | 重跑 PA1、D3 定向边界与相关变异，核查脚本预期 | 新增通过不能被旧 DEFERRED 吞掉；破坏一个实际成功项令汇总非零 |

## 交付与三条线

任务线形成 Designs/02-isa-and-runtime/ 下 AM 启动与 klib 专题，附运行时地址图、测试输入生成规则和 D3 暂缓项前后记录。提供 [E6](E6-NPC运行时环境.md) 与 [D8](D8-RV32E处理器.md) 复用的公共层边界，避免复制平台无关实现。

资产线预留 tutorials/D/05 与 labs，结合 C 标准库字符串、stdarg、AM API、GNU ld 和 Make，回补 fundamentals/04、05、06。学习线由学员亲自定位第一条启动指令，核对 main 返回和一个越界哨兵，再在正式 AM 逐项实现。
