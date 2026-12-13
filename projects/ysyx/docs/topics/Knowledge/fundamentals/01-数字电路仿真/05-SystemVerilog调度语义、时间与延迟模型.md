# 05 SystemVerilog 调度语义、时间与延迟模型

    实验    labs/fundamentals/01-数字电路仿真/05-SystemVerilog调度语义、时间与延迟模型/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，Verilator 5.052 2026-09-05 rev 5.052-983a06a，
            Icarus Verilog 12.0，g++ 15.2.0
            本篇仿真与静态检查输出均于 2026-12-13 在上述沙箱实测取得
    依据    IEEE Std 1800-2017（Clause 3.14、Clause 4、Clause 9.4）；
            Verilator User's Guide 5.054（Ch.10.2 Timing）；Janick Bergeron (2000) Ch.2、Ch.4

---

**读前须知**：先阅读 [00-两种范式与工具谱系](00-两种范式与工具谱系.md) 与 [02-Verilator模型与eval](02-Verilator模型与eval.md)，理解事件驱动仿真与编译型仿真器的宏观差异以及 `eval()` 的内部循环。本篇回到 IEEE 1800 离散事件调度规范，回答四个问题：

1. 在同一个仿真时刻（time slot）内，Active、Inactive、NBA、Observed、Reactive 与 Postponed 各区域按什么顺序流转，为何会形成“大循环套小循环”（第 1 节）。
2. 同一个时钟上升沿下，为什么用阻塞赋值 `=` 交换两个寄存器会产生仿真竞争，而非阻塞赋值 `<=` 却总能得到确定结果（第 2 节）。
3. `` `timescale `` 中的时间单位与时间精度如何决定延迟舍入以及 `$time` 与 `$realtime` 的读数差异（第 3 节）。
4. Verilator 在 `--no-timing` 与 `--timing` 两种模式下对 `#delay` 和 `@event` 的处理机制有何本质区别（第 4 节）。

**实验入口**：

```bash
cd /workspace/docs/topics/Knowledge/labs/fundamentals/01-数字电路仿真/05-SystemVerilog调度语义、时间与延迟模型
bash check.sh
```

---

## 1 IEEE 1800 分层事件队列（Stratified Event Queue）

真实数字电路里，成千上万个门电路和触发器在同一个物理时刻并行工作；但在单核或多核通用处理器上，指令只能按时间先后顺序执行。为了让“顺序执行的软件”稳定复现“并行演化的硬件”，IEEE 1800 Clause 4 将每一个仿真时刻（time slot）划分为若干有序区域（region），并规定仿真器必须按固定层级排空当前区域的事件，才能进入下一区域。

![SystemVerilog 分层事件队列与 NBA 调度](fig/02-SystemVerilog分层事件队列与NBA调度.svg)

### 1.1 同一时刻内六大核心区域的职责

从硬件建模与验证视角出发，一个完整 time slot 的执行流围绕**设计区（Active 集）**与**验证区（Reactive 集）**两层循环展开：

| 区域名称 | 所属阶段 | 主要执行的事件与语句 | 工程关注点 |
| --- | --- | --- | --- |
| Active | 设计区循环 | 阻塞赋值 `=`、连续赋值 `assign`、非阻塞赋值 `<=` 的**右值求值**、`$display`、原始门求值 | 同一区域内多个进程的执行顺序标准未规定，阻塞赋值跨进程共享变量必生竞争 |
| Inactive | 设计区循环 | 显式 `#0` 延迟挂起的语句 | 仅在 Active 队列排空后触发，用于强行让出当前 Active 批次，仍早于 NBA 更新；工程中应避免用 `#0` 掩盖竞争 |
| NBA | 设计区循环 | 非阻塞赋值 `<=` 的**左值写回更新** | 若更新触发了新的组合逻辑敏感事件，调度器从 NBA 回到 Active 重新求值，直到设计区收敛 |
| Observed | 断言求值 | 并发断言（SVA）在 Preponed 区预采样值上的求值 | 位于设计区稳定之后、测试平台响应之前；SVA 值采样在时刻起始的 Preponed 区完成，Observed 区只做求值 |
| Reactive / Re-NBA | 验证区循环 | `program` 块进程与测试平台驱动的响应赋值 | 将测试激励写回设计与设计内部更新隔开；若改写了设计信号，会再次回流到 Active |
| Postponed | 时刻收尾 | `$strobe`、`$monitor` 与只读采样 | 本时刻所有值变全部结束且禁止再写任何设计状态，读到的是该时刻最终稳态 |

