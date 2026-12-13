# 04 Verilator 编译管线、内部优化与语言边界

    实验    labs/fundamentals/01-数字电路仿真/04-Verilator编译管线、内部优化与语言边界/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，Verilator 5.052 2026-09-05 rev 5.052-983a06a，
            Icarus Verilog 12.0，g++ 15.2.0
            本篇生成代码与统计输出均于 2026-12-13 在上述沙箱实测取得
    依据    Verilator User's Guide 5.054（Ch.5.3、Ch.10、Ch.11、Ch.12）与本机 verilator.1（5.052）；
            IEEE Std 1800-2017 Clause 6.3

---

**读前须知**：先阅读 [00-两种范式与工具谱系](00-两种范式与工具谱系.md) 与 [02-Verilator模型与eval](02-Verilator模型与eval.md)，了解编译型仿真器的基本定位、三层模型对象以及 `eval()` 的分区调用框架。本篇沿 Verilator 编译器内部走一遍完整流程，回答四个问题：

1. 一段 Verilog 源码进入 Verilator 后，经过哪些主要 AST/DFG/调度阶段才变成 C++ 文件，哪些冗余信号在编译期就被彻底消掉（第 1 节）。
2. 两值仿真模型在寄存器未复位时如何产生与四值仿真器的语义偏差，`--x-initial unique` 与 `+verilator+rand+reset+*` 怎样在编译期和运行期暴露未复位缺陷（第 2 节）。
3. Verilator 对 SystemVerilog 语法的支持边界在哪里，遇到层次化大规模设计时 `--hierarchical` 如何缩短编译耗时（第 3 节）。
4. 内联 pragma 与外部 `.vlt` 控制文件如何精确控制信号可见性与单行告警豁免，避免全局关停 lint（第 4 节）。

**实验入口**：

```bash
cd /workspace/docs/topics/Knowledge/labs/fundamentals/01-数字电路仿真/04-Verilator编译管线、内部优化与语言边界
bash check.sh
```

---

## 1 编译管线：从 Verilog AST 到 C++ 静态调度代码

Verilator 本质上是一个面向硬件描述语言的静态编译器：它先将多文件 RTL 展开为整颗抽象语法树（AST），在 AST 与组合数据流图（DFG）上完成常量折叠、死代码删除、公共子表达式消除和门级化简，再按 IEEE 1800 调度语义静态排序，最后输出可由 `g++` 或 `clang++` 二次优化的 C++ 源码。

![Verilator 编译管线与静态调度流程图](fig/01-Verilator编译管线与静态调度流程图.svg)

### 1.1 用 `--stats` 观察真实编译阶段

以包含死信号 `dead_sig` 与常量表达式 `const_fold` 的组合模块 `pipe_demo.v` 为观察对象：

```verilog
module pipe_demo(
  input  [7:0] a,
  input  [7:0] b,
  output [7:0] y
);
  wire [7:0] dead_sig = a & 8'h0f;
  wire [7:0] const_fold = 8'd10 + 8'd20;
  assign y = (a ^ b) + const_fold;
endmodule
```

开启 `--stats` 编译后，Verilator 会在输出目录下生成 `Vpipe_demo__stats.txt`，列出 125 个内部 pass 的执行顺序、耗时与内存占用。其中与原理理解最直接相关的核心阶段可分为五段：

| 管线阶段 | 代表 pass（`Vpipe_demo__stats.txt` 实测名称） | 完成的核心变换 |
| --- | --- | --- |
| 1. 解析与链接 | `001_cells`、`004_linkdot`、`009_param`、`014_width`、`016_const` | 词法语法解析、实例层次绑定、参数化展开、全表达式位宽推导与初次常量求值 |
| 2. 展平与作用域化 | `022_wraptop`、`029_tristate`、`032_inline`、`038_scope`、`046_unroll` | 包裹顶层 `$root`、三态门重写、小模块内联、展开实例作用域与定长循环 |
| 3. DFG 数据流优化 | `056_dfg-astToDfg`、`057_dfg-removeUnobservable`、`063_dfg-cse0`、`065_dfg-peephole`、`070_dfg-dfgToAst` | 将组合逻辑转为数据流图，删除不可观测逻辑、合并公共子表达式、执行窥孔化简 |
| 4. 静态调度与时钟分区 | `079_sched-gather`、`083_sched-break-cycles`、`084_sched-settle`、`087_sched-create-ico`、`090_sched-create-nba` | 按信号依赖拓扑排序，拆分 `stl`、`ico`、`act`、`nba` 等评价区并生成触发位图 |
| 5. C++ 代码优化与发射 | `098_localize`、`100_combine`、`106_expand`、`120_variableorder-sort`、`123_emit` | 成员局部化、宽位操作展开、按缓存局部性重排成员变量顺序、发射 `.cpp`/`.h` |

