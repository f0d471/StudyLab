# NEMU RV32IM 指令执行与显式验证（PA2.1）开发监控与研发复盘纪实

| 属性 | 内容 |
| --- | --- |
| 状态 | **参考工程初稿**（完整记录参考工程 `ysyx-workbench-ref` D3 / PA2 阶段 1 调研、实现、排障、盲审加固与全量验收；正式工程尚未修改） |
| 参考工程提交区间 | `fc97f94`（PA1 收官） -> `5b37d5f`（`2026-12-13`，主实现 `9c6c9a4` + 盲审加固 `5b37d5f`，9 个文件 `+1,064 / -3`，生产代码 `inst.c` `+65 / -2`） |
| 正式工程对照基线 | `ysyx-workbench` `e502583`（仅完成 T0 测试源接入，本轮未向正式仓写入任何文件） |
| 关联立项单 | [Todo/D3-RISC-V指令集与NEMU执行.md](../../../Todo/D3-RISC-V指令集与NEMU执行.md) |
| 姊妹设计篇 | [design.md](design.md) |

---

## 1. 立项元信息与双仓基线

### 1.1 交付目标（Goals）

1. **双仓隔离先行探路**：在独立参考沙箱 `ysyx-ref`（`STUDYLAB_PROJECT=ysyx-ref`）中离线独立克隆 `am-kernels`（`ics2026`，提交 `9c433f7cf4b4e05d09543bf7e269b23502d1b2b6`，克隆后移除全部 remote），完整完成 D3 / PA2 阶段 1 的 T0~T6 工程任务并留存全套沙盒 `runId` 原始证据。
2. **补齐 RV32IM 指令执行模型与边界防护**：在 `nemu/src/isa/riscv32/inst.c` 补全 6 种格式译码（`R/I/S/B/U/J`）、`immB()`/`immJ()` 位重排及 46 条 RV32IM + `ebreak` 指令，显式隔离移位越界、64 位混合符号乘法高半部、除零与 `INT32_MIN / -1` 等宿主 C 陷阱。
3. **建设反假绿显式验证与三清单覆盖体系**：规避上游 `cpu-tests/Makefile` 假绿管道，独立编写显式批处理回归（`check-pa2.sh`）、78 断言纯汇编定向边界微测试（`edge_rv32im.S`）、8 项带编译守卫负向变异自检（`mutate-pa2.sh`）与三清单指令覆盖审计（`coverage-audit.py`），诚实披露每条指令的覆盖状态。

### 1.2 非目标与刻意简化（Non-Goals & Simplifications）

- 严守双工程隔离边界：本轮不向正式工程 `ysyx-workbench` 写入任何文件，也不改动 `ysyx` 沙箱配置。
- 不提前实现 `klib` 字符串函数（`string` 与 `hello-str` 按 PA 2.2 显式标记 `DEFERRED`，交 D5 补验）。
- 不提前实现 `fence`、`ecall`、`Zicsr` 6 条指令及异常/特权级状态机，不提前搭建 `iringbuf` 与 DiffTest 链路（分别交后续 CTE 与 D7 阶段）。

---

## 2. RTFSC 源码调研与分析

动工前沿执行链路对参考仓基线 `fc97f94` 与 `am-kernels` `9c433f7` 的 6 个关键源码站点逐一解剖。以下各站的源码分析与结论构成本轮实现与测试架构的直接依据。

### 第一站：指令执行循环、三 PC 流转与取指步进（`cpu-exec.c:51-91`, `ifetch.h:20-24`）
- **源码分析**：
  ```c
  // nemu/src/cpu/cpu-exec.c:51-55
  static void exec_once(Decode *s, vaddr_t pc) {
    s->pc = pc;
    s->snpc = pc;
    isa_exec_once(s);
    cpu.pc = s->dnpc;
  ```
  ```c
  // nemu/include/cpu/ifetch.h:20-24
  static inline uint32_t inst_fetch(vaddr_t *pc, int len) {
    uint32_t inst = vaddr_ifetch(*pc, len);
    (*pc) += len;
    return inst;
  }
  ```
  在 `execute(n)`（`cpu-exec.c:82-91`）中，每拍先调用 `exec_once(&s, cpu.pc)`，接着 `g_nr_guest_inst++`，再进入 `trace_and_difftest(&s, cpu.pc)`，若 `nemu_state.state != NEMU_RUNNING` 立刻 `break`。
- **结论**：`inst_fetch(&s->snpc, 4)` 只推进 `s->snpc` 到 `s->pc + 4`，不会修改 `s->pc`；最终更新架构程序计数器 `cpu.pc` 唯一来自 `s->dnpc`。因此顺序指令无需操作 PC，跳转和分支指令必须修改 `s->dnpc` 而不能修改 `s->snpc`（`jal`/`jalr` 仍需使用 `s->snpc` 写入链接寄存器）。