在 Verilator 5.052 生成的 C++ 源码中（参见 [04-Verilator编译管线、内部优化与语言边界](04-Verilator编译管线、内部优化与语言边界.md) 的 `Vpipe_demo___024root__0.cpp`），可以看到 `_eval_act`、`_eval_inact`、`_eval_nba`、`_eval_obs`、`_eval_react`、`_eval_postponed` 六个函数名与上述 IEEE 1800 标准区域逐一对应；此外还前置了一个 Verilator 特有的 `_eval_ico`（Input Combinational），用于专门处理顶层输入直接驱动的组合逻辑。

### 1.2 在同一时刻内观察 Active、Inactive 与 NBA 的先后顺序

使用 `sched_timing.sv` 在同一个仿真时刻内同时执行非阻塞赋值 `a <= 1'b1` 与阻塞读取 `b = a`，再依次插入 `#0`（Inactive 区）和 `#1`（下一时刻）：

```systemverilog
a = 1'b0;
b = 1'b0;
a <= 1'b1;
b = a;
$display("active_region a=%0d b=%0d", a, b);
#0;
$display("after_inactive a=%0d b=%0d", a, b);
#1;
$display("next_slot a=%0d b=%0d", a, b);
```

分别在 Verilator（`--binary --timing`）与 Icarus Verilog（`-g2012`）上运行，两款范式截然不同的仿真器输出完全一致：

```text
active_region a=0 b=0
after_inactive a=0 b=0
next_slot a=1 b=0
```

这三行输出把 Active、Inactive 与 NBA 的相对时序钉死了：

1. 执行 `a <= 1'b1` 时，Active 区域只计算右值 `1'b1` 并向 NBA 队列挂入一条更新事件，**并未修改 `a` 的当前值**。紧随其后的 `b = a` 读到的仍是旧值 `0`，第一条 `$display` 打印 `a=0 b=0`。
2. 遇到 `#0` 后，当前进程挂入 Inactive 区域；Inactive 仍排在 NBA 之前，所以恢复执行后 `a` 的 NBA 写回仍未生效，打印依然是 `a=0 b=0`。
3. 随后本时刻进入 NBA 区域，把 `a` 更新为 `1`。等到 `#1` 推进到下一个仿真时刻，`a` 已变成 `1`，而 `b` 停留在旧值 `0`，打印 `a=1 b=0`。

---

## 2 竞争条件根因与阻塞/非阻塞赋值的工程铁律

IEEE 1800 Clause 4.7 明确指出：处于同一区域（尤其是 Active 区域）的多个并发进程，标准**不规定**它们的相对执行顺序。只要电路行为依赖仿真器挑选哪一个 `always` 块先跑，结果就陷入**仿真竞争（race condition）**。

### 2.1 阻塞赋值交换寄存器的真实故障复现

以两个同时对 `posedge clk` 敏感的进程尝试互换寄存器 `x`（复位为 1）与 `y`（复位为 2）为例（`race_blk.v`）：

```verilog
always @(posedge clk) begin
  if (rst) x = 4'd1;
  else     x = y;
end
always @(posedge clk) begin
  if (rst) y = 4'd2;
  else     y = x;
end
```

在同一个上升沿到来时，两个 `always` 块同时进入 Active 区域：

- 如果仿真器先执行第一个块，`x` 立即被原地覆写成 `y` 的值 `2`；紧接着第二个块执行 `y = x`，读到已经被覆盖的 `2`，结果变成 `x=2, y=2`。
- 如果另一款仿真器先执行第二个块，结果就会变成 `x=1, y=1`。

在沙箱中用 Icarus Verilog 实跑 `race_blk.v`，第一个有效上升沿后输出：

```text
race_after x=2 y=2
```

