# 04 跨编译单元协作与 ABI 契约

    实验    labs/D/01-从C到二进制/04-跨编译单元协作与ABI契约/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，内核 6.6.114.1-microsoft-standard-WSL2
            gcc 15.2.0 与 riscv64-linux-gnu-gcc 15.2.0 (Ubuntu 15.2.0-16ubuntu1)，GNU Binutils 2.46
            本章命令输出均于 2026-12-13 在上述沙箱环境实测取得
    标准    RISC-V ELF psABI v1.0（2022-11-08）
    讲义    2607 版 D1「从 C 代码到二进制程序」末尾 ABI 节，并衔接到 D3「RISC-V 指令集」

---

**读前须知**：

- 读过前三章：`01-预处理编译与优化边界` 讲了编译器后端怎样生成汇编，`02-汇编链接与程序真起点` 讲了链接器怎样把多个 `.o` 文件拼成可执行程序，`03-C语言抽象机与未定义行为` 讲了 C 标准把哪些类型宽度与符号选择留给实现。
- 能看懂简单的 x86-64 与 RISC-V 汇编：知道 `%rdi`/`%rsi`/`%eax` 与 `a0`/`a1`/`ra`/`sp` 的用途即可，具体指令在正文中逐条解释。
- 想查看 RISC-V 调用约定与寄存器保存责任的完整细则，可配套阅读 [fundamentals/06-指令集与计算机体系结构/01-调用约定与psABI](../../../fundamentals/06-指令集与计算机体系结构/01-调用约定与psABI.md)。

上一章回答了「编译器为什么可以改变我写的程序」。本章回答剩下的两个连续问题：第一，**分别编译出来的目标文件和库，为什么还能正确地一起工作**（第 1 至 3 节）；第二，**同一份 C 源码面对不同处理器指令集时，编译器如何决定发出哪些指令，硬件缺少某条指令时程序还能不能运行**（第 4 节）。走完第 4 节的跨目标对照，就自然进入了 D3 的指令集与处理器实现课题。

## 0 起点：两次跨边界碰撞

前两章的贯穿程序 `trace_prog.c` 里，`main` 调用了 `mix_step(x, y)` 和标准库函数 `printf`：

```c
int ans = mix_step(x, y);
printf("ans=%d\n", ans);
```

`printf` 早就提前编译在系统共享库 `libc.so.6` 里，编译 `trace_prog.c` 时根本看不到 `printf` 的实现，链接后却能准确打印出 `ans=23`。换个场景再看另一组实验：把 `abi_half.c` 按软浮点编译成 `build/half.soft.o`，把调用它的 `abi_use.c` 按硬浮点编译成 `build/use.hard.o`，让链接器把两者合在一起：

```bash
riscv64-linux-gnu-ld -r build/half.soft.o build/use.hard.o -o build/mixed.o
```

链接器当场拒绝并退出（退出码 1）：

```text
/usr/bin/riscv64-linux-gnu-ld.bfd: build/use.hard.o: can't link double-float modules with soft-float modules
/usr/bin/riscv64-linux-gnu-ld.bfd: failed to merge target specific data of file build/use.hard.o
```

这两个现象引出本章的四个问题：

1. 两个分别编译的目标文件要协作，必须在二进制层面统一哪些约定（第 1 节）？
2. 同一个结构体在 x86-64、RV64 和 RV32 上的字节偏移与总大小为什么不同（第 2 节）？
3. 函数参数和返回值走哪组寄存器？链接器凭什么识破两个目标文件的 ABI 冲突（第 3 节）？
4. 把同一份 C 代码分别编译到 x86-64、RV32I 和 RV32IM，加法、乘法、分支与函数调用会变成什么？如果处理器没有硬件乘法器，程序怎样完成乘法（第 4 节）？

**实验进入方式**：在 Workspace 根目录启动沙箱，进入本章实验目录运行 `check.sh`，即可重建本章全部汇编、目标文件与反汇编产物到 `build/` 下：

```powershell
& .\Tools\wsl-sandbox\sandbox.ps1 -Action Shell -Project ysyx
```

```bash
cd /workspace/docs/topics/Knowledge/labs/D/01-从C到二进制/04-跨编译单元协作与ABI契约
bash check.sh
```