### 第二站：编译期模式折叠与符号扩展原语（`decode.h:30-100`, `macro.h:86-88`）
- **源码分析**：
  ```c
  // nemu/include/cpu/decode.h:90-97
  #define INSTPAT(pattern, ...) do { \
    uint64_t key, mask, shift; \
    pattern_decode(pattern, STRLEN(pattern), &key, &mask, &shift); \
    if ((((uint64_t)INSTPAT_INST(s) >> shift) & mask) == key) { \
      INSTPAT_MATCH(s, ##__VA_ARGS__); \
      goto *(__instpat_end); \
    } \
  } while (0)
  ```
  ```c
  // nemu/include/macro.h:86-88
  #define BITMASK(bits) ((1ull << (bits)) - 1)
  #define BITS(x, hi, lo) (((x) >> (lo)) & BITMASK((hi) - (lo) + 1))
  #define SEXT(x, len) ({ struct { int64_t n : len; } __x = { .n = x }; (uint64_t)__x.n; })
  ```
- **结论**：`INSTPAT` 命中后经 `goto *(__instpat_end)` 短路退出，故全通配兜底项 `inv` 必须排在末尾，且 `slli`/`srli`/`srai` 必须锁定 `bit[31:25]` 全 7 位以拦截非法 RV32 移位编码。`SEXT` 返回无符号 `uint64_t`，对其执行 `<< 12`（`immB`）与 `<< 20`（`immJ`）属于无符号左移，无 C 语言负数左移 UB，且能直接把符号位铺满高位。

### 第三站：初始 4 指令骨架与操作数译码边界（`inst.c:25-78`，基线 `fc97f94`）
- **源码分析**：
  ```c
  // nemu/src/isa/riscv32/inst.c:25-34 (fc97f94, 节选)
  enum {
    TYPE_I, TYPE_U, TYPE_S,
    TYPE_N, // none
  };
  #define immI() do { *imm = SEXT(BITS(i, 31, 20), 12); } while(0)
  #define immU() do { *imm = SEXT(BITS(i, 31, 12), 20) << 12; } while(0)
  #define immS() do { *imm = (SEXT(BITS(i, 31, 25), 7) << 5) | BITS(i, 11, 7); } while(0)
  ```
  `decode_exec()` 内仅有 `auipc`、`lbu`、`sb`、`ebreak`、`inv` 五条 `INSTPAT`，并在 `INSTPAT_END()` 后固定写有 `R(0) = 0;`（原第 70 行）。
- **结论**：需扩展枚举补全 `TYPE_R`、`TYPE_B`、`TYPE_J`，并补齐 `immB()`、`immJ()` 宏与 `decode_operand()` 分支；`decode_operand()` 已先将 `R(rs1)` 读入局部变量 `src1`，配合 `jalr` 先算 `dnpc` 再写 `R(rd)` 可天然避免 `rd == rs1` 覆盖；末尾 `R(0) = 0` 已统一兜底 `x0` 硬连线零。

### 第四站：AM 编译配置与裸机启动退出链（`riscv.mk:1`, `riscv32-nemu.mk:4-5`, `start.S:5-8`, `trm.c:14-24`, `nemu.h:14`）
- **源码分析**：
  - `abstract-machine/scripts/isa/riscv.mk:1` 默认 `CROSS_COMPILE := riscv64-linux-gnu-`；`scripts/riscv32-nemu.mk:4-5` 将编译参数覆写为 `-march=rv32im_zicsr -mabi=ilp32` 与 `-melf32lriscv`。
  - `abstract-machine/am/src/riscv/nemu/start.S:5-8`：`_start` 执行 `mv s0, zero`、`la sp, _stack_pointer`、`call _trm_init`。
  - `abstract-machine/am/src/platform/nemu/trm.c:14-24` 与 `include/nemu.h:14`：`_trm_init()` 调用 `main(mainargs)` 后将返回值交给 `halt(ret)`，展开为内联汇编 `mv a0, %0; ebreak`。
- **结论**：本机沙箱中 `riscv64-linux-gnu-gcc` 缺少 32 位 multilib 头 `gnu/stubs-ilp32.h`，单加 `-ffreestanding` 仍会在 `klib` 的 `limits.h` 报错，因此镜像构建必须统一指定 `CROSS_COMPILE=riscv64-unknown-elf-`（14.2.0）并附带 `CFLAGS=-ffreestanding`。

### 第五站：`dummy` 与 `wrong` 完整静态反汇编解剖（12 条指令同构路径）
- **源码分析**（采集自 `studylab-ysyx-ref-20261213T164008-214fd2d4`）：
  ```text
  80000000 <_start>:
  80000000: 00000413  li    s0,0         # addi s0, zero, 0
  80000004: 00009117  auipc sp,0x9       # 已有
  80000008: ffc10113  addi  sp,sp,-4     # 80009000 <_end>
  8000000c: 00c000ef  jal   80000018     # 需 TYPE_J + immJ + jal
  80000010 <main>:
  80000010: 00000513  li    a0,0         # wrong 在此处为 00100513 (li a0, 1)
  80000014: 00008067  ret                # jalr zero, 0(ra)
  80000018 <_trm_init>:
  80000018: ff010113  addi  sp,sp,-16
  8000001c: 00000517  auipc a0,0x0       # 已有
  80000020: 01c50513  addi  a0,a0,28     # 80000038 <_etext>
  80000024: 00112623  sw    ra,12(sp)    # 需 sw
  80000028: fe9ff0ef  jal   80000010     # 负偏移 -24 回跳 main
  8000002c: 00050513  mv    a0,a0        # addi a0, a0, 0
  80000030: 00100073  ebreak             # 已有 -> NEMUTRAP(0x80000030, a0)
  ```
