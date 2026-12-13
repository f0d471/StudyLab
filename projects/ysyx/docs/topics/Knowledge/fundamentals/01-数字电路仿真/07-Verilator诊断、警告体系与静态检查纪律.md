# 07 Verilator 诊断、警告体系与静态检查纪律

    实验    labs/fundamentals/01-数字电路仿真/07-Verilator诊断、警告体系与静态检查纪律/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，Verilator 5.052 2026-09-05 rev 5.052-983a06a
            本篇全部诊断报文与退出码均于 2026-12-13 在上述沙箱实测取得
    依据    Verilator User's Guide 5.054（Ch.14 Errors and Warnings）与本机 verilator.1（5.052）

---

**读前须知**：先阅读 [03-Verilator命令行选项速查](03-Verilator命令行选项速查.md) 与 [04-Verilator编译管线、内部优化与语言边界](04-Verilator编译管线、内部优化与语言边界.md)，熟悉 `--lint-only`、`-Wall` 以及 `.vlt` 控制文件的基本用法。很多人在初学 RTL 时把 Verilator 警告当作编译障碍，习惯性加上 `-Wno-fatal` 甚至 `-Wno-WIDTH` 一关了之，结果把组合环、隐式锁存器、截断丢失高位和仿真竞争原封不动地带进处理器流水线。本篇把 Verilator 的告警体系按硬件语义风险重构为四级模型，回答三个问题：

1. Verilator 的每条警告在硬件综合或仿真语义上到底对应哪类缺陷，哪些绝对不能豁免、哪些可经评审局部豁免（第 1 节）。
2. 如何在同一组最小反例上实测 `WIDTHTRUNC`、`LATCH`、`BLKSEQ`、`UNDRIVEN`、`UNOPTFLAT`、`CASEINCOMPLETE`、`COMBDLY` 与 `DECLFILENAME` 八类高频警告的真实输出（第 2 节）。
3. 工程化 RTL 仓库应当怎样制定 lint 治理流水线，为何禁止用 `-Wno-fatal` 掩盖构建失败，而应采用根因修复加行级 `.vlt` 豁免（第 3 节）。

**实验入口**：

```bash
cd /workspace/docs/topics/Knowledge/labs/fundamentals/01-数字电路仿真/07-Verilator诊断、警告体系与静态检查纪律
bash check.sh
```

---

## 1 按硬件语义风险重构警告分级

Verilator 手册第 14 章按字母顺序列出了上百条诊断码，适合查表却不利于建立工程优先级。在 CPU/SoC 研发中，更有效的方式是按“对电路正确性与仿真一致性的破坏程度”分为四个风险等级：

![Verilator 警告风险分级与治理流水线](fig/04-Verilator警告风险分级与治理流水线.svg)

| 风险等级 | 代表警告码 | 对应的硬件或仿真缺陷 | 处理红线 |
| --- | --- | --- | --- |
| P0 硬件结构与组合环致命 | `UNOPTFLAT`、`LATCH`、`MULTIDRIVEN`、`ALWCOMBORDER`、`SELRANGE` | 组合反馈环导致不收敛或综合震荡；组合块遗漏分支综合出意外锁存器；多驱动冲突；数组越界 | **禁止豁免**。必须改写 RTL 消除根因（仅 `UNOPTFLAT` 确认为按位无关的伪环时，用 `/* verilator split_var */` 拆分信号） |
| P1 仿真语义与分支竞争高危 | `BLKSEQ`、`COMBDLY`、`CASEINCOMPLETE`、`CASEOVERLAP`、`STMTDLY` | 阻塞/非阻塞错用导致仿真竞争与跨仿真器分歧；`case` 漏项或重叠引入锁存器或优先级歧义；可综合 RTL 误写 `#delay` | **原则上禁止豁免**。补全 `default`、修正 `=`/`<=` 并清除 RTL 延迟 |
| P2 位宽截断与悬空隐患 | `WIDTHTRUNC`、`WIDTHEXPAND`、`UNDRIVEN`、`UNUSEDSIGNAL`、`UNUSEDPARAM` | 位宽不匹配悄悄丢弃高位或错误扩展；线网无驱动恒为 0/X；信号或参数闲置导致接口错连隐患 | **自研模块全部修清**。有意截断或补零时显式写出位选 `a[3:0]` 或拼接 `{4'b0, b}`；外部只读 IP 才允许行级 `.vlt` 豁免 |
| P3 工程规范与风格告警 | `DECLFILENAME`、`PINCONNECTEMPTY`、`VARHIDDEN`、`SYNCASYNCNET`、`UNSIGNED`（以及 `-Wwarn-style` 风格告警组） | 文件名与模块名不一致影响自动搜寻；端口悬空；命名遮蔽；同步/异步复位混用；无符号数比较边界错 | `SYNCASYNCNET` 与 `UNSIGNED` 往往隐含真实逻辑错，纳入 CI 检查并逐条确认 |