## 1 为什么需要 ABI

上一章里，C 标准把很多基础选择交给了实现：一个字节有多少位、`char` 有没有符号、`long` 占几个字节、结构体成员怎样对齐。现实中的程序由多个目标文件和静态库、共享库拼装而成，它们往往在不同时间、甚至由不同编译器（例如 GCC 与 Clang）编译出来。

如果目标文件 A 认为 `long` 占 8 字节，目标文件 B 认为 `long` 占 4 字节，两者读写同一个结构体时，成员偏移就会错位。如果调用方把第一个参数放进浮点寄存器 `fa0`，被调方却去整数寄存器 `a0` 里取数，程序就会读进垃圾数据。

因此，同一种指令集与操作系统组合上的所有编译器和运行库，必须在二进制层面遵守同一份契约。这份契约叫应用程序二进制接口（Application Binary Interface，ABI）。它通常规定五件事：

1. **处理器与指令集基线**：目标硬件支持哪些指令扩展、有哪些通用与专用寄存器、栈往哪边增长、栈指针按多少字节对齐。
2. **数据模型与内存布局**：基本整数、浮点、指针类型的字节宽度、对齐要求，以及结构体内部填充规则。
3. **函数调用约定（Calling Convention）**：参数放进哪些寄存器或栈槽、返回值放回哪里、哪些寄存器由调用方负责保存（caller-saved）、哪些由被调方负责保存（callee-saved）。
4. **系统调用接口**：程序把系统调用号和参数放进哪些寄存器、用哪条指令陷入内核（例如第二章观测到的 `exit_group`）。
5. **目标文件与链接规则**：ELF 文件头标志位（`e_flags`）、重定位类型以及链接器合并不同目标文件时的兼容性检查。

对 C 标准而言，ABI 相当于全平台共享的「实现定义行为说明书」。RISC-V 的这份规范是 RISC-V ELF psABI（processor-specific ABI），x86-64 Linux 遵循 System V AMD64 ABI。

## 2 数据模型与结构体布局

### 2.1 ILP32 与 LP64 数据模型

RISC-V psABI 为 32 位与 64 位整数寄存器给出了两套基本类型尺寸，分别称为 ILP32 与 LP64 数据模型（data model）：

| C 类型 | RV32（ILP32 系列）字节数 | RV64（LP64 系列）字节数 | 对齐要求 |
| --- | --- | --- | --- |
| `char` | 1 | 1 | 1 |
| `short` | 2 | 2 | 2 |
| `int` | 4 | 4 | 4 |
| `long` | 4 | 8 | 与自身大小相同 |
| `long long` | 8 | 8 | 8 |
| `void *` | 4 | 8 | 与自身大小相同 |
| `double` | 8 | 8 | 8 |

ILP32 表示 `int`、`long` 和指针（pointer）都是 32 位；LP64 表示 `long` 和指针是 64 位，而 `int` 保持 32 位。psABI 同时规定两条内存布局规则：每个结构体按其最严格成员的对齐值对齐，且任何对象的总大小都必须是其对齐值的整数倍（这样放进数组时，相邻元素的每个成员都能继续满足对齐）。

### 2.2 三平台布局实测

实验程序 `abi_layout.c` 把各类大小、对齐、成员偏移和 `(char)0xff` 的值存成全局变量，让编译器在汇编里直接吐出计算结果：

```c
struct mix {
  char c;
  double d;
  short s;
};

int sz_int = sizeof(int);
int sz_long = sizeof(long);
int sz_ptr = sizeof(void *);
int sz_llong = sizeof(long long);
int al_double = _Alignof(double);
int sz_mix = sizeof(struct mix);
int off_d = __builtin_offsetof(struct mix, d);
int off_s = __builtin_offsetof(struct mix, s);
int char_ff = (char)0xff;
```

分别编译为 x86-64、RV64 LP64D 和 RV32 ILP32 汇编：

```bash
gcc -O1 -S abi_layout.c -o build/layout.x86.s
riscv64-linux-gnu-gcc -O1 -S abi_layout.c -o build/layout.rv64.s
riscv64-linux-gnu-gcc -march=rv32imac -mabi=ilp32 -O1 -S abi_layout.c -o build/layout.rv32.s
```