- **结论**：`dummy` 与 `wrong` 共享完全相同的 13 拍动态指令轨迹，唯一差别在 `0x80000010` 装载到 `a0` 的立即数（`0` vs `1`）。T1 最短启动路径只需在骨架 4 指令上补齐 `addi`、`jal`、`jalr`、`sw` 四条指令，即可同时验证 `dummy` 的 `HIT GOOD TRAP` 与 `wrong` 的 `HIT BAD TRAP`。

### 第六站：上游批处理假绿陷阱与日志截断门控（`platform/nemu.mk:15,30`, `cpu-tests/Makefile:26-28`, `log.c:33-36`）
- **源码分析**：
  ```makefile
  # am-kernels/tests/cpu-tests/Makefile:26-28
  run: all
  	@cat $(RESULT)
  	@grep -q "FAIL" $(RESULT) | grep -v "wrong\]"; FAIL=$$?; rm $(RESULT); test $$FAIL -ne 0
  ```
  ```c
  // nemu/src/utils/log.c:33-36
  bool log_enable() {
    return MUXDEF(CONFIG_TRACE, (g_nr_guest_inst >= CONFIG_TRACE_START) &&
           (g_nr_guest_inst <= CONFIG_TRACE_END), false);
  }
  ```
  此外 `platform/nemu.mk:15,30` 的 `NEMUFLAGS` 仅包含 `-l .../nemu-log.txt`，并未传入 `-b`。
- **结论**：上游 `cpu-tests/Makefile:28` 的 `grep -q` 不向标准输出打印任何匹配行，导致管道右侧 `grep -v "wrong\]"` 恒空、退出码恒为 `1`、`test 1 -ne 0` 恒真，外层 `make run` 永远假绿；同时 `log.c` 在默认 `CONFIG_TRACE_END = 10000` 之后停止写入 `--log` 文件，大指令数用例的 `HIT GOOD TRAP` 只打印在 stdout。因此批处理验证必须另建显式测试脚本，逐例传 `-b` 与 `timeout`，并兼顾 `-s "$log"` 与 stdout/log 双源终止核验。

---

## 3. 架构决策记录（ADR）

| 编号 | 决策主题 | 背景约束 | 备选方案 | 最终决定与否决理由 | 代码落点 |
| --- | --- | --- | --- | --- | --- |
| **ADR-01** | 镜像交叉工具链选型 | `riscv.mk` 默认 `riscv64-linux-gnu-` 在沙箱中缺少 `gnu/stubs-ilp32.h`，无法编出 32 位裸机镜像 | A. 修改 `abstract-machine/scripts/isa/riscv.mk` 默认值<br>B. 保持上游 AM 脚本不动，在 `tools/cpu-images.sh` 通过命令行覆写 `CROSS_COMPILE=riscv64-unknown-elf-` 与 `CFLAGS=-ffreestanding` | **选定 B**。避免改动 AM 上游脚本造成后续阶段冲突，将工具链参数显式收敛在构建入口并打印编译器版本留痕 | `tools/cpu-images.sh:13-15, 37` |
| **ADR-02** | 显式批处理测试架构 | 上游 `cpu-tests/Makefile:28` 存在 `grep -q` 假绿，且无法区分 `wrong` 是 `HIT BAD TRAP` 还是非法指令 `ABORT` | A. 直接修补 `am-kernels/tests/cpu-tests/Makefile`<br>B. 保持独立仓库 `am-kernels` 干净，新建 `nemu/tests/pa2/check-pa2.sh` 并挂入 `make -C nemu pa2-check` | **选定 B**。既不污染上游测试仓，又可逐项检查退出码、`timeout`、日志文件与精确陷阱类型，并支持 `PA2_IMG_DIR` 注入镜像变异 | `nemu/tests/pa2/check-pa2.sh`, `nemu/Makefile:82-85` |
| **ADR-03** | `cpu-tests` 未覆盖指令补验方式 | 36 组 C 用例经 GCC 14.2.0 编译后从未发出 `lb`/`slti`/`ori`/`slt`/`mulhsu`，且难覆盖 `div(x,0)`、`INT32_MIN/-1`、`jalr` 奇偏移等边界 | A. 追加若干 C 测试程序祈求编译器生成目标指令<br>B. 编写 `.option norvc` 纯汇编微测试 `edge_rv32im.S`，运行前用 `objdump -d -M no-aliases` 断言 46 条指令全在位 | **选定 B**。C 编译器优化极易折叠常数或替换等价指令，纯汇编可 100% 确定性覆盖全部 46 条指令与 78 项极值断言 | `nemu/tests/pa2/edge_rv32im.S`, `check-pa2.sh:156-205` |
| **ADR-04** | `mulh` / `mulhsu` 宿主 C 表达式 | C 标准中对负有符号整型右移属实现定义行为；`mulhsu` 若将 `src2` 误转 `int64_t` 会在高位为 1 时算错 | A. 直接对 `int64_t` 乘积做 `>> 32`<br>B. 分别按规范符号/零扩展至 64 位后在 `uint64_t` 下做逻辑右移 `>> 32` | **选定 B**。真实 64 位积完整落于 64 位补码区间内，模 $2^{64}$ 无符号积比特模式完全等价，转 `uint64_t` 右移彻底消除实现定义风险 | `nemu/src/isa/riscv32/inst.c:120-122` |
| **ADR-05** | 长用例日志窗口截断判定口径 | `crc32`（16,349 条）与 `narcissistic`（10,080 条）超过默认 `CONFIG_TRACE_END=10000`，`--log` 末尾无 `HIT GOOD TRAP` | A. 调大 Kconfig `CONFIG_TRACE_END` 强制写全日志<br>B. 保持默认 Kconfig 不变，`check-pa2.sh` 同时校验 `-s "$log"` 非空与 stdout/log 双源终止标记 | **选定 B**。维持默认大负载配置避免日志无限膨胀，同时守住「缺日志即判失败」底线 | `nemu/tests/pa2/check-pa2.sh:68-74, 103-109` |
| **ADR-06** | 负向变异脚本防假阳守卫 | 若某次变异意外破坏 C 语法导致 `make` 编译失败，单纯判断 `check-pa2.sh` 返回非零会被误记为 `[OK]` | A. 仅检查 `check-pa2.sh` 非零退出<br>B. 在 `expect_red_stage` 强制要求日志包含 `[PASS] NEMU builds cleanly` | **选定 B**。确保 8 项变异的每一项 `[OK]` 均是编译零警告通过后的真实运行期拦截 | `nemu/tests/pa2/mutate-pa2.sh:35-49` |

