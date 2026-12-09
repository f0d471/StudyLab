# 03 C 标准的四类不确定行为与 ABI

    实验    labs/D/01-从C到二进制/03-C标准四类不确定行为与ABI/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，内核 6.6.114.1-microsoft-standard-WSL2
            gcc 15.2.0 与 riscv64-linux-gnu-gcc 15.2.0 (Ubuntu 15.2.0-16ubuntu1)，GNU Binutils 2.46
            clang 21.1.8，glibc 2.43，qemu-riscv64 10.2.1
            本章命令输出均于 2026-12-09 在上述沙箱环境实测取得
    标准    C99 用委员会草案 N1256（C99 加三次技术勘误），C11 用 N1570，C23 用 N3220
            RISC-V ELF psABI v1.0（2022-11-08）
    讲义    2607 版 D1「从 C 代码到二进制程序」后段：C 语言标准、四类不确定行为、ABI

---

**读前须知**：

- 读过 `01-预处理编译与优化边界` 第 4.3 节：那里讲了编译器只要保持“可观测行为”不变就可以改写程序，也用 `volatile` 拦住过这类改写。本章第 2.1 节把“访问 volatile 对象”列为副作用的一种，第 2.5 节回到这条规则在标准里的出处。
- 读过 `02-汇编链接与程序真起点`：本章用 `qemu-riscv64` 运行 RISC-V 程序（那一章第 3.3 节），用 `objdump`、`readelf` 查看目标文件（那一章第 1 节）。
- 能读 `01` 第 5 节那种 `-O0` 汇编：知道 `-4(%rbp)` 是栈上的一个局部变量，`%edi`、`%esi` 是 x86-64 的第一、第二个整数参数寄存器，`a0`、`a1` 是 RISC-V 的第一、第二个参数寄存器。
- 知道 8 位二进制补码能表示 -128 到 127。第 4.3 节会用到另外两种有符号数表示法，在那里从头推一遍。

**这一章在整条链里的位置**：前两章讲一份 `.c` 怎样一步步变成正在运行的进程。那两章默认了一件事：源码的意思是确定的。本章检查这个前提。C 源码的含义由 C 语言标准给出，标准对一部分写法只给出几种可选结果，对另一部分写法完全不作要求，剩下的选择交由实现写进自己的文档，其中有很大一部分写进 ABI 文档。ABI 是应用二进制接口（Application Binary Interface），`01` 第 5 节提过：同一种指令集加操作系统上，类型多大、参数放在哪个寄存器这类约定。下一阶段 D2 写 NEMU 简易调试器时，表达式求值要和宿主机 C 编译器的结果逐条比对，本章的有符号溢出与无符号运算是那一步的前置知识。

## 0 起点：同一份源码，三种编译，两种输出

下面是实验目录里的 `args.c`。`f` 打印两个参数，`main` 把 `i ++` 写了两次作为实参：

```c
#include <stdio.h>
void f(int x, int y) {
  printf("x = %d, y = %d\n", x, y);
}
int main() {
  int i = 1;
  f(i ++, i ++);
  return 0;
}
```

分别用宿主机 GCC、宿主机 clang 和 RISC-V 交叉 GCC 编译，再运行：

```bash
gcc -O0 args.c -o build/args.gcc
clang -O0 args.c -o build/args.clang
riscv64-linux-gnu-gcc -O0 args.c -o build/args.rv
./build/args.gcc
./build/args.clang
qemu-riscv64 -L /usr/riscv64-linux-gnu ./build/args.rv
```

三次运行依次输出：

```text
x = 2, y = 1
x = 1, y = 2
x = 1, y = 2
```

把 `-O0` 换成 `-O2`，x86-64 上的 GCC 仍输出 `x = 2, y = 1`，clang 仍输出 `x = 1, y = 2`。同一份源码在同一台机器上得到两种结果，换一种指令集，同一个 GCC 又给出另一种结果。

这个现象引出本章要回答的几个问题：

1. 两种输出里哪一种是对的？是某个编译器有错，还是程序本身有问题？
2. C 语言标准是一份文本，编译器怎样“实现”它？标准对一段代码的结果能约束到什么程度？
3. 同一个 `char`，在 x86-64 和 RISC-V 上为什么会得到不同的值？这些差异记录在哪里？
4. 编译器在什么前提下可以删掉程序里写着的比较和检查？
5. 两个分别编译的目标文件要链接在一起，它们之间需要事先约好哪些事？

**实验进入方式**：在 Workspace 根目录启动沙箱，进入本章实验目录运行 `check.sh`，即可把全文用到的产物全部生成到 `build/` 下：

```powershell
& .\Tools\wsl-sandbox\sandbox.ps1 -Action Shell -Project ysyx
```

```bash
cd /workspace/docs/topics/Knowledge/labs/D/01-从C到二进制/03-C标准四类不确定行为与ABI
bash check.sh
```

## 1 标准、实现与四类行为

### 1.1 标准是一份文本

C 语言由国际标准 ISO/IEC 9899 描述。它出过几个版本，习惯上按发布年份称为 C90、C99、C11、C17、C23。正式标准由 ISO 收费发行，标准委员会 WG14 公开了接近正式版的草案。本章用三份草案：

| 版本 | 草案编号 | 说明 |
| --- | --- | --- |
| C99 | N1256 | C99 正文加三次技术勘误，2007-09-07 |
| C11 | N1570 | C11 发布前的最终草案，2011-04-12 |
| C23 | N3220 | C23 发布后的第一份工作草案，正文与 C23 一致，2024-02-22 |

讲义以 C99 为准，本章也先按 C99 讲；C11 和 C23 改动过的地方逐处指出。沙箱里的 GCC 15.2 不加 `-std` 时按 `gnu23` 编译（C23 加 GNU 扩展），本章实验都用这个默认值，涉及版本差异的地方另加选项对照。

### 1.2 实现：把文本落成软件

标准只描述“一个 C 程序应当怎样表现”，要让程序真的运行，需要一组软件把它翻译成机器码并支持它执行。标准把这组软件叫作实现（implementation），定义是：

```text
particular set of software, running in a particular translation environment under
particular control options, that performs translation of programs for, and supports
execution of functions in, a particular execution environment
```

逐项对到本机：

- particular set of software：GCC 15.2.0（含它调用的汇编器 `as` 和链接器 `ld`）、glibc 2.43、Linux 内核里装载程序的那部分代码。`02` 一章里出场的 `_start`、`__libc_start_main` 和 `exit_group` 都在这组软件里。
- particular translation environment：编译发生的环境，这里是 x86-64 上的 Ubuntu 26.04。
- particular control options：编译选项。`-O0` 和 `-O2`、`-funsigned-char`、`-fwrapv` 都算在内，换一组选项就是换了一个实现。
- particular execution environment：程序运行的环境。宿主机 GCC 的执行环境是 x86-64 Linux；`riscv64-linux-gnu-gcc` 的执行环境是 RISC-V Linux，本章用 `qemu-riscv64` 模拟它。

按这个定义，`gcc -O0`、`gcc -O2`、`clang -O0`、`riscv64-linux-gnu-gcc -O0` 是四个不同的实现。第 0 节的问题因此变成：四个实现给出了不同输出，它们是否都符合标准。

### 1.3 标准怎样表达要求

标准用 shall 表达要求。shall 可以约束实现，也可以约束程序；shall not 表达禁止。约束（constraint）是标准条款里一个小节的名字。标准描述运算符、声明这类语法元素的条款大多分成固定的小节：Syntax 给出语法形式，Constraints 列出使用它必须满足的条件，Semantics 讲运算或行为的确切含义。标准第 6.5.6 节（加减法运算符）的约束小节里有一条：加法的两个操作数要么都有算术类型，要么一个是指向对象类型的指针、另一个是整数。`01` 一章第 2.1 节里“结构体不能做加法”的编译报错就是这一类：结构体既没有算术类型，也不是指针，违反了这条约束，实现必须给出诊断。标准对违反要求的后果分两种处理：

1. 违反语法规则或约束，实现至少要给出一条诊断信息。上一段结构体的报错就是这一类。
2. 违反约束以外的 shall，行为是未定义的。标准还用两种方式表示未定义：直接写出 undefined behavior，或者对某种情况不给出任何定义。三种写法的含义相同。

第二条决定了本章的很多结论。判断一句 shall 属于哪一类，就看它写没写在 Constraints 小节里：写在里面的，违反了必须有诊断；写在别处的，程序违反它时不必有诊断，运行结果也不受标准约束。

### 1.4 四类行为

一段程序的行为，标准可以给出唯一结果，这叫明确定义的行为。对其余情况，标准第 3 章定义了四个术语：

| 类别 | 定义 | 标准附带的例子 |
| --- | --- | --- |
| 未指定行为（unspecified behavior） | 标准给出两种或更多可能，不要求实现每次选哪一种 | 函数实参的求值顺序 |
| 实现定义行为（implementation-defined behavior） | 一种未指定行为，每个实现要在文档中说明它怎样选 | 有符号整数右移时最高位怎样传播 |
| 区域特定行为（locale-specific behavior） | 取决于国家、文化、语言的本地习惯，每个实现在文档中说明 | `islower` 对 26 个小写拉丁字母以外的字符是否返回真 |
| 未定义行为（undefined behavior） | 使用了不可移植或错误的程序构造，或者使用了错误数据，标准对此不作任何要求 | 整数溢出 |

四类的差别在于标准把多少决定权交出去、交给谁：

- 未指定行为：标准列出可选结果，实现每次可以任选一种，也不必说明选了哪种。同一个实现，这次编译和下次编译选得不同也合规。
- 实现定义行为：标准第 3.4.1 节对它的定义就是“写进文档的未指定行为”（unspecified behavior where each implementation documents how the choice is made）：选项由标准列出或限定，实现选定后必须写进文档。程序在同一个实现上反复编译运行，结果不变；换到另一个实现，结果可能变。
- 区域特定行为：和实现定义一样要写进文档，区别在于结果还随程序运行时选定的区域设置（locale）变化。
- 未定义行为：标准不再给出可选结果。编译器怎样处理都符合标准，包括编译失败、运行时报错、输出任意值，以及按“这种情况不会发生”去优化周围的代码。

![C 标准对程序结果的约束，从强到弱](fig/07-标准约束从强到弱.svg)

图中各卡片里的实例都在后文实测：`-7 / 2` 在第 4.5 节，`show(f(), g())` 在第 2.3 节，`(char)0xff` 在第 4.4 节，`mbstowcs` 在第 5.1 节，`f(i++, i++)`、`a[10]` 和 `INT_MAX + 1` 分别在第 3、6 节。实现定义卡嵌在未指定的框里，对应上表里它的定义；区域特定与未指定并列，结果还随运行时选定的区域设置变化。

