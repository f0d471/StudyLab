# 02 DWARF 调试信息、栈展开与优化代码调试

[实验目录](../../labs/fundamentals/07-程序调试与分析/02-DWARF调试信息、栈展开与优化代码调试/) · [沙箱与工具版本](../../labs/验证记录.md) · Linux x86-64、GCC 与 GDB

    实验    labs/fundamentals/07-程序调试与分析/02-DWARF调试信息、栈展开与优化代码调试/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，内核 6.6.114.1-microsoft-standard-WSL2
            gcc 15.2.0、riscv64-linux-gnu-gcc 15.2.0、GNU Binutils 2.46、GNU gdb 17.1
            本章命令输出均于 2026-12-13 在上述沙箱环境实测取得
    资料    Debugging with GDB 10th Ed. (Ch.8, Ch.11, Ch.12, Ch.16, Ch.18)、
            DWARF Debugging Information Format Version 5、
            RISC-V ABIs Specification v1.0 (Ch.10–11, docs/sources/riscv/riscv-abi.pdf)

---

**导读**：[上一篇](01-调试控制机制：ptrace、断点与监视点.md)解释了调试器如何用 `ptrace` 暂停进程、读写字节和寄存器。但寄存器里只有十六进制数字，指令流里没有函数名、局部变量名和源文件行号。本篇通过 `readelf --debug-dump` 与 GDB 实测，拆解 ELF 文件中 `.debug_*` 与 `.eh_frame` 节区的组织方式，回答三个核心问题：GDB 凭什么认得源代码变量与行号？关闭帧指针后 `bt` 怎样还原调用栈？开启 `-O2` 优化后为什么变量会消失、内联函数会折叠？

## 0 起点：一份源码编译出的四种调试形态

把下面的 `dwarf_demo.c` 核心片段（完整文件见实验目录）分别用 `-O0 -g`、`-O2 -g -fomit-frame-pointer`、`-O0 -g3` 编译，再对 `-O0 -g` 产物执行 `objcopy --strip-debug` 与 `--add-gnu-debuglink`：

```c
#define SCALE_FACTOR 3

static int helper_mul(int x, int y) {
  int tmp = x * SCALE_FACTOR + y;
  return tmp + 1;
}

__attribute__((noinline)) int leaf_work(int a, int b) {
  int mid = helper_mul(a, b);
  return mid * 2;
}
```

在 `-O2 -g -fomit-frame-pointer` 构建出的 `dwarf_o2` 上运行 GDB，停在 `leaf_work` 时可以看到一组典型现象：

```text
Breakpoint 1, leaf_work (a=a@entry=5, b=b@entry=7) at dwarf_demo.c:12
12	__attribute__((noinline)) int leaf_work(int a, int b) {
#0  leaf_work (a=a@entry=5, b=b@entry=7) at dwarf_demo.c:12
#1  0x0000555555555077 in main () at dwarf_demo.c:19
a = 5
b = 7
mid = <optimized out>
```

代码编译时显式加了 `-fomit-frame-pointer`（不维护帧指针链），`bt` 依然准确回溯到了 `main` 的第 19 行；参数 `a`、`b` 后面多出了 `a@entry=5` 的标记；局部变量 `mid` 却变成了 `<optimized out>`。理解这三行输出，就看清了 DWARF 调试信息与栈展开表的全部骨架。

![ELF 调试节区与三条核心查询通路](fig/02-DWARF调试信息与CFI栈展开映射.svg)

## 1 ELF 中的调试节区与分离调试文件

用 `readelf -S` 检查 `dwarf_o0`、`dwarf_stripped` 与 `dwarf_linked` 的节区表，可以看到两类性质截然不同的元数据节区：

| 节区名 | 是否装入内存（ALLOC） | `strip --strip-debug` 后 | 核心职责 |
| --- | --- | --- | --- |
| `.eh_frame` / `.eh_frame_hdr` | 是（运行时存在） | **保留** | 调用帧展开信息（CFI），同时服务于 C++ 异常展开与调试器 `bt` |
| `.debug_line` | 否（仅在磁盘 ELF 中） | 移除 | 机器地址 PC 与源文件、行号、列号的双向映射表 |
| `.debug_info` | 否 | 移除 | 调试信息条目树（DIE）：编译单元、函数、类型、变量及位置表达式 |
| `.debug_abbrev` | 否 | 移除 | `.debug_info` 的结构模板表，用于压缩重复的属性键 |
| `.debug_str` / `.debug_line_str` | 否 | 移除 | 供 `.debug_info` 和 `.debug_line` 共享的字符串池 |
| `.debug_macro` | 否（需 `-g3` 生成） | 移除 | 预处理器 `#define` 宏定义表 |
| `.gnu_debuglink` | 否 | 由 `objcopy` 写入 | 记录独立 `.debug` 文件名与 CRC32 校验和 |