---

## 4. 分阶段开发与验证监控时间线

全部沙盒原始日志保存在 `StudyLab/logs/ysyx-ref/`，逐轮操作、产出与实测证据如下：

| 轮次 / 阶段 | 日期 | 仓库与改动文件 | 执行命令与操作摘要 | 实测结果与沙盒 `runId` |
| --- | --- | --- | --- | --- |
| **Round 0：环境核查与 T0 接入** | `2026-12-13` | `ysyx-workbench-ref`：`.gitignore`、`tools/cpu-images.sh`、离线独立克隆 `am-kernels`（`9c433f7`，删除 remote） | 核查 `STUDYLAB_PROJECT=ysyx-ref`、`NEMU_HOME`、`AM_HOME` 与 `riscv64-unknown-elf-gcc 14.2.0`；运行 `bash tools/cpu-images.sh --all` 构建 36 组镜像；运行旧 NEMU 加载 `dummy` 采红轮基线 | 环境核查 `studylab-ysyx-ref-20261213T163847-e5bc2c8c`（`HEAD=fc97f94` clean）；T0 构建与红轮 `studylab-ysyx-ref-20261213T164008-214fd2d4`（`TOTAL_BUILT=36`，旧 NEMU 在 `0x80000000` 遇 `0x00000413` 报 `ABORT`，`OLD_NEMU_DUMMY_RC=1`） |
| **Round 1：判据先行与红轮自证** | `2026-12-13` | `nemu/Makefile`、`nemu/tests/pa2/{edge_rv32im.S, check-pa2.sh, mutate-pa2.sh, coverage-audit.py}` | 先行编写显式批处理、78 断言纯汇编微测试、8 项变异与三清单审计脚本；在未改动的旧 NEMU 上跑 `check-pa2.sh t1` 与 `edge` 证明判据有效 | `studylab-ysyx-ref-20261213T164448-2cfe1355`（`edge_rv32im.elf` 确认 46 目标指令全在位；`dummy`、`wrong`（遇 `ABORT`）、`edge` 均准确判 `FAIL`，`RED_T1_RC=1`、`RED_EDGE_RC=1`） |
| **Round 2：T1 最短启动路径** | `2026-12-13` | `nemu/src/isa/riscv32/inst.c` | 新增 `TYPE_J`、`immJ()` 与 `addi`/`jal`/`jalr`/`sw` 四条启动路径指令；运行 `bash tests/pa2/check-pa2.sh t1` | `studylab-ysyx-ref-20261213T164607-15aadf76`（`3 PASS / 0 FAIL`：`dummy` `HIT GOOD TRAP rc=0, insts=13`；`wrong` `expected HIT BAD TRAP rc=1`） |
| **Round 3：T2~T4 全量 RV32IM 与长用例排障** | `2026-12-13` | `nemu/src/isa/riscv32/inst.c` | 补齐 `TYPE_R`/`TYPE_B`、`immB()` 与全部 46 条 RV32IM + `ebreak` 指令；首跑 `make pa2-check` 暴露 `crc32`/`narcissistic` 日志截断问题 | `studylab-ysyx-ref-20261213T164734-3c5ebb94`（`edge` 78/78 一次全过 `insts=420`；31 正例 + `wrong` + PA1 29/29 一次全过；仅 `crc32`/`narcissistic` `rc=0` 报 `no trap marker`） |
| **Round 4：修正日志判定、全量审计与首次提交** | `2026-12-13` | `nemu/tests/pa2/check-pa2.sh`、`nemu/.gitignore` | 排查 `log.c:33-36` 后修正 `check-pa2.sh` 双源判定；复跑 `make pa2-check`、`mutate-pa2.sh`、`coverage-audit.py`、`make count`；补放行 `.py`/`.S` 后提交 `9c6c9a4` | 全量终验 `studylab-ysyx-ref-20261213T164846-083205a9`（**`40 PASS / 0 FAIL / 2 DEFERRED`**、**`8 OK / 0 BAD`**、覆盖 `41/46 -> 46/46`、`count` `17,776 / 15,610`）；首提被 `.gitignore` 拦 `165142-3e1e296f`，修后提交 `165221-ada8e9f0`（`9c6c9a4`） |
| **Round 5：独立盲审修复与分段全验** | `2026-12-13` | `nemu/tests/pa2/{check-pa2.sh, mutate-pa2.sh}` | 独立盲审发现 `check-pa2.sh t3` 误写 `max3`/`shuixianhua`；修正为 `max`/`narcissistic`，收紧 `wrong` 退出码至 `< 128`，并为 `mutate-pa2.sh` 增加 `[PASS] NEMU builds cleanly` 编译守卫；逐一复跑 `t1/t2/t3/t4/all` 与 `mutate-pa2.sh` 并提交 `5b37d5f` | `studylab-ysyx-ref-20261213T170229-7e55445d`（`t1..t4` 分段全绿、`pa2-check` **`40 PASS / 0 FAIL / 2 DEFERRED`**、`mutate-pa2.sh` **`8 OK / 0 BAD`**；参考仓提交 `5b37d5f`，工作区干净） |