C99 的附录 J 把散在正文里的这四类情况汇成清单，J.1 到 J.4 依次是未指定、未定义、实现定义、区域特定。按条目开头的列表符号计数，N1256 里四节分别有 54、191、112、15 条。未定义行为的条目最多，接近其余三类之和。

## 2 程序执行的语义：副作用与序列点

第 0 节的程序里，`i ++` 既产生一个值，又改变了 `i`。要判断两个 `i ++` 放在一起会怎样，先要知道标准怎样描述“一个表达式什么时候真正改变了内存”。

### 2.1 抽象机与副作用

标准描述程序行为时，针对的是一台抽象机（abstract machine）：它按源码的语义逐步求值，不考虑任何优化。真实的编译器生成什么指令，标准不直接过问，只要求程序最终的表现与抽象机一致（第 2.5 节）。

抽象机执行的过程中，有一类动作会改变执行环境的状态，标准称为副作用（side effect）：访问 `volatile` 对象、修改一个对象、修改一个文件、调用一个做了这些事的函数。这里的“修改”包括写入与原值相同的新值。

四类动作里“访问 `volatile` 对象”最特殊：读一个普通对象不算副作用，读一个 `volatile` 对象就算。`volatile` 是写在类型名前面的关键字，例如 `volatile int i`。它告诉实现，这个对象的值可能在程序之外被改变，每次访问都必须真的执行，不能省略或合并；`01` 一章第 4.3 节用它拦住过编译器对读写的删除。一次不能省的访问本身就是对外的动作，所以标准把它与“修改一个对象”并列，都算副作用。

拿 `int i = 1;` 之后的 `i ++` 看，求值这个表达式做两件事：

1. 值的计算：表达式的值是 `i` 原来的值 1。
2. 副作用：把 `i` 存储的值改成 2。

表达式的值在求值时就确定了，副作用什么时候落到内存里，要由下面的序列点决定。

### 2.2 序列点：副作用必须完成的位置

C99 在执行序列中设定一些位置，称为序列点（sequence point）。到达一个序列点时，它之前所有求值的副作用都必须完成，它之后的求值还不能产生副作用。C99 的附录 C 汇总了全部序列点，最常用的是这几处：

| 序列点位置 | 例子 |
| --- | --- |
| 一个完整表达式（full expression）的末尾 | 表达式语句的 `;`、`return` 后的表达式、变量的初始化式、`if`/`while` 的控制表达式 |
| 函数调用时，所有实参求值完毕之后、真正调用之前 | `f(a, b)` 在跳进 `f` 之前 |
| `&&`、`\|\|`、`?:`、逗号运算符的第一个操作数之后 | `p && *p` 先完成 `p` 的求值再看 `*p` |
| 库函数返回之前 | `printf` 返回前 |

讲义里的例子是两条语句：

```c
a = 1;
b = a + 2;
```

第一条语句末尾是完整表达式的结束，是一个序列点。`a = 1` 的副作用在这里必须完成，所以第二条语句读 `a` 时读到 1，`b` 得到 3。

要注意函数实参之间的逗号。`f(i ++, i ++)` 里分隔两个实参的逗号是语法上的分隔符，不是逗号运算符，它那里没有序列点。从 `int i = 1;` 结束到 `f` 被真正调用之前，中间只有两个实参的求值，没有任何序列点。

### 2.3 求值顺序是未指定的

序列点只说明副作用最晚在哪里完成，没有说明两个序列点之间的各个子表达式按什么顺序求值。C99 对这一点的处理是：除了函数调用 `()`、`&&`、`||`、`?:` 和逗号运算符另有说明之外，子表达式的求值顺序和副作用发生的顺序都是未指定的。

运算符优先级决定的是分组。`f() + g() * h()` 的分组是 `f() + (g() * h())`，乘法的结果作为加法的右操作数。分组没有说明三次调用谁先谁后。实验目录里的 `call_order.c` 让每个函数在被调用时打印自己的名字：

```c
#include <stdio.h>
int f() { printf("in f()\n"); return 1; }
int g() { printf("in g()\n"); return 2; }
int h() { printf("in h()\n"); return 3; }
int show(int a, int b) { return a + b; }
int main(void) {
  int result = f() + g() * h();
  printf("result = %d\n", result);
  printf("---\n");
  int sum = show(f(), g());
  printf("sum = %d\n", sum);
  return 0;
}
```

```bash
gcc -O0 call_order.c -o build/order.gcc && ./build/order.gcc
clang -O0 call_order.c -o build/order.clang && ./build/order.clang
riscv64-linux-gnu-gcc -O0 call_order.c -o build/order.rv && qemu-riscv64 -L /usr/riscv64-linux-gnu ./build/order.rv
```

三份输出并排：

```text
x86-64 GCC      x86-64 clang    RISC-V GCC
in f()          in f()          in f()
in g()          in g()          in g()
in h()          in h()          in h()
result = 7      result = 7      result = 7
---             ---             ---
in g()          in f()          in f()
in f()          in g()          in g()
sum = 3         sum = 3         sum = 3
```

逐段读：

1. `f() + g() * h()`：三个实现都按 f、g、h 的顺序调用。这是它们各自的选择，标准没有要求这个顺序，另一个实现先调 `g` 和 `h` 再调 `f` 也合规。结果都是 1 + 2 × 3 = 7，因为分组由语法决定。
2. `show(f(), g())`：x86-64 上的 GCC 先调 `g`，clang 和 RISC-V GCC 先调 `f`。实参的求值顺序未指定，这里出现了两种选择。`sum` 都是 3，因为 `f` 和 `g` 只打印、不互相影响对方的返回值。

这个程序的输出顺序随编译器变化，但每种顺序都在标准允许的范围内，程序没有错误。一个程序如果依赖其中某一种顺序才能得到正确结果，换编译器后就可能出错。这就是讲义「体验未指定行为」框想让人看到的现象，`show(f(), g())` 是一个合格的例子。

每次调用内部的 `printf` 不会和另一次调用交错。C99 在函数真正调用前和库函数返回前都设了序列点，一次调用的副作用在进入下一次调用前已经完成，可选的只是调用的先后。

### 2.4 C11 的前序于关系

C99 的序列点只给出“某些位置之前的副作用都要完成”，对两个序列点之间的情况描述较粗。C11 把它改写成求值之间的一种关系：

- 前序于（sequenced before）：对同一线程里的两个求值 A 和 B，A 前序于 B 表示 A 的执行先于 B。这个关系满足两条：A 前序于 B 时，B 不会同时前序于 A；A 前序于 B、B 又前序于 C 时，A 一定前序于 C。一组求值之间，有的对排出了先后，有的对没有先后，这种部分排定的关系在数学上称为偏序（partial order）。
- 未定序（unsequenced）：A 既不前序于 B，也不后序于 B。两个求值可以按任意顺序，甚至交叠进行。
- 不确定序（indeterminately sequenced）：A 前序于 B 或 B 前序于 A，必居其一，但未指定是哪一个。两者不会交叠。
- 序列点在新表述里仍然存在：A 和 B 之间有一个序列点，表示与 A 相关的所有值计算和副作用都前序于与 B 相关的所有值计算和副作用。

第 2.3 节的两种现象用新术语说得更准确。同一表达式里的多次函数调用彼此是不确定序的：不会交叠，先后未指定。C11 对函数调用的条文附了一个例子：`(*pf[f1()]) (f2(), f3() + f4())`。这是一个函数调用：`pf` 是一个函数指针数组，`f1()` 求出一个下标，从数组里选中一个函数指针；星号按指针取出函数，`f2()` 和 `f3() + f4()` 是两个实参。条文说 `f1`、`f2`、`f3`、`f4` 可以按任意顺序调用，所有副作用在选中的函数被调用前完成。

讲义「程序执行的语义」一节引用的八段英文里有 Sequenced before、lock-free atomic objects 和 7.21.3 等字样，这是 C11 第 5.1.2.3 节的文本。C99 的第 5.1.2.3 节只有序列点的描述，没有前序于关系，引用的库条款也是 7.19.3。讲义把它标为 C99 的内容，见第 9.2 节勘误。

### 2.5 抽象机与真实执行：可观测行为

`01` 一章第 4 节演示了编译器删除计算、合并语句、把循环外提。这些改写的依据在 C99 第 5.1.2.3 节：抽象机里每个表达式都按语义求值；真实实现如果能推断出某个子表达式的值没有被使用，也不产生需要的副作用（包括调用函数和访问 `volatile` 对象引起的副作用），可以不求值它。

标准对一个合规实现的最低要求只有三条：

1. 在序列点处，`volatile` 对象是稳定的：之前的访问已经完成，之后的访问还没有发生。
2. 程序结束时，写进文件的数据与抽象机执行的结果相同。
3. 交互式设备的输入输出按标准库对文件的描述进行，目的是让提示信息在程序等待输入之前真正出现。

这三条合起来就是程序的可观测行为。哪些设备算交互式设备，由实现定义。除此之外，抽象机和真实执行之间可以有更严格的对应关系，每个实现可以自行给出。第 6.4 节会看到，编译器在可观测行为之外的推理空间，正是未定义行为发挥作用的地方。

## 3 f(i++, i++) 属于哪一类

### 3.1 两次读出的 i 去了哪个参数

先看三个实现分别生成了什么。用 `-S` 停在汇编，只看 `main` 里从 `int i = 1` 到 `call f` 的部分。

x86-64 GCC（`build/args.gcc.s`）：

```text
	movl	$1, -4(%rbp)
	movl	-4(%rbp), %edx
	leal	1(%rdx), %eax
	movl	%eax, -4(%rbp)
	movl	-4(%rbp), %eax
	leal	1(%rax), %ecx
	movl	%ecx, -4(%rbp)
	movl	%edx, %esi
	movl	%eax, %edi
	call	f
```

逐行读：

1. `movl $1, -4(%rbp)`：`i` 放在栈上 `-4(%rbp)`，初值 1。
2. `movl -4(%rbp), %edx`：第一次读 `i`，`%edx` = 1。
3. `leal 1(%rdx), %eax` 和 `movl %eax, -4(%rbp)`：算出 1 + 1 = 2 并写回 `i`。这是第一个 `i ++` 的副作用。
4. `movl -4(%rbp), %eax`：第二次读 `i`，`%eax` = 2。
5. `leal 1(%rax), %ecx` 和 `movl %ecx, -4(%rbp)`：写回 3，第二个副作用。
6. `movl %edx, %esi`：第一次读到的 1 放进第二个参数寄存器，成为 `y`。
7. `movl %eax, %edi`：第二次读到的 2 放进第一个参数寄存器，成为 `x`。