只生成 `.s` 汇编文件不需要 32 位运行库，现有的 `riscv64-linux-gnu-gcc` 加上 `-march=rv32imac -mabi=ilp32` 就能按 32 位模型产出代码。查看 `build/layout.rv32.s` 的数据段，能直接看到编译器算好的常数（略去 `.type`/`.size` 伪指令）：

```text
sz_ptr:
	.word	4
sz_long:
	.word	4
sz_int:
	.word	4
```

三份汇编的数值汇总如下：

| 变量 | x86-64 (LP64) | RV64 (LP64D) | RV32 (ILP32) |
| --- | --- | --- | --- |
| `sz_int` | 4 | 4 | 4 |
| `sz_long` | 8 | 8 | 4 |
| `sz_ptr` | 8 | 8 | 4 |
| `sz_llong` | 8 | 8 | 8 |
| `al_double` | 8 | 8 | 8 |
| `sz_mix` | 24 | 24 | 24 |
| `off_d` | 8 | 8 | 8 |
| `off_s` | 16 | 16 | 16 |
| `char_ff` | -1 | 255 | 255 |

`struct mix` 里三个成员本身只占 `1 + 8 + 2 = 11` 字节，总大小却膨胀到 24 字节，原因是两处对齐填充：

```text
偏移  0       c，占 1 字节
偏移  1..7    填充 7 字节，使 double d 落在 8 字节边界
偏移  8..15   d，占 8 字节
偏移 16..17   s，占 2 字节
偏移 18..23   尾部填充 6 字节，使总大小成为最严格对齐 8 的倍数
```

再对照横向差异：RV32 上 `long` 和指针从 8 字节缩为 4 字节；而 `char_ff` 在 x86-64 上是 `-1`，在两个 RISC-V 目标上都是 `255`，因为 RISC-V psABI 明确规定 `char is unsigned.`。

## 3 调用约定、浮点 ABI 与链接兼容性

### 3.1 浮点参数走哪组寄存器

除了类型尺寸，调用双方还必须约定「参数放在哪里」。实验程序 `abi_half.c` 只有一个函数：

```c
double half(double x) { return x / 2; }
```

RISC-V psABI 定义了四种浮点 ABI：软浮点（浮点参数与返回值全部走整数寄存器，不经 `fa*` 传参；若 `-march` 也不含 `F`/`D` 扩展，则连函数体内的浮点运算也改由软件库完成）、单精度硬浮点、双精度硬浮点与四精度硬浮点。分别用软浮点（`lp64` 配 `-march=rv64imac`）、双精度硬浮点（`lp64d` 配 `-march=rv64gc`）和宿主机 x86-64 编译为目标文件：

```bash
riscv64-linux-gnu-gcc -O1 -march=rv64imac -mabi=lp64 -c abi_half.c -o build/half.soft.o
riscv64-linux-gnu-gcc -O1 -march=rv64gc -mabi=lp64d -c abi_half.c -o build/half.hard.o
gcc -O1 -c abi_half.c -o build/half.x86.o
```

对两份 RISC-V 目标文件运行 `riscv64-linux-gnu-objdump -dr`（略去与本节无关的 `R_RISCV_RELAX` 标记），对 x86-64 目标文件运行 `objdump -d`，得到三份反汇编：

```text
build/half.soft.o（lp64，软浮点）
   0:	1141                	addi	sp,sp,-16
   2:	e406                	sd	ra,8(sp)
   4:	00000597          	auipc	a1,0x0
			4: R_RISCV_PCREL_HI20	.LC0
   8:	0005b583          	ld	a1,0(a1) # 4 <half+0x4>
			8: R_RISCV_PCREL_LO12_I	.L0 
   c:	00000097          	auipc	ra,0x0
			c: R_RISCV_CALL_PLT	__muldf3
  10:	000080e7          	jalr	ra # c <half+0xc>
  14:	60a2                	ld	ra,8(sp)
  16:	0141                	addi	sp,sp,16
  18:	8082                	ret
```

