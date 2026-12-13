# NEMU RV32IM 指令执行与显式验证（PA2.1）研发复盘纪实

| 属性 | 内容 |
| --- | --- |
| 状态 | **参考工程初稿**（完整记录参考工程 `ysyx-workbench-ref` D3 / PA2 阶段 1 探路、实现、排障与全量验收；正式工程尚未修改） |
| 参考工程提交区间 | `fc97f94`（PA1 收官） -> `5b37d5f`（`2026-12-13`，主实现 `9c6c9a4` + 审查加固 `5b37d5f`，9 个文件 `+1064 / -3`，生产代码 `inst.c` `+65 / -2`） |
| 正式工程对照基线 | `ysyx-workbench` `e502583`（仅完成 T0 测试源接入，本轮未向正式仓写入任何文件） |
| 关联立项单 | [Todo/D3-RISC-V指令集与NEMU执行.md](../../../Todo/D3-RISC-V指令集与NEMU执行.md) |
| 姊妹设计篇 | [design.md](design.md) |

---

## 1. 立项元信息与双仓基线

### 1.1 交付目标（Goals）

1. **参考工程独立先行**：在沙箱项目 `ysyx-ref`（`STUDYLAB_PROJECT=ysyx-ref`）中离线独立克隆 `am-kernels`（`9c433f7`，删除所有指向正式仓的 remote），跑通 D3 / PA2 阶段 1 全部工程增量 T0~T6，沉淀可复核的显式批处理判据与覆盖审计证据。
2. **完整覆盖 RV32IM 执行路径与边界**：实现 RV32I 37 条算术/逻辑/移位/比较/访存/分支/跳转指令、RV32M 8 条乘除指令与 `ebreak` 停机（共 46 条），并对 `cpu-tests` 未命中的指令与宿主 C 陷阱建立纯汇编定向验证。
3. **诚实汇报三份指令清单**：区分规范全集、36 组 `cpu-tests` 静态指令与动态执行指令，明确标出暂缓用例（`string`、`hello-str`）与未实现系统/CSR 指令（`fence`、`ecall`、`Zicsr`）。

### 1.2 非目标与刻意简化（Non-Goals & Simplifications）

- 本阶段不向正式工程 `ysyx-workbench` 写入任何代码或配置。
- 不提前实现 `klib` 字符串函数（`string` 与 `hello-str` 按 PA 2.2 交 D5 补验）、不提前实现 `ecall`/`Zicsr` 特权指令与 `iringbuf`/DiffTest 链路（分别交后续 CTE 与 D7 阶段）。

---

## 2. RTFSC 源码调研与分析

动工前对参考工程 `fc97f94` 与 `am-kernels` `9c433f7` 的关键骨架文件逐站核查，得出以下直接约束实现的结论：

### 第一站：NEMU 单步执行与取指译码骨架
- **源码分析**：
  - `nemu/src/cpu/cpu-exec.c:51-55`：`exec_once()` 先令 `s->pc = pc; s->snpc = pc;`，调用 `isa_exec_once(s)` 后将 `s->dnpc` 写回 `cpu.pc`。
  - `nemu/include/cpu/ifetch.h:20-24`：`inst_fetch(&s->snpc, 4)` 读入 4 字节指令并把 `s->snpc` 自增 `4`。
  - `nemu/src/isa/riscv32/inst.c:25-78`：原骨架仅支持 `TYPE_I`/`TYPE_U`/`TYPE_S`/`TYPE_N` 与 `auipc`/`lbu`/`sb`/`ebreak`/`inv`；`decode_exec()` 开头默认置 `s->dnpc = s->snpc`，末尾固定执行 `R(0) = 0`。
- **结论**：非跳转指令无需触碰 `s->dnpc`；跳转与分支指令必须写入 `s->dnpc` 而非修改 `s->snpc`（`jal`/`jalr` 还需把 `s->snpc` 写入 `R(rd)`）。`R(0) = 0` 已在末尾统一兜底，`x0` 写保护不需要在每条指令内重复判 `rd != 0`。

### 第二站：编译期位模式匹配与符号扩展宏
- **源码分析**：
  - `nemu/include/cpu/decode.h:30-98`：`pattern_decode()` 通过 64 级宏展开计算 `key`/`mask`/`shift`，`INSTPAT` 命中后由 `goto *(__instpat_end)` 跳出。
  - `nemu/include/macro.h:86-88`：`BITS(x, hi, lo)` 抽取 `[hi:lo]` 位段；`SEXT(x, len)` 通过匿名位域结构体 `{ int64_t n : len; }` 完成符号扩展并返回 `uint64_t`。