这解释了生产环境发布二进制的常见做法：`.debug_*` 节区往往比代码段本身大数倍，但进程运行时完全不需要它们。发布构建时用 `objcopy --only-keep-debug` 把调试节区单独存成 `dwarf_o0.debug`，再对主程序执行 `--strip-debug` 减小体积，并用 `--add-gnu-debuglink` 写入关联指针。实测对比证实：

- 直接对剥离后的 `dwarf_stripped` 执行 `gdb -batch -ex "list leaf_work"`，GDB 输出 `No symbol table is loaded`，既看不到源码也看不到局部变量名。
- 对挂接了 `.gnu_debuglink` 的 `dwarf_linked` 执行同一命令（并指定 `set debug-file-directory build`），GDB 自动加载 `dwarf_o0.debug`，完整列出 `dwarf_demo.c` 第 7–15 行源码。

## 2 行号表（`.debug_line`）与信息条目树（`.debug_info`）

### 2.1 地址与源码行如何双向映射

`.debug_line` 中的行表程序维护地址、文件、行、列和 is_stmt 等状态。常用指令按增量更新，也可以直接设置地址或切换文件。copy 和特殊操作码可生成行记录，end_sequence 结束一段序列。多条机器指令可共用一条记录。运行 `readelf --debug-dump=decodedline build/dwarf_o0` 得到下面的对应关系。

```text
dwarf_demo.c:
File name                        Line number    Starting address    View    Stmt
dwarf_demo.c                              12              0x1170               x
dwarf_demo.c                              13              0x1182               x
dwarf_demo.c                              14              0x1194               x
```

这张表直接支撑了 GDB 的三项基础操作：

1. **按函数名或行号设断点**：`break leaf_work` 查到函数起始地址 `0x1170` 后，继续在行号表里找到第一条语句（第 13 行 `0x1182`），跳过函数序言（保存旧栈帧、参数入栈），确保停下时可以直接读到有意义的参数值。
2. **源码级单步 `step` / `next`**：硬件只有指令级单步。GDB 执行 `next` 时，先查当前 PC 所属的行号区间，然后反复单步推进机器指令，直到新 PC 落在行号表里的另一行才真正交还提示符。
3. **停机位置反查源码**：收到 `SIGTRAP` 读出 `rip` 后，在行号表中做区间二分查找，即可显示当前停在哪个文件的哪一行。

### 2.2 DIE 树如何描述变量与类型

`.debug_info` 以树状的调试信息条目（Debugging Information Entry，简称 DIE）组织语义。每个节点带有一个标签（Tag）和若干属性（Attribute）：

- `DW_TAG_compile_unit`：根节点，记录源文件名、编译目录与编译器版本。
- `DW_TAG_subprogram`：描述函数（如 `leaf_work`），记录名称、返回类型引用、`DW_AT_low_pc` / `DW_AT_high_pc` 地址范围。
- `DW_TAG_formal_parameter` 与 `DW_TAG_variable`：作为函数的子节点，记录形参（`a`、`b`）与局部变量（`mid`）的名字、类型 DIE 引用，以及最关键的 **`DW_AT_location`**。

在 `-O0` 构建中，`mid` 固定存放在当前栈帧的某个偏移处，`DW_AT_location` 只需一条简单的位置表达式（如 `DW_OP_fbreg: -20`，相对帧基址偏移 -20 字节）。GDB 执行 `print mid` 时，先按类型 DIE 确定它是 4 字节有符号 `int`，再按 `DW_AT_location` 算出内存地址，通过 `ptrace` 读出 4 字节并格式化打印。

### 2.3 预处理器宏为何默认查不到（`-g` 与 `-g3`）

预处理器在编译前端就把 `SCALE_FACTOR` 替换成了字面量 `3`，默认的 `-g`（等价于 `-g2`）只记录语法树之后的符号，不记录宏表。实测中：