```text
build/half.hard.o（lp64d，双精度硬浮点）
   0:	00000797          	auipc	a5,0x0
			0: R_RISCV_PCREL_HI20	.LC0
   4:	0007b787          	fld	fa5,0(a5) # 0 <half>
			4: R_RISCV_PCREL_LO12_I	.L0 
   8:	12f57553          	fmul.d	fa0,fa0,fa5
   c:	8082                	ret
```

```text
build/half.x86.o（x86-64）
   0:	f3 0f 1e fa          	endbr64
   4:	f2 0f 59 05 00 00 00 	mulsd  0x0(%rip),%xmm0        # c <half+0xc>
   b:	00 
   c:	c3                   	ret
```

三份代码都没有出现除法指令，因为二进制浮点里除以 2 精确等价于乘以常量 `0.5`（存放在只读常量 `.LC0`）。但三份代码对参数和运算的处理方式截然不同：

1. **RISC-V 软浮点（`lp64`）**：参数 `x` 的 64 位位模式放在整数寄存器 `a0`。函数先开辟栈帧保存 `ra`，把常量 `0.5` 装进 `a1`，再调用运行库函数 `__muldf3` 用整数指令模拟 IEEE 754 双精度乘法，返回值放回 `a0`。全函数不含任何浮点指令。
2. **RISC-V 硬浮点（`lp64d`）**：参数 `x` 直接在浮点寄存器 `fa0`。函数用 `fld` 取出常量到 `fa5`，单条 `fmul.d fa0,fa0,fa5` 算完直接返回，无需建栈帧。
3. **x86-64**：System V AMD64 ABI 规定第一个 `double` 参数和返回值都走 `%xmm0`，`mulsd` 直接从相对 `%rip` 的常量地址读取 `0.5` 完成相乘。

### 3.2 链接器如何用 `e_flags` 拦下不兼容目标文件

为了防止调用方按 `fa0` 传参、被调方却去 `a0` 取参这类无声错位，RISC-V psABI 把当前目标文件的 ABI 签名写进了 ELF 文件头的 `e_flags` 字段：

| 标志名 | 位掩码 | 含义 |
| --- | --- | --- |
| `EF_RISCV_RVC` | `0x0001` | 目标文件包含压缩指令（C 扩展） |
| `EF_RISCV_FLOAT_ABI_SOFT` | `0x0000` | 软浮点 ABI（`ilp32` / `lp64`） |
| `EF_RISCV_FLOAT_ABI_SINGLE` | `0x0002` | 单精度硬浮点 ABI |
| `EF_RISCV_FLOAT_ABI_DOUBLE` | `0x0004` | 双精度硬浮点 ABI（`lp64d`） |
| `EF_RISCV_FLOAT_ABI_QUAD` | `0x0006` | 四精度硬浮点 ABI |

准备调用方 `abi_use.c`：

```c
double half(double x);
double use(void) { return half(3.0) + 1.0; }
```

将它按硬浮点 `lp64d` 编译为 `build/use.hard.o`，检查两份目标文件的 `e_flags`：

```bash
riscv64-linux-gnu-readelf -h build/half.soft.o | grep Flags
riscv64-linux-gnu-readelf -h build/use.hard.o | grep Flags
```

```text
  Flags:                             0x1, RVC, soft-float ABI
  Flags:                             0x5, RVC, double-float ABI
```

`0x1` 表示 RVC 置位加软浮点（`0x0001 | 0x0000`），`0x5` 表示 RVC 置位加双精度硬浮点（`0x0001 | 0x0004`）。psABI 规定：输入目标文件的浮点 ABI 字段不一致时，链接器必须报错拒绝合并；换成同为 `lp64d` 的 `build/half.hard.o` 与 `build/use.hard.o`，`riscv64-linux-gnu-ld -r` 立刻成功返回 0。

### 3.3 裸机模拟器与宿主机之间的 ABI 边界

后续在 NEMU 上运行的客户程序由 `abstract-machine` 编译，`ysyx-workbench/abstract-machine/scripts/riscv32-nemu.mk` 指定的目标参数是：

```text
-march=rv32im_zicsr -mabi=ilp32
```

对照前两节的结论，这条配置锁定了客户机世界的全部 ABI 规则：