- **结论**：`SEXT(BITS(i, 31, 31), 1) << 12` 与 `<< 20` 可直接铺满高位符号位，与其余位段按位或后截断为 `word_t` 即可精确构造 `immB` 与 `immJ`；移位指令需锁定 `funct7` 全部 7 位，防止非法移位编码误匹配。

### 第三站：AM 编译配置与启动退出协议
- **源码分析**：
  - `abstract-machine/scripts/isa/riscv.mk:1` 默认 `CROSS_COMPILE := riscv64-linux-gnu-`；`scripts/riscv32-nemu.mk:4-5` 覆盖为 `-march=rv32im_zicsr -mabi=ilp32` 与 `-melf32lriscv`。
  - `abstract-machine/am/src/riscv/nemu/start.S:5-8`：入口 `_start` 执行 `mv s0, zero`、`la sp, _stack_pointer`、`call _trm_init`。
  - `abstract-machine/am/src/platform/nemu/trm.c:14-24` 与 `include/nemu.h:14`：`_trm_init()` 调用 `main(mainargs)` 后将返回值传入 `halt(ret)` -> 内联汇编 `mv a0, %0; ebreak`。
- **结论**：沙箱环境中 `riscv64-linux-gnu-gcc` 缺少 `gnu/stubs-ilp32.h`，镜像构建必须显式指定 `CROSS_COMPILE=riscv64-unknown-elf-` 与 `CFLAGS=-ffreestanding`；`dummy` 与 `wrong` 的最短执行路径仅需在原 4 指令基础上新增 `addi`、`jal`、`jalr`、`sw` 即可跑通完整启动与退出。

### 第四站：上游批处理假绿 Bug 与日志截断门控
- **源码分析**：
  - `abstract-machine/scripts/platform/nemu.mk:15,29-30`：`NEMUFLAGS` 仅含 `-l .../nemu-log.txt`，未传 `-b`，直接 `make run` 会掉入 SDB 交互提示符。
  - `am-kernels/tests/cpu-tests/Makefile:26-28`：
    ```makefile
    run: all
    	@cat $(RESULT)
    	@grep -q "FAIL" $(RESULT) | grep -v "wrong\]"; FAIL=$$?; rm $(RESULT); test $$FAIL -ne 0
    ```
    第一段 `grep -q` 静默不向标准输出打印任何行，下游 `grep -v "wrong\]"` 永远无输入并返回退出码 `1`，导致 `test 1 -ne 0` 恒成立，外层 `make run` 无论失败多少用例均返回 `0`（假绿）。
  - `nemu/src/utils/log.c:33-36`：`log_enable()` 受 `CONFIG_TRACE_START <= g_nr_guest_inst <= CONFIG_TRACE_END`（默认上限 `10000`）门控；指令数超过 10,000 后 `Log()` 仍输出到 stdout，但不再写入 `--log` 文件。
- **结论**：必须编写独立显式批处理脚本 `check-pa2.sh`，用 `-b` 与 `timeout` 逐项执行并分别核对退出码、日志文件非空及 stdout/log 双源终止标记，同时用负向变异验证破坏单个正例时总判定必转红。

---

## 3. 架构决策记录（ADR）