在本次 `pipe_demo.v` 实测中，`Vpipe_demo__stats.txt` 的优化统计清晰记录了 DFG 阶段删除无观测路径的过程：

```text
  Optimizations, DFG, AstToDfg, input processes                                             5
  Optimizations, DFG, RemoveUnobservable, logic deleted                                     4
  Optimizations, DFG, RemoveUnobservable, variables removed                                 4
  Optimizations, DFG, DfgToAst, output variables                                            1
  Optimizations, DFG, DfgToAst, result equations                                            1
  Output, C++ files written                                                                 5
```

### 1.2 生成 C++ 中的常量折叠与死代码消除证据

打开生成目录中的 `Vpipe_demo___024root__0.cpp`，组合输入触发区 `_eval_ico` 的核心计算语句已缩减为单条表达式：

```cpp
// Inlined CFunc: _ico_comb__TOP__0
vlSelfRef.y = (0x000000ffU & ((IData)(0x1eU)
                              +
                              ((IData)(vlSelfRef.a)
                               ^ (IData)(vlSelfRef.b))));
```

两项编译优化在生成代码中直接可见：

1. `const_fold = 8'd10 + 8'd20` 在前端常量折叠阶段已求值为字面量 `0x1eU`（十进制 30），运行期不再执行这次加法，也不保留 `const_fold` 成员变量。
2. `dead_sig = a & 8'h0f` 未连向任何输出端口、外部接口或波形观测路径，在 `057_dfg-removeUnobservable` 阶段被整条移除，生成源码中完全找不到 `dead_sig` 标识符。
3. C++ 侧只对输出截断掩码 `0x000000ffU` 做一次按位与，保证 8 位无符号溢出回绕语义与 Verilog 8 位宽度完全一致。

驱动输入 `a = 0x15`、`b = 0x05` 时，二进制输出 `pipe_y=46`（即 `(0x15 ^ 0x05) + 30 = 16 + 30 = 46`）。

---

## 2 二值逻辑模型与未复位状态的暴露手段

标准 Verilog/SystemVerilog 定义了四值逻辑集合 `{0, 1, x, z}`（IEEE 1800 Clause 6.3），每个比特需要两位存储编码（值位与未知/高阻掩码位）。Verilator 为了把 RTL 运算直接映射到宿主机原生 32/64 位整数指令，在编译期将所有内部状态与组合信号压成二值逻辑 `{0, 1}`。

这种设计带来数量级的仿真速度提升，同时也引入一个工程中极易踩中的隐蔽问题：硬件中忘了接复位信号的寄存器在四值仿真器里会保持 `x` 并向后续组合逻辑传播，而在默认二值仿真里如果恰好被初始化成全 `0`，程序可能带着错误硬件正常跑通测试，直到上板或后仿才暴露随机故障。

### 2.1 四值基准与二值随机初值实测对照

考虑一个没有复位端、仅靠 `en` 控制装载的 8 位寄存器 `x_init_demo.v`：

```verilog
module x_init_demo(
  input        clk,
  input        en,
  input  [7:0] din,
  output reg [7:0] q
);
  always @(posedge clk) begin
    if (en) q <= din;
  end
endmodule
```

先用支持四值语义的 Icarus Verilog 编译运行，在第一个上升沿到来之前（`en = 0`）读取 `q`，再于上升沿置 `en = 1, din = 8'haa`：

```text
iv_init_q=xx
iv_loaded_q=aa
```

再将同一份 RTL 用 Verilator 开启 `--x-initial unique` 编译，并在 `tb_xinit.cpp` 中调用 `ctx.commandArgs(argc, argv)` 接收运行时随机复位参数，分别以全 0、全 1 和固定种子随机模式运行三次：

| 仿真工具与运行参数 | 上电未写入时的 `q` | 首个有效写周期后的 `q` | 工程含义 |
| --- | --- | --- | --- |
| Icarus Verilog 12.0（四值） | `0xXX`（`iv_init_q=xx`） | `0xaa` | 忠实保留未知态，未复位路径立即可见 |
| Verilator `--x-initial unique` + `+verilator+rand+reset+0` | `0x00` | `0xaa` | 全零初值，容易掩盖依赖“默认清零”的复位漏洞 |
| Verilator `--x-initial unique` + `+verilator+rand+reset+1` | `0xff` | `0xaa` | 全一初值，专门暴露未清零标志位与高有效控制信号 |
| Verilator `--x-initial unique` + `+verilator+rand+reset+2 +verilator+seed+42` | `0xee` | `0xaa` | 可复现伪随机初值，适合回归矩阵里用多组种子扫除未初始化状态 |