原值 `1` 被彻底抹除，与硬件中两级触发器并行采样旧值的行为完全背离。此时用 Verilator 做静态检查 `verilator --lint-only -Wall race_blk.v`，立刻拦截并给出修复建议：

```text
%Warning-BLKSEQ: race_blk.v:9:16: Blocking assignment '=' in sequential logic process
                                : ... Suggest using delayed assignment '<='
```

### 2.2 非阻塞赋值如何从调度层根除竞争

把两处赋值改写为非阻塞赋值（本实验 `sched_timing.sv` 在单个 `always @(posedge clk)` 块内演示 `r1 <= r2; r2 <= r1;`，拆成与 `race_blk.v` 对称的两个并发 `always` 块时调度语义完全一致），在 `r1=3, r2=9` 时给一个 `posedge clk` 上升沿：

1. 在 Active 区域，无论哪个进程先运行，两者都只读取当前稳定的旧值（`r2=9`、`r1=3`）并分别生成两条待写回的 NBA 事件，**谁都不改写原寄存器**。
2. 等所有 Active 进程全部采样完毕，进入 NBA 区域再统一写回新值。

Verilator 与 Icarus Verilog 实测结果一致，均为无竞争的正确互换：

```text
nba_swap r1=9 r2=3
```

由此得出 RTL 编码中最核心的调度纪律（Bergeron 称为避免竞争的四条黄金法则之首）：**时序逻辑统一使用非阻塞赋值 `<=`，纯组合逻辑统一使用阻塞赋值 `=`，绝不在同一个 `always` 块或同一个变量上混用二者**。

---

## 3 仿真时间单位、精度舍入与 `$time` / `$realtime`

IEEE 1800 Clause 3.14 规定了仿真时间的尺度系统：

```systemverilog
`timescale <time_unit> / <time_precision>
```

- **time_unit（时间单位）**：源码中裸写 `#1`、`#2` 等数字所代表的物理时间基准，例如 `1ns`。
- **time_precision（时间精度）**：仿真器内部整数时间步长的最小分辨粒度，例如 `1ps`；所有带小数的延迟都会四舍五入到最近的 `time_precision` 整数倍。

`sched_timing.sv` 开头声明 `` `timescale 1ns/1ps ``，即 1 个时间单位等于 1000 个精度步长。顺序执行两步延迟并分别打印 `$realtime` 与 `$time`：

```systemverilog
#1.2346;
$display("rt_ps=%0t", $realtime);
#2;
$display("time_rounded=%0t", $time);
```

Verilator（`--timing`）与 Icarus Verilog 实测输出完全一致：

```text
rt_ps=1235
time_rounded=3000
```

这两行数字揭示了 `$realtime` 与 `$time` 截然不同的舍入层级：

| 时刻与系统函数 | 累计精确仿真时间 | 返回值缩放与舍入规则 | 输出结果（以 `1ps` 精度刻度表示） |
| --- | --- | --- | --- |
| `#1.2346` 后的 `$realtime` | `1.2346 ns = 1234.6 ps` | 先按精度 `1ps` 四舍五入为 `1235 ps`，`$realtime` 保留精度尺度不二次取整 | `1235` |
| 再加 `#2`（`2000 ps`）后的 `$time` | `3235 ps = 3.235 ns` | `$time` 强制按**时间单位** `1ns` 四舍五入为整数 `3 ns`，再按 `%0t` 换算为精度刻度 | `3000` |

工程中若在多模块混编环境下存在不同精度（例如顶层 `1ns/1ps`、某外设模型 `1us/1ns`），仿真器会以全设计中最细的精度作为全局步长，且默认 `%t` 格式受全局最细精度影响。编写测试平台打印时间戳或检查脉冲宽度时，应当明确统一全工程 `` `timescale ``，并在需要亚单位精度时选用 `$realtime` 配合 `$timeformat`。

---

## 4 Verilator 的 `--no-timing` 与 `--timing` 协程机制

传统周期仿真器天生假设“所有状态变化都由外部 C++ testbench 显式推进时钟并调用 `eval()`”，不包含动态时间轮。Verilator 5.x 同时支持两种模式：

### 4.1 `--no-timing`：忽略延迟并强制静态化

对包含 `#1.2346`、`#0`、`#1` 的 `sched_timing.sv` 强制传入 `--no-timing` 编译：