- 处理器支持 32 位基础整数集（`I`）、整数乘除扩展（`M`）与控制状态寄存器指令（`Zicsr`），不含硬件浮点。
- 采用 `ILP32` 数据模型加软浮点：`int`、`long`、指针均为 4 字节，`char` 无符号，浮点运算全部转交运行库。
- 宿主机 Linux 是 `x86-64 LP64` 且 `char` 有符号。宿主机侧的模拟器代码与客户机侧的测试程序交换数值或宽度数据时，必须使用 `<stdint.h>` 中的定宽类型（`uint32_t`、`int32_t`），避免把宿主机的 `long` 或 `char` 直接混同为客户机宽度。

## 4 跨目标代码生成对照：x86-64、RV32I 与 RV32IM

编译器不仅要遵守 ABI，还要把同一段 C 逻辑精准翻译成目标处理器实际拥有的机器指令。实验文件 `isa_compare.c` 集中了四类最基础的程序操作：加法、乘法、条件选择与嵌套函数调用：

```c
int add_vals(int a, int b) {
  return a + b;
}

int mul_vals(int a, int b) {
  return a * b;
}

int branch_pick(int a, int b) {
  if (a > b) {
    return a - b;
  }
  return b - a;
}

__attribute__((noinline))
int leaf_step(int x) {
  return x + 7;
}

int call_chain(int a, int b) {
  int t = mul_vals(a, b);
  return leaf_step(t) + add_vals(a, b);
}
```

用 GCC 15.2.0（`-O1`，加 `-fno-asynchronous-unwind-tables` 减少 x86-64 栈展开辅助表）把它分别编译到三个目标：

```bash
gcc -O1 -fno-asynchronous-unwind-tables -S isa_compare.c -o build/isa_x86.s
riscv64-linux-gnu-gcc -march=rv32i -mabi=ilp32 -O1 -fno-asynchronous-unwind-tables -S isa_compare.c -o build/isa_rv32i.s
riscv64-linux-gnu-gcc -march=rv32im -mabi=ilp32 -O1 -fno-asynchronous-unwind-tables -S isa_compare.c -o build/isa_rv32im.s
```

先看最引人注目的乘法分叉。下图汇总了 `mul_vals` 在三种目标上的完整形态差异：

![同一份 C 乘法函数在不同目标 ISA 下的代码生成分叉](fig/09-跨目标代码生成与软硬件乘法分叉.svg)

下面按四类操作逐一对照实测汇编（以下均取自 `build/isa_x86.s`、`build/isa_rv32i.s` 与 `build/isa_rv32im.s` 原文，仅省略 `.cfi_*` 与 `.LFB*`/`.LFE*` 辅助标号）。

### 4.1 整数加法（`add_vals`）

```text
# x86-64                     # RV32I                        # RV32IM
add_vals:                    add_vals:                      add_vals:
  endbr64                      add   a0,a0,a1                 add   a0,a0,a1
  leal  (%rdi,%rsi), %eax      ret                            ret
  ret
```

- x86-64 的普通 `addl` 指令只有两个操作数，会覆盖其中一个源寄存器；编译器借用取有效地址指令 `leal (%rdi,%rsi), %eax`，一次把两个参数寄存器相加并直接放进返回值寄存器 `%eax`。
- RV32I 与 RV32IM 的 `add` 原生支持三操作数，一条 `add a0,a0,a1` 既算完和又放进返回值寄存器 `a0`，两个 RISC-V 目标产出完全一致。

### 4.2 整数乘法（`mul_vals`）：硬件扩展与软件库函数的分界线

```text
# x86-64                     # RV32I                        # RV32IM
mul_vals:                    mul_vals:                      mul_vals:
  endbr64                      addi  sp,sp,-16                mul   a0,a0,a1
  movl  %edi, %eax             sw    ra,12(sp)                ret
  imull %esi, %eax             call  __mulsi3@plt
  ret                          lw    ra,12(sp)
                               addi  sp,sp,16
                               jr    ra
```

这一组对照直接回答了两个核心问题：