GCC 先求值了右边的实参，所以输出 `x = 2, y = 1`。

x86-64 clang（`build/args.clang.s`）：

```text
	movl	$1, -8(%rbp)
	movl	-8(%rbp), %edi
	movl	%edi, %eax
	addl	$1, %eax
	movl	%eax, -8(%rbp)
	movl	-8(%rbp), %esi
	movl	%esi, %eax
	addl	$1, %eax
	movl	%eax, -8(%rbp)
	callq	f
```

clang 把 `i` 放在 `-8(%rbp)`。第一次读出的 1 直接进 `%edi`（`x`），写回 2；第二次读出的 2 进 `%esi`（`y`），写回 3。clang 先求值左边的实参，输出 `x = 1, y = 2`。

两个实现里两次读出的值各送进哪个参数寄存器，对照下图：

![f(i++, i++)：两次读出的 i 送进哪个参数寄存器](fig/08-两次读i的去向.svg)

RISC-V GCC（`build/args.rv.s`）：

```text
	li	a5,1
	sw	a5,-20(s0)
	lw	a5,-20(s0)
	addiw	a4,a5,1
	sw	a4,-20(s0)
	lw	a4,-20(s0)
	addiw	a3,a4,1
	sw	a3,-20(s0)
	mv	a1,a4
	mv	a0,a5
	call	f
```

第一次读出的 1 在 `a5`，最后 `mv a0,a5` 送进第一个参数 `x`；第二次读出的 2 在 `a4`，送进第二个参数 `y`。同一个 GCC 15.2，面向 RISC-V 时先求值左边的实参。

三份汇编做的事情相同：读 `i`，加 1 写回，再读 `i`，加 1 写回。区别只在两次读出的值分配给哪个参数。

### 3.2 两次修改之间没有序列点

如果问题只是实参求值顺序，这个程序就和 `show(f(), g())` 一样属于未指定行为，两种输出都合规。讲义正是这样归类的。这里还有一条更强的规则要先检查。C99 在表达式一章开头有这样一段：

```text
Between the previous and next sequence point an object shall have its stored value
modified at most once by the evaluation of an expression. Furthermore, the prior value
shall be read only to determine the value to be stored.
```

在前一个序列点和后一个序列点之间，一个对象存储的值至多被修改一次；并且读它的原值只能用于确定要存入的新值。

按第 2.2 节的分析，`f(i ++, i ++)` 里，前一个序列点是 `int i = 1;` 的结束，后一个是实参求值完毕、调用 `f` 之前。这一段里 `i` 被修改了两次，违反了第一句。这句 shall 不在约束小节里，按第 1.3 节的第二条规则，违反它的行为是未定义的。附录 J.2 也收录了这一条：两个序列点之间一个对象被修改多于一次。这一段的脚注给出两个同类例子 `i = ++i + 1;` 和 `a[i++] = i;`，标准称这类语句为未定义。

C11 换成第 2.4 节的术语，结论不变。条文是：对同一个标量对象，一个副作用如果与另一个副作用未定序，或者与使用这个对象的值的计算未定序，行为就是未定义。标量对象指整数、浮点数、指针这类单个值的对象，数组与结构体不算。两个 `i ++` 分属两个实参，实参之间的求值是未定序的，两个写 `i` 的副作用因此未定序。

所以 `f(i ++, i ++)` 是未定义行为。第 0 节两种输出都“合规”，原因和 `show(f(), g())` 不同：标准对这段程序不作任何要求，输出 `x = 2, y = 1`、`x = 1, y = 2`，或者输出别的数、什么都不输出，都不违反标准。实参求值顺序未指定这条规则也存在，但两个 `i ++` 已经让整个调用落入未定义行为。

### 3.3 编译器的提示

两个编译器都能在编译时发现这个问题：

```bash
gcc -Wall -c args.c -o /dev/null
clang -c args.c -o /dev/null
```

```text
args.c: In function ‘main’:
args.c:7:13: warning: operation on ‘i’ may be undefined [-Wsequence-point]
    7 |   f(i ++, i ++);
      |           ~~^~
```

```text
args.c:7:7: warning: multiple unsequenced modifications to 'i' [-Wunsequenced]
    7 |   f(i ++, i ++);
      |       ^     ~~
1 warning generated.
```

GCC 的 `-Wsequence-point` 包含在 `-Wall` 里，不加 `-Wall` 时不报；clang 的 `-Wunsequenced` 默认就打开。GCC 的提示用了 may be undefined，直接对应第 3.2 节的结论。

编译警告之外，再试运行时检查。用 GCC 的未定义行为检查器（UndefinedBehaviorSanitizer，UBSan）构建：

```bash
gcc -O0 -fsanitize=undefined args.c -o build/args.ubsan && ./build/args.ubsan
```

```text
x = 2, y = 1
```

程序照常输出，没有任何报告。UBSan 在生成的代码里插入检查，检查对象是溢出、移位越界这类运行时能看到的数值条件。两个写操作“没有先后约束”是源码层面的性质，编译器已经选定了一种顺序，运行时看不到另一种可能。这一类问题在本节的实测里靠编译警告发现。

### 3.4 改写成两条声明

讲义给出的改写把两次 `i ++` 拆进两条声明（`args_fixed.c`）：

```c
#include <stdio.h>
void f(int x, int y) {
  printf("x = %d, y = %d\n", x, y);
}
int main() {
  int i = 1;
  int x = i ++;
  int y = i ++;
  f(x, y);
  return 0;
}
```

每个初始化式的末尾都是一个完整表达式的结束，是序列点。`int x = i ++;` 结束时 `i` 已经是 2，`x` 是 1；下一条声明读到 2，`y` 是 2，`i` 变成 3。三个实现都输出 `x = 1, y = 2`，`gcc -Wall` 不再报警告。`f(x, y)` 的两个实参仍然可以按任意顺序求值，但读 `x` 和 `y` 都没有副作用，任何顺序结果都一样。

## 4 实现定义行为

### 4.1 一个程序，两种机器

实现定义行为的结果在一个实现上是固定的。实验程序 `impl_defined.c` 一次打印几种常见的实现定义选择：

```c
#include <stdio.h>
#include <limits.h>
int main(void) {
  char c = (char)0xff;
  signed char sc = (signed char)200;
  int neg = -8;
  printf("CHAR_BIT=%d CHAR_MIN=%d CHAR_MAX=%d\n", CHAR_BIT, CHAR_MIN, CHAR_MAX);
  printf("SCHAR_MIN=%d INT_MIN=%d LONG_MAX=%ld\n", SCHAR_MIN, INT_MIN, LONG_MAX);
  printf("sizeof: short=%zu int=%zu long=%zu llong=%zu ptr=%zu\n",
         sizeof(short), sizeof(int), sizeof(long), sizeof(long long), sizeof(void *));
  printf("(char)0xff=%d\n", c);
  printf("(signed char)200=%d\n", sc);
  printf("-8>>1=%d\n", neg >> 1);
  printf("-7/2=%d -7%%2=%d\n", -7 / 2, -7 % 2);
  return 0;
}
```

```bash
gcc -O0 impl_defined.c -o build/impl.gcc && ./build/impl.gcc
riscv64-linux-gnu-gcc -O0 impl_defined.c -o build/impl.rv && qemu-riscv64 -L /usr/riscv64-linux-gnu ./build/impl.rv
```

x86-64 GCC 的输出：

```text
CHAR_BIT=8 CHAR_MIN=-128 CHAR_MAX=127
SCHAR_MIN=-128 INT_MIN=-2147483648 LONG_MAX=9223372036854775807
sizeof: short=2 int=4 long=8 llong=8 ptr=8
(char)0xff=-1
(signed char)200=-56
-8>>1=-4
-7/2=-3 -7%2=-1
```

RISC-V 64 位 GCC 的输出：

```text
CHAR_BIT=8 CHAR_MIN=0 CHAR_MAX=255
SCHAR_MIN=-128 INT_MIN=-2147483648 LONG_MAX=9223372036854775807
sizeof: short=2 int=4 long=8 llong=8 ptr=8
(char)0xff=255
(signed char)200=-56
-8>>1=-4
-7/2=-3 -7%2=-1
```

两份输出只有第 1 行和第 4 行不同，都和 `char` 有关。x86-64 上的 clang 编译同一程序，输出与 x86-64 GCC 逐字相同。同一台机器上的两个编译器做了同样的选择，换一种指令集，选择就变了。下面逐行说明这些数从哪里来。

### 4.2 整数类型有多宽

C 标准从来没有给出 `int` 是几位。它在 `<limits.h>` 的描述里列出每个宏的最小量级：实现给出的值，绝对值不能小于表中的值，符号相同。摘几项：

| 宏 | 含义 | 标准给出的最小量级 | 本机的值 |
| --- | --- | --- | --- |
| `CHAR_BIT` | 一个字节的位数 | 8 | 8 |
| `SCHAR_MIN` | `signed char` 的最小值 | -127 | -128 |
| `SCHAR_MAX` | `signed char` 的最大值 | +127 | 127 |
| `UCHAR_MAX` | `unsigned char` 的最大值 | 255 | 255 |
| `INT_MIN` | `int` 的最小值 | -32767 | -2147483648 |
| `LONG_MIN` | `long` 的最小值 | -2147483647 | -9223372036854775808 |

这个表只限定了下界。`INT_MIN` 只要求不大于 -32767，意思是 `int` 至少要能表示 -32767 到 32767，16 位就够，标准不要求它更宽。32 位与 64 位 Linux 上的 `int` 是 32 位（第 4.1 节实测），这是实现自己选的。`long` 至少要能表示 -2147483647 到 2147483647，任何实现里都不会窄于 32 位；要保证一个计数放得下，用 `long` 比用 `int` 稳妥。

实现把自己的选择写在头文件里。讲义「查看 Linux 系统中整数类型的取值范围」框让人去看 `/usr/include/limits.h`：

```bash
grep -n -E '#  define (CHAR_BIT|SCHAR_MIN|SCHAR_MAX|UCHAR_MAX|INT_MAX)\b' /usr/include/limits.h
```

```text
54:#  define CHAR_BIT	8
57:#  define SCHAR_MIN	(-128)
58:#  define SCHAR_MAX	127
61:#  define UCHAR_MAX	255
81:#  define INT_MAX	2147483647
```

这份 `limits.h` 属于 glibc，宿主机 GCC 编译时用它。第 4.1 节输出里 `long` 是 8 字节、`LONG_MAX` 是 9223372036854775807（$2^{63}-1$），也由这个实现决定；第 7.2 节会看到 32 位 RISC-V 上 `long` 只有 4 字节。

