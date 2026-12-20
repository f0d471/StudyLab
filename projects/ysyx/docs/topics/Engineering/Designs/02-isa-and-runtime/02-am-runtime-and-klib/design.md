# AM 分层裸机运行时、klib 标准库与多目标 ABI 设计

| 属性 | 内容 |
| --- | --- |
| 状态 | **参考工程初稿**，整改基线 `35c4533`。原始实现于 2026-12-20，`ysyx-workbench-ref` 提交 `69b0a4d`（D4/D5），`b1c0c48`、`426524d`（E6/D8 freestanding 垫片） |
| 所属子系统域 | `02-isa-and-runtime`（指令集状态机、AM 裸机运行时、`klib`、加载器与系统软件） |
| 目标配置 | `native`（glibc 对照与 `__NATIVE_USE_KLIB__` 自举）、`riscv32-nemu`（`rv32im_zicsr / ilp32`）、`minirv-npc`、`riscv32e-npc`（`rv32e_zicsr / ilp32e`） |
| 关联立项单 | [D4-程序的机器级表示.md](../../../Todo/D4-程序的机器级表示.md)、[D5-AM与klib.md](../../../Todo/D5-AM与klib.md) |
| 姊妹研发纪实 | [devlog.md](devlog.md) |

---

## 1. 问题背景与需求边界

### 1.1 D3 收官后遗留的三个运行时缺口

D3 完成 RV32IM 46 条指令执行后，上游 36 组 `cpu-tests` 中仍有 `string` 和 `hello-str` 两项无法通过。根因在于 `abstract-machine/klib/src/` 下的字符串和格式化函数仍停留在 `panic("Not implemented")` 占位状态：`string` 调用 `strcmp` 触发 panic，随后经 `putch()` 访问尚未映射的串口地址 `0xa00003f8` 引发物理内存断言（`rc=134`）；`hello-str` 在 `sprintf` 处遇到同样的阻断。

同时，推进至 D4（程序的机器级表示）与后续 NPC（E6/D8）基准测试时，还会遇到两类底层问题：

1. **跨编译单元调用与优化形态缺乏独立基准**：同一份 C 源码在 `-O0` 与 `-O2` 下生成的指令数、栈帧深度、尾调用（tail call）以及 `ILP32`（16 字节栈对齐）与 `ILP32E`（4 字节栈对齐）差异必须由独立夹具显式核验，避免后续 `ftrace` 或处理器验证把正常编译器优化误判为缺陷。
2. **宿主 libc 隔离与 freestanding 头文件冲突**：在 `riscv32` 裸机环境下，`archbench` 的 `104.malloc` 与 `202.llama2` 依赖 `malloc()` 和标准 `<stdio.h>` 只读文件接口（`fopen`/`fread`/`fseek`/`ftell`/`fclose`）。若直接引入宿主系统头文件，会带入 GLIBC 专有符号与 ABI 定义，破坏交叉编译可移植性；若无平台宏隔离，又会污染 `native` 与 `riscv32-nemu` 构建。

### 1.2 交付能力清单与裁剪边界

| 维度 | 本专题交付内容（Goals） | 刻意裁剪与延期边界（Non-Goals & Deferred） |
| --- | --- | --- |
| D4 ABI 夹具 | 独立构建 `tests/d4-abi/`（`caller.c`、`callee.c`、`abi_probe.S`、`link.ld`、`gen-expected-ftrace.py`、`check-d4.sh`），核对 `-O0`/`-O2` 指令数、`ftrace` 预期与符号布局 | 不将 D4 测试夹具并入 AM 正式产品库，仅作为独立交叉对照套件保留 |
| `klib` 核心库 | 实现 `string.c` 全部字符串与内存函数、`stdio.c` 完整状态机格式化核心 `format_core()`、`stdlib.c` 8 字节对齐线性 bump `malloc()` | 不实现浮点格式化（`%f`/`%e`/`%g`）、动态堆回收 `free()` 空闲链表、区域化 `locale` 与多线程锁 |
| NPC freestanding 垫片 | 提供 `klib/include/freestanding/*.h` 与 `klib/src/ramdisk_stdio.c`，仅在 `minirv-npc` 与 `riscv32e-npc` 下启用只读 `ramdisk` 文件接口 | `native` 与 `riscv32-nemu` 不启用该垫片；不支持可写文件系统与真实 POSIX 文件描述符 |
| 三态验证与防假绿 | `native` glibc oracle、`native` `__NATIVE_USE_KLIB__` 零 GLIBC 符号导入审计、`riscv32-nemu` 执行与 `mutate-d5.sh` 6 项负向变异 | 完整 PA2.5 IOE 图形/键盘/声卡设备留待后续阶段 |

