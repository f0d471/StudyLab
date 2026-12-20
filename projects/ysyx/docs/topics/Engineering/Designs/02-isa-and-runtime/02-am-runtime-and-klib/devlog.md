# D4/D5 AM 运行时与 klib 研发纪实

**状态：参考工程初稿** | 2026-12-20 | [设计篇](design.md) | [D4 立项单](../../../Todo/D4-程序的机器级表示.md) | [D5 立项单](../../../Todo/D5-AM与klib.md)

## 1. 立项元信息与双仓基线

| 项 | 值 |
| --- | --- |
| 关联阶段 | D4（程序的机器级表示）、D5（AM 与 `klib`），以及 E6/D8 期间补充的 RV32 freestanding 垫片 |
| 正式工程基线 | `ysyx-workbench` 保持 `master`（D3 定稿 `5bbb463`）零改动 |
| 参考工程提交 | `69b0a4d`（D4 + D5）、`b1c0c48`（`malloc` 与 `gen-ramdisk.py`）、`426524d`（`freestanding` 垫片与 `ramdisk_stdio.c`） |
| 交付边界 | 完成 `string.c`、`stdio.c`、`stdlib.c` 最小可用实现、`d4-abi` 与 `klib-tests` 自动验证及 `verdict.py`；不实现浮点格式化与堆内存回收 |
| 验证工具链 | WSL 隔离沙箱 `-Project ysyx-ref`；宿主 GCC 15.2.0、交叉 `riscv64-unknown-elf-gcc` 14.2.0 |

## 2. RTFSC 源码调研与分析

1. **`abstract-machine/klib/src/string.c` 与 `stdio.c`（原始骨架）**
   - 源码分析：初始仓库中几乎所有字符串函数和 `printf`/`sprintf`/`snprintf` 均直接调用 `panic("Not implemented")`，而 `panic()` 内部依赖 `putch()`。
   - 结论：在 D3 的 NEMU 上运行 `string` 和 `hello-str` 时，程序触发 `panic()` 后写串口 `0xa00003f8` 引起物理内存断言中止，必须补齐真实实现才能闭环 36 组 `cpu-tests`。
2. **`abstract-machine/klib/src/stdlib.c`（原始骨架）**
   - 源码分析：原 `malloc()` 直接 `panic("Not implemented")` 或返回 `NULL`，且注释警示在 `native` 启用 `__NATIVE_USE_KLIB__` 时若在 `malloc()` 调用 `panic()` 会造成 `panic -> putchar -> glibc malloc -> panic` 死递归。
   - 结论：在裸机与非 `native-klib` 分支采用基于 `heap.start`/`heap.end` 的 8 字节对齐线性分配器，在 `native-klib` 分支保留返回 `NULL`。
3. **`abstract-machine/scripts/isa/riscv.mk` 与 `abstract-machine/scripts/native.mk`**
   - 源码分析：AM 的构建系统通过 `CFLAGS` 控制 `-ffreestanding` 与头文件搜索路径，`native.mk` 在未定义 `__NATIVE_USE_KLIB__` 时直接回落宿主 glibc。
   - 结论：通过在同一套 `klib-tests` 源码上切换默认 `native`、`__NATIVE_USE_KLIB__` 与 `riscv32-nemu`，可以建立“真值对照 + 零宿主符号泄漏 + 目标机执行”三态验证闭环。

## 3. 架构决策记录（ADR）

- **ADR-01：单一 `format_core()` 回调抽象取代多份 `printf`/`sprintf` 副本**
  - 背景约束：需同时维护 `printf`、`sprintf`、`snprintf`、`vsprintf`、`vsnprintf` 五个入口，且要求严格一致的边界截断与返回计数。
  - 备选方案：A) 每个函数手写一份循环；B) 统一由 `format_core(emit_fn, ctx, fmt, ap)` 驱动。
  - 最终决定：选 B。否决 A 的原因在于复制代码极易导致 `snprintf` 返回值或零填充逻辑与 `sprintf` 漂移。
  - 影响：新增标志位或格式符只需修改一处状态机。
- **ADR-02：自带 `u64_divmod10()` 而非依赖 64 位 `libgcc` 助手**
  - 背景约束：`minirv-npc` 与精简链接脚本下未保证总是链接完整 64 位除法库。
  - 备选方案：A) 直接写 `v64 % 10`；B) 对 32 位走快路径，仅对 64 位十进制使用移位减 10 辅助函数 `u64_divmod10()`。
  - 最终决定：选 B。否决 A 的原因在于 `minirv` 等极简目标会额外引入未测量的运行时库开销或链接风险。
  - 影响：`stdio.c` 在所有目标配置上保持零额外符号依赖。
- **ADR-03：以 `freestanding/` 隔离垫片支撑 `104.malloc` 与 `202.llama2`**
  - 背景约束：`archbench` 源码直接 `#include <stdio.h>` 并调用 `fopen`/`fread`/`fseek`/`ftell`/`fclose`。
  - 备选方案：A) 修改上游 `archbench` 源码；B) 在 `klib/include/freestanding/` 提供标准头垫片，并把 `ramdisk_stdio.c` 用平台宏限定在 `minirv-npc` 与 `riscv32e-npc`。
  - 最终决定：选 B。否决 A 的原因在于污染第三方基准源码且不利于后续版本升级。
  - 影响：保持 `native` 和 `riscv32-nemu` 构建完全不受影响，同时无侵入打通 `202.llama2`。

## 4. 分阶段开发与验证时间线