讲义「1 个字节有多长?」框问的是 `CHAR_BIT`。标准把字节（byte）定义为可寻址的数据存储单位，大到能放下执行环境基本字符集的任意一个成员。执行环境的基本字符集是标准要求每个实现都必须能表示的最小字符集合：26 个大写与 26 个小写拉丁字母、10 个数字、29 个图形字符（标点与符号），再加空格、换行、回车、制表这类空白与控制字符。一个字节由多少位组成，由实现定义。`CHAR_BIT` 至少是 8，可以更大。本机是 8，GCC 的文档对这一项的说明是由 ABI 决定（Determined by ABI），RISC-V 的 ABI 文档里有一句 `CHAR_BIT is 8.`。标准描述整数范围时用取值范围而不用“几个字节”，原因之一就是字节本身的位数不固定。

### 4.3 SCHAR_MIN 的下限为什么是 -127

本机 `SCHAR_MIN` 是 -128，标准给的下限却是 -127。原因在有符号整数的表示方法。C99 允许三种表示，区别在于符号位为 1 时怎样解释：

1. 原码（sign and magnitude）：符号位为 1 表示把其余位的值取负。
2. 反码（ones' complement）：符号位的权值是 $-(2^{N-1}-1)$。
3. 补码（two's complement）：符号位的权值是 $-2^{N-1}$。

以 8 位为例，最高位是符号位，其余 7 位最大为 $2^7-1 = 127$：

| 表示法 | 最小值 | 最大值 | `1000 0000` 的含义 |
| --- | --- | --- | --- |
| 原码 | -127 | 127 | -0 |
| 反码 | -127 | 127 | -127 |
| 补码 | -128 | 127 | -128 |

原码和反码都有正零与负零两种写法，8 位里少了一个能用的数，最小只能到 -127。标准要兼容三种机器，`SCHAR_MIN` 的下限只能取三者都能达到的 -127。

这个兼容在 C23 里取消了。C23 只保留补码一种表示，`SCHAR_MIN` 的值相应成为 -128。GCC 早就只支持补码，它的实现文档对这一项的说明是：只支持二进制补码；并且任何一种位组合都是能正常读写的值。后半句在排除标准允许的一种情况：整数类型的某些位组合可以不代表任何值，读了这样的表示，行为未定义，这类表示叫陷阱表示（trap representation）；GCC 没有这种位模式。讲义「1 个字节有多长?」框之前对 -127 的解释在 C99 到 C17 成立，放到 C23 已经过时，见第 9.2 节勘误。

### 4.4 char 有没有符号

C 有三种字符类型：`char`、`signed char`、`unsigned char`。标准要求 `char` 的范围、表示和行为与后两者之一相同，选哪一个由实现定义。第 4.1 节第 1 行显示了两种选择：

- x86-64：`CHAR_MIN=-128 CHAR_MAX=127`，`char` 与 `signed char` 相同。
- RISC-V：`CHAR_MIN=0 CHAR_MAX=255`，`char` 与 `unsigned char` 相同。

两种选择都记录在 ABI 文档里。RISC-V 的这份文档正式名称是 RISC-V ELF psABI（processor-specific ABI，处理器相关的 ABI 规范），它在“C/C++ 类型表示”一节写着 `char is unsigned.`。GCC 用预定义宏告诉源码当前的选择：

```bash
gcc -dM -E - < /dev/null | grep __CHAR_UNSIGNED__
riscv64-linux-gnu-gcc -dM -E - < /dev/null | grep __CHAR_UNSIGNED__
```

第一条没有输出，第二条输出 `#define __CHAR_UNSIGNED__ 1`。

第 4 行 `(char)0xff` 由此分成两种结果。`0xff` 是 `int` 常量 255：

- RISC-V 上 `char` 能表示 0 到 255，255 原样放进去，打印 255。
- x86-64 上 `char` 只能表示 -128 到 127，255 放不下。把一个值转换成装不下它的有符号类型，标准允许两种处理：结果由实现定义，或者产生一个实现定义的信号（signal，一种异步事件通知，程序可能因此被终止）。GCC 的选择是前者，对 $2^N$ 取模，N 是目标类型的位数：$255 - 2^8 = -1$，打印 -1。

这会直接改变程序的分支。`if (c == -1)` 对同一个 `c = (char)0xff`，在 x86-64 上成立，在 RISC-V 上不成立。GCC 提供 `-funsigned-char` 和 `-fsigned-char` 改变默认选择。在 x86-64 上加 `-funsigned-char` 重新编译 `impl_defined.c`，第 1 行变成 `CHAR_MIN=0 CHAR_MAX=255`，第 4 行变成 255，和 RISC-V 一致。需要确定符号的字符数据，直接写 `signed char` 或 `unsigned char` 更可靠。

### 4.5 转换、移位与除法

第 5 行 `(signed char)200`：200 超出 `signed char` 的 -128 到 127，同样是由实现定义的转换。两种机器上的 GCC 都按模 $2^8$ 处理，$200 - 256 = -56$。

第 6 行 `-8>>1`：有符号负数右移的结果由实现定义，第 1.4 节表里标准附带的例子就是它。-8 的 32 位补码是 `0xfffffff8`。右移一位时，空出的最高位可以补 0（逻辑右移），也可以补符号位 1（算术右移）。GCC 的实现文档写的是有符号 `>>` 对负数做符号扩展，即算术右移，得到 `0xfffffffc`，也就是 -4。

第 7 行 `-7/2=-3 -7%2=-1`：这一行属于明确定义的行为。C99 要求整数除法舍弃小数部分，即向零截断，-3.5 截成 -3。余数由等式 `(a/b)*b + a%b == a` 确定：$(-3) \times 2 + r = -7$，$r = -1$。在 C90 里，负数除法的取整方向和余数符号由实现定义；GCC 的实现文档在 C90 这一项下注明，GCC 始终按 C99 和 C11 的要求向零截断。同一个运算，在 C90 是实现定义，到 C99 变成明确定义。

### 4.6 实现的文档在哪里

实现定义行为要求“写进文档”。GCC 手册有一章 C Implementation-Defined Behavior，按标准的条款顺序列出每一项实现定义行为和 GCC 的选择。和本节有关的几项：

| 实现定义的项目 | GCC 15.2 的说明 |
| --- | --- |
| 有符号整数用原码、反码还是补码 | 只支持补码；任何位组合都是能正常读写的值 |
| 整数转换到装不下它的有符号类型 | 对 $2^N$ 取模，不产生信号 |
| 有符号数的位运算 | 负数的 `>>` 做符号扩展 |
| 一个字节的位数 | 由 ABI 决定 |
| `char` 与 `signed char` 还是 `unsigned char` 相同 | 由 ABI 决定，`-funsigned-char`、`-fsigned-char` 可以改变默认值 |

“由 ABI 决定”说明文档链还有下一环。GCC 面向不同目标时选择不同，依据是该目标的 ABI 文档，这是第 7 节的内容。第 0 节问题 3 的答案也在这里：`char` 的差异来自 x86-64 和 RISC-V 两份 ABI 文档的不同选择，GCC 照着执行。

## 5 区域特定行为

### 5.1 区域设置改变库函数的行为

区域设置（locale）是一组本地习惯：字符怎样编码、小数点用什么字符、日期和货币怎样书写。C 程序启动时，相当于先执行了 `setlocale(LC_ALL, "C")`，处在最小的“C”区域里；调用 `setlocale` 可以换成别的区域。区域特定行为指结果随区域设置变化、并由实现写进文档的行为。

实验程序 `locale_demo.c` 在两个区域下分别数同一个字符串：

```c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <locale.h>
int main(int argc, char **argv) {
  const char *s = "一生一芯";
  const char *name = argc > 1 ? argv[1] : "C";
  char *got = setlocale(LC_ALL, name);
  printf("setlocale(\"%s\") -> %s\n", name, got ? got : "(null)");
  printf("strlen=%zu\n", strlen(s));
  printf("mbstowcs=%ld\n", (long)mbstowcs(NULL, s, 0));
  return 0;
}
```

```bash
gcc -O0 locale_demo.c -o build/locale
./build/locale C
./build/locale C.UTF-8
```

```text
setlocale("C") -> C
strlen=12
mbstowcs=-1
setlocale("C.UTF-8") -> C.UTF-8
strlen=12
mbstowcs=4
```

逐行读：

1. 源文件按 UTF-8 保存，“一生一芯”每个汉字占 3 个字节，字符串一共 $4 \times 3 = 12$ 个字节。`strlen` 数的是字节，两个区域下都是 12。
2. `mbstowcs(NULL, s, 0)` 按当前区域的字符编码把多字节字符串解释成宽字符，返回字符个数。在“C”区域里，这 12 个字节不是合法的多字节字符，函数返回 `(size_t)-1` 表示出错，转成 `long` 打印为 -1。
3. 换到 C.UTF-8 区域后，同样 12 个字节被解释成 4 个字符，返回 4。

同一个函数、同一份数据，结果由运行时选定的区域决定。讲义提到的小数点字符、货币符号、日期格式也都通过区域设置影响库函数，“一生一芯”的工程里用不到这些，本节只看字符编码这一项。

### 5.2 中文标识符

讲义给出一个用中文写标识符的程序 `zh.c`：

```c
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <assert.h>

#define 主函数 main
#define 返回 return

char* 字符串拼接(char *串1, char *串2) {
  char *新串 = malloc(strlen(串1) + strlen(串2) + 1);
  assert(新串);
  strcpy(新串, 串1);
  strcat(新串, 串2);
  返回 新串;
}

int 主函数() {
  char *信息 = 字符串拼接("一生一芯", "很简单");
  printf("%s\n", 信息);
  free(信息);
  返回 0;
}
```

本机的 GCC 和 clang 都能直接编译运行，输出 `一生一芯很简单`。看目标文件的符号表：

```bash
gcc -O0 -c zh.c -o build/zh.o && nm build/zh.o
```

```text
0000000000000030 r __PRETTY_FUNCTION__.0
                 U __assert_fail
                 U free
000000000000009f T main
                 U malloc
                 U puts
                 U strcat
                 U strcpy
                 U strlen
0000000000000000 T 字符串拼接
```

`主函数` 经过预处理变成了 `main`；`字符串拼接` 以 UTF-8 字节原样成为符号名，链接器只把它当作一串字节比较。`printf("%s\n", ...)` 被换成了 `puts`，这是 `01` 一章第 4 节那类优化。

让 GCC 按 C89 的规则严格检查，同一份源码就编译不过：