---

## 2. 系统全局架构与运行全链路

### 2.1 分层运行时架构与多目标交叉对照

![AM 分层裸机运行时、klib 库实现与多目标 ABI 架构图](fig/01-am-layered-runtime-and-abi.svg)

整套运行时分为四层：

1. **上层负载与测试夹具**：包含 D4 独立 ABI 探针、`klib-tests`、`am-kernels/cpu-tests` 36 组测试与基准负载（Dhrystone、CoreMark、MicroBench、ArchBench）。上层代码只依赖 AM 头文件与标准 C 函数签名，不硬编码具体物理地址。
2. **运行时标准库层（`klib/`）**：封装 `string.c`、`stdio.c`、`stdlib.c` 以及仅针对 NPC 平台启用的 freestanding 头文件垫片与 `ramdisk_stdio.c`。
3. **AM 最小运行环境层（TRM）**：负责 `_start -> _trm_init -> main(mainargs) -> halt(ret)` 生命周期，通过链接脚本划分代码/数据段与堆区间 `[&_heap_start, PMEM_END)`，对外提供 `putch()`、`io_read(AM_TIMER_UPTIME)` 与平台退出 `ebreak`。
4. **多目标执行后端**：同一套 `klib` 源码在 `native`（glibc 真值与自举双模式）、`riscv32-nemu`、`minirv-npc`、`riscv32e-npc` 四个目标上交叉编译与验证。

### 2.2 启动、格式化与内存分配调用树

```text
_start                                               [abstract-machine/am/src/riscv/*/start.S]
 └── 设置栈顶 sp，清零帧指针 s0
 └── _trm_init()                                     [abstract-machine/am/src/riscv/*/trm.c]
      ├── main(mainargs)
      │    ├── [D5/cpu-tests] strcmp / strlen / memcpy / memmove   [klib/src/string.c]  <-- D5 实现
      │    ├── [D5/hello-str] sprintf / snprintf / vsnprintf       [klib/src/stdio.c]   <-- D5 实现
      │    │    └── format_core(emit_fn, ctx, fmt, ap)             [klib/src/stdio.c]   <-- D5 核心状态机
      │    │         ├── emit_buf() (无界 sprintf 或有界 snprintf)
      │    │         ├── emit_putch() -> putch(ch) -> UART 写寄存器
      │    │         └── format_uint() -> u64_divmod10() (64 位无依赖除 10)
      │    ├── [E6/D8 基准] malloc(size) / calloc()                [klib/src/stdlib.c]  <-- E6 实现
      │    │    └── ROUNDUP(heap.start, 8) + 防无符号回绕越界检查
      │    └── [E6/D8 llama2] fopen/fread/fseek/ftell/fclose       [klib/src/ramdisk_stdio.c] <-- E6 垫片
      └── halt(ret) -> mv a0, ret; ebreak
```

### 2.3 软件参考模型与硬件平台契约对偶表