- `dwarf_o0`（`-g`）在 GDB 中运行 `info macro SCALE_FACTOR` 报错：``The symbol `SCALE_FACTOR' has no definition as a C/C++ preprocessor macro``。
- `dwarf_g3`（`-g3`）把宏定义表写入 `.debug_macro`，同一命令准确输出 `#define SCALE_FACTOR 3` 及所在文件和行号。

在调试大量依赖宏展开的系统代码（例如内核、处理器模拟器配置宏）时，`-g3` 是让 GDB 直接识别宏的关键选项。

## 3 无帧指针栈展开：`.eh_frame` 与 CFI 规则

早期的栈回溯依赖函数序言把旧帧指针（x86-64 的 `rbp`、RISC-V 的 `s0`/`fp`）压栈形成链表。现代编译器在开启优化或指定 `-fomit-frame-pointer` 后，会把帧指针寄存器腾出来当普通通用寄存器使用，此时链表不复存在。

`dwarf_o2` 就是用 `-O2 -g -fomit-frame-pointer` 编译的，但 GDB 的 `bt` 与 `info frame` 依然准确展开了调用栈。秘密在于 ELF 中随程序一起装入的 `.eh_frame` 节区，它采用 DWARF 调用帧信息（Call Frame Information，CFI）格式，由两类记录构成：

- **CIE（Common Information Entry）**：记录共享的初始规则与对齐因子。
- **FDE（Frame Description Entry）**：为每个函数的地址区间记录一张状态表，指明在任意一条指令地址 `LOC` 处，如何计算**规范帧地址（Canonical Frame Address，CFA，即调用者执行 `call` 之前的 `rsp`）**，以及返回地址 `ra` 和各被调用者保存寄存器放在相对 CFA 的哪个偏移上。

用 `readelf --debug-dump=frames-interp build/dwarf_o2` 查看实测展开表（下方节选 `leaf_work` 与 `main` 两条 FDE，其中 `0x1190..0x119e` 为 `leaf_work`，`0x1060..0x1093` 为 `main`）：

```text
00000088 0000000000000010 0000008c FDE cie=00000000 pc=0000000000001190..000000000000119e

0000009c 0000000000000014 000000a0 FDE cie=00000000 pc=0000000000001060..0000000000001093
   LOC           CFA      ra    
0000000000001060 rsp+8    c-8   
0000000000001068 rsp+16   c-8   
0000000000001092 rsp+8    c-8   
```

展开逻辑非常直接：

1. 停在 `leaf_work`（`0x1190..0x119e`）入口时，其 FDE 仅继承 CIE 初始规则：`CFA = rsp + 8`，`ra = *(CFA - 8)`。
2. GDB 读出当前 `rsp`，加 8 得到 `CFA`（本例 `0x7fffffffe850`，即上一帧的 `sp`），再从 `CFA - 8`（`0x7fffffffe848`）读取保存的返回地址 `0x555555555077`。
3. 以 `0x555555555077` 作为新的 PC，再去 `.eh_frame` 查找 `main` 的 FDE，循环上溯直到 `_start`。

当函数序言调整栈指针后（例如 `main` 在 `0x1068` 之前完成栈对齐分配），编译器便在 `LOC = 0x1068` 处插入一条 CFI 规则把 `CFA` 从 `rsp+8` 更新为 `rsp+16`，函数尾声恢复栈指针后又在 `0x1092` 处改回 `rsp+8`。因此哪怕函数体内没有任何帧指针寄存器，只要每个修改 `rsp` 的点都有对应的 CFI 规则，栈展开就能精确到每一条指令。

### 3.1 RISC-V 的 DWARF 寄存器编号约定

在 RISC-V 平台上（依据 `docs/sources/riscv/riscv-abi.pdf` Ch.10–11），DWARF 使用一套与硬件编号对应的统一寄存器索引表：通用整数寄存器 `x0`–`x31` 对应 DWARF 编号 `0`–`31`（其中返回地址 `ra` 是 `1`，栈指针 `sp` 是 `2`，帧指针 `s0`/`fp` 是 `8`），浮点寄存器 `f0`–`f31` 对应 `32`–`63`，向量寄存器 `v0`–`v31` 对应 `96`–`127`，CSR 起始于 `4096 + csr_num`。本实验用 `riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -O0 -g` 编译同一逻辑生成 `build/dwarf_rv32.o`，实测同样包含完整的 `.debug_info`（含 `DW_AT_location`）与 `.eh_frame`。

## 4 为什么 `-O2` 优化会让调试器“失真”