---

## 5. 完整缺陷与排障尸检档案（Bug Postmortems）

### Bug R1：`crc32` 与 `narcissistic` 返回 `rc=0` 却被 `check-pa2.sh` 判 `no trap marker`
- **现象与最小复现**：Round 3 首次运行 `make pa2-check`（`studylab-ysyx-ref-20261213T164734-3c5ebb94`），78 项 `edge` 断言和 31 个 `cpu-tests` 正例一次全绿，唯独 `crc32` 与 `narcissistic` 返回 `rc=0` 却在 `--log` 文件中未匹配到 `HIT GOOD TRAP`。
- **排查弯路与底层根因**：核对已通过的 31 个正例指令数，最大者为 `matrix-mul`（`8,967` 条），恰好低于 `10,000`。查阅 `nemu/src/utils/log.c:33-36` 定位根因：`log_enable()` 受 `CONFIG_TRACE_START <= g_nr_guest_inst <= CONFIG_TRACE_END`（默认值 `10000`）门控，而 `include/utils.h` 中的 `_Log` 无条件写 `stdout`、但仅在 `log_enable()` 为真时写入 `log_fp`。实测 `crc32` 执行 `16,349` 条、`narcissistic` 执行 `10,080` 条，均越过上限导致尾行 `HIT GOOD TRAP` 仅输出到 stdout 而未落入 `--log`。该机制同样精确解释了 `coverage-audit.py` 在 34 个运行用例的 `itrace` 日志中只统计到 `32` 次 `ebreak`（`34 - 2 = 32`）。
- **修复方案与防呆规律**：保留 `-s "$log"` 校验拦截缺日志故障，将终止标记匹配源改为 stdout 并同时断言 stdout 与 log 均无 `ABORT`/`invalid opcode`。凡解析 NEMU `--log` 文件的工具，必须显式考虑 `CONFIG_TRACE_END` 窗口截断边界。

### Bug R2：`edge_rv32im.S` 编写阶段的三处手工期望与偏移前置排雷
- **现象与最小复现**：在送入沙箱汇编前对 `edge_rv32im.S` 进行 64 位独立算术复核，提前截获三处手算错误：
  1. `0xa5a55a5a ^ 0x0f0ff0f0` 期望误少敲一位（`0xaaaaaaa` -> `0xaaaaaaaa`）；
  2. `jalr x0, 0(t0)` 相对 `auipc` 偏移误写 `+12`（指向跳过指令 `j fail_jalr` 本身，实际目标 `CHECK_EQ` 位于 `+16`）；
  3. `0x12345678 * 0x9abcdef0` 高 32 位手算偏差，经 `[uint64]`/`[int64]` 精确脚本与代数恒等式 $\text{mulh} \equiv \text{mulhu} - a \pmod{2^{32}}$ 交叉核对，修正为 `mulhu = 0x0b00ea4e`、`mulh = 0xf8cc93d6`（验证 `0x0b00ea4e - 0x12345678 = 0xf8cc93d6`）。
- **防呆规律**：64 位宽乘积与补码边界测试向量严禁纯心算，必须由独立高精度脚本计算并做恒等式交叉校验。

### Bug R3：`nemu/.gitignore` 白名单拦截 `.py` 与 `.S` 测试源码入库
- **现象与最小复现**：Round 4 归档提交前执行 `git add nemu/tests/pa2/*` 失败（`studylab-ysyx-ref-20261213T165142-3e1e296f`），提示 `nemu/tests/pa2/coverage-audit.py` 与 `nemu/tests/pa2/edge_rv32im.S` 被 `.gitignore` 忽略。
- **底层根因与修复**：`nemu/.gitignore` 采用全拒绝（`*.*`、`*`）+ 显式白名单模式，原有规则未包含 `.py`，且在仓库 `core.ignorecase = true` 配置下原有 `!*.[cSh]` 字符类规则未能匹配放行大写 `.S`；显式增补 `!*.py` 与 `!*.S` 后完整入库提交 `9c6c9a4`。