| 能力 | `riscv32-nemu`（D5 验证） | `minirv-npc` / `riscv32e-npc`（E6/D8） |
| --- | --- | --- |
| 指令集与 ABI | `rv32im_zicsr / ilp32`（32 GPR，16B 栈对齐） | `minirv` 或 `rv32e_zicsr / ilp32e`（16 GPR，4B 栈对齐） |
| 串口输出 `putch()` | 写 `0xa00003f8`（参考 NEMU 简化串口） | 先轮询 `0x10000004` 就绪，再字节写 `0x10000000` |
| 时钟读取 `AM_TIMER_UPTIME` | 后续 IOE 阶段接入 | 只读 `0x20000000`（低 32 位）/ `0x20000004`（高 32 位） |
| 堆区边界 | `[&_heap_start, PMEM_END)`，128 MiB PMEM | 同左，链接脚本静态确定 `heap.start` 与 `heap.end` |
| `ramdisk_stdio.c` 垫片 | 关闭 | 启用（按平台宏限定于 `__ARCH_MINIRV_NPC` 与 `__ARCH_RISCV32E_NPC`，排除 `__ISA_NATIVE__`） |

---

## 3. 核心子模块原理解析

### 3.1 `string.c` 的无符号比较与重叠拷贝不变量

- **`strcmp` / `strncmp` / `memcmp` 强制转为 `unsigned char *`**：若直接解引用带符号 `char *`（在 x86-64 上默认有符号），字节 `0x80`（`-128`）会小于 `'A'`（`65`），违背 C 标准 7.24.4 的无符号字节序要求。实现统一在比较前强转 `const unsigned char *`，并返回 `(int)*p1 - (int)*p2`。
- **`memmove` 方向选择不变量**：当目标与源缓冲区存在重叠时，若 `d < s`，从低地址 `0` 向高地址 `n - 1` 正向拷贝，先读后写位置不会覆盖未读字节；若 `d > s`，从 `n - 1` 向 `0` 反向拷贝，同样保证未读源数据完整。`d == s` 或 `n == 0` 直接返回。
- **实例推演**：`buf = "abcdef"`，执行 `memmove(buf + 2, buf, 4)`。此时 `d = buf + 2 > s = buf`，进入反向分支：`i=4` 写 `buf[5]='d'`，`i=3` 写 `buf[4]='c'`，`i=2` 写 `buf[3]='b'`，`i=1` 写 `buf[2]='a'`，最终得到 `"ababcd"`，无字节覆盖丢失。

### 3.2 `stdio.c` 的回调解耦与边界安全机制

- **输出回调抽象 `emit_fn`**：`printf`、`sprintf`、`snprintf`、`vsprintf`、`vsnprintf` 全部复用单一状态机 `format_core(emit_fn emit, void *ctx, const char *fmt, va_list ap)`，通过传入 `emit_putch` 或 `emit_buf` 消除多份格式化代码分叉。
- **有界截断与返回值语义（`vsnprintf`）**：`struct buf_ctx` 记录 `limit`、`written` 与 `bounded`。当 `bounded != 0` 时，仅在 `limit > 0 && written + 1 < limit` 时写入目标缓冲，确保始终为结尾 `'\0'` 留出 1 字节；但无论是否截断，`written` 始终递增并返回“完整输出所需字符数（不含 `'\0'`）”，严格对齐 C99 契约。
- **零库依赖的 64 位十进制转换 `u64_divmod10`**：在 `RV32E` / `minirv` 等缺少硬件除法器且可能禁用 64 位 `libgcc` 助手的裸机场景下，按 64 拍二进制移位减 10 计算商与余数，避免引入隐式 `__umoddi3` / `__udivdi3` 未定义符号；对 32 位十进制整数走原生 `v32 % 10u` / `v32 /= 10u` 快路径。
- **`INT32_MIN` 负数取模保护**：对有符号格式（`%d`/`%i`）先提取符号并转换为 `unsigned long long` 再取反，防止 `-INT32_MIN` 触发宿主有符号溢出未定义行为。

### 3.3 `stdlib.c` 线性 `malloc()` 与回绕保护

`malloc(size_t size)` 在非 `native-klib` 模式下维护静态游标 `hbrk`，首次调用对齐至 `ROUNDUP(heap.start, 8)`，每次申请长度向上对齐 8 字节，满足 RISC-V 64 位双字访存与结构体自然对齐。越界判据写为：

```c
if ((uintptr_t)old + size < (uintptr_t)old || (uintptr_t)old + size > (uintptr_t)heap.end) {
  return NULL;
}
```