开启 `-O2` 后，编译器在保持 C 抽象机可观察行为不变的前提下，对指令和变量进行大刀阔斧的改写，DWARF 只能如实记录改写后的现实，于是出现四类常见现象：

1. **局部变量 `<optimized out>`**：在 `dwarf_demo.c` 里，`mid` 只用来计算 `mid * 2`，编译器把 `helper_mul` 内联后将整个表达式化简为紧凑的寄存器运算，不再为 `mid` 分配固定栈槽。在 `dwarf_o2` 的 `.debug_info` 中，`mid` 节点虽然带有 `DW_AT_location (location list)`，但在函数入口（`0x1190`，内联体始于 `0x1194`）等优化后的指令位置上没有有效活跃映射，GDB 只能如实显示 `mid = <optimized out>`。
2. **函数内联与虚拟帧（`DW_TAG_inlined_subroutine`）**：`dwarf_o2` 中 `helper_mul` 已被完全内联进 `leaf_work`，机器指令中不再有 `call helper_mul`。实测 `readelf --debug-dump=info build/dwarf_o2` 可以看到编译器专门生成了 `DW_TAG_inlined_subroutine` 条目，记录内联代码的地址区间与抽象原点；当停在内联代码内部时，GDB 会据此合成一个虚拟栈帧，但在机器层面它并不占用独立的调用栈空间。
3. **入口值追踪（`a=a@entry=5`）**：在 `dwarf_o2` 中，`main` 的调试信息记录了 `DW_TAG_call_site` 与 `DW_TAG_call_site_parameter`，`leaf_work` 的形参 `a`/`b` 位于 `rdi`/`rsi`，GDB 将调用点实参记录与当前入口值结合显示为 `a=a@entry=5`；如果后续代码覆写了参数寄存器，编译器还会借助 `DW_OP_entry_value` 指示 GDB 回溯调用点获取入口值。
4. **单步时源码行号乱跳与断点偏移**：公共子表达式消除、循环不变量外提和指令调度会把同一行源码拆成几段互不相邻的机器指令，或把多行源码合并为一条指令。因此 `-O2` 下按行单步（`next`）会反复前后跳转；在需要逐行对照源码排查问题时，通常优先使用 `-Og`（保留调试体验的轻量优化）或 `-O0 -g`。

带着当前 PC 到[从运行地址还原栈帧与变量](06-从运行地址还原栈帧与变量.md)手算一次映像偏移，再用[用内存快照重建一次错误](07-用内存快照重建一次错误.md)检查离线仍能恢复哪些值。

## 5 依据

本章实验工件位于 `labs/fundamentals/07-程序调试与分析/02-DWARF调试信息、栈展开与优化代码调试/`，主要实测与资料依据如下：

| 结论或现象 | 对应小节 | 实测工件或资料依据 |
| --- | --- | --- |
| `.debug_*` 可被 `strip` 移除，`.eh_frame` 在 `strip` 后仍保留 | 1 | `build/o0_sec.out`, `build/strip_sec.out`, `build/linked_sec.out` |
| 分离 `.debug` 文件通过 `.gnu_debuglink` 恢复源码查看 | 1 | `build/gdb_strip.out`, `build/gdb_linked.out` |
| `.debug_line` 将第 13 行映射到 `0x1182`，`.debug_info` 含 `DW_TAG_variable` | 2.1, 2.2 | `build/o0_line.out`, `build/o0_info.out` |
| `-g` 无宏定义，`-g3` 通过 `.debug_macro` 解析 `#define SCALE_FACTOR 3` | 2.3 | `build/g2_macro.out`, `build/g3_macro.out` |
| `-O2 -fomit-frame-pointer` 依靠 `.eh_frame`（`CFA=rsp+8`, `ra=c-8`）完成 `bt` | 0, 3 | `build/o2_cfi.out`, `build/gdb_o2.out` |
| `-O2` 产生 `DW_TAG_inlined_subroutine`、`a@entry=5` 与 `mid = <optimized out>` | 0, 4 | `build/o2_info.out`, `build/gdb_o2.out` |
| RV32 目标同样生成 `.debug_info`、`DW_AT_location` 与 `.eh_frame` | 3 | `build/rv32_sec.out`, `build/rv32_info.out`; `docs/sources/riscv/riscv-abi.pdf` Ch.10–11 |
| GDB 栈展开、优化代码调试、宏与分离调试文件规范 | 1–4 | `docs/sources/gdb/gdb.pdf` Ch.8, Ch.11, Ch.12, Ch.16, Ch.18 |