1. **编译器怎么知道处理器支持哪些指令？** 靠编译命令里的 `-march` 参数。查看汇编文件头部，`build/isa_rv32i.s` 写着 `.attribute arch, "rv32i2p1"`，只声明了基础整数集 I；`build/isa_rv32im.s` 写着 `.attribute arch, "rv32i2p1_m2p0_zmmul1p0"`，额外打开了乘除扩展 M。
2. **如果处理器没有硬件乘法器，程序还能不能完成乘法？** 能，代价是从「单条指令」退化为「软件子程序调用」。
   - 在 `RV32IM` 上，`mul_vals` 编译为单条 `mul a0,a0,a1` 加 `ret`，属于不调用其他函数的**叶子函数（leaf function）**，不需要开辟栈帧，也不必保存返回地址 `ra`。
   - 在 `RV32I` 上，处理器根本没有 `mul` 指令。编译器把 `a * b` 翻译成 `call __mulsi3@plt`，调用编译器运行库 `libgcc` 里用移位和加法循环写成的软件乘法函数 `__mulsi3`。由于 `call` 会覆写返回地址寄存器 `ra`，`mul_vals` 被迫从叶子函数变成非叶子函数，必须开辟 16 字节对齐栈帧、把旧 `ra` 存入 `12(sp)`，调用完再恢复栈帧返回。

用 `riscv64-linux-gnu-nm` 查看两个目标文件的符号表，可以看到这一差异已经写死在二进制依赖里：

```bash
riscv64-linux-gnu-nm build/isa_rv32i.o
riscv64-linux-gnu-nm build/isa_rv32im.o
```

```text
# build/isa_rv32i.o               # build/isa_rv32im.o
         U __mulsi3               00000000 T add_vals
00000000 T add_vals               00000010 T branch_pick
00000024 T branch_pick            0000002c T call_chain
00000040 T call_chain             00000024 T leaf_step
00000038 T leaf_step              00000008 T mul_vals
00000008 T mul_vals
```

`isa_rv32i.o` 多出一条未定义外部符号 `U __mulsi3`，且 `mul_vals` 自身代码长度从 8 字节（`0x08..0x10`）膨胀到 28 字节（`0x08..0x24`）。这就是指令集设计中典型的**软硬件权衡**：省掉芯片里的硬件乘法器电路可以减小面积和功耗，代价是把复杂度转移给软件库和运行时指令数。

### 4.3 条件选择（`branch_pick`）：标志位寄存器与融合分支

```text
# x86-64                     # RV32I                        # RV32IM
branch_pick:                 branch_pick:                   branch_pick:
  endbr64                      bgt   a0,a1,.L7                bgt   a0,a1,.L6
  movl  %edi, %edx             sub   a0,a1,a0                 sub   a0,a1,a0
  subl  %esi, %edx             ret                            ret
  movl  %esi, %eax           .L7:                           .L6:
  subl  %edi, %eax             sub   a0,a0,a1                 sub   a0,a0,a1
  cmpl  %esi, %edi             ret                            ret
  cmovg %edx, %eax
  ret
```

- x86-64 拥有独立的条件标志寄存器（`EFLAGS`）。`cmpl %esi, %edi` 比较后设置标志位，`cmovg %edx, %eax` 根据标志位决定是否把 `a - b` 搬进结果寄存器，整个函数把 `if` 压平成了**无分支（branchless）**序列，避免处理器分支预测失败。
- RISC-V 刻意不设全局标志位寄存器（简化硬件流水线数据相关），直接用一条 `bgt a0,a1,.L7`（`isa_rv32im.s` 中指令完全相同，局部标号编号为 `.L6`；该伪指令实际编码为 `blt a1,a0,<label>`）在单条指令内完成「比较两个寄存器并跳转」。

### 4.4 嵌套函数调用（`call_chain`）：被调者保存寄存器与栈帧