第一项拦截极大 `size` 导致的指针无符号回绕（例如 `old = 0x80020000, size = 0xffffffff`），第二项拦截普通堆耗尽。在 `native` 启用 `__NATIVE_USE_KLIB__` 时，`malloc()` 退化为返回 `NULL`，规避 C 运行时初始化阶段 `panic() -> putchar() -> glibc malloc() -> panic()` 的死递归。

### 3.4 `ramdisk_stdio.c` 平台隔离与弱符号挂载

为了支持 `202.llama2` 在无操作系统裸机环境中通过 `fopen`/`fread`/`fseek`/`ftell`/`fclose` 读取嵌入镜像的模型权重文件，`ramdisk_stdio.c` 声明弱符号 `__attribute__((weak)) struct __am_ramdisk_file *__am_filelist = NULL;`。未嵌入 ramdisk 的程序（如 `dhrystone`）仍可正常链接；嵌入了 ramdisk 的程序由 `gen-ramdisk.py` 生成强符号文件表。整个文件由平台宏严格包裹，最大并发打开句柄数为 `MAX_RAMDISK_FILES = 16`。

---

## 4. 数据结构与接口契约总表

| 类型 / 函数 | 文件与位置 | 字段 / 签名与取值约束 | 核心不变量 |
| --- | --- | --- | --- |
| `struct buf_ctx` | `abstract-machine/klib/src/stdio.c:8-13` | `char *buf; size_t limit; size_t written; int bounded;` | `bounded=1` 且 `limit>0` 时最多写入 `limit-1` 字节并保证结尾 NUL |
| `emit_fn` | `stdio.c:6` | `typedef void (*emit_fn)(char ch, void *ctx);` | 每次调用仅发射 1 字节，无内部全局静态缓冲 |
| `format_core` | `stdio.c:89` | `static int format_core(emit_fn emit, void *ctx, const char *fmt, va_list ap)` | 支持 `-`/`0`/`+`/` `/`#` 标志、宽度（含 `*`）、精度、长度修饰与 `%d/%i/%u/%x/%X/%o/%p/%s/%c/%%` |
| `u64_divmod10` | `stdio.c:31-44` | `static unsigned int u64_divmod10(unsigned long long *v)` | 调用后 `*v = old_v / 10`，返回 `old_v % 10`，范围 `0..9` |
| `malloc` | `abstract-machine/klib/src/stdlib.c:51-71` | `void *malloc(size_t size)` | 返回地址 8 字节对齐；越界或无符号回绕返回 `NULL` |
| `struct __am_ramdisk_file` | `abstract-machine/klib/src/ramdisk_stdio.c:6-10` | `const char *name; uint8_t *base; uint32_t size;` | `size` 为只读字节数，`pos <= size` |
| `verdict.py` | `tools/verdict.py` | 15 字段 JSONL：`stage_task, source, case, profile, revision, config, seed, image_sha256, command, expected, observed, exit_code, reason, status, log_path` | `--strict` 模式下任一 `FAIL` 或空清单返回非零 |

---

## 5. 仓库全量代码改动总账与逐文件深度解析

### 5.1 锚定提交增删总账

- **Commit `69b0a4d`（D4 + D5）**：21 文件，净增 `+2072 / -47`。
- **Commit `b1c0c48`（E6 部分相关）**：`abstract-machine/klib/src/stdlib.c`（`+14 / -2`）与 `abstract-machine/tools/gen-ramdisk.py`（补 `#include <stddef.h>`）。
- **Commit `426524d`（RV32 freestanding 垫片）**：8 文件，净增 `+175 / -1`。

### 5.2 逐文件解析

1. **`abstract-machine/klib/src/string.c`（Before: 占位 panic -> After: 133 行完整实现）**
   - 符号清单：`strlen`、`strcpy`、`strncpy`、`strcat`、`strcmp`、`strncmp`、`memset`、`memmove`、`memcpy`、`memcmp`、`strchr` 等。
   - 逻辑与含义：`strncpy` 在源串不足 `n` 字节时用 `'\0'` 补齐剩余长度；`strcmp`/`strncmp`/`memcmp` 统一以 `unsigned char` 做差值。
   - 反事实检验：若删掉 `memmove` 的 `d > s` 反向分支，`mutate-d5.sh` 的重叠搬移变异用例立即失配。