---

## 2 八类高频警告的最小反例与实测报文解读

### 2.1 `w_hazards.v`：一次触发五类核心硬件缺陷

`w_hazards.v` 将五种在处理器设计中最常酿成事故的写法压缩在 32 行内：

```verilog
  assign trunc_y = a;                        // 8 位赋给 4 位 -> WIDTHTRUNC
  always @(*) begin
    if (en) latch_q = a[0];                  // 缺 else -> LATCH
  end
  always @(posedge clk) begin
    seq_q = a;                               // 时序块用 '=' -> BLKSEQ
  end
  wire [7:0] floating_w;
  assign undriven_y = floating_w;            // 线网无驱动 -> UNDRIVEN
  wire w_loop;
  assign w_loop = ~w_loop;                   // 组合自环 -> UNOPTFLAT
  assign loop_y = w_loop;
```

执行 `verilator --lint-only -Wall w_hazards.v`，Verilator 准确抓出全部五项并以非零码中止：

```text
%Warning-WIDTHTRUNC: w_hazards.v:12:18: Operator ASSIGNW expects 4 bits on the Assign RHS, but Assign RHS's VARREF 'a' generates 8 bits.
%Warning-BLKSEQ: w_hazards.v:21:11: Blocking assignment '=' in sequential logic process
                                  : ... Suggest using delayed assignment '<='
%Warning-UNDRIVEN: w_hazards.v:25:14: Signal is not driven: 'floating_w'
%Warning-LATCH: w_hazards.v:15:3: Latch inferred for signal 'latch_q' (not all control paths of combinational always assign a value)
%Warning-UNOPTFLAT: w_hazards.v:9:16: Signal unoptimizable: Circular combinational logic: 'loop_y'
                    w_hazards.v:9:16:      Example path: loop_y
                    w_hazards.v:30:17:      Example path: ASSIGNW
                    w_hazards.v:29:8:      Example path: w_hazards.w_loop
                    w_hazards.v:31:17:      Example path: ASSIGNW
                    w_hazards.v:9:16:      Example path: loop_y
%Error: Exiting due to 5 warning(s)
```

读懂这五条报文的细节很有价值：

- **`UNOPTFLAT` 给出了闭环路径（Example path）**：它沿依赖图顺藤摸瓜打印出成环的每一个信号与赋值节点（`loop_y -> ASSIGNW -> w_loop -> ASSIGNW -> loop_y`）。在流水线前递（forwarding）或握手（`valid`/`ready`）组合环调试中，顺着这组 Example path 就能直接定位哪两个模块互等组合结果。
- **`LATCH` 指向 `always @(*)` 块头**：组合块里哪怕只漏掉一条 `else` 分支或忘记在块首写默认值，综合器就会插入电平敏感锁存器，破坏同步时序分析。

### 2.2 `w_case_combdly.v`：`CASEINCOMPLETE`、`COMBDLY` 与连带 `LATCH`

再看一个常见失误：在组合 `always @(*)` 里既漏写了 `case` 的 `default` 分支，又误用了非阻塞赋值 `<=`：

```verilog
  always @(*) begin
    case (sel)
      2'd0: y <= 4'd1;
      2'd1: y <= 4'd2;
    endcase
  end
```

运行 `verilator --lint-only -Wall w_case_combdly.v` 输出：

```text
%Warning-CASEINCOMPLETE: w_case_combdly.v:6:5: Case values incompletely covered (example pattern 0x2)
%Warning-COMBDLY: w_case_combdly.v:7:15: Non-blocking assignment '<=' in combinational logic process
                                       : ... This will be executed as a blocking assignment '='!
                  *** See https://verilator.org/warn/COMBDLY?v=5.052 before disabling this,
                  else you may end up with different sim results.
%Warning-COMBDLY: w_case_combdly.v:8:15: Non-blocking assignment '<=' in combinational logic process
%Warning-LATCH: w_case_combdly.v:5:3: Latch inferred for signal 'y' (not all control paths of combinational always assign a value)
%Error: Exiting due to 4 warning(s)
```

特别留意 `COMBDLY` 报文里的两行额外警告：`This will be executed as a blocking assignment '='!` 以及 `else you may end up with different sim results.`。因为 Verilator 会把组合逻辑里的 `<=` 强行按阻塞赋值 `=` 执行，而四值事件驱动仿真器会将其推迟到 NBA 区域，两者直接产生仿真语义分歧。一旦用 `-Wno-COMBDLY` 屏蔽，等于主动放行前后仿不一致的定时炸弹。

### 2.3 `DECLFILENAME`：文件名与模块名不匹配

将原本干净的 `w_clean.v`（内含 `module w_clean`）复制为 `build/wrong_name.v` 后执行 lint：