```bash
gcc -std=c89 -pedantic -c zh.c -o /dev/null
```

```text
zh.c:6:9: error: macro names must be identifiers
    6 | #define 主函数 main
      |         ^~
zh.c:7:9: error: macro names must be identifiers
    7 | #define 返回 return
      |         ^~
zh.c:9:7: error: stray ‘\345’ in program
```

（只摘前三条。）`\345` 是八进制，等于 `0xe5`，是“字”的 UTF-8 编码 `e5 ad 97` 的第一个字节。C89 模式下，GCC 不把这些字节当作标识符的一部分，逐个报“程序里出现了游离字符”。改用 `-std=c99 -pedantic` 编译没有任何诊断。

这个程序涉及两类行为。基本字符集以外的源字符和执行字符有哪些，属于区域特定行为，是附录 J.4 的第一条。标识符里允许出现哪些基本字符集以外的多字节字符，C99 定为实现定义；GCC 的说明在它的预处理器手册里。所以，这个程序能否编译取决于实现和它的模式：在只接受基本字符集的实现上编译失败，在本机 GCC 的默认模式下编译成功。

## 6 未定义行为

### 6.1 标准不作要求意味着什么

未定义行为的定义在第 1.4 节：使用不可移植或错误的构造或数据，标准不作任何要求。标准附了一段说明，列出未定义行为可能的表现：完全忽略这种情况，产生不可预料的结果；在翻译或执行时按环境自己的文档处理（可能给出诊断，也可能不给）；终止翻译或执行，并给出诊断。

这段说明只是举例。未定义行为在实际中最常见的三种表现是：每次运行结果不同；编译时或运行时报错；编译器假设它不会发生，据此改写周围的代码。本节依次看这三种。

### 6.2 越界读：每次运行结果不同

讲义「体验未定义行为」框的程序是 `oob.c`：

```c
#include <stdio.h>
int main() {
  int a[10] = {0};
  printf("a[10] = %d\n", a[10]);
  return 0;
}
```

数组 `a` 的合法下标是 0 到 9，`a[10]` 越过了边界。用默认选项编译，连续运行三次：

```bash
gcc -O0 oob.c -o build/oob.sp
./build/oob.sp; ./build/oob.sp; ./build/oob.sp
```

```text
a[10] = 409966592
a[10] = 1368931328
a[10] = 1133711360
```

三次结果都不同，每次重新运行也会得到新的值。加上 `-fno-stack-protector` 重新编译，这台机器上三次都输出 `a[10] = 0`。一个选项让输出从随机变成固定，原因要到汇编里找：

```bash
gcc -O0 -S oob.c -o build/oob.s
```

`main` 里与数组有关的几行：

```text
	subq	$48, %rsp
	movq	%fs:40, %rax
	movq	%rax, -8(%rbp)
	xorl	%eax, %eax
	pxor	%xmm0, %xmm0
	movaps	%xmm0, -48(%rbp)
	movaps	%xmm0, -32(%rbp)
	movq	%xmm0, -16(%rbp)
	movl	-8(%rbp), %eax
```

逐行读：

1. `subq $48, %rsp`：在栈上留出 48 字节。
2. `movq %fs:40, %rax` 和 `movq %rax, -8(%rbp)`：从线程本地存储取一个 8 字节的值，放在 `-8(%rbp)`。这是栈保护值（stack canary）。函数返回前，编译器生成的代码会把它和 `%fs:40` 再比一次，不相等就调用 `__stack_chk_fail` 终止程序，用来发现覆盖了返回地址附近的写越界。
3. `pxor` 和三条 `mov`：用 16 + 16 + 8 = 40 个字节的 0 清空 `-48(%rbp)` 到 `-9(%rbp)`，这就是 `int a[10] = {0}`，10 个 4 字节整数。
4. `movl -8(%rbp), %eax`：读 `a[10]`。`a[10]` 的地址是 `-48 + 10 × 4 = -8`，落在栈保护值上。

```text
-48(%rbp) .. -9(%rbp)   a[0] .. a[9]，40 字节，全为 0
 -8(%rbp) .. -1(%rbp)   栈保护值，8 字节；a[10] 读到它的低 4 字节
```

栈保护值在每次程序启动时随机生成，所以每次读出的数不同。三个值还有一个共同点：低 8 位都是 0。以第一个值为例，打印的是 $409966592$，它等于 $1601432 \times 256$，写成二进制，最低一个字节是 `00`。补码取负是按位取反再加 1：最低字节 `00` 取反成 `ff`，加 1 后回到 `00`，向高字节进一位，所以取负以后最低字节仍是 `00`；对正数与负数都一样。这个 0 来自 glibc 生成栈保护值的代码：小端机器把随机值的最低字节清零，大端机器把最高字节清零（`dl-osinfo.h` 的 `BYTE_ORDER` 分支，x86-64 与 RISC-V 都是小端）。清零的目的在源码里没有注释，通行的解释是：字符串操作越界写到栈保护值时，会先遇到一个 0 字节而停下。关掉栈保护以后，`-8(%rbp)` 处不再存放这个值，本机三次都读到 0，但这个 0 同样不受标准保证。

这个例子显示了未定义行为的第一种表现：程序的结果取决于数组旁边恰好放了什么，而那块内存由编译选项和运行时环境决定。讲义的建议是：排除外部随机因素之后，程序多次运行得到不同结果，就要怀疑它含有未定义行为。

### 6.3 越界读：编译时与运行时的报告

编译器能看到 `a[10]` 是常量下标，但是否报警告取决于编译器和优化级别：

```bash
gcc -O0 -Wall -c oob.c -o /dev/null
gcc -O2 -Wall -c oob.c -o /dev/null
clang -O0 -c oob.c -o /dev/null
```

第一条没有输出。第二条：

```text
oob.c: In function ‘main’:
oob.c:4:3: warning: array subscript 10 is above array bounds of ‘int[10]’ [-Warray-bounds=]
    4 |   printf("a[10] = %d\n", a[10]);
      |   ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~
oob.c:3:7: note: while referencing ‘a’
    3 |   int a[10] = {0};
      |       ^
```

第三条：

```text
oob.c:4:26: warning: array index 10 is past the end of the array (that has type 'int[10]') [-Warray-bounds]
    4 |   printf("a[10] = %d\n", a[10]);
      |                          ^ ~~
oob.c:3:3: note: array 'a' declared here
    3 |   int a[10] = {0};
      |   ^
1 warning generated.
```

GCC 的 `-Warray-bounds` 依赖优化阶段的分析，`-O0` 下不工作；clang 在前端就检查，默认打开。下标不是常量时，两个编译器在编译时都无从判断。

运行时可以用地址检查器（AddressSanitizer，ASan）。它在每个栈数组前后各放一段“红区”（redzone），并在每次访存前检查地址是否落进红区：

```bash
gcc -O0 -g -fsanitize=address oob.c -o build/oob.asan && ./build/oob.asan
```

输出的开头和关键部分（地址和进程号每次运行不同）：

```text
==353==ERROR: AddressSanitizer: stack-buffer-overflow on address 0x71c4ebcd0058 at pc 0x64500dbc439a bp 0x7ffd37be7920 sp 0x7ffd37be7910
READ of size 4 at 0x71c4ebcd0058 thread T0
    #0 0x64500dbc4399 in main /workspace/docs/topics/Knowledge/labs/D/01-从C到二进制/03-C标准四类不确定行为与ABI/oob.c:4
...
  This frame has 1 object(s):
    [48, 88) 'a' (line 3) <== Memory access at offset 88 overflows this variable
...
=>0x71c4ebcd0000: f1 f1 f1 f1 f1 f1 00 00 00 00 00[f3]f3 f3 f3 f3
```

逐行读：

1. `stack-buffer-overflow`、`READ of size 4`：一次 4 字节的读越过了栈上的缓冲区，位置在 `oob.c` 第 4 行。
2. `[48, 88) 'a'`：在 ASan 重新安排的栈帧里，`a` 占偏移 48 到 87，共 40 字节；这次读的偏移是 88，紧挨在数组末尾之后。
3. 最后一行是影子内存（shadow memory）：每个影子字节描述 8 个字节的应用内存。6 个 `f1` 是数组左边 48 字节的红区，5 个 `00` 是数组的 40 字节，方括号里的 `f3` 是右边红区的第一格，也就是这次访问的位置。

ASan 报告后让程序以退出码 1 结束，没有执行到 `printf`。

### 6.4 编译器怎样利用“不会发生”

第三种表现最容易误判。编译器优化时有一条前提：程序不包含未定义行为。只要某条执行路径会触发未定义行为，编译器就可以认为这条路径不存在，再据此改写代码。实验程序 `ub_opt.c` 有四个函数：

```c
int plus_one_greater(int x) { return x + 1 > x; }

int plus_one_greater_u(unsigned x) { return x + 1 > x; }

int deref_then_check(int *p) {
  int v = *p;
  if (p == 0) return -1;
  return v;
}

int count_up(int n) {
  int k = 0;
  for (int i = n; i > 0; i++) k++;
  return k;
}
```

用 `-O2` 编译成汇编，再加 `-fwrapv` 编译一份对照。`-fwrapv` 让 GCC 假设有符号加、减、乘溢出时按补码回绕，有符号溢出从未定义变成有确定结果。

```bash
gcc -O2 -S ub_opt.c -o build/ub_opt.O2.s
gcc -O2 -fwrapv -S ub_opt.c -o build/ub_opt.wrapv.s
```

**`plus_one_greater`。** `-O2` 的函数体：

```text
	movl	$1, %eax
	ret
```

函数直接返回 1。推理过程是：`x + 1` 如果不溢出，一定比 `x` 大；如果溢出，那是有符号整数溢出，属于未定义行为，编译器不必考虑。剩下的情况结果都是真，比较被折叠成常数 1。`-fwrapv` 版本：

```text
	xorl	%eax, %eax
	cmpl	$2147483647, %edi
	setne	%al
	ret
```

溢出有了定义以后，`x` 等于 `INT_MAX`（2147483647）时 `x + 1` 回绕成 `INT_MIN`，比较为假。编译器只好老老实实判断 `x != INT_MAX`。

**`plus_one_greater_u`。** 无符号数的运算按模 $2^{32}$ 进行，溢出是明确定义的。`-O2` 生成：

```text
	xorl	%eax, %eax
	cmpl	$-1, %edi
	setne	%al
	ret
```

`$-1` 在 32 位里就是 `0xffffffff`，即 `UINT_MAX`。只有 `x` 等于 `UINT_MAX` 时 `x + 1` 回绕成 0，比较为假。无符号版本不需要 `-fwrapv` 也是这样。