```text
# x86-64                     # RV32I                        # RV32IM
call_chain:                  call_chain:                    call_chain:
  endbr64                      addi  sp,sp,-16                addi  sp,sp,-16
  pushq %rbp                   sw    ra,12(sp)                sw    ra,12(sp)
  pushq %rbx                   sw    s0,8(sp)                 sw    s0,8(sp)
  movl  %edi, %ebx             sw    s1,4(sp)                 sw    s1,4(sp)
  movl  %esi, %ebp             mv    s0,a0                    mv    s0,a0
  imull %esi, %edi             mv    s1,a1                    mv    s1,a1
  call  leaf_step              call  __mulsi3@plt             mul   a0,a0,a1
  addl  %ebp, %ebx             call  leaf_step                call  leaf_step
  addl  %ebx, %eax             add   a1,s0,s1                 add   s0,s0,s1
  popq  %rbx                   add   a0,a1,a0                 add   a0,s0,a0
  popq  %rbp                   lw    ra,12(sp)                lw    ra,12(sp)
  ret                          lw    s0,8(sp)                 lw    s0,8(sp)
                               lw    s1,4(sp)                 lw    s1,4(sp)
                               addi  sp,sp,16                 addi  sp,sp,16
                               jr    ra                       jr    ra
```

`call_chain` 调用完 `leaf_step(t)` 之后还要用到原来的参数 `a` 和 `b`。因为参数寄存器（x86-64 的 `%edi`/`%esi`，RISC-V 的 `a0`/`a1`）属于调用方保存寄存器，被调函数可以自由覆盖它们，所以 `call_chain` 先把两个参数搬进被调方保存寄存器（x86-64 的 `%rbx`/`%rbp`，RISC-V 的 `s0`/`s1`），同时按 ABI 规则在函数入口把这些寄存器的旧值压栈保存、退出前原样恢复。

区别落在指令集风格上：x86-64 的 `call` 指令自动把返回地址压栈，`pushq`/`popq` 内置移动栈指针；RISC-V 的 `call` 把返回地址写进寄存器 `ra`，由编译器显式用 `addi sp,sp,-16` 与 `sw`/`lw` 统一管理 16 字节对齐的栈帧。而在 `RV32I` 上，连计算 `t = a * b` 本身也变成了一次函数调用 `call __mulsi3@plt`。

沿着这条线往下走，自然就来到下一阶段的指令集问题：这些 `add`、`mul`、`bgt`、`addi`、`sw`、`lw` 指令的 32 位二进制编码究竟怎样切分，一个模拟器或真实处理器又如何逐条取指、译码、执行并更新机器状态？这正是 D3 阶段的主题。

### 4.5 一个辅助调用会改变哪些活跃值

假设 `mix_step` 需要比较乘积，并在小乘积时返回 a+b。RV32IM 可以直接用整数乘法指令产生 p。若 RV32I 版本改成调用 `__mulsi3`，进入辅助函数前 a 和 b 在参数寄存器里，从辅助函数回来时 a0 要交付乘积。原来 a 的位置已经被占用，a1 也没有替调用方保留 b 的义务。此时程序仍可能走到求和路径，需要解决一个具体问题，如何在调用之后得到 a+b？

可以在调用前保存两个输入，也可以在条件允许时提前算出和，跨调用仅保留一个结果。两种办法对寄存器压力和内存操作次数有不同影响。提前求和还要考虑源语言的有效输入范围，机器上的普通整数加法是否有可见异常、是否引入额外访问。沿着实际汇编追踪 a0 和 a1 的最后一次使用，再给跨调用保存的每个量写下来源。若某个保存槽来自 ra，它保护的是回到上一层的路径，不能算作保存输入的证据。

### 4.6 参数位置为什么也取决于返回值

把两个 int 返回值合成一个两字段的结构体，在标准 RV32 ILP32 调用约定下仍能放进 a0、a1。增加第三个 int 后，调用者要传入结果缓冲区地址。这个隐含参数占用了原本给第一个源程序参数的位置。同样两个输入 4、5，入口处可能出现在 a1、a2。具体见[从结构体传参到隐藏返回地址](../../../fundamentals/06-指令集与计算机体系结构/02-从结构体传参到隐藏返回地址.md)。

换成可变参数还要再仔细一步。源代码中的 float 作为省略号部分的实参时会经历默认实参提升，变成 double。接收者必须按提升后的类型取出。若传入一个 int，却让格式串要求 double，参数的位置、宽度乃至寄存器类别都可能不一致。结果不能靠“取到低四字节”推断，错误本身已越过 C 语言约定。要诊断它，先查调用方看见的原型与格式串，再查具体平台的参数分配规则。

## 5 已知的坑

