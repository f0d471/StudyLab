# 04 Sanitizer 插桩与运行时检测原理

[实验目录](../../labs/fundamentals/07-程序调试与分析/04-Sanitizer插桩与运行时检测原理/) · [沙箱与工具版本](../../labs/验证记录.md) · Linux x86-64、GCC 与 GDB

    实验    labs/fundamentals/07-程序调试与分析/04-Sanitizer插桩与运行时检测原理/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，内核 6.6.114.1-microsoft-standard-WSL2
            gcc 15.2.0、glibc 2.43
            本章命令输出均于 2026-12-13 在上述沙箱环境实测取得
    资料    GCC 15.2.0 Manual: Instrumentation Options
            (docs/sources/gcc-manual-15.2/Instrumentation-Options.txt)、
            AddressSanitizer: A Fast Address Sanity Checker (USENIX ATC 2012)

---

**导读**：调试器（如 GDB）擅长在程序停住后观测状态，但它本身并不主动检查每一次内存访问或每一次算术运算是否合法。数组越界读取了一个相邻的栈变量，或者释放后继续读写一块还没来得及被复用的堆内存，在默认构建下常常不会触发段错误，而是悄无声息地把数据算错。Sanitizer 家族走的是另一条路：在**编译期**向目标代码自动插入检查指令，再配合**运行时库**接管内存分配与状态标记（相关编译选项与运行时库链接机制见[00-GCC与Binutils选项及Sanitizer全景](../05-编译链接与构建系统/00-GCC与Binutils选项及Sanitizer全景.md)），让错误在发生的那一条指令上立刻暴露。本篇实测 AddressSanitizer（ASan）、LeakSanitizer（LSan）和 UndefinedBehaviorSanitizer（UBSan）的底层数据结构，并专门验证它们的检测盲区。

## 0 起点：直接读出 ASan 的影子内存字节

在开启 `-fsanitize=address` 编译的 `asan_shadow.c` 中，程序调用运行时接口 `__asan_get_shadow_mapping(&scale, &offset)` 获取当前进程的映射参数，并通过一个标记了 `__attribute__((no_sanitize("address")))` 的辅助函数直接读取栈、全局区、堆以及释放后堆块对应的影子字节：

```text
shadow_scale=3 shadow_offset=0x7fff8000
stack_in    shadow=0x00 poisoned=0
stack_rzL   shadow=0xf1 poisoned=1
stack_rzMid shadow=0xf2 poisoned=1
stack_rzR   shadow=0xf3 poisoned=1
global_in   shadow=0x00 global_rzR shadow=0xf9
heap_in     shadow=0x00 heap_rzR   shadow=0xfa
heap_freed  shadow=0xfd poisoned=1
```

为什么读影子字节的辅助函数必须加上 `__attribute__((no_sanitize("address")))`？如果去掉该属性，编译器也会对“读取影子内存”的这条访存指令再算一次影子地址，结果落入未映射的保护空洞（ShadowGap），程序立刻以 `SEGV on unknown address` 崩溃。这一现象反过来证明：ASan 的检查就是普通的机器访存与分支指令，由编译器逐条插在目标程序的读写操作之前。

![AddressSanitizer 8:1 影子内存映射与实测红区毒化码](fig/04-ASan影子内存与红区编码布局.svg)

## 1 AddressSanitizer（ASan）的三大支柱

ASan 能够以约 2 倍运行时间开销捕获几乎所有常见的空间与时间内存错误，依靠三项紧密配合的机制：影子内存映射、红区毒化与释放隔离区。

### 1.1 8:1 影子内存映射

ASan 把连续的 8 字节应用内存压缩映射为 1 字节影子状态（`scale = 3`，即右移 3 位相当于除以 8）。在 x86-64 Linux 上，实测偏移 `offset = 0x7fff8000`，映射公式为：

```c
shadow_addr = (app_addr >> 3) + 0x7fff8000;
```

每一个影子字节的取值含义严格编码：

- `0x00`：对应的全部 8 字节应用内存均可合法读写。
- `0x01` 至 `0x07`（记为 `k`）：对应 8 字节中只有前 `k` 字节可访问，后 `8 - k` 字节已毒化（用于精确处理长度不是 8 字节倍数的对象末尾）。
- 最高位为 1（有符号数 `< 0`，即 `0x80`–`0xff`）：整段 8 字节全部毒化（不可访问），不同的具体值还顺便编码了毒化原因，供报错时直接定位错误类型：