这个折叠发生得很早。用 `-O0 -fdump-tree-original` 查看前端刚建好的语法树，`plus_one_greater` 已经是 `return 1;`，无符号版本是 `return x != 4294967295;`。所以 `-O0` 编译出的 `plus_one_greater` 同样只剩 `movl $1, %eax`，“不开优化就不会出问题”在这里不成立。

**`deref_then_check`。** `-O2` 只剩一条读内存：

```text
	movl	(%rdi), %eax
	ret
```

源码先执行了 `*p`。如果 `p` 是空指针，解引用已经是未定义行为；所以能走到 `if` 的那条路径上，`p` 一定不为空，检查是多余的，被删掉了。前端语法树里这个 `if (p == 0B)` 还在，`-O0` 的汇编里也保留了 `cmpq $0, -24(%rbp)`；删除发生在 `-O2` 的优化阶段。`-fdelete-null-pointer-checks` 让编译器假设程序不会安全地解引用空指针、地址 0 处没有代码和数据，并据此删除解引用之后的空指针检查；`-O2` 打开这个选项。加 `-fno-delete-null-pointer-checks` 重新编译，函数里又出现 `testq %rdi, %rdi`，检查保留下来。这个函数的正确写法是先判空、再解引用。

**`count_up`。** `-O2` 的函数体：

```text
	testl	%edi, %edi
	jle	.L6
.L7:
	jmp	.L7
	.p2align 4,,10
	.p2align 3
.L6:
	xorl	%eax, %eax
	ret
```

`n <= 0` 时直接返回 0；`n > 0` 时进入 `.L7: jmp .L7`，一个跳回自己的死循环。推理过程是：`i` 从正数开始每次加 1，不溢出就一直是正数，`i > 0` 永远为真；溢出是未定义行为，不必考虑。所以循环永远不会结束。如果按补码回绕，`i` 加到 `INT_MAX` 之后会变成负数，循环会停下。`-fwrapv` 版本里循环消失了，换成一段直接算出循环次数的代码，不再有 `jmp`。

同样的源码交给 `riscv64-linux-gnu-gcc -O2`，三个现象全部重现：`plus_one_greater` 是 `li a0,1`，`deref_then_check` 只剩 `lw a0,0(a0)`，`count_up` 里有 `j .L7`。这些改写来自 GCC 与指令集无关的优化阶段。

### 6.5 运行时：优化级别改变结果

上面四个函数只看了汇编。`ub_run.c` 把 `plus_one_greater` 拆成两条语句并实际运行，参数从命令行传入：

```c
#include <stdio.h>
#include <stdlib.h>
static int plus_one_greater(int x) {
  int y = x + 1;
  return y > x;
}
int main(int argc, char **argv) {
  int x = argc > 1 ? atoi(argv[1]) : 0;
  printf("plus_one_greater(%d) = %d\n", x, plus_one_greater(x));
  return 0;
}
```

```bash
gcc -O0 ub_run.c -o build/ubrun.O0 && ./build/ubrun.O0 2147483647
gcc -O2 ub_run.c -o build/ubrun.O2 && ./build/ubrun.O2 2147483647
clang -O2 ub_run.c -o build/ubrun.clang2 && ./build/ubrun.clang2 2147483647
```

```text
plus_one_greater(2147483647) = 0
plus_one_greater(2147483647) = 1
plus_one_greater(2147483647) = 1
```

`-O0` 下，`int y = x + 1;` 是一条单独的声明，前端没有把它和下一行的比较合并。加法在 x86-64 上由 `addl` 完成，硬件按补码回绕，`y` 成了 `INT_MIN`，比较为假，输出 0。`-O2` 下优化器把两条语句合成 `x + 1 > x` 再按第 6.4 节的推理折叠成 1。clang `-O2` 也输出 1。同一份源码、同一个输入，结果取决于优化级别。

用 UBSan 构建这个程序：

```bash
gcc -O0 -fsanitize=undefined ub_run.c -o build/ubrun.ubsan && ./build/ubrun.ubsan 2147483647
```

```text
ub_run.c:4:7: runtime error: signed integer overflow: 2147483647 + 1 cannot be represented in type 'int'
plus_one_greater(2147483647) = 0
```

UBSan 在第 4 行的加法前插入了溢出检查（符号表里出现了 `__ubsan_handle_add_overflow`），发现溢出后打印报告，然后让程序继续运行。

UBSan 有一个盲区。对单表达式版本 `ub_opt.c` 用 `-fsanitize=undefined` 编译，再反汇编，`plus_one_greater` 仍是 `mov $0x1,%eax`，里面没有任何溢出检查调用。折叠在前端就完成了，等到插入检查时，那次加法已经不存在。UBSan 只能检查编译后还留在代码里的运算。

D2 要用随机生成的表达式和宿主机 C 编译器的计算结果逐条比对。表达式里的有符号溢出就是本节这类问题：同一个表达式，换一个优化级别，参照答案可能变。

### 6.6 查标准的方法

讲义「为什么要 RTFM」框想说明，未定义行为、序列点这些概念，一般的 C 语言教材很少讲到，精确的说法只在标准里。本章每个结论的条文位置都列在第 9 节的依据表里，自己查标准时可以照这个顺序：

1. 草案是 PDF，用 `pdftotext -layout n1256.pdf n1256.txt` 转成文本以后可以 `grep`。抽取的文本偶尔会印错条款号，引用前回到 PDF 页面核对一次。
2. 从附录 J 入手。它按四类行为汇总全部条目，每条注明正文的节号，像一份索引。讲义「上述不确定行为的参考列表」框指的就是它。
3. 同一个问题对照几个版本。第 2.4 节的前序于关系、第 4.3 节的 `SCHAR_MIN`、第 4.5 节的除法取整，在 C90、C99、C11、C23 之间都改过，只看一个版本容易得出过时的结论。
4. 标准之外，实现的选择查实现的文档：GCC 手册的 C Implementation-Defined Behavior 一章，以及第 7 节的 ABI 文档。

## 7 ABI：实现之间的约定

### 7.1 为什么需要 ABI

前几节里，标准把很多选择交给实现：字节有几位、`char` 有没有符号、`long` 多宽、结构体成员怎样对齐。一个程序由多个目标文件和库链接而成，它们可能由不同的编译器、在不同时间编译。只要两个目标文件对同一件事选得不同，链接后的程序就会出错。例如一个文件认为 `long` 是 8 字节，另一个认为是 4 字节，同一个结构体的成员偏移就不同。

所以，同一种指令集和操作系统上的所有实现，需要在二进制层面遵守同一份约定。这份约定叫应用程序二进制接口（Application Binary Interface，ABI）。它通常包括：

- 处理器的指令集、寄存器、栈的组织与访存方式；
- 基本数据类型的大小、对齐和在内存中的布局；
- 调用约定：参数放在哪些寄存器或栈位置，返回值怎样带回；
- 程序怎样向操作系统发起系统调用；
- 目标文件的格式，以及可用的运行库。

前两章已经接触了其中几项：`01` 第 5 节的 `a0` 传参与返回值，`02` 第 4.4 节内核摆好的初始栈，`02` 第 5.2 节的 `exit_group` 系统调用，`02` 第 1 节的 ELF 目标文件。对 C 标准来说，ABI 文档可以看成一份实现定义行为的说明书：标准留给实现的很多选择，在这里对整个平台统一定下来。RISC-V 的这份文档是 RISC-V ELF psABI（processor-specific ABI），x86-64 Linux 用的是 System V AMD64 ABI。

### 7.2 数据模型与结构体布局

RISC-V psABI 为 C 类型给出两套大小和对齐，对应两种数据模型（data model）：

| 类型 | RV32（ILP32 系列） | RV64（LP64 系列） |
| --- | --- | --- |
| `char` | 1 | 1 |
| `short` | 2 | 2 |
| `int` | 4 | 4 |
| `long` | 4 | 8 |
| `long long` | 8 | 8 |
| `void *` | 4 | 8 |
| `double` | 8，按 8 对齐 | 8，按 8 对齐 |

ILP32 指 `int`、`long`、指针（pointer）都是 32 位；LP64 指 `long` 和指针是 64 位。同一份 psABI 还要求结构体按其最严格的成员对齐，任何对象的大小都是其对齐的整数倍。

实验程序 `abi_layout.c` 把这些量存进全局变量，编译成汇编后直接读出编译器算好的常数：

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

```bash
gcc -O1 -S abi_layout.c -o build/layout.x86.s
riscv64-linux-gnu-gcc -O1 -S abi_layout.c -o build/layout.rv64.s
riscv64-linux-gnu-gcc -march=rv32imac -mabi=ilp32 -O1 -S abi_layout.c -o build/layout.rv32.s
```

第三条用 `-mabi=ilp32` 选择 32 位数据模型。只生成汇编不需要 32 位的运行库，交叉编译器自带的 RV64 工具链就能完成。`build/layout.rv32.s` 里每个变量后面跟着它的值，例如：

```text
sz_ptr:
	.word	4
sz_long:
	.word	4
sz_int:
	.word	4
```

三份汇编里的值汇总如下：

| 变量 | x86-64 | RV64 LP64D | RV32 ILP32 |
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

`struct mix` 的 24 字节按对齐规则一步步算出：

```text
偏移  0       c，1 字节
偏移  1..7    填充 7 字节，让 d 落在 8 的倍数上
偏移  8..15   d，8 字节
偏移 16..17   s，2 字节
偏移 18..23   尾部填充 6 字节，让总大小是最严格对齐 8 的倍数
```

三种平台的 `double` 都按 8 对齐，所以布局相同。`long` 和指针在 RV32 上变成 4 字节，`char_ff` 的 -1 与 255 就是第 4.4 节 `char` 符号的差别。RV32 的这一列直接关系到 D 阶段：NEMU 上运行的程序按 ILP32 编译（第 7.4 节）。

### 7.3 浮点参数走哪组寄存器

调用约定也属于 ABI。`abi_half.c` 只有一个函数：

```c
double half(double x) { return x / 2; }
```

RISC-V psABI 为浮点 ABI 定义了四种编码：软浮点、单精度、双精度、四精度（本节后面 `e_flags` 一段会见到它们的取值）。本节对比其中最常见的两种：软浮点 ABI 用整数寄存器传 `double`，双精度硬浮点 ABI 用浮点寄存器 `fa0` 起传递。分别编译：

```bash
riscv64-linux-gnu-gcc -O1 -march=rv64imac -mabi=lp64 -c abi_half.c -o build/half.soft.o
riscv64-linux-gnu-gcc -O1 -march=rv64gc -mabi=lp64d -c abi_half.c -o build/half.hard.o
gcc -O1 -c abi_half.c -o build/half.x86.o
```