```text
%Warning-DECLFILENAME: build/wrong_name.v:1:8: Filename 'wrong_name' does not match MODULE name: 'w_clean'
%Error: Exiting due to 1 warning(s)
```

大型工程依赖 `-y <dir>` 自动按模块名搜寻对应 `<module>.v` 文件；保持“一文件一模块、文件名与模块名一致”不仅能消除 `DECLFILENAME`，也让依赖检索和目录导航保持可预期。

---

## 3 静态检查纪律：为什么禁用 `-Wno-fatal`

在默认情况下，Verilator 将任何未被关闭的 `%Warning-*` 都视作致命错误（退出码非零），最后打印 `%Error: Exiting due to N warning(s)`。

### 3.1 `-Wno-fatal` 与行级 `.vlt` 的实测对照

对前面报出 4 条警告的 `w_case_combdly.v` 执行两种不同处理方式：

1. **加全局 `-Wno-fatal`**：`verilator --lint-only -Wall -Wno-fatal w_case_combdly.v` 虽然仍打印 4 条警告，但命令退出码变成 `0`。在 Makefile 或 CI 流水线中，退出码 `0` 意味着继续编译并放行缺陷，久而久之屏幕滚动的数百行警告无人再看，真正致命的新增 `LATCH` 或 `UNOPTFLAT` 也会淹没其中。
2. **首选根因修复；确需豁免时用行级 `.vlt`**：对于自研 RTL，应当直接补齐 `default` 分支并改回 `=`；对于确实不能修改源码的外部只读 IP，通过 `.vlt` 文件精确锁定规则、文件与行号：

```verilog
`verilator_config
lint_off -rule CASEINCOMPLETE -file "*w_case_combdly.v" -lines 6
lint_off -rule COMBDLY -file "*w_case_combdly.v" -lines 7-8
lint_off -rule LATCH -file "*w_case_combdly.v" -lines 5
```

加上该 `.vlt` 文件后，`verilator --lint-only -Wall waiv_case.vlt w_case_combdly.v` 在不加 `-Wno-fatal` 的前提下以退出码 `0` 通过；只要该文件其他行新出现哪怕一条警告，CI 依然立即红灯拦截。

### 3.2 推荐的 RTL 静态门禁配置

对于可综合 RTL 仓库，建议把以下检查作为编译与提交前的固定门禁（显式传入 `--no-timing` 或不加 `--timing`，确保任何误写入 RTL 的 `#delay` 都会被立即拦截；纯 SV testbench 的 lint 才单独加 `--timing`）：

```bash
verilator --lint-only -Wall --no-timing -f filelist.f
```

配套三条执行纪律：

1. **零 `-Wno-fatal`**：始终保持警告即错误（warning-as-error），不让告警堆积。
2. **零全局 `-Wno-WIDTH` / `-Wno-LATCH` / `-Wno-UNOPTFLAT`**：命令行禁用整类警告会把所有模块都拉入盲区。
3. **每次 `.vlt` 豁免必须附带理由注释并限定到行号或模块**：定期复查 `.vlt` 清单，杜绝把设计 bug 伪装成“已知豁免”。

---

## 4 实测证据索引

| 验证项 | 关键命令与文件 | 实测观测结果 |
| --- | --- | --- |
| 干净模块零告警基线 | `verilator --lint-only -Wall w_clean.v` | 零警告，退出码 `0` |
| 五类核心硬件缺陷识别 | `verilator --lint-only -Wall w_hazards.v` | 依次报告 `WIDTHTRUNC`、`BLKSEQ`、`UNDRIVEN`、`LATCH`、`UNOPTFLAT`（附闭环路径），退出非零 |
| `case` 漏项与组合块 `<=` 拦截 | `verilator --lint-only -Wall w_case_combdly.v` | 报告 `CASEINCOMPLETE`、`COMBDLY`（含仿真分歧提示）与连带 `LATCH`，退出非零 |
| 文件名与模块名一致性 | `verilator --lint-only -Wall build/wrong_name.v` | 报告 `DECLFILENAME`（`'wrong_name'` vs `'w_clean'`），退出非零 |
| `-Wno-fatal` 与行级 `.vlt` 对照 | `-Wno-fatal` vs `build/waiv_case.vlt` | 二者均退出 `0`，前者全局放行所有警告，后者仅精准豁免指定文件与行号 |

---

## 5 依据

1. Verilator User's Guide（Release 5.054，`docs/sources/verilator/verilator-guide.pdf`）：Ch.14 Errors and Warnings（14.1–14.3）、Ch.12 Configuration Files。
2. 本机 Verilator 5.052 手册页（`verilator.1`）：`--lint-only`、`-Wall`、`-Wno-fatal`、`-Werror-*` 条目。