2. **`abstract-machine/klib/src/stdio.c`（Before: 占位 panic -> After: 430 行状态机实现）**
   - 符号清单：`emit_putch`、`emit_buf`、`u64_divmod10`、`format_uint`、`emit_pad`、`format_core` 及对外标准封装函数。
   - 逻辑与含义：解析标志位时若同时出现 `'-'`（左对齐）与 `'0'`（零填充），强制清零 `zero = 0`，对齐 C 标准；宽度 `*` 为负数时翻转为左对齐并取正宽度。
   - 反事实检验：若移除 `written + 1 < c->limit` 边界判断，`vsnprintf` 会发生栈缓冲写越界；若移除 `INT32_MIN` 无符号转置，`-2147483648` 会输出错误负号或触发 UBSan。
3. **`abstract-machine/klib/src/stdlib.c`（Before: `malloc` 返回 `NULL` -> After: 8B 对齐 bump 分配器）**
   - 逻辑与含义：通过 `ROUNDUP(heap.start, 8)` 和回绕检查实现最小可用堆分配，直接解锁 `104.malloc`、`202.llama2` 与需要动态分配的基准负载。
   - 反事实检验：若删去 `(uintptr_t)old + size < (uintptr_t)old`，传入 `size = (size_t)-4` 会绕过上界检查并返回非法高地址。
4. **`abstract-machine/klib/include/freestanding/*.h` 与 `klib/src/ramdisk_stdio.c`（Commit `426524d`）**
   - 文件清单：`assert.h`、`ctype.h`、`inttypes.h`、`stdio.h`、`stdlib.h`、`string.h` 与 `ramdisk_stdio.c`（85 行），配合 `abstract-machine/scripts/isa/riscv.mk` 仅在 RISC-V 交叉目标加入 `-isystem $(AM_HOME)/klib/include/freestanding`。
   - 反事实检验：若取消 `#if !defined(__ISA_NATIVE__) && ...` 宏守卫，`native` 宿主编译会与系统 `<stdio.h>` 符号冲突。
5. **`tests/d4-abi/*` 与 `tests/klib-tests/*` 与 `tools/verdict.py`**
   - `tests/d4-abi/` 提供独立链接脚本 `link.ld`、汇编探针 `abi_probe.S`、`caller.c`/`callee.c`、`gen-expected-ftrace.py` 与 `check-d4.sh`（核验 `-O0` 与 `-O2` 行为与指令缩减）。
   - `tests/klib-tests/` 以 `native` glibc 为真值基准，对比 `native` 自举 `klib`（用 `nm` 检查零 GLIBC 符号导入）与 `riscv32-nemu` 执行结果；`mutate-d5.sh` 注入 6 类库函数故障检验套件拦截力。
   - `tools/verdict.py` 统一生成与严格校验 15 字段 JSONL 验收记录，成为 D4 至 D8 所有检查脚本的公共判据底座。

---

### 5.3 从目标文件找到真实栈帧

从 `tests/d4-abi/build/O0/callee.o.dis` 找到 `sum_and_scale`。前三条指令在目标文件内的偏移是 58、5c、60，均为十六进制。

```asm
addi sp,sp,-48
sw   ra,44(sp)
sw   s0,40(sp)
```

若调用前 sp 为 `0x80009000`，函数体的 sp 就是 `0x80008fd0`，ra 落在 `0x80008ffc`，旧 s0 在 `0x80008ff8`。先改变 sp 再按新 sp 寻址，两次写都落在新分配的 48 字节内。把保存位置当成相对旧 sp 的偏移会破坏调用者栈帧。注意这些地址是推演值，实际运行要在入口读 sp。