`-mabi=lp64` 是 LP64 数据模型加软浮点；`-mabi=lp64d` 是 LP64 加双精度硬浮点，`-march=rv64gc` 里的 `g` 包含双精度浮点扩展 D。三个目标文件的反汇编：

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

（RISC-V 的两份省略了与本节无关的 `R_RISCV_RELAX` 重定位行。）三份都没有除法指令。`x / 2` 和 `x * 0.5` 在二进制浮点里结果完全相同，编译器把除法换成了乘以常量 `.LC0`。

逐份读：

1. 软浮点：参数 `x` 的 64 位位模式在整数寄存器 `a0` 里。`auipc a1` 与 `ld a1` 把常量装进 `a1`，然后调用库函数 `__muldf3` 做双精度乘法，结果按约定放在 `a0` 带回。整个函数没有一条浮点指令。
2. 硬浮点：参数 `x` 在浮点寄存器 `fa0` 里。`fld fa5` 装入常量，`fmul.d fa0,fa0,fa5` 一条指令完成乘法，结果留在 `fa0`。
3. x86-64：System V AMD64 ABI 用 `%xmm0` 传第一个 `double` 参数并带回返回值，`mulsd` 直接乘内存里的常量。

两种 RISC-V 版本对“参数和返回值在哪里”的约定不同。调用方按硬浮点 ABI 把 `x` 放进 `fa0`，被调方却按软浮点 ABI 到 `a0` 里取，取到的是无关的数。这种错误编译和链接都不应该放过去。psABI 在 ELF 文件头的 `e_flags` 字段里记录浮点 ABI：第 0 位 `EF_RISCV_RVC`（0x0001）表示使用压缩指令，第 1、2 位是浮点 ABI：全为 0 表示软浮点，`EF_RISCV_FLOAT_ABI_SINGLE`（0x0002）单精度，`EF_RISCV_FLOAT_ABI_DOUBLE`（0x0004）双精度，`EF_RISCV_FLOAT_ABI_QUAD`（0x0006）四精度。

```bash
riscv64-linux-gnu-readelf -h build/half.soft.o | grep Flags
riscv64-linux-gnu-readelf -h build/use.hard.o | grep Flags
```

```text
  Flags:                             0x1, RVC, soft-float ABI
  Flags:                             0x5, RVC, double-float ABI
```

`use.hard.o` 由 `abi_use.c` 按 `lp64d` 编译，它调用 `half(3.0)`：

```c
double half(double x);
double use(void) { return half(3.0) + 1.0; }
```

把软浮点的 `half` 和硬浮点的调用方合成一个目标文件：

```bash
riscv64-linux-gnu-ld -r build/half.soft.o build/use.hard.o -o build/mixed.o
```

```text
/usr/bin/riscv64-linux-gnu-ld.bfd: build/use.hard.o: can't link double-float modules with soft-float modules
/usr/bin/riscv64-linux-gnu-ld.bfd: failed to merge target specific data of file build/use.hard.o
```

链接器拒绝合并，退出码 1。psABI 对合并不同文件头的规则是：浮点 ABI 字段不同的目标文件，链接器应当报错；RVC 位只要有一个输入置位，输出就置位。换成两个都按 `lp64d` 编译的 `half.hard.o` 和 `use.hard.o`，同一条命令成功。

### 7.4 NEMU 上的程序用哪套 ABI

后续阶段运行在 NEMU 上的程序由 abstract-machine 的构建脚本编译。`ysyx-workbench/abstract-machine/scripts/riscv32-nemu.mk` 里给出的选项是：

```text
-march=rv32im_zicsr -mabi=ilp32
```

`rv32im_zicsr` 是 32 位基本整数指令集 I，加乘除法扩展 M，加控制状态寄存器指令 Zicsr，没有浮点扩展。`-mabi=ilp32` 是 ILP32 数据模型加软浮点。按第 7.2 节和第 4.4 节的结论，在这个目标上：

- `int`、`long`、指针都是 4 字节，`long long` 是 8 字节；
- `char` 是无符号的；
- 浮点运算全部由库函数完成，参数走整数寄存器。

在宿主机上写测试或参照程序时，宿主机是 LP64、`char` 有符号，和 NEMU 上的程序不同。两边要交换数据或比对结果时，用 `<stdint.h>` 里 `uint32_t` 这类定宽类型，比用 `long`、`char` 稳妥。

## 8 已知的坑

1. **把 `f(i++, i++)` 当成未指定行为（第 3.2 节）**：实参求值顺序确实未指定，但两个 `i ++` 在同一对序列点之间修改了 `i` 两次，整个调用是未定义行为。GCC 要加 `-Wall` 才报 `-Wsequence-point`；UBSan 构建对它没有运行时报告（第 3.3 节实测），这一类问题靠编译警告发现。
2. **以为运算符优先级决定了调用顺序（第 2.3 节）**：优先级只决定分组。`f() + g() * h()` 中三次调用的先后未指定，依赖调用顺序的副作用要拆成多条语句。
3. **依赖 `char` 的符号（第 4.4 节）**：`(char)0xff` 在 x86-64 上是 -1，在 RISC-V 上是 255，`c == -1` 这类比较的结果随平台变化。需要确定符号时显式写出 `signed char` 或 `unsigned char`。
4. **用 `x + 1 > x` 检查有符号溢出（第 6.4 节）**：编译器把它折叠成常数 1，连 `-O0` 也一样。判断溢出要在运算之前比较，例如 `x < INT_MAX`，或者改用无符号类型。
5. **先解引用、后判空（第 6.4 节）**：`-O2` 打开 `-fdelete-null-pointer-checks`，解引用之后的空指针检查会被删除。判空要放在第一次解引用之前。
6. **以为 `-O0` 下运行正确就没有未定义行为（第 6.2、6.5 节）**：越界读在 `-O0` 下照样读到随机值；拆成两条语句的溢出在 `-O0` 下得 0、`-O2` 下得 1；单表达式的比较在前端就被折叠。
7. **以为 UBSan 能查出所有未定义行为（第 3.3、6.5 节）**：两个副作用未定序它查不到，前端已经折叠掉的溢出它也查不到。编译警告和 UBSan、ASan 要一起用。
8. **把 `sizeof(long)` 当成 8（第 7.2、7.4 节）**：RV32 ILP32 上 `long` 和指针都是 4 字节。跨平台交换的数据用定宽整数类型。
9. **混用浮点 ABI（第 7.3 节）**：`lp64` 和 `lp64d` 的目标文件链接时报 `can't link double-float modules with soft-float modules`。同一程序的所有文件和库要用同一个 `-mabi`。

## 9 依据