| 编号 | 决策主题 | 背景约束 | 备选方案 | 最终决定与否决理由 | 影响范围 |
| --- | --- | --- | --- | --- | --- |
| **ADR-01** | 批处理验收入口 | 上游 `cpu-tests/Makefile:28` 存在 `grep -q` 管道假绿，且不校验 `wrong` 是 `BAD TRAP` 还是 `ABORT` 崩溃 | A. 直接修改独立仓库 `am-kernels` 内的 `Makefile`<br>B. 保持 `am-kernels` 干净不动，在 `nemu/tests/pa2/check-pa2.sh` 建立显式批处理测试器并挂入 `make pa2-check` | **选定 B**。A 方案会污染独立上游仓库 `am-kernels`；B 方案既能逐项检验退出码、超时、日志与终止原因，又可直接通过 `PA2_IMG_DIR` 支持镜像注错自检 | `nemu/tests/pa2/check-pa2.sh`, `nemu/Makefile` |
| **ADR-02** | `cpu-tests` 未覆盖指令的验证方式 | GCC 编译全部 36 个 `cpu-tests` 后静态从未发出 `lb`、`slti`、`ori`、`slt`、`mulhsu`，且难覆盖 `div(x,0)`、`INT32_MIN/-1`、`jalr` 奇数偏移等边界 | A. 写更多 C 用例寄望编译器生成目标指令<br>B. 编写 `.option norvc` 纯汇编微测试 `edge_rv32im.S`，并用 `objdump -d -M no-aliases` 断言全部 46 条指令存在 | **选定 B**。编译器优化容易把 C 表达式折叠或改写为等价指令序列，纯汇编可 100% 确定性驱动每条目标指令与精确边值向量 | `nemu/tests/pa2/edge_rv32im.S` |
| **ADR-03** | `mulh`/`mulhsu` 宿主 C 写法 | 有符号 64 位负数右移在 C 标准中属实现定义行为；`mulhsu` 混用 `int64_t` 与 `uint64_t` 极易写错符号扩展 | A. 直接对 `int64_t` 乘积做 `>> 32`<br>B. 符号/零扩展至 64 位后在 `uint64_t` 下执行 `>> 32` | **选定 B**。`mulh` 极值不溢出 `int64_t`，`mulhsu` 真实积在 `[-2^63+2^31, 2^63-2^31-2^32+1]` 内，转 `uint64_t` 后逻辑右移 32 位彻底消除实现定义风险 | `nemu/src/isa/riscv32/inst.c:120-122` |
| **ADR-04** | 长用例日志门控下的判定口径 | `crc32`（16,349 条）与 `narcissistic`（10,080 条）超过默认 `CONFIG_TRACE_END=10000`，`--log` 末尾不含 `HIT GOOD TRAP` | A. 调大 Kconfig `CONFIG_TRACE_END` 以写入完整日志<br>B. 保持默认 Kconfig 不变，`check-pa2.sh` 同时校验 `-s "$log"`（日志已生成非空）与 stdout/log 双源终止标记 | **选定 B**。保持默认配置贴近真实大负载运行条件，避免无限制写满超大 trace 日志，同时严守缺日志即报错规则 | `nemu/tests/pa2/check-pa2.sh:68-74, 103-109` |

---

## 4. 分阶段开发与验证时间线

| 阶段 / 轮次 | 日期 | 仓库 / 改动范围 | 执行操作与验证流程 | 沙盒验证证据（`runId` / 结果） |
| --- | --- | --- | --- | --- |
| **Round 0：环境核查与 T0 接入** | `2026-12-13` | `ysyx-workbench-ref`（`.gitignore`、`tools/cpu-images.sh`、离线克隆 `am-kernels` `9c433f7` 并删除 remote） | 检查 `STUDYLAB_PROJECT=ysyx-ref` 与 `riscv64-unknown-elf-gcc 14.2.0`；执行 `cpu-images.sh --all` 生成 36 组镜像；用旧 NEMU 跑 `dummy` 采集首错基线 | `studylab-ysyx-ref-20261213T163847-e5bc2c8c`（环境核查通过）；`studylab-ysyx-ref-20261213T164008-214fd2d4`（`TOTAL_BUILT=36`，旧 NEMU 在 `0x80000000` 报 `0x00000413` `ABORT`，`rc=1`） |
| **Round 1：判据先行与红轮验证** | `2026-12-13` | `nemu/tests/pa2/{edge_rv32im.S, check-pa2.sh, mutate-pa2.sh, coverage-audit.py}`、`nemu/Makefile` | 编写显式批处理套件、78 项定向汇编边界测试、8 项变异自检与三清单审计脚本；在未改动 NEMU 上执行 `t1` 与 `edge` 红轮验证 | `studylab-ysyx-ref-20261213T164448-2cfe1355`（`edge` 确认 46 条目标指令在位；`dummy`、`wrong`、`edge` 全按预期转红，`RED_T1_RC=1`、`RED_EDGE_RC=1`） |
| **Round 2：T1 最短启动路径** | `2026-12-13` | `nemu/src/isa/riscv32/inst.c` | 新增 `TYPE_J`、`immJ()` 与 `addi`/`jal`/`jalr`/`sw` 四条最小启动指令，执行 `check-pa2.sh t1` | `studylab-ysyx-ref-20261213T164607-15aadf76`（`3 PASS / 0 FAIL`：`dummy` 13 条指令 `HIT GOOD TRAP` `rc=0`；`wrong` `HIT BAD TRAP` `rc=1`） |
| **Round 3：T2~T4 完整 RV32IM 与首轮全量排障** | `2026-12-13` | `nemu/src/isa/riscv32/inst.c` | 补齐 `TYPE_R`/`TYPE_B`、`immB()` 与其余 38 条 RV32IM 指令（全 46 条）；首跑 `make pa2-check` 暴露 `crc32`/`narcissistic` 超 10,000 条指令日志截断问题 | `studylab-ysyx-ref-20261213T164734-3c5ebb94`（`edge` 78/78 一次全过，31 正例 + `wrong` + PA1 29/29 全过，仅 `crc32`/`narcissistic` `rc=0` 缺 log 尾行） |
| **Round 4：修正日志判定并全量终验提交** | `2026-12-13` | `nemu/tests/pa2/check-pa2.sh`、`nemu/.gitignore` | 修正 `check-pa2.sh` 为 `-s "$log"` 加 stdout/log 双源终止校验；复跑 `make pa2-check`、`mutate-pa2.sh`、`coverage-audit.py`、`make count`；本地提交 `9c6c9a4` | `studylab-ysyx-ref-20261213T164846-083205a9`（**`40 PASS / 0 FAIL / 2 DEFERRED`**、**`8 OK / 0 BAD`**、联合动态覆盖 **`46/46`**）；提交日志 `studylab-ysyx-ref-20261213T165221-ada8e9f0` |
| **Round 5：独立盲审修复与分段全验** | `2026-12-13` | `nemu/tests/pa2/{check-pa2.sh, mutate-pa2.sh}` | 独立盲审发现 `check-pa2.sh t3` 误写 `max3`/`shuixianhua`；修正为 `max`/`narcissistic`，收紧 `wrong` 退出码至 `< 128`，并为 `mutate-pa2.sh` 增加编译成功守卫；逐一复跑 `t1/t2/t3/t4/all` 与 `mutate-pa2.sh` 并提交 `5b37d5f` | `studylab-ysyx-ref-20261213T170229-7e55445d`（`t1..t4` 全绿、`pa2-check` **`40 PASS / 0 FAIL / 2 DEFERRED`**、`mutate-pa2.sh` **`8 OK / 0 BAD`**） |