1. **把 `sizeof(long)` 或指针宽度写死成 8 字节（第 2.2、3.3 节）**：宿主机 x86-64 是 LP64，NEMU 运行的 RV32 客户机是 ILP32，后者的 `long` 和指针都是 4 字节。跨平台或宿主机/客户机共享的结构体字段必须使用 `uint32_t`、`int64_t` 等定宽类型。
2. **忽略结构体成员对齐导致的隐式填充（第 2.2 节）**：`struct mix { char c; double d; short s; }` 的实际大小是 24 字节而非 11 字节。直接把结构体按字节流写进文件或网络包，或在不同对齐规则的平台间共享原始内存，都会读出错位数据。
3. **混用浮点 ABI 导致链接失败（第 3.2 节）**：`lp64`（软浮点）与 `lp64d`（硬浮点）目标文件的 `e_flags` 冲突，`ld` 会直接报 `can't link double-float modules with soft-float modules`。同一工程的所有源文件和静态库必须统一 `-mabi`。
4. **给不含 M 扩展的目标（`-march=rv32i`）裸机链接时漏链接 `libgcc`（第 4.2 节）**：编译器会自动把整数乘除法替换成 `__mulsi3`、`__divsi3` 等辅助函数调用；裸机环境如果加了 `-nostdlib` 却未补链 `libgcc`（或自行提供实现），链接阶段就会报 `undefined reference to '__mulsi3'`。

## 6 依据

| 结论 / 现象 | 对应小节 | 依据出处与沙箱实测命令 |
| --- | --- | --- |
| 贯穿程序 `trace_prog.c` 运行输出 `ans=23` | 0 | `gcc -O1 trace_prog.c -o build/trace_prog && ./build/trace_prog` |
| RV32/RV64 数据模型、结构体按最严格成员对齐、`char is unsigned.`、`CHAR_BIT is 8.` | 2.1, 2.2 | RISC-V ELF psABI v1.0（2022-11-08）第 4.1、4.2 节，Table 4、Table 5 |
| 三平台 `abi_layout.c` 实测数据（x86-64 / RV64 LP64D / RV32 ILP32） | 2.2 | `gcc -O1 -S`、`riscv64-linux-gnu-gcc -O1 -S`、`-march=rv32imac -mabi=ilp32 -O1 -S`（`build/layout.*.s`） |
| 软浮点 `__muldf3`、硬浮点 `fmul.d fa0,fa0,fa5`、x86-64 `mulsd` | 3.1 | `abi_half.c` 三组编译后 RISC-V `objdump -dr` 与 x86-64 `objdump -d`（`build/half.*.dis`） |
| `e_flags` 位定义（`0x1` vs `0x5`）及浮点 ABI 冲突拒链退出码 1 | 3.2 | RISC-V ELF psABI v1.0 第 8.1 节；`riscv64-linux-gnu-readelf -h`、`riscv64-linux-gnu-ld -r` |
| AM `riscv32-nemu` 目标采用 `-march=rv32im_zicsr -mabi=ilp32` | 3.3 | `ysyx-workbench/abstract-machine/scripts/riscv32-nemu.mk` |
| `isa_compare.c` 在 x86-64 / RV32I / RV32IM 下的 `.attribute arch`、四函数汇编与 `nm` 符号表（`U __mulsi3`） | 4.1–4.4 | `build/isa_x86.s`、`build/isa_rv32i.s`、`build/isa_rv32im.s`、`build/isa_rv32i.nm`、`build/isa_rv32im.nm` |

### 6.1 2607 D1 讲义任务对照

| 2607 D1 讲义框类型与标题 | 本章对应小节 | 说明 |
| --- | --- | --- |
| `c-red`「RTFM」（ABI 一节末尾） | 第 1 至 3 节 | RISC-V psABI 的数据模型、`char` 符号、浮点调用约定、`e_flags` 合并规则逐项实测，并对到 AM `riscv32-nemu.mk` 编译选项 |
| 超出讲义的学科衔接扩展 | 第 4 节 | 新增 `x86-64` vs `RV32I` vs `RV32IM` 跨目标编译对照实验，揭示 `-march` 软硬件分工与 `__mulsi3` 调用，直接衔接 D3 指令集专题 |