目标文件中的 `0x58` 只是这个函数在当前节中的位置。检查 `R_RISCV_*` 行可见尚待解析的引用。链接器合并各目标文件、安排节并可能松弛调用序列，实际 O0 入口为 `0x800003c8`，O2 中目标偏移变成 `0x20`、入口变成 `0x800002b8`。直接加复位地址在两组都错。`check-d4.sh` 特意验证错误的地址假设会被拒绝。调 ftrace 需要同一轮编译留下的 ELF，单独拿 bin 没有函数边界。

### 5.4 格式化、缓冲区和文件各自计什么数

`stdio.c` 的 `format_core` 把格式解析和字符去向隔开。`snprintf(buf,4,"%s","abcde")` 生成 5 个字符，允许写入 a、b、c 和一个零，返回 5。调用者可以据此改用 6 字节缓冲区重试。若直接返回内存中已写入的长度，调用者无法区分恰好放下和发生截断。`vsnprintf` 在 n 非零时才计算 `n-1`，否则无符号下溢会把零容量变成很大的容量。负十进制的最小值也有类似边界，不能先在有符号类型内取负再转无符号。

`ramdisk_stdio.c` 面对的是静态映像加游标。若还剩 7 字节，`fread(dst,3,4,fp)` 先取 `7/3=2` 个完整元素，再乘回 6 字节，位置增加 6，返回 2。先算 `size*nmemb` 再与余量比较会引入溢出。`fseek` 对 SET、CUR、END 分别取 0、当前位置或文件大小为起点，先在 64 位中加有符号偏移，检查闭区间后再更新游标。越界必须保留原位置。这个实现服务只读数据集，未实现通用文件系统、写回或完整的流错误语义。

### 5.5 同一份 C 在三个执行目标上的不同代价

- RV32IM 可直接出现乘除指令。D3 原来的 string 和 hello-str 依赖运行库，判据是程序真实退出与批处理没有遗留项。外部测试中的 FENCE 按当前顺序内存模型处理，不能据此宣布有缓存一致性支持。
- minirv 需要翻译复杂指令。对于 `lh a0,%lo(symbol)(a1)`，先把已重定位的有效地址算到预留 gp，再从偏移 0、1 取字节。若输入是 `34 80`，合并得到 `0x8034`，再左移 16 并算术右移 16 得 `0xffff8034`。`lhu` 则保留 `0x00008034`。在低 12 位重定位字符串上直接拼接第二字节偏移，会混淆汇编表达式和地址运算。
- RV32E 只允许 x0 到 x15。ILP32E 提供 a0 至 a5，更多参数需按该 ABI 传递。缺少 M 扩展时，编译器可调用软件辅助例程。检查 ELF 标志、可执行段的实际指令和辅助符号后，仍需用同一 bin 运行除零、符号与边界输入。仅在反汇编中搜索 mul 会把函数名也算进去。

`klib-run.log` 在 RV32E 给出 1,111,240 次比较、0 次设备跳过和 151,986 次写后检查。这里的“比较”是客户指令数，不能拿它代替库测试断言数。

详见[逐文件改动与源码位置](../../reference-changes.md)及[同批次验收记录](../../reference-validation.md)。

## 6. 实战使用与调试指南

在 `ysyx-ref` 沙箱（`/workspace/ysyx-workbench-ref`）中可直接执行以下命令复现全套验证：

```bash
# D4 ABI 与机器级表示对照检查 (-O0 vs -O2 + 变异检出)
bash /workspace/ysyx-workbench-ref/tests/d4-abi/check-d4.sh

# D5 klib 三态对照 + 零 GLIBC 符号审计 + 36/36 cpu-tests
bash /workspace/ysyx-workbench-ref/tests/klib-tests/check-d5.sh

# D5 6 项负向变异自检 (memmove 方向、strcmp 符号、vsnprintf 截断等)
bash /workspace/ysyx-workbench-ref/tests/klib-tests/mutate-d5.sh

# 严格模式汇总任一 JSONL 证据文件
python3 /workspace/ysyx-workbench-ref/tools/verdict.py summary /workspace/cache/evidence/d5/results.jsonl --strict
```

常见误区说明：