实测还要注意两个选项边界：

1. `--x-initial` 合法取值是 `0`、`fast` 或 `unique`（5.052 中不存在 `--x-initial ones`）。需要分别测试全 0、全 1 与随机初值时，应当统一在编译期使用 `--x-initial unique`，再通过运行期 `+verilator+rand+reset+{0|1|2}` 切换，免去反复重编译模型的开销。
2. 源码中显式写出的 `x` 赋值（无论位于组合逻辑还是时序逻辑，如 `default: y = 'x;`）由独立选项 `--x-assign`（支持 `0`、`1`、`fast`、`unique` 四种模式）控制，与寄存器上电初值 `--x-initial` 正交。在验证处理器核（如 NPC）的回归流水线中，建议默认开启 `--x-initial unique --x-assign unique`，并至少用全 0、全 1 和两组固定种子各跑一轮冒烟测试。

---

## 3 语言支持边界与大型设计的层次化编译

### 3.1 可综合子集与常见不支持特性

Verilator 的编译目标决定了它对 SystemVerilog 的支持高度偏向可综合 RTL 以及主流验证激励子集。下表按工程遇到频率归纳关键边界（依据 Verilator 5.052 man 页与 VG Ch.10）：

| 语法或语义特性 | Verilator 5.052 支持现状 | 工程替代或应对方案 |
| --- | --- | --- |
| 四值 `x` / `z` 运行期传播与 `===` / `!==` 全等比较 | 不做运行期四值位跟踪；常量 `x`/`z` 在编译期折叠或按 `--x-assign` 替换，三态总线经 `029_tristate` 静态转为多路选择 | 需严格验证 `x` 传播（X-prop）或真实三态总线冲突时，配合 Icarus Verilog 或商业四值仿真器交叉核验 |
| 延迟控制 `#delay`、`@event`、`wait` | 未显式指定时序模式时遇延迟语句报 `%Error-NEEDTIMINGOPT` 中止；显式传入 `--no-timing` 会忽略延迟并报 `STMTDLY`；开启 `--timing` 后借助 C++20 协程支持标准调度延迟 | 可综合 RTL 禁止写 `#delay`；仅在纯 SV testbench 或行为模型中启用 `--timing`（详见 [05-SystemVerilog调度语义、时间与延迟模型](05-SystemVerilog调度语义、时间与延迟模型.md)） |
| 门级原语时序反标（`specify`、SDF、`pulldown` 强度建模） | 不支持精确门级时序反标与驱动强度解析 | 门级后仿真与静态时序分析（STA）属于后端验证域，不交由 RTL 周期仿真器承担 |
| 完整 UVM / 受限随机求解器 | 5.x 已持续增强 SV 类、队列与部分随机约束支持，但覆盖仍弱于商业仿真器 | 开源芯片验证中通常以 C++/DPI-C 参考模型（如 DiffTest）、Python cocotb 或轻量 SV 断言替代重型 UVM |

### 3.2 层次化编译（`--hierarchical`）的定位

默认模式下，Verilator 会把整个芯片顶层连同所有子模块展平到同一棵 AST 中执行全局优化。当设计规模增长到多核 CPU 或完整 SoC（数百万行生成的 C++）时，展平后的单次 Verilate 时间与内存消耗会急剧上升，且修改单个外设也会触发全芯片重编。

Verilator 提供 `--hierarchical` 选项（配合子模块上的 `/* verilator hier_block */` 标注），将指定子模块作为独立编译单元预先生成受保护的封装块（wrapper），顶层编译时仅将其视作黑盒接口链接，从而做到：

- 多核并行独立编译各子块，显著降低峰值内存与增量重建耗时；
- 权衡代价是跨子块边界的常量传播与 DFG 联合化简会受阻，且每个 `hier_block` 必须满足无跨边界组合环、无隐藏外部层次引用等约束。

在中小型教学核（如单周期或流水线 RV32I 处理器）中，默认展平模式通常只需数秒即可编译完成，无需启用 `--hierarchical`；当后续进入多核或带复杂片上互连的大型 SoC 仿真、且 `verilator` 自身编译时间超过分钟级时，再以独立子系统（如 Cache、DRAM 控制器、外设子系统）为粒度划定 `hier_block`。

---

## 4 源码标注与 `.vlt` 外部控制文件

大型工程中经常遇到第三方 IP 或特定硬件惯用法触发合法但冗余的 lint 警告，或者需要把个别内部信号暴露给 C++ 调试器与 VPI。Verilator 提供了两套机制：内联 pragma 注释与外部 `.vlt` 配置文件。