| 阶段 | 仓库与提交 | 核心改动文件 | 执行检查与实测结果 |
| --- | --- | --- | --- |
| D4 | `ysyx-workbench-ref` `69b0a4d` | `tests/d4-abi/{caller.c,callee.c,abi_probe.S,link.ld,gen-expected-ftrace.py,check-d4.sh}` | `check-d4.sh` 通过：`TOTAL=8`（`5 PASS / 3 EXPECTED_FAIL / 0 FAIL`，`O0` `1,586` 条指令、`O2` `799` 条指令） |
| D5 | `ysyx-workbench-ref` `69b0a4d` | `abstract-machine/klib/src/{string.c,stdio.c,stdlib.c}`、`tests/klib-tests/*`、`tools/verdict.py` | `check-d5.sh` 通过：`43/43`（`42 PASS / 1 EXPECTED_FAIL / 0 FAIL`，`riscv32-nemu` `1,074,227` 条指令，零 GLIBC 符号导入）；`mutate-d5.sh` `6/6 OK`；`pa2-check` `42/0/0` |
| E6 | `ysyx-workbench-ref` `b1c0c48` | `abstract-machine/klib/src/stdlib.c`、`abstract-machine/tools/gen-ramdisk.py` | 实现 8B 对齐 bump `malloc()` 并补全 `<stddef.h>`，解除 `malloc` 与 ramdisk 编译阻断 |
| E6/D8 | `ysyx-workbench-ref` `426524d` | `klib/include/freestanding/*.h`、`klib/src/ramdisk_stdio.c`、`scripts/isa/riscv.mk` | 打通 `minirv-npc` 与 `riscv32e-npc` 的 `104.malloc`、`202.llama2`，`archbench test` 达 `6/6 PASS` |

## 5. 完整缺陷与排障尸检档案（Bug Postmortems）

### 5.1 `104.malloc` 与 `202.llama2` 在 RV32 freestanding 下编译失败

- **现象与最小复现**：E6 首次运行 `archbench test` 时，`minirv-npc` 仅通过 `4/6`，`104.malloc` 与 `202.llama2` 均报 `BUILD_FAIL`。
- **排查过程**：检查编译日志发现两处根因：一是 `stdlib.c` 缺少可用 `malloc()` 分配实现且 `gen-ramdisk.py` 生成的文件缺少 `<stddef.h>`；二是 `-ffreestanding` 下缺少 `fopen`/`fread`/`fseek`/`ftell`/`fclose` 与 `FILE` 类型声明。
- **底层病理根因**：裸机交叉编译器不提供宿主 C 库 `<stdio.h>`，而 `archbench` 依赖最小只读文件流接口加载嵌入式权重。
- **修复方案**：在 `b1c0c48` 补齐线性 bump `malloc()` 与 `<stddef.h>`，在 `426524d` 新增 `klib/include/freestanding/` 头文件垫片及平台宏隔离的 `ramdisk_stdio.c`。
- **防呆规律**：新增 freestanding 垫片必须用平台宏严格隔离，并用 `native` 模式回归确认未污染宿主符号。

### 5.2 `native` `__NATIVE_USE_KLIB__` 与宿主 glibc 符号混用风险

- **现象与最小复现**：若仅依赖 `native` 可执行文件运行通过，即使某个 `klib` 函数未实现或声明不匹配，链接器也可能静默从 glibc 解析同名符号。
- **修复方案**：在 `check-d5.sh` 中对 `__NATIVE_USE_KLIB__` 产物执行 `nm` 符号审计，确认零 GLIBC 版本化符号导入，再辅以 `mutate-d5.sh` 6 项负向故障注入确认测试套件本身有效。
- **防呆规律**：自举库测试必须把“运行正确”和“符号确实来自被测库”拆成两条独立判据。

### 5.3 整改复盘 · 谁在提供运行库

首先在宿主 libc 上跑测试输入，随后改由本地 klib 提供被测函数，再交给客户交叉编译链。只跑第一步会漏掉格式化实现，只有最后一步又很难区分编译器、模拟器和库。M6 把 sprintf 长度多报 1，在自举路径以 rc=2 被抓到。六个注入都必须先成功构建，构建失败无法证明断言生效。

外部 ISA 扫描按源目录和扩展预先分类。保留明确的越界指令与不适用原因，编译失败不能反过来定义目标范围。补齐基础 FENCE 后，D5 的实际执行项达到 94。用 2,201 作背景总数时，另外 2,107 项须保留来源与原因。minirv 上翻译过的程序只能证明翻译链与执行的组合结果。

详见[逐文件改动与源码位置](../../reference-changes.md)及[同批次验收记录](../../reference-validation.md)。

## 6. 正式工程 vs 参考工程对照审计与全量验收账本

| 对比维度 | 正式工程 `ysyx-workbench` | 参考工程 `ysyx-workbench-ref` |
| --- | --- | --- |
| 当前进度 | D3 定稿（`5bbb463`），尚未进入 D4/D5 | D4、D5 与 freestanding 垫片已全部落地验证 |
| `string` / `hello-str` 状态 | 按 D3 边界暂留给 D5（`DEFERRED`） | 已在 `riscv32-nemu`、`minirv-npc`、`riscv32e-npc` 三目标全部 `PASS` |
| 通用判据工具 `verdict.py` | 尚未引入 | 已在 `tools/verdict.py` 固化 15 字段 JSONL 严格模式 |

全量验收账本（均出自 `-Project ysyx-ref` 沙箱实测汇总）：

- `check-d4.sh`：`TOTAL=8, PASS=5, EXPECTED_FAIL=3, FAIL=0, SKIP=0`（`-O0` `1,586` 条、`-O2` `799` 条）。
- `check-d5.sh`：`TOTAL=43, PASS=42, EXPECTED_FAIL=1, FAIL=0, SKIP=0`（`verdict.py summary --strict` 退出码 `0`）。
- `mutate-d5.sh`：`6/6 OK`。
- `pa2-check` 复跑：`42 PASS / 0 FAIL / 0 DEFERRED`。