### Bug R4：独立盲审捕获 `check-pa2.sh t3` 分段错名与 `mutate-pa2.sh` 缺编译守卫
- **现象与最小复现**：提交 `9c6c9a4` 后由独立审查子代理审计全部源码与文档，捕获两处脚本隐患：
  1. `check-pa2.sh:144` 的 `run_t3()` 列表写了不存在的用例名 `max3` 与 `shuixianhua`（真实文件为 `max.c` 与 `narcissistic.c`），因 `make pa2-check` 走 `all -> t5`（自动遍历 `tests/*.c`）未执行 `run_t3()`，导致该分段入口未被 Round 4 暴露；
  2. `mutate-pa2.sh:35-49` 的 `expect_red_stage()` 仅判定 `check-pa2.sh` 返回非零，未校验 `[PASS] NEMU builds cleanly`，若未来变异误引入编译错误会形成假阳通过；另 `run_case_wrong()` 仅判 `rc -ne 0`，未排除 `>= 128` 信号终止。
- **修复与复验**：逐项修正后在 `studylab-ysyx-ref-20261213T170229-7e55445d` 显式串行跑通 `t1`/`t2`/`t3`/`t4`/`all` 与 `mutate-pa2.sh`，全部 0 失败并提交 `5b37d5f`。
- **防呆规律**：文档对外承诺支持的每一个测试子命令（包括分段入口），在收官前必须逐一实跑验证，不得只跑顶层 `all`。

### Bug R5：上游管线双陷阱（`riscv64-linux-gnu-gcc` 缺头与 `cpu-tests/Makefile:28` 假绿）
- **根因留档**：一是 `abstract-machine/scripts/isa/riscv.mk:1` 默认 `riscv64-linux-gnu-` 在沙箱中缺少 `gnu/stubs-ilp32.h`，必须切换 `riscv64-unknown-elf-gcc 14.2.0` + `-ffreestanding` 且切换后重建 AM/`klib` 归档；二是 `am-kernels/tests/cpu-tests/Makefile:28` 的 `grep -q "FAIL" $(RESULT) | grep -v "wrong\]"` 因 `grep -q` 静默无输出导致下游永远返回 1、`test 1 -ne 0` 恒真假绿。两处陷阱均已通过 `tools/cpu-images.sh`、`check-pa2.sh` 与 `mutate-pa2.sh`（M7/M8）彻底隔离并固化为自动防呆。

---

## 6. 全量验收账本与 54 指令逐条覆盖矩阵

### 6.1 36 组 `cpu-tests` 逐项验收台账（`studylab-ysyx-ref-20261213T170229-7e55445d`）

| 分类 | 数量 | 用例名与实测动态指令数 | 判定口径与结果 |
| --- | --- | --- | --- |
| **普通正例** | `33` | `add`(845)、`add-longlong`(1267)、`bit`(313)、`bubble-sort`(3084)、`crc32`(16349)、`div`(868)、`dummy`(13)、`fact`(476)、`fib`(527)、`goldbach`(1430)、`if-else`(276)、`leap-year`(2020)、`load-store`(384)、`matrix-mul`(8967)、`max`(873)、`mersenne`(4754)、`min3`(1054)、`mov-c`(79)、`movsx`(130)、`mul-longlong`(250)、`narcissistic`(10080)、`pascal`(3132)、`prime`(5209)、`quick-sort`(3265)、`recursion`(4669)、`select-sort`(2856)、`shift`(324)、`sub-longlong`(1267)、`sum`(528)、`switch`(220)、`to-lower-case`(1924)、`unalign`(200)、`wanshu`(1893) | 全部 `rc == 0`、日志非空、stdout 含 `HIT GOOD TRAP` 且无 `ABORT`（33/33 PASS） |
| **预期失败** | `1` | `wrong`（`rc == 1`） | `0 < rc < 128`、日志非空、stdout 含 `HIT BAD TRAP` 且无 `ABORT`/超时（1/1 PASS） |
| **PA 2.2 暂缓** | `2` | `string`、`hello-str` | 依赖 D5 `klib` 字符串函数，显式登记为 `DEFERRED`（不计入通过数） |
| **合计核对** | **`36`** | `33 + 1 + 2 = 36` | 分区总数断言通过；另含 `edge_rv32im`（78 断言，420 指令）与 PA1 29/29 回归全绿，合计 **`40 PASS / 0 FAIL / 2 DEFERRED`** |

### 6.2 RV32IM + Zicsr 全部 54 条指令逐条三清单覆盖矩阵

数据采集自 `python3 nemu/tests/pa2/coverage-audit.py`（`studylab-ysyx-ref-20261213T164846-083205a9`）。`Static(36)` 为 36 个 ELF 经 `objdump -d -M no-aliases` 剥离伪指令后的静态出现次数；`StaticImgs` 为包含该指令的镜像个数；`Dyn(34)` 为 34 个可运行用例在 `CONFIG_TRACE_END=10000` 窗口内记录到的动态执行次数；`EdgeDyn` 为 `edge_rv32im.S`（420 指令）的动态执行次数：