| 结论 / 现象 | 对应小节 | 依据出处与沙箱实测命令 |
| --- | --- | --- |
| `f(i ++, i ++)` 在 x86-64 GCC 输出 `x = 2, y = 1`，clang 与 RISC-V GCC 输出 `x = 1, y = 2`；`-O2` 不变 | 0 | `gcc`/`clang -O0`、`-O2`，`riscv64-linux-gnu-gcc -O0` 编译 `args.c`，`qemu-riscv64 -L /usr/riscv64-linux-gnu` 运行 |
| 实现的定义 | 1.2 | N1256 第 3.12 节 |
| GCC 15.2 不加 `-std` 默认按 gnu23 编译（C23 加 GNU 扩展） | 1.1 | `gcc -dM -E - < /dev/null`（`__STDC_VERSION__ 202311L`） |
| 三份草案的日期与 psABI v1.0 的发布日期 | 章首, 1.1 | docs/registry/c-standard-source.json、docs/registry/riscv-psabi-source.json |
| shall 的含义；条款的 Syntax/Constraints/Semantics 小节结构；违反约束以外的 shall 即未定义；违反语法规则或约束至少给出一条诊断 | 1.3 | N1256 第 4 章第 1、2 段；第 5.1.1.3 节；第 6.5.6 节约束小节 |
| 四类行为的定义与标准附带的例子；实现定义是“写进文档的未指定行为” | 1.4 | N1256 第 3.4.1 至 3.4.4 节 |
| 附录 J 四节条目数 54、191、112、15 | 1.4 | N1256 附录 J.1 至 J.4；`pdftotext -layout` 后用 awk 按列表符号计数（`build/annexj.txt`） |
| 抽象机、副作用、序列点 | 2.1, 2.2 | N1256 第 5.1.2.3 节第 1、2 段；第 3.1 节注 2；附录 C |
| 子表达式求值顺序与副作用顺序未指定；实参求值顺序未指定、调用前有序列点 | 2.3 | N1256 第 6.5 节第 3 段、第 6.5.2.2 节第 10 段 |
| `f() + g() * h()` 三个实现都按 f、g、h 调用；`show(f(), g())` x86-64 GCC 先调 `g`，clang 与 RISC-V GCC 先调 `f` | 2.3 | `call_order.c` 在三个实现上的输出 |
| 前序于、未定序、不确定序；函数调用与调用方其他求值不确定序及其例子 | 2.4 | N1570 第 5.1.2.3 节第 3 段、第 6.5.2.2 节第 10、12 段 |
| C99 第 5.1.2.3 节没有前序于关系；讲义所引八段含 lock-free atomic objects，出自 C11 | 2.4, 9.2 | 在 N1256 文本中检索 `Sequenced before is an asymmetric` 无结果；N1570 第 5.1.2.3 节第 5 段 |
| 值未被使用且无需要的副作用时可不求值；可观测行为三条最低要求；交互式设备由实现定义 | 2.5 | N1256 第 5.1.2.3 节第 3、5、6、7 段 |
| 三个实现的 `f(i ++, i ++)` 汇编，两次读出的 `i` 所进的参数寄存器 | 3.1 | `gcc -O0 -S`、`clang -O0 -S`、`riscv64-linux-gnu-gcc -O0 -S`（`build/args.gcc.s`、`args.clang.s`、`args.rv.s`） |
| 两个序列点之间对象至多修改一次；脚注 73 的例子；附录 J.2 收录；C11 改为未定序副作用 | 3.2 | N1256 第 6.5 节第 2 段与脚注 73、附录 J.2；N1570 第 6.5 节第 2 段 |
| GCC `-Wall` 报 `-Wsequence-point`（7:13），clang 默认报 `-Wunsequenced`（7:7）；UBSan 构建无报告 | 3.3 | `gcc -Wall -c args.c`、`clang -c args.c`、`gcc -O0 -fsanitize=undefined args.c` |
| 改写后三个实现都输出 `x = 1, y = 2`，`-Wall` 无警告 | 3.4 | `args_fixed.c` |
| x86-64 与 RISC-V 的实现定义选择；clang 与 GCC 在 x86-64 上一致；`-funsigned-char` | 4.1, 4.4 | `impl_defined.c` 在 `gcc`、`clang`、`gcc -funsigned-char`、`riscv64-linux-gnu-gcc` 上的输出（`build/impl.gcc.out`、`build/impl.rv.out`） |
| `<limits.h>` 各宏的最小量级 | 4.2 | N1256 第 5.2.4.2.1 节 |
| `/usr/include/limits.h` 第 54、57、58、61、81 行 | 4.2 | glibc 2.43 安装头文件，`grep -n` |
| 字节的定义与执行环境基本字符集，位数由实现定义 | 4.2 | N1256 第 3.6 节及注 2、第 5.2.1 节 |
| `CHAR_BIT is 8.`；`char is unsigned.`；结构体按最严格成员对齐 | 4.2, 4.4, 7.2 | RISC-V ELF psABI v1.0 第 4.1、4.2 节 |
| 有符号整数三种表示；读陷阱表示为未定义 | 4.3 | N1256 第 6.2.6.2 节第 2 段、第 6.2.6.1 节第 5 段 |
| C23 只用补码；`SCHAR_MIN` 为 -128 | 4.3 | N3220 第 6.2.6.2 节注 2；附录 E 中 `<limits.h>` 的 `SCHAR_MIN` |
| `char` 与 `signed char` 或 `unsigned char` 之一相同 | 4.4 | N1256 第 6.2.5 节第 15 段 |
| x86-64 GCC 不预定义 `__CHAR_UNSIGNED__`，RISC-V GCC 预定义为 1 | 4.4 | `gcc -dM -E - < /dev/null`、`riscv64-linux-gnu-gcc -dM -E - < /dev/null` |
| 转换到装不下的有符号类型由实现定义或产生实现定义的信号；负数右移由实现定义；整数除法向零截断 | 4.4, 4.5 | N1256 第 6.3.1.3 节第 3 段、第 6.5.7 节第 5 段、第 6.5.5 节第 6 段 |
| GCC 对整数、字符两类实现定义行为的说明 | 4.3 至 4.6 | GCC 15.2 手册 4.4 Characters、4.5 Integers（C Implementation-Defined Behavior 一章） |
| 程序启动时相当于 `setlocale(LC_ALL, "C")` | 5.1 | N1256 第 7.11.1.1 节第 4 段 |
| “C”区域 `mbstowcs` 返回 -1，C.UTF-8 返回 4，`strlen` 都是 12 | 5.1 | `locale_demo.c` |
| 区域特定行为的定义与例子；附录 J.4 首条；标识符中的多字节字符由实现定义 | 5.1, 5.2 | N1256 第 3.4.2 节、附录 J.4、第 6.4.2.1 节第 3 段；GCC 15.2 手册 4.3 Identifiers |
| `zh.c` 在 GCC、clang 默认模式下编译运行；`-std=c89 -pedantic` 报错，`-std=c99 -pedantic` 无诊断；符号表中的 UTF-8 函数名 | 5.2 | `gcc`/`clang -O0 zh.c`、`gcc -std=c89 -pedantic`、`gcc -std=c99 -pedantic`、`nm build/zh.o` |
| 未定义行为的定义、可能表现、整数溢出的例子 | 6.1 | N1256 第 3.4.3 节 |
| 默认构建三次读出的 `a[10]` 不同且最低字节为 0；关掉栈保护后为 0；`a[10]` 落在 `-8(%rbp)` 的栈保护值上 | 6.2 | `gcc -O0 oob.c`、`gcc -O0 -fno-stack-protector oob.c`（`build/oob.sp.out`）；`gcc -O0 -S oob.c`（`build/oob.s`） |
| glibc 按字节序把栈保护值一端的字节清零（小端最低、大端最高）；清零目的源码无注释 | 6.2 | glibc 2.43 `sysdeps/generic/dl-osinfo.h` 第 39 至 42 行（`BYTE_ORDER` 分支） |
| GCC `-O0 -Wall` 不报、`-O2 -Wall` 报 `-Warray-bounds=`；clang `-O0` 默认报 | 6.3 | `gcc -O0/-O2 -Wall -c oob.c`、`clang -O0 -c oob.c` |
| ASan 报 `stack-buffer-overflow`、`READ of size 4`、`[48, 88) 'a'`，退出码 1 | 6.3 | `gcc -O0 -g -fsanitize=address oob.c`（`build/oob.asan.out`） |
| `-O2` 折叠 `x + 1 > x`、删除空指针检查、生成死循环；`-fwrapv` 下改为与 `INT_MAX` 比较且无死循环；无符号版本与 -1 比较；`.original` 里已是 `return 1;`；`-fno-delete-null-pointer-checks` 保留 `testq`；RISC-V 同样 | 6.4 | `ub_opt.c` 的 `gcc -O2 -S`、`-O2 -fwrapv -S`、`-O0 -S`、`-O0 -fdump-tree-original`、`-O2 -fno-delete-null-pointer-checks -S`、`riscv64-linux-gnu-gcc -O2 -S`（`build/ub_opt.*.s`、`build/ub_opt.006t.original`） |
| `-fwrapv` 的含义；`-fdelete-null-pointer-checks` 的含义及 `-O2` 打开它 | 6.4 | GCC 15.2 手册 3.18 Code Gen Options（`-fwrapv`）、3.12 Optimize Options（`-O2` 列表与 `-fdelete-null-pointer-checks`） |
| `ub_run.c` 在 `-O0`、`-O2`、clang `-O2` 下输出 0、1、1；UBSan 报 4:7 溢出后继续；单表达式版本的 UBSan 构建无检查调用 | 6.5 | `ub_run.c` 各构建；`nm build/ubrun.ubsan`；`objdump -dr build/ub_opt.ubsan.o` |
| RV32 与 RV64 的类型大小和对齐 | 7.2 | RISC-V ELF psABI v1.0 Table 4、Table 5 |
| 三种平台上 `struct mix` 与基本类型的布局 | 7.2 | `abi_layout.c` 的 `gcc -O1 -S`、`riscv64-linux-gnu-gcc -O1 -S`、`-march=rv32imac -mabi=ilp32 -O1 -S`（`build/layout.*.s`） |
| 软浮点调用 `__muldf3`，硬浮点 `fmul.d fa0,fa0,fa5`，x86-64 `mulsd ...,%xmm0` | 7.3 | `abi_half.c` 三种编译后 `objdump -dr`（`build/half.*.dis`） |
| `e_flags` 的位定义（`EF_RISCV_RVC` 0x0001、浮点 ABI 位）与浮点 ABI 四种编码（软、单、双、四）及取值；浮点 ABI 不同应报错；RVC 合并规则 | 7.3 | RISC-V ELF psABI v1.0 第 8.1 节 File Header（`e_flags`、Policy for Merge Objects With Different File Headers） |
| `0x1, RVC, soft-float ABI` 与 `0x5, RVC, double-float ABI`；混合链接报错、退出码 1；同 ABI 合并成功 | 7.3 | `riscv64-linux-gnu-readelf -h`、`riscv64-linux-gnu-ld -r` |
| AM 的 riscv32-nemu 目标用 `-march=rv32im_zicsr -mabi=ilp32` | 7.4 | `ysyx-workbench/abstract-machine/scripts/riscv32-nemu.mk` |

### 9.1 2607 D1 讲义任务对照

| 2607 D1 讲义框类型与标题 | 本章对应小节 | 说明 |
| --- | --- | --- |
| `c-yellow`「体验未指定行为」 | 第 0、2.3、3 节 | 本机 GCC 与 clang 的结果和讲义一致；RISC-V GCC 又给出另一种顺序。讲义的程序实为未定义行为（第 3.2 节），`show(f(), g())` 是真正的未指定行为例子 |
| `c-blue`「尝试从序列点的角度理解参数求值的顺序」 | 第 2.2、2.3、3.2 节 | 实参求值完毕到调用之前有一个序列点，实参之间没有；实参求值顺序未指定。条文位置见依据表 |
| `c-blue`「1 个字节有多长?」 | 第 4.2 节 | 位数由实现定义，`CHAR_BIT` 至少 8；本机由 ABI 定为 8 |
| `c-blue`「查看 Linux 系统中整数类型的取值范围」 | 第 4.2 节 | `/usr/include/limits.h` 实测五行；`sizeof` 与 `LONG_MAX` 输出 |
| `c-yellow`「体验未定义行为」 | 第 6.2、6.3 节 | 三次运行结果不同的原因追到栈保护值；编译警告与 ASan 两种发现方式 |
| `c-red`「为什么要 RTFM」 | 第 6.6 节 | 查标准的四步做法 |
| `c-green`「上述不确定行为的参考列表」 | 第 1.4、6.6 节 | 附录 J 四节条目数与用法 |
| `c-red`「RTFM」（ABI 一节末尾） | 第 7 节 | RISC-V psABI 的类型表、`char` 符号、`e_flags` 与合并规则逐项实测 |

讲义 ABI 一节没有任务框，本章第 7 节补了数据模型、结构体布局、浮点调用约定与 `e_flags` 四组实验，并在第 7.4 节对到 AM 的编译选项。

### 9.2 勘误

| 讲义原文 | 实际情况 | 依据 |
| --- | --- | --- |
| 「未指定行为」一节把 `f(i ++, i ++)` 作为参数求值顺序未指定的验证程序，并说改写前后的差别在于是否受未指定行为影响 | 两个 `i ++` 在同一对序列点之间修改 `i` 两次，C99 与 C11 下都是未定义行为，不只是未指定。GCC 15.2 `-Wall` 报 may be undefined，clang 21.1.8 默认报 unsequenced modifications。改写后的程序既消除了未定义行为，也不再依赖求值顺序 | N1256 第 6.5 节第 2 段、附录 J.2；N1570 第 6.5 节第 2 段；第 3.2、3.3 节实测 |
| 「程序执行的语义」一节称 C99 手册第 5.1.2.3 节，引用的八段英文含 Sequenced before、lock-free atomic objects、7.21.3 | 这是 C11（N1570）第 5.1.2.3 节的文本。C99（N1256）第 5.1.2.3 节只用序列点描述，没有前序于关系，信号一段与库条款编号（7.19.3）也不同 | N1256 与 N1570 第 5.1.2.3 节对照 |
| 「实现定义行为」一节以原码、反码机器解释 `signed char` 最小值的下限是 -127 | 这一解释在 C99 至 C17 成立。C23 只允许补码表示，`SCHAR_MIN` 的值为 -128 | N3220 第 6.2.6.2 节注 2、附录 E |