---

## 5. 完整缺陷与排障尸检档案（Bug Postmortems）

### Bug R1：`crc32` 与 `narcissistic` 退出码为 0 却被 `check-pa2.sh` 判 `no trap marker`
- **现象与最小复现**：Round 3 运行 `make pa2-check`（`studylab-ysyx-ref-20261213T164734-3c5ebb94`）时，33 个正例中有 31 个通过，唯独 `crc32` 与 `narcissistic` 返回 `rc=0` 却在 `--log` 文件中找不到 `HIT GOOD TRAP`。
- **排查与病理根因**：查阅 `nemu/src/utils/log.c:33-36` 发现 `log_enable()` 将日志文件写入门控在 `g_nr_guest_inst <= CONFIG_TRACE_END`（默认 `10000`）。已通过的 31 个正例中指令数最大为 `matrix-mul`（`8,967`），而 `crc32` 执行 `16,349` 条、`narcissistic` 执行 `10,080` 条，均越过上限，导致结尾的 `Log("nemu: HIT GOOD TRAP ...")` 仅打印到 stdout 而未落入 `--log` 文件。这也同时解释了 `coverage-audit.py` 在 34 个运行用例的 `itrace` 日志中仅捕获到 `32` 次 `ebreak`（`34 - 2 = 32`）。
- **修复与防呆规律**：保留 `-s "$log"` 校验防止缺日志漏检，将终止标记匹配源改为 stdout（同时检查 stdout 与 log 均无 `ABORT`/`invalid opcode`）。此后编写 NEMU 日志解析工具时必须明确标注 `CONFIG_TRACE_END` 窗口边界。

### Bug R2：编写 `edge_rv32im.S` 时的三处手工期望与偏移前置排雷
- **现象**：在送入沙箱编译前对 `edge_rv32im.S` 进行双源交叉验算，发现三处手算偏差：
  1. `0xa5a55a5a ^ 0x0f0ff0f0` 期望误写少一位（`0xaaaaaaa` 应为 `0xaaaaaaaa`）；
  2. `jalr x0, 0(t0)` 测试段相对 `auipc` 偏移写为 `+12`（指向跳过指令 `j fail_jalr` 本身，实际目标 `CHECK_EQ` 位于 `+16`）；
  3. `0x12345678 * 0x9abcdef0` 高 32 位手算偏差，经 64 位整数工具与恒等式 `mulh = mulhu - a (mod 2^32)` 双重校验修正为 `mulhu = 0x0b00ea4e`、`mulh = 0xf8cc93d6`。