| 序号 | 指令 | 所属分组 | `inst.c` 实现 | `Static(36)` | `StaticImgs` | `Dyn(34)` | `EdgeDyn` | 覆盖状态说明 |
| --- | --- | --- | --- | ---: | ---: | ---: | ---: | --- |
| 1 | `lui` | RV32I | YES | 16 | 9 | 41 | 97 | 课程 + 边界双覆盖 |
| 2 | `auipc` | RV32I | YES | 233 | 36 | 949 | 6 | 课程 + 边界双覆盖 |
| 3 | `jal` | RV32I | YES | 394 | 36 | 1633 | 1 | 课程 + 边界 + M1 变异覆盖 |
| 4 | `jalr` | RV32I | YES | 104 | 36 | 1791 | 3 | 课程 + 重叠/LSB 清零 + M4 变异 |
| 5 | `beq` | RV32I | YES | 63 | 34 | 3537 | 80 | 课程 + 双向边界覆盖 |
| 6 | `bne` | RV32I | YES | 95 | 31 | 7816 | 7 | 课程 + 负偏移循环边界覆盖 |
| 7 | `blt` | RV32I | YES | 16 | 4 | 746 | 2 | 课程 + 有符号双向边界覆盖 |
| 8 | `bge` | RV32I | YES | 32 | 10 | 1607 | 2 | 课程 + 有符号双向边界覆盖 |
| 9 | `bltu` | RV32I | YES | 5 | 3 | 116 | 2 | 课程 + 无符号双向边界覆盖 |
| 10 | `bgeu` | RV32I | YES | 3 | 3 | 57 | 2 | 课程 + 无符号双向边界覆盖 |
| 11 | **`lb`** | RV32I | YES | **0** | **0** | **0** | **2** | 36 镜像未生成；由 `edge` 符号扩展 + M3 变异补齐 |
| 12 | `lh` | RV32I | YES | 1 | 1 | 8 | 2 | 课程 + 正负符号扩展边界覆盖 |
| 13 | `lw` | RV32I | YES | 393 | 34 | 7528 | 4 | 课程 + 边界双覆盖 |
| 14 | `lbu` | RV32I | YES | 54 | 8 | 195 | 1 | 课程 + 边界双覆盖 |
| 15 | `lhu` | RV32I | YES | 1 | 1 | 8 | 1 | 课程 + 边界双覆盖 |
| 16 | `sb` | RV32I | YES | 13 | 5 | 35 | 1 | 课程 + 相邻字节哨兵覆盖 |
| 17 | `sh` | RV32I | YES | 2 | 2 | 9 | 1 | 课程 + 相邻字节哨兵覆盖 |
| 18 | `sw` | RV32I | YES | 383 | 36 | 2672 | 4 | 课程 + 负偏移边界覆盖 |
| 19 | `addi` | RV32I | YES | 1154 | 36 | 17267 | 135 | 课程 + `-2048`/`+2047` 极值覆盖 |
| 20 | **`slti`** | RV32I | YES | **0** | **0** | **0** | **2** | 36 镜像未生成；由 `edge` 有符号比较补齐 |
| 21 | `sltiu` | RV32I | YES | 79 | 33 | 1021 | 3 | 课程 + `-1` 符号扩展再无符号比较 |
| 22 | `xori` | RV32I | YES | 9 | 4 | 16 | 1 | 课程 + `-1` 按位取反边界覆盖 |
| 23 | **`ori`** | RV32I | YES | **0** | **0** | **0** | **1** | 36 镜像未生成；由 `edge` 符号扩展立即数补齐 |
| 24 | `andi` | RV32I | YES | 26 | 6 | 1835 | 1 | 课程 + 边界双覆盖 |
| 25 | `slli` | RV32I | YES | 58 | 13 | 2164 | 2 | 课程 + `shamt=0,31` 边界覆盖 |
| 26 | `srli` | RV32I | YES | 21 | 7 | 2624 | 2 | 课程 + `shamt=1,31` 边界覆盖 |
| 27 | `srai` | RV32I | YES | 13 | 4 | 224 | 2 | 课程 + 负数算术右移 + M2 变异 |
| 28 | `add` | RV32I | YES | 52 | 20 | 4151 | 7 | 课程 + `rd==rs1==rs2` 重叠覆盖 |
| 29 | `sub` | RV32I | YES | 75 | 25 | 3770 | 3 | 课程 + `0x80000000 - 1` 回绕覆盖 |
| 30 | `sll` | RV32I | YES | 12 | 3 | 24 | 2 | 课程 + `rs2=32,33` 低 5 位截断 |
| 31 | **`slt`** | RV32I | YES | **0** | **0** | **0** | **1** | 36 镜像未生成；由 `edge` 有符号比较补齐 |
| 32 | `sltu` | RV32I | YES | 11 | 5 | 449 | 2 | 课程 + 无符号双向比较覆盖 |
| 33 | `xor` | RV32I | YES | 15 | 5 | 1983 | 1 | 课程 + 边界双覆盖 |
| 34 | `srl` | RV32I | YES | 20 | 2 | 8 | 2 | 课程 + `rs2=32,33` 低 5 位截断 |
| 35 | `sra` | RV32I | YES | 1 | 1 | 8 | 3 | 课程 + `rs2=32,33,-1` 算术右移 |
| 36 | `or` | RV32I | YES | 29 | 8 | 290 | 1 | 课程 + 边界双覆盖 |
| 37 | `and` | RV32I | YES | 11 | 3 | 1300 | 1 | 课程 + 边界双覆盖 |
| 38 | `fence` | RV32I-SYS | **NO** | 0 | 0 | 0 | 0 | 显式未实现（留待内存序与缓存一致性阶段） |
| 39 | `ecall` | RV32I-SYS | **NO** | 0 | 0 | 0 | 0 | 显式未实现（留待 CTE 异常与系统调用阶段） |
| 40 | `ebreak` | RV32I-SYS | YES | 71 | 36 | 32 | 1 | NEMU 退出协议（2 长用例超 trace 窗口未记尾行） |
| 41 | `mul` | RV32M | YES | 15 | 7 | 3760 | 3 | 课程 + 64 位低字极值覆盖 |
| 42 | `mulh` | RV32M | YES | 4 | 3 | 111 | 3 | 课程 + `(-2^31)^2` 等有符号高字极值 |
| 43 | **`mulhsu`** | RV32M | YES | **0** | **0** | **0** | **3** | 36 镜像未生成；由 `edge` + M5 变异锁定 |
| 44 | `mulhu` | RV32M | YES | 3 | 1 | 1194 | 2 | 课程 + `(2^32-1)^2` 无符号高字极值 |
| 45 | `div` | RV32M | YES | 1 | 1 | 100 | 6 | 课程 + 四象限/除零/`INT32_MIN/-1` + M6 变异 |
| 46 | `divu` | RV32M | YES | 2 | 1 | 70 | 3 | 课程 + 除零与无符号高位极值 |
| 47 | `rem` | RV32M | YES | 5 | 4 | 1891 | 6 | 课程 + 四象限/除零/`INT32_MIN/-1` |
| 48 | `remu` | RV32M | YES | 2 | 1 | 70 | 3 | 课程 + 除零与无符号高位极值 |
| 49 | `csrrw` | Zicsr | **NO** | 0 | 0 | 0 | 0 | 显式未实现（留待 CTE 特权级与 CSR 阶段） |
| 50 | `csrrs` | Zicsr | **NO** | 0 | 0 | 0 | 0 | 显式未实现（留待 CTE 特权级与 CSR 阶段） |
| 51 | `csrrc` | Zicsr | **NO** | 0 | 0 | 0 | 0 | 显式未实现（留待 CTE 特权级与 CSR 阶段） |
| 52 | `csrrwi` | Zicsr | **NO** | 0 | 0 | 0 | 0 | 显式未实现（留待 CTE 特权级与 CSR 阶段） |
| 53 | `csrrsi` | Zicsr | **NO** | 0 | 0 | 0 | 0 | 显式未实现（留待 CTE 特权级与 CSR 阶段） |
| 54 | `csrrci` | Zicsr | **NO** | 0 | 0 | 0 | 0 | 显式未实现（留待 CTE 特权级与 CSR 阶段） |