### 4.1 常用内联 pragma 与作用域风险

常用内联标注（详见 VG Ch.11）可分为三类：

- **可见性暴露**：`/* verilator public_flat_rd */`（仅允许外部只读，不阻断上游优化）与 `/* verilator public_flat_rw */`（允许外部读写，会阻止部分常量传播与死代码删除）。
- **结构指导**：`/* verilator split_var */` 告诉 `024_split_var` 阶段把宽向量按位段拆分，用于打断“按位无关却因共享同一向量名导致的伪组合环 `UNOPTFLAT`”。
- **局部告警豁免**：`/* verilator lint_off <RULE> */` 与成对的 `/* verilator lint_on <RULE> */`。一旦漏写 `lint_on`，豁免状态会一直延续到文件末尾甚至跨 `include` 污染后续代码。

### 4.2 用 `.vlt` 文件做行级无侵入豁免

在需要保持 RTL 源码干净（例如引入外部标准模块或禁止在 RTL 中散落工具专属注释）时，外部 `.vlt` 配置文件（VG Ch.12）是更规范的治理手段。

以有意触发截断与高位未用警告的 `vlt_target.v` 为例：

```verilog
module vlt_target(
  input  [7:0] a,
  output [3:0] y
);
  assign y = a;
endmodule
```

直接执行 `verilator --lint-only -Wall vlt_target.v`，Verilator 拒绝通过并精确报告两条警告：

```text
%Warning-WIDTHTRUNC: vlt_target.v:5:12: Operator ASSIGNW expects 4 bits on the Assign RHS, but Assign RHS's VARREF 'a' generates 8 bits.
%Warning-UNUSEDSIGNAL: vlt_target.v:2:16: Bits of signal are not used: 'a'[7:4]
%Error: Exiting due to 2 warning(s)
```

新建以 `` `verilator_config `` 开头的控制文件 `waiv.vlt`，把豁免范围严格钉死在具体规则、文件名模式和行号上：

```verilog
`verilator_config
lint_off -rule WIDTHTRUNC -file "*vlt_target.v" -lines 5
lint_off -rule UNUSEDSIGNAL -file "*vlt_target.v" -lines 2
```

重新执行 `verilator --lint-only -Wall waiv.vlt vlt_target.v` 后退出码归零，而同一文件其余行一旦新增截断或未用信号，仍会立即报错。

实测中有一处路径匹配细节值得牢记：当命令行传入的是相对路径 `vlt_target.v`（不含目录斜杠）时，`-file "*/vlt_target.v"` 不会匹配，必须写作 `-file "*vlt_target.v"` 或与构建系统传入的规范路径格式保持一致。

---

## 5 实测证据索引

| 验证项 | 关键命令与文件 | 实测观测结果 |
| --- | --- | --- |
| 编译管线统计与 DFG 消除 | `verilator --cc --exe --build --stats pipe_demo.v tb_pipe.cpp` | `Vpipe_demo__stats.txt` 列出 125 阶段；`DFG RemoveUnobservable` 删除 4 项逻辑与 4 个变量；`_eval_ico` 折叠为 `0x1eU + (a ^ b)` 且移除 `dead_sig`，输出 `pipe_y=46` |
| 四值基准与二值随机初值对照 | `iverilog x_init_demo.v tb_xinit_iv.v` 与 `verilator --x-initial unique` + `+verilator+rand+reset+{0\|1\|2}` | Icarus 输出 `iv_init_q=xx`；Verilator 依次输出 `0x00`、`0xff`、`0xee`（`seed=42`），写入后全部收敛为 `0xaa` |
| `.vlt` 行级精准豁免 | `verilator --lint-only -Wall waiv.vlt vlt_target.v` | 无 `.vlt` 报 `WIDTHTRUNC` 与 `UNUSEDSIGNAL` 并退出非零；加上行级 `.vlt` 后以 0 退出 |

---

## 6 依据

1. Verilator User's Guide（Release 5.054，`docs/sources/verilator/verilator-guide.pdf`）：Ch.5.3 Hierarchical Verilation、Ch.10 Input Languages、Ch.11 Language Extensions、Ch.12 Configuration Files。
2. 本机 Verilator 5.052 手册页（`verilator.1`）：`--stats`、`--x-initial`、`--x-assign`、`--hierarchical`、`+verilator+rand+reset+`、`+verilator+seed+` 条目。
3. IEEE Std 1800-2017（`docs/sources/systemverilog/sv-1800-2017.pdf`）：Clause 6.3 Value set。