- **防呆规律**：定向 ISA 边界向量的高宽乘积与补码期望禁止纯心算，必须由独立大整数或 64 位脚本计算并交叉验算。

### Bug R3：`nemu/.gitignore` 白名单拦截 `.py` 与 `.S` 测试脚本入库
- **现象与最小复现**：提交 `9c6c9a4` 前执行 `git add nemu/tests/pa2/*` 被拒绝，提示 `coverage-audit.py` 与 `edge_rv32im.S` 被忽略（`studylab-ysyx-ref-20261213T165142-3e1e296f`）。
- **根因与修复**：`nemu/.gitignore` 采用全拒绝 + 白名单策略，此前未放行 `.py` 与大小写敏感路径下的 `.S`。在 `nemu/.gitignore` 增补 `!*.py` 与 `!*.S` 后顺利提交。

### Bug R4：`check-pa2.sh t3` 分段模式用例名笔误与变异脚本缺少编译守卫
- **现象与根因**：独立盲审发现 `check-pa2.sh` 的 `run_t3()` 列表误写了 `max3` 与 `shuixianhua`（实际用例名为 `max` 与 `narcissistic`），此前因 `all` 直接走 `t5` 遍历 `tests/*.c` 未覆盖到 `t3` 入口；同时 `mutate-pa2.sh` 仅检查非零退出，若变异意外破坏编译可能造成假阳通过。
- **修复与复验**：修正 `run_t3()` 用例名、收紧 `wrong` 退出码至 `rc < 128`，并在 `expect_red_stage` 强制校验 `[PASS] NEMU builds cleanly`。在 `studylab-ysyx-ref-20261213T170229-7e55445d` 逐一复跑 `t1`/`t2`/`t3`/`t4`/`all` 与 `mutate-pa2.sh` 全绿后提交 `5b37d5f`。

---

## 6. 全量覆盖矩阵与验收账本（参考工程初稿）

### 6.1 36 组 `cpu-tests` 逐项验收台账（`studylab-ysyx-ref-20261213T164846-083205a9`）

- **33 个普通正例全部 `HIT GOOD TRAP`（`rc=0`）**：
  `add`(845)、`add-longlong`(1267)、`bit`(313)、`bubble-sort`(3084)、`crc32`(16349)、`div`(868)、`dummy`(13)、`fact`(476)、`fib`(527)、`goldbach`(1430)、`if-else`(276)、`leap-year`(2020)、`load-store`(384)、`matrix-mul`(8967)、`max`(873)、`mersenne`(4754)、`min3`(1054)、`mov-c`(79)、`movsx`(130)、`mul-longlong`(250)、`narcissistic`(10080)、`pascal`(3132)、`prime`(5209)、`quick-sort`(3265)、`recursion`(4669)、`select-sort`(2856)、`shift`(324)、`sub-longlong`(1267)、`sum`(528)、`switch`(220)、`to-lower-case`(1924)、`unalign`(200)、`wanshu`(1893)。
- **1 个预期失败用例**：`wrong`（`HIT BAD TRAP`，`rc=1`，无 `ABORT` 或超时）。
- **2 个按 PA 2.2 显式暂缓用例**：`string`、`hello-str`（待 D5 实现 `klib` 后补验）。

### 6.2 RV32IM + Zicsr 三清单逐指令覆盖矩阵

以下数据由 `python3 nemu/tests/pa2/coverage-audit.py` 在 `studylab-ysyx-ref-20261213T164846-083205a9` 实测采集（`Static(36)` 统计 36 个 ELF 经 `objdump -d -M no-aliases` 去别名后的出现次数；`Dyn(34)` 为 34 个可运行用例在 `CONFIG_TRACE_END=10000` 窗口内的动态执行频次；`EdgeDyn` 为 `edge_rv32im.S` 420 条动态指令的补齐频次）：