汇总结论：
- 目标 46 条指令（RV32I 计算/访存/分支/跳转 37 + `ebreak` 1 + RV32M 8）：`inst.c` 实现 **`46/46`**；36 组 `cpu-tests` 静态出现 **`41/46`**、动态执行 **`41/46`**（静态出现但未执行集合为空）；联合 `edge_rv32im.S` 动态覆盖 **`46/46`**。
- 36 组 ELF 反汇编未出现任何 RV32IM / Zicsr 之外的指令编码。

### 6.3 8 项负向变异与独立盲审结论

- **负向变异台账**（`studylab-ysyx-ref-20261213T170229-7e55445d`，全部通过编译守卫验证）：
  - `M1` 错移 `immJ` `bit[10:1]` -> `t1` 捕获；
  - `M2` `srai` 去掉 `(sword_t)` -> `edge` 捕获；
  - `M3` `lb` 去掉 `SEXT(..., 8)` -> `edge` 捕获；
  - `M4` `jalr` 去掉 `& ~(word_t)1` -> `edge` 捕获；
  - `M5` `mulhsu` 误符号扩展 `src2` -> `edge` 捕获；
  - `M6` `div` 除零返回 `0` -> `edge` 捕获；
  - `M7` 破坏正例 `dummy` 为 `BAD TRAP` -> `t5` 总判定转红；
  - `M8` 令 `wrong` 触发非法指令 `0x00000000` -> `t1` 拒绝通过。
- **独立盲审结论**：由未参与编码的独立审查者核对全部 46 条 `INSTPAT` 掩码、78 项边界断言数学期望、双仓隔离与文档数据，审查发现的全部脚本与文档问题均已在 Round 5 修正并复验清零。

### 6.4 正式工程对照占位

本纪实当前处于**参考工程初稿**阶段（正式工程 `ysyx-workbench` 保持基线 `e502583` 零改动）。待正式工程独立完成 D3 / PA2.1 并验收后，本节将补充正式工程 vs 参考工程双仓实现差异审计、正式工程排障与 `runId` 账本，并将本专题升格为「正式工程定稿」。