1. 编译 `riscv32-nemu` 镜像时须确保使用 `ARCH=riscv32-nemu`，切勿把 `native` 下链接了 glibc 的可执行文件误认为自写 `klib` 通过。
2. `klib` 中 `malloc()` 当前不回收已释放内存，反复调用 `free()` 不会降低 `hbrk`，仅适合短生命周期测试与基准负载。
3. 使用 `gen-ramdisk.py` 生成嵌入式文件表前，需保证输出头包含 `<stddef.h>`，避免在 freestanding 模式下出现 `NULL` 未定义。

---

## 7. 工业界原型对标与架构取舍

| 子模块 | 工业界原型 | 本项目保留的核心机制 | 工程裁剪 |
| --- | --- | --- | --- |
| `string.c` | `musl libc` / `newlib` | 无符号字节比较语义、`memmove` 重叠方向判定 | 采用简洁逐字节循环，暂未引入字宽对齐向量化（SWAR）或 SIMD 加速 |
| `stdio.c` | `musl vfprintf` / `newlib tiny-printf` | 单一状态机核心与回调解耦、`vsnprintf` 返回理想长度契约、无符号宽整转换 | 裁剪浮点格式、宽字符、位置参数 `$` 与线程局部缓冲 |
| `stdlib.c` | Linux `memblock` early bump allocator | 8 字节对齐线性游标与回绕保护 | 裁剪 `free()` 空闲块合并与分桶 slab，留待操作系统阶段演进 |
| `ramdisk_stdio.c` | Linux `initramfs` / `newlib` stub | 弱符号文件表解耦、只读字节游标与偏移边界检查 | 最多 16 个静态槽位，不支持写操作与目录树 |

---

## 8. 验证体系、量化基线与演进账本（Changelog）

### 8.1 量化验收基线

| 验证套件 | 覆盖目标与关键实测指标 | 结论 |
| --- | --- | --- |
| `check-d4.sh` | `tests/d4-abi` `O0` `1,586` 条指令、`O2` `799` 条指令，变异故障被正确拦截 | `5 PASS / 3 EXPECTED_FAIL / 0 FAIL` |
| `check-d5.sh` | `native` glibc oracle + `native` 自举 `klib` 零 GLIBC 符号导入 + `riscv32-nemu` 执行 `1,074,227` 条指令 + `cpu-tests` `36/36`（`35 PASS` 含 `string` 与 `hello-str` + `wrong EXPECTED_FAIL`） | `43/43`（`42 PASS / 1 EXPECTED_FAIL / 0 FAIL`） |
| `mutate-d5.sh` | 6 类 `klib` 负向故障注入全部按预期检出 | `6/6 OK` |
| `pa2-check`（D5 后回归） | 原先 D3 遗留的 2 项 `DEFERRED`（`string`、`hello-str`）全部转绿 | `42 PASS / 0 FAIL / 0 DEFERRED` |
| `archbench` `test`（Commit `426524d` 后） | `minirv-npc` 与 `riscv32e-npc` 上 `104.malloc`、`202.llama2` 全部编译并运行通过 | `6/6 PASS` |

### 8.2 演进账本（Changelog）

| 日期 | 提交 | 变更内容 |
| --- | --- | --- |
| 2026-12-20 | `69b0a4d` | 完成 D4 ABI 夹具、`verdict.py` 判据工具与 D5 `klib`（`string.c`/`stdio.c`/`stdlib.c`），解锁全部 36 组 `cpu-tests` |
| 2026-12-20 | `b1c0c48` | 在 `klib/src/stdlib.c` 实现 8B 对齐 bump `malloc()`，修复 `gen-ramdisk.py` 缺失 `<stddef.h>` |
| 2026-12-20 | `426524d` | 新增 RISC-V freestanding 头文件垫片与 `ramdisk_stdio.c`，打通 `104.malloc` 与 `202.llama2` 基准测试 |
| 2026-12-20 | `7e5b3ab` | 盲审加固：`stdlib.c` 补 `malloc`/`calloc`/`realloc` 溢出与空指针防护，`ramdisk_stdio.c` 的 `fseek` 改用 `int64_t`（`check-d5.sh` 复跑 `43/43` 通过） |