```bash
verilator --cc --no-timing --Mdir build/obj_notm sched_timing.sv
```

Verilator 立即报出 6 条 `STMTDLY` 警告并以非零状态码退出：

```text
%Warning-STMTDLY: sched_timing.sv:9:5: Ignoring delay on this statement due to --no-timing
%Warning-STMTDLY: sched_timing.sv:11:5: Ignoring delay on this statement due to --no-timing
...
%Error: Exiting due to 6 warning(s)
```

这说明在 `--no-timing` 下，Verilator 会直接删去语句级 `#delay` 控制流；如果强行用 `-Wno-STMTDLY` 屏蔽警告，原本相隔若干周期的赋值会在同一时刻瞬间顺序执行，彻底改变行为语义。因此可综合 RTL 代码中禁止书写 `#delay`，保持对 `--no-timing` 的零依赖。

### 4.2 `--timing`：基于 C++20 协程的调度器生成

当需要运行纯 SystemVerilog 测试平台（`--binary --timing`）或在仿真中混合事件等待（`@(posedge clk)`、`wait(ready)`、`#delay`）时，Verilator 5.x 会启用基于 C++20 协程（`VlCoroutine`、`VlDelayScheduler`、`VlTriggerScheduler`）的运行时调度机制：

1. 每个含延迟或事件等待的 `initial`/`always` 过程被编译为一个可挂起、可恢复的协程函数。
2. 执行到 `#delay` 时，协程将恢复句柄登记进 `VlDelayScheduler` 的最小堆（按目标时刻排序）并挂起交出控制权。
3. 主循环（在 `--binary` 下自动生成，或在 `--cc --exe` 下由 C++ 侧检查 `top.eventsPending()` 与 `top.nextTimeSlot()` 驱动）每次将 `VerilatedContext::time()` 推进到最近的待触发时刻，再调用 `eval()` 唤醒到期协程。

开启 `--timing` 不会破坏可综合 RTL 的纯静态优化：只有真正包含延迟/等待语句的进程才会生成协程帧，其余纯组合与同步触发器路径依然保持高频零开销的静态展开代码。

---

## 5 实测证据索引

| 验证项 | 关键命令与文件 | 实测观测结果 |
| --- | --- | --- |
| 分层调度与时间舍入（Verilator） | `verilator --binary --timing sched_timing.sv` | 输出 `rt_ps=1235`、`time_rounded=3000`、`active_region a=0 b=0`、`after_inactive a=0 b=0`、`next_slot a=1 b=0`、`nba_swap r1=9 r2=3` |
| 跨仿真器语义一致性（Icarus） | `iverilog -g2012 sched_timing.sv && vvp` | 全部六项关键输出与 Verilator `--timing` 逐字一致 |
| `--no-timing` 拒绝延迟语句 | `verilator --cc --no-timing sched_timing.sv` | 报 6 条 `%Warning-STMTDLY: Ignoring delay on this statement due to --no-timing` 并以非零退出 |
| 阻塞赋值时序竞争复现 | `verilator --lint-only -Wall race_blk.v` 与 `iverilog race_blk.v tb_race.v` | Verilator 报 `Warning-BLKSEQ`；Icarus 实跑产生 `race_after x=2 y=2`，值 `1` 丢失 |

---

## 6 依据

1. IEEE Std 1800-2017（`docs/sources/systemverilog/sv-1800-2017.pdf`）：Clause 3.14 Simulation time units and precision、Clause 4 Scheduling semantics（4.4–4.7）、Clause 9.4 Procedural timing controls。
2. Verilator User's Guide（Release 5.054，`docs/sources/verilator/verilator-guide.pdf`）：Ch.10.2 Timing。
3. Janick Bergeron，《Writing Testbenches: Functional Verification of HDL Models》（`docs/sources/testbenches/bergeron-testbenches-1st.pdf`）：Ch.2、Ch.4 仿真竞争与编码规范。