| 实测影子码 | 含义 | 触发的错误报告类型 |
| --- | --- | --- |
| `0xf1` | 栈左红区（Stack left redzone） | `stack-buffer-overflow`（下溢） |
| `0xf2` | 栈中红区（Stack mid redzone，两变量之间） | `stack-buffer-overflow` |
| `0xf3` | 栈右红区（Stack right redzone） | `stack-buffer-overflow`（上溢） |
| `0xf9` | 全局变量右红区（Global redzone） | `global-buffer-overflow` |
| `0xfa` | 堆左红区（Heap left redzone，相邻堆块间复用为右侧隔离带） | `heap-buffer-overflow` |
| `0xfd` | 已释放堆区（Freed heap / Quarantine） | `heap-use-after-free` |

### 1.2 编译期访存插桩

对于一次宽度为 4 字节或 8 字节的对齐访存 `*(T *)addr`，编译器在它前面插入一段极短的快速路径检查：

```c
int8_t *shadow = (int8_t *)(((uintptr_t)addr >> 3) + 0x7fff8000);
int8_t s = *shadow;
if (s != 0) {
  if (access_size >= 8 || (int8_t)((addr & 7) + access_size - 1) >= s) {
    __asan_report_load4(addr);
  }
}
```

如果访问地址落在合法的 8 字节对齐块内，`s == 0`，只多花了一次移位、一次加法、一次单字节加载和一次高度可预测的分支跳转。一旦落入红区，`s` 为负值（如 `0xf3`），立即转入运行时报告函数，打印出错 PC、访问方向与宽度、变量所在栈帧偏移以及周围影子字节图，然后中止进程。

### 1.3 红区（Redzone）与隔离区（Quarantine）

只有影子内存还不够，必须在对象周围制造出“不可踩踏的隔离带”：

- **栈红区**：编译器改写函数序言，把局部数组扩充成带前后填充的栈块（实测 `asan_shadow.c` 中相邻的两个 `int[4]` 之间被插入 `0xf2` 中红区，左右两端分别为 `0xf1` 和 `0xf3`），函数返回前将影子字节清零恢复。
- **全局红区**：编译器在 `.data`/`.bss` 中为每个全局对象追加右红区，程序启动时由构造函数统一毒化为 `0xf9`。
- **堆红区与隔离区**：ASan 运行时库替换标准的 `malloc` 与 `free`。`malloc(16)` 实际分配额外头尾红区并把尾部标为 `0xfa`；调用 `free(p)` 时，ASan **不立即把这块内存归还给下次 `malloc` 复用**，而是把整块对应的影子字节刷成 `0xfd`，送入一个先进先出的隔离队列（Quarantine）。直到队列容量达到上限，最早释放的块才会被真正回收。这确保了释放后的悬空指针读写几乎立刻撞上 `0xfd`，报出 `heap-use-after-free` 并同时给出分配栈与释放栈。

实测 `asan_cases.c` 在 `-fsanitize=address` 下准确捕获全部三类错误：

- `stack` 模式：`AddressSanitizer: stack-buffer-overflow`（`READ of size 4`，`sum_oob` 第 8 行）。
- `heap` 模式：`AddressSanitizer: heap-buffer-overflow`。
- `uaf` 模式：`AddressSanitizer: heap-use-after-free`（精确列出 `freed by thread T0 here`）。

## 2 LeakSanitizer（LSan）：退出前根集合扫描

在 Linux x86-64 上，开启 `-fsanitize=address` 默认同时启用 LeakSanitizer（也可单独用 `-fsanitize=leak` 链接）。与 ASan 在每次访存时插桩不同，LSan 的核心工作发生在程序正常退出之前（`atexit` 回调阶段）：

1. LSan 拦截并记录所有尚未 `free` 的堆块地址与分配调用栈。
2. 退出前，LSan 暂停其他线程，把全局数据区（`.data`/`.bss`）、线程栈和寄存器作为**根集合（root set）**，像保守式垃圾回收器一样扫描其中指向堆块的指针，沿指针图做可达性标记。
3. 所有未被标记到的活跃堆块即被判定为不可达泄漏。实测 `asan_cases.c` 的 `leak` 模式（`malloc(64)` 后未 `free`）退出时返回非零退出码并准确打印：`Direct leak of 64 byte(s) in 1 object(s) allocated from ... asan_cases.c:36`。

## 3 UndefinedBehaviorSanitizer（UBSan）：语义层插桩

ASan 守的是内存边界与生命周期，但它不管算术和语言语义错误，例如有符号整数溢出或越界移位。UBSan（`-fsanitize=undefined`）在编译前端和中端直接为可能触发未定义行为的 C 表达式插入条件检查。

实测 `ubsan_cases.c` 编译时加上 `-fsanitize=undefined -fno-sanitize-recover=all`（后者强制一旦命中未定义行为立即以非零退出码中止，避免只打印告警却继续跑完掩盖测试失败）：