| 分组 | 指令 | `inst.c` 实现 | 36 镜像静态数（涉及镜像数） | 34 用例动态数 | `edge` 动态数 | 说明与边界状态 |
| --- | --- | --- | --- | --- | --- | --- |
| RV32I | `lui` / `auipc` | YES / YES | 16 (9) / 233 (36) | 41 / 949 | 97 / 6 | 已覆盖 |
| RV32I | `jal` / `jalr` | YES / YES | 394 (36) / 104 (36) | 1633 / 1791 | 1 / 3 | `edge` 额外验证 `rd==rs1` 与 `& ~1` |
| RV32I | `beq` / `bne` | YES / YES | 63 (34) / 95 (31) | 3537 / 7816 | 80 / 7 | 已覆盖双向分支 |
| RV32I | `blt` / `bge` | YES / YES | 16 (4) / 32 (10) | 746 / 1607 | 2 / 2 | 已覆盖有符号边界 |
| RV32I | `bltu` / `bgeu` | YES / YES | 5 (3) / 3 (3) | 116 / 57 | 2 / 2 | 已覆盖无符号边界 |
| RV32I | **`lb`** | YES | **0 (0)** | **0** | **2** | 36 镜像未生成，由 `edge` 补验与 M3 变异锁定 |
| RV32I | `lh` / `lw` / `lbu` / `lhu` | YES | 1(1) / 393(34) / 54(8) / 1(1) | 8 / 7528 / 195 / 8 | 2 / 4 / 1 / 1 | 已覆盖符号与零扩展 |
| RV32I | `sb` / `sh` / `sw` | YES | 13(5) / 2(2) / 383(36) | 35 / 9 / 2672 | 1 / 1 / 4 | `edge` 额外校验相邻字节哨兵 |
| RV32I | `addi` / `sltiu` / `xori` / `andi` | YES | 1154(36) / 79(33) / 9(4) / 26(6) | 17267 / 1021 / 16 / 1835 | 135 / 3 / 1 / 1 | 已覆盖 |
| RV32I | **`slti`** / **`ori`** | YES / YES | **0 (0)** / **0 (0)** | **0** / **0** | **2** / **1** | 36 镜像未生成，由 `edge` 补验 |
| RV32I | `slli` / `srli` / `srai` | YES | 58(13) / 21(7) / 13(4) | 2164 / 2624 / 224 | 2 / 2 / 2 | `edge` 验证 `shamt=0,1,31` 与 M2 变异 |
| RV32I | `add` / `sub` / `sll` / `sltu` | YES | 52(20) / 75(25) / 12(3) / 11(5) | 4151 / 3770 / 24 / 449 | 7 / 3 / 2 / 2 | `edge` 覆盖 `rs2>=32` 移位截断 |
| RV32I | **`slt`** | YES | **0 (0)** | **0** | **1** | 36 镜像未生成，由 `edge` 补验 |
| RV32I | `xor` / `srl` / `sra` / `or` / `and` | YES | 15(5) / 20(2) / 1(1) / 29(8) / 11(3) | 1983 / 8 / 8 / 290 / 1300 | 1 / 2 / 3 / 1 / 1 | 已覆盖 |
| RV32M | `mul` / `mulh` / `mulhu` | YES | 15(7) / 4(3) / 3(1) | 3760 / 111 / 1194 | 3 / 3 / 2 | `edge` 验证 64 位高半极值 |
| RV32M | **`mulhsu`** | YES | **0 (0)** | **0** | **3** | 36 镜像未生成，由 `edge` 与 M5 变异锁定 |
| RV32M | `div` / `divu` / `rem` / `remu` | YES | 1(1) / 2(1) / 5(4) / 2(1) | 100 / 70 / 1891 / 70 | 6 / 3 / 6 / 3 | `edge` 验证除零与 `INT32_MIN/-1` 及 M6 变异 |
| RV32I-SYS | `ebreak` | YES | 71 (36) | 32 | 1 | NEMU 平台退出协议（2 长用例超 trace 窗口未记尾行） |
| RV32I-SYS | `fence` / `ecall` | **NO** | 0 (0) / 0 (0) | 0 / 0 | 0 / 0 | 显式未实现，留待缓存一致性与 CTE 异常阶段 |
| Zicsr | `csrrw/s/c`、`csrrwi/si/ci` | **NO** | 0 (0) | 0 | 0 | 显式未实现，留待特权级与异常阶段 |

### 6.3 正式工程对照占位

本纪实当前处于**参考工程初稿**阶段（正式工程 `ysyx-workbench` 保持基线 `e502583` 零改动）。待正式工程独立完成 D3 / PA2.1 并通过验收后，本节将补充双仓代码差异审计、正式工程实测日志并将专题升格为「正式工程定稿」。