- `overflow` 模式（`INT_MAX + 1`）：立即中止并报 `ubsan_cases.c:6:12: runtime error: signed integer overflow: 2147483647 + 1 cannot be represented in type 'int'`。
- `shift` 模式（`1 << 31`）：立即中止并报 `ubsan_cases.c:10:12: runtime error: left shift of 1 by 31 places cannot be represented in type 'int'`。

在工程实践里，把 `-fsanitize=address,undefined -fno-sanitize-recover=all` 加入调试与回归测试构建（而非仅依赖默认 `-O0`），能把大量潜伏的内存与算术错误提前暴露在第一现场。

## 4 能力边界与三类实测盲区

任何插桩工具都不是万能的。理解它们的盲区，才能避免产生“Sanitizer 没报错就等于代码没 bug”的错觉。本实验专门构造并实测了其中两类典型盲区，第三类来自编译器优化顺序：

1. **ASan 盲区：结构体内相邻字段越界（`intra` 模式）**
   ```c
   struct {
     int data[4];
     int guard;
   } box = {{1, 2, 3, 4}, 999};
   int s = sum_oob(box.data, 4);
   ```
   C 允许成员间有填充，具体布局受实现与 ABI 约束。本次普通 C 构建保留了成员偏移，ASan 没有在 `data` 和 `guard` 之间插入红区。`box` 总长 20 字节，对应影子字节为 `0x00 0x00 0x04`（前 16 字节 `data[0..3]` 全合法，`guard` 位于末尾 8 字节块的前 4 字节，故影子字节为 `0x04`）。`sum_oob` 越界读取 `data[4]` 时访问的是 `guard` 起始处的 4 字节，满足 `(addr & 7) + 4 - 1 = 3 < 4`，顺利通过二次检查，ASan 完全不报错，程序以退出码 0 静默输出 `intra_sum=1009`。同理，如果越界步长过大直接跨过了红区宽度、落到另一个合法对象的可访问区域，ASan 同样无法察觉。
2. **UBSan 盲区：退化为指针的数组越界（`decayed` 模式）**
   UBSan 的 `-fsanitize=bounds` 只能在编译期已知数组静态长度时插入下标边界检查。在 `decayed_oob(int *p, int idx)` 中，数组实参传参后退化为普通指针 `int *p`，编译器在函数体内无从得知底层数组长度。实测开启 `-fsanitize=undefined -fno-sanitize-recover=all` 运行 `ubsan_cases decayed`，进程以退出码 0 通过，没有任何 `runtime error` 输出。此类越界必须交给 ASan 处理。
3. **优化顺序导致的盲区与运行代价**
   在 `-O2` 等高优化级别下，如果编译器在插桩之前就依据“未定义行为不会发生”把某个分支折叠删掉，UBSan 的检查点也会随之消失。此外，ASan 需要保留大量虚拟地址空间映射影子内存、放大栈帧与堆块体积，并引入约 2 倍 CPU 开销；因此 ASan/UBSan 通常用于开发、CI 和模糊测试构建，不适合直接套在资源受限的裸机固件或最终性能基准测试上。

同一个循环里，逻辑越界、类型越界和分配越界会给出三种不同结果。见[从类型边界到影子内存](08-从类型边界到影子内存.md)。

## 5 依据

本章实验工件位于 `labs/fundamentals/07-程序调试与分析/04-Sanitizer插桩与运行时检测原理/`，主要实测与资料依据如下：

| 结论或现象 | 对应小节 | 实测工件或资料依据 |
| --- | --- | --- |
| ASan 影子映射 `scale=3`, `offset=0x7fff8000` 及 7 种实测毒化码（`0x00`/`0xf1`/`0xf2`/`0xf3`/`0xf9`/`0xfa`/`0xfd`） | 0, 1.1, 1.3 | `build/shadow.out`（`asan_shadow.c`） |
| ASan 捕获栈越界、堆越界、释放后使用；LSan 捕获 64 字节直接泄漏 | 1.3, 2 | `build/stack.out`, `build/heap.out`, `build/uaf.out`, `build/leak.out` |
| ASan 结构体内越界盲区静默读到 `guard=999`（影子码 `0x04`）输出 `intra_sum=1009` | 4 | `build/intra.out`, `build/stack.out` |
| UBSan 加 `-fno-sanitize-recover=all` 拦下有符号溢出与左移 31 位，漏报指针退化越界 | 3, 4 | `build/ub_ovf.out`, `build/ub_sh.out`, `build/ub_dec.out` |
| GCC Sanitizer 插桩选项与运行时开关说明 | 1–4 | `docs/sources/gcc-manual-15.2/Instrumentation-Options.txt` |
