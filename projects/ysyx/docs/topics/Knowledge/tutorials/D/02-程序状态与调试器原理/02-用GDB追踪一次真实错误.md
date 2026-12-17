# 02 用 GDB 追踪一次真实错误

    实验    labs/D/02-程序状态与调试器原理/02-用GDB追踪一次真实错误/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，内核 6.6.114.1-microsoft-standard-WSL2
            gcc 15.2.0、GNU gdb 17.1、glibc 2.43
            原实验摘录来自 2026-12-13 沙箱记录，补充练习与推演另行标明
    伴读    fundamentals/07-程序调试与分析/00-GDB全景.md
            fundamentals/07-程序调试与分析/04-Sanitizer插桩与运行时检测原理.md
    讲义    2607 版 PA1 对应中文实验讲义 ics-pa 1.4（调试理论与工具）

---

关联阅读

- 读过[第 1 章](01-程序运行时究竟有什么.md)：知道程序状态 `(PC, R, M)` 与栈帧内存布局的基本概念。
- 伴读手册：[00-GDB全景](../../../fundamentals/07-程序调试与分析/00-GDB全景.md)（命令速查）与[04-Sanitizer插桩与运行时检测原理](../../../fundamentals/07-程序调试与分析/04-Sanitizer插桩与运行时检测原理.md)（影子内存与盲区机制）。

同一份求和函数，有时给出 100，有时给出 177。先保留出错现场，观察第一次偏离发生在读数据之前还是之后。

## 0 起点：同一个函数，为何有时算对、有时算错

看下面这个 7 行求和函数（出自 `buggy_sum.c`）：

```c
__attribute__((noinline)) int sum(int *a, int n) {
  int result = 0;
  for (int i = 0; i <= n; i++) {
    result += a[i];
  }
  return result;
}
```

传入包含 4 个元素 `{10, 20, 30, 40}` 的数组和 `n = 4`，预期和是 `100`。把同一份 `sum` 函数放进两种相邻内存环境运行：

```text
$ ./build/buggy_sum lucky
sum=100

$ ./build/buggy_sum broken
sum=177
```

完全相同的 `sum` 函数、完全相同的数组元素和长度参数，`lucky` 模式输出了完全正确的 `100`，`broken` 模式却输出了莫名其妙的 `177`。为什么同一个逻辑错误既能“蒙混过关”又会突然算错？先用 GDB 检查两个调用者交给 sum 的对象。

## 1 用 GDB 定位第一现场的完整流程

使用 GDB 做源码级调试前，本例编译时加入 `-g`（生成 DWARF 调试信息）且在排查初期通常用 `-O0` 关闭激进优化，让源码行与机器指令保持清晰对应：

```bash
gcc -O0 -g -Wall -Wextra buggy_sum.c -o build/buggy_sum
```

### 1.1 在函数入口停下并查看调用栈（`break`、`bt`、`frame`）

对 `broken` 模式启动 GDB，在 `sum` 入口设断点并运行：

```text
(gdb) break sum
Breakpoint 1 at 0x1198: file buggy_sum.c, line 5.
(gdb) run broken
Breakpoint 1, sum (a=0x7fffffffe870, n=4) at buggy_sum.c:5
5	  int result = 0;
```

此时程序停在 `sum` 的第一条语句 `int result = 0;` 之前。先用 `bt`（backtrace）确认是谁调用了 `sum`，再用 `frame 1` 切回调用者 `main` 的栈帧查看传入之前的上下文：

```text
(gdb) bt
#0  sum (a=0x7fffffffe870, n=4) at buggy_sum.c:5
#1  0x00005555555552d1 in main (argc=2, argv=0x7fffffffe9c8) at buggy_sum.c:27
(gdb) frame 1
#1  0x00005555555552d1 in main (argc=2, argv=0x7fffffffe9c8) at buggy_sum.c:27
27	    printf("sum=%d\n", sum(frame.a, 4));
(gdb) info locals
frame = {a = {10, 20, 30, 40}, neighbor = 77}
mode = 0x7fffffffecaf "broken"
```

调用栈清晰显示：当前帧 `#0` 是 `sum`，它的参数 `a = 0x7fffffffe870`、`n = 4`；上一帧 `#1` 是 `main` 第 27 行，紧挨着数组 `frame.a` 后面的内存存放着另一个整型字段 `neighbor = 77`。

### 1.2 直接查看原始内存（`x` 命令）

切回第 0 帧 `frame 0`，用内存检查命令 `x/5dw a` 从指针 `a` 开始连续按有符号 32 位十进制字读取 5 个整数（格式串含义：数量 `5` + 十进制 `d` + 4 字节字 `w`）：

```text
(gdb) frame 0
(gdb) x/5dw a
0x7fffffffe870:	10	20	30	40
0x7fffffffe880:	77
```

内存画面一目了然：`a[0]` 到 `a[3]` 位于 `0x7fffffffe870` 至 `0x7fffffffe87c`，紧随其后的 `0x7fffffffe880`（按元素步长外推的第五个字位置）放的是 `77`。

### 1.3 用条件断点精准拦截越界迭代

如果数组有上万个元素，逐轮按 `next` 单步效率太低。GDB 支持给断点附加条件表达式，只在可疑轮次停下。我们在循环体第 7 行 `result += a[i];` 处设置条件断点 `i == 4`，放行后检查 `i`、`a[i]` 和累加前后的 `result`：

```text
(gdb) break buggy_sum.c:7 if i == 4
Breakpoint 2 at 0x5555555551a8: file buggy_sum.c, line 7.
(gdb) continue
Breakpoint 2, sum (a=0x7fffffffe870, n=4) at buggy_sum.c:7
7	    result += a[i];
(gdb) print i
$1 = 4
(gdb) print a[i]
$2 = 77
(gdb) print result
$3 = 100
(gdb) next
6	  for (int i = 0; i <= n; i++) {
(gdb) print result
$4 = 177
```

真相水落石出：循环条件写成了 `i <= n` 而不是 `i < n`。当 `i = 0, 1, 2, 3` 时，`result` 已经算出了正确结果 `100`；多出来的第 5 轮（`i = 4`）越界读取了 `a[4]`。

- 在 `lucky` 模式下，紧邻数组末尾的那个字恰好是 `0`，`100 + 0 = 100`，错误被彻底掩盖。
- 在 `broken` 模式下，紧邻数组末尾的字是 `77`，`100 + 77 = 177`，错误立刻暴露。
- 在真实程序里，数组末尾挨着的可能是栈上的残渣数据、返回地址或其他局部变量，值随编译器版本、优化级别或运行时环境变化，于是同一个越界 bug 就表现出“有时对、有时错”的诡异症状。


### 1.4 从一次错误的返回值倒推，怎样排除其他解释

假设手里只有一份错误报告，输入 10、20、30、40，显示 177。差值 77 看起来可疑，可光凭差值还不能定位。输入有一项被改成了 87，累加器初值碰巧为 77，调用方在返回值上多加了一次 77，都能得到同样的总和。在调试器里，选择下一处停机位置可以只看一个标准，这次停下来能否把几种解释区分开？

在本章实验目录打开交互会话。下面列的是可手动复查的命令；地址随本次进程确定。若接着前面的会话操作，先用 `info breakpoints` 检查是否还有其他断点。

```text
gdb -q -nx build/buggy_sum
(gdb) break sum
(gdb) run broken
(gdb) x/4dw a
(gdb) print n
(gdb) finish
```

`finish` 让当前选中函数执行到返回，GDB 通常会报告它的返回值。假如这里已经拿到了 177，就可以暂时放下格式串和输出路径。若这里是 100，显示结果却是 177，应该沿调用者继续查。越过一整段实现能快速缩小范围，但得到的只是函数两端的状态。要知道它从哪里开始出错，还得重新运行。

```text
(gdb) run broken
(gdb) break buggy_sum.c:7
(gdb) continue
(gdb) print i
(gdb) print result
(gdb) print a[i]
(gdb) x/i $pc
```

`break sum` 第一次停住时，定义 result 的语句可能还没有执行。此时能看见 result 的名字，只表示调试器能根据当前位置查询这个声明。把这个瞬间读出的栈数据拿来判定“初始化失败”，会把正常程序也判错。等第一次在累加语句停下，再对照上一章表中的 0。接着每次 `continue` 记录同样三项。四条记录都对，但又停了第五次，第一次偏离就已经发生了。程序选择了进入循环体的分支。此时 result 还是 100。

再换一次观察粒度。`x/i $pc` 按机器指令解释当前位置。`disassemble /s sum` 把源码和反汇编穿插显示。先认出取得下标、按元素宽度算地址、读取元素和更新累加器分别落在哪些指令。编译器可以把读取与加法合在一条指令里。对照 `stepi` 前后的 PC、目的寄存器或栈槽，确定具体哪一条真正读了内存。`next` 按源码行推进，一次可能已经越过了所有这些动作。若源码行和机器指令的停点看起来相互矛盾，先在反汇编中找到当前 PC，再赋予该停点源码含义。

### 1.5 在两层栈帧里读同一块内存

```text
(gdb) frame 0
(gdb) ptype a
(gdb) p sizeof *a
(gdb) set $base = a
(gdb) frame 1
(gdb) ptype frame.a
(gdb) p sizeof frame.a
(gdb) p &frame.a[0] == $base
(gdb) p (char *)&frame.neighbor - (char *)$base
```

在本例的调用者中，`frame.a` 是四个 int 组成的数组，按这次构建每个 int 四字节，共 16 字节。进入函数之后，`a` 只有指针类型。从它本身看不出可读元素的数量。`$base` 是 GDB 保存的便利变量，切换帧之后可以继续使用。最后两行分别检查两个人看到的起始地址是否相同，以及下一成员与起始地址相差多少字节。在这次布局里，差值是 16。这个值应从目标程序确认，不能默认任意两个结构体成员之间都没有填充。

切换栈帧没有让 CPU 倒退到调用前。当前进程依旧暂停在原处。GDB 选择另一个作用域，恢复可取得的调用者上下文，进而重新解释局部变量名。若被调函数已经改过数组，切回调用者也会看到改过的内容。想知道调用前的内容，需要在更早的停点保存它，或者重跑。栈帧允许向上追问谁调用了我，内存历史则要额外记录。

### 1.6 第五个字能读出来，C 程序可以使用它吗

本次 GDB 可以从已映射的进程地址中读取五个字。C 数组只有四个元素。可以形成指向数组尾后一个位置的指针用来比较或结束迭代，通过这个指针对数组做第五次取值就超出了允许范围。即使尾后地址碰巧和下个成员地址相同，也不能由此推导越界读取在其他构建中会稳定取得该成员。实验的 177 解释了这一次现象，C 语言并不保证它出现。

修复还需要两个互补的对照。首先把条件改为 `i < n`，保持相邻值 77 不变，检查第五次停机是否消失。然后把相邻值改成 0。旧程序可能也能输出 100，只有循环体访问记录才能分辨。为了在没有越界行为的前提下反复检验这个想法，第七章会专门扩大实际数组，同时保留前四项求和的需求。


## 2 调试的理论模型：Fault、Error、Failure

总结刚才的排查过程，软件工程将一次缺陷的爆发拆为三个严格区分的阶段：

1. **Fault（缺陷）**：源码里写错的那一行，本例是 `for (int i = 0; i <= n; i++)`。
2. **Error（错误状态）**：程序执行穿过 Fault 后，内存或寄存器里的运行状态偏离了预期，本例是 `i = 4` 轮把 `result` 从 `100` 改成了 `177`。
3. **Failure（可观测失效）**：错误状态一路传播到外部输出或崩溃，本例是最终打印出 `sum=177`（而在 `lucky` 模式下，由于越界读到了 `0`，Error 甚至没有在数值上表现出来，更谈不上 Failure）。

Fault 到 Failure 之间的距离越长，定位就越困难。本章的第二个实验 `fef_chain.c` 用经典的“把 `==` 误写成 `=`”展示了压缩这条传播距离的三道防线：

```c
if (p = NULL) { /* Fault：把比较写成了赋值 */
  ...
}
*p = 42;        /* Failure：直到这里解引用才段错误 */
```

先看这次查找的输入。数组里没有 7，所以 find_slot 正常返回 NULL。用 `gdb -nx build/fef_raw` 在错误的 if 行设置断点，运行后执行 `p p==0`、`next`、`p p==0`。两次都得到 1，当前行却已经是 `*p = 42`。正确的比较对空指针产生真值，应当进入“找不到”的返回分支。赋值表达式的结果为空指针，条件为假，于是程序跳过了这条保护路径。只监视 p 的值变化，会错过本次错误。把查找键换成存在的 9，再做同样的推演，赋值才会把有效指针覆盖成空指针。

用四种构建方式对比同一份 `fef_chain.c`。

| 构建方式 | 拦截时机 | 实测现象与退出码 | 离 Fault 的距离 |
| --- | --- | --- | --- |
| 默认 `gcc -O0 -g` | 直到解引用 `*p = 42` | `SIGSEGV` 段错误，退出码 `139`（`128 + 11`） | 最远（运行期失效） |
| 开启 `-DUSE_ASSERT` | 解引用前主动检查 `p != NULL` | 输出 `assert: p is NULL, stop before the deref`，`SIGABRT` 退出码 `134`（`128 + 6`） | 较近（Error 刚出现即停） |
| 开启 `-Wall -Werror` | **编译期**静态诊断 | 拒绝编译：`error: suggest parentheses around assignment used as truth value [-Werror=parentheses]` | 零距离（未运行即拦截） |
| 修复 `-DFIXED` | 正常通过 | 输出 `key not found, nothing to write`，退出码 `0` | 缺陷消除 |

核心工程原则非常朴素：把 `-Wall -Werror` 当作第一道门，把 `assert` 插在关键不变量边界上，能把原本潜伏数百万条指令才爆发的 Failure 缩短到离 Fault 最近的瞬间。

## 3 自动检错对照：ASan 与 UBSan 面对同一个越界

回到 `buggy_sum.c` 的独立栈数组模式（`mode = "stack"`，函数内只定义 `int a[4] = {10, 20, 30, 40};` 后调用 `sum(a, 4)`）。我们分别用 AddressSanitizer（`-fsanitize=address`）和 UndefinedBehaviorSanitizer（`-fsanitize=undefined -fno-sanitize-recover=all`）重新编译并运行，结果形成鲜明对照：

1. **ASan 当场捕获**：不需要人工设断点，程序跑到 `i = 4` 读取 `a[4]` 时立刻中止，并给出精确行号与影子内存视图：
   ```text
   ERROR: AddressSanitizer: stack-buffer-overflow on address ...
   READ of size 4 at ... thread T0
       #0 ... in sum buggy_sum.c:7
       #1 ... in main buggy_sum.c:32
   ...
   =>0x753f2d9d0000: f1 f1 f1 f1 00 00[f2]f2 ...
   ```
   ASan 在编译期于栈数组 `a` 后面插入了毒化红区（影子字节 `[f2]`），本例读取前的插桩会查询影子内存，因此即使相邻栈内存原本碰巧是 `0`，越界读取也会被当场拦下。
2. **UBSan 反而漏报**：在 `-fsanitize=undefined -fno-sanitize-recover=all` 下运行 `./build/buggy_sum_ubsan stack`，进程以退出码 0 结束，**没有任何 `runtime error` 告警**，并且本次沙箱实测读到非零栈残渣输出了 `sum=73828`（具体数值随栈帧布局变化）。原因是数组传入 `sum(int *a, int n)` 后已经退化为普通指针 `int *`，编译期 UBSan 无法知道 `a` 指向的数组只有 4 个元素，因此不会在此处生成下标越界检查。

ASan 的 8:1 影子内存、红区编码、隔离区以及结构体内越界盲区，在伴读专题[04-Sanitizer插桩与运行时检测原理](../../../fundamentals/07-程序调试与分析/04-Sanitizer插桩与运行时检测原理.md)中有完整原理拆解。

## 4 延伸对比：在 NEMU SDB 里排查同样的问题

如果把上述 GDB 命令映射到模拟器内置的简易调试器 SDB，会发现两者对外暴露的观测原语高度一致，但能力边界明显不同：

| 排查动作 | GDB 命令（本章实测） | NEMU SDB 对应命令 | 差异根源 |
| --- | --- | --- | --- |
| 停在目标处 | `break sum` / `break ... if i == 4` | 用监视点 `w $pc==<addr>` 近似 | SDB 无内置断点表与 DWARF 行号表 |
| 查看调用链 | `bt`、`frame 1` | 暂无 | 依赖 `.eh_frame` 栈展开与符号表 |
| 查看内存 | `x/5dw a` | `x 5 <addr>` | 均可按地址扫描，GDB 支持类型与格式串 |
| 求值检查 | `print a[i]`、`info locals` | `p *<addr>`、`info r` | GDB 通过 DWARF 认识变量名和类型 |

下一章我们把视线再往下沉一层：刚才在 GDB 里敲下 `break sum` 和 `next`，GDB 究竟做了什么，才能让另一个独立运行的进程说停就停、说走就走？

## 5 区分工具报告与程序行为

- **只跑一次测试得出正确输出就认为没 bug**：如 `lucky` 模式所示，数组越界恰好读到 `0` 时完全不会在结果中暴露；必须配合 ASan 或边界单测。
- **漏加 `-g` 就进 GDB**：没有 DWARF 调试信息时，GDB 既看不到行号也无法 `print` 局部变量名。
- **以为 UBSan 能捕获所有数组越界**：数组作为实参传入 `int *a` 后退化为普通指针，UBSan 丧失静态长度信息而静默漏报，需要与 ASan 配合使用。

## 6 依据

本章实验工件位于 `labs/D/02-程序状态与调试器原理/02-用GDB追踪一次真实错误/`，主要实测与资料依据如下：

| 结论或现象 | 对应小节 | 实测工件或资料依据 |
| --- | --- | --- |
| 同一越界函数 `sum` 在 `lucky` 模式输出 `100`，`broken` 模式输出 `177` | 0 | `build/lucky.out`, `build/broken.out` |
| GDB `break`/`bt`/`frame`/`x/5dw a`/条件断点定位 `i=4` 读取 `a[4]=77` | 1.1–1.3 | `build/gdb_trace.out` |
| `-Wall -Werror` 编译期拦截 `if (p = NULL)`；`assert` 于解引用前 `SIGABRT`(134) 中止；裸跑 `SIGSEGV`(139) | 2 | `build/fef_werr.out`, `build/fef_assert.out`, `build/fef_raw.out`, `build/fef_fixed.out` |
| ASan 捕获独立栈数组 `stack-buffer-overflow`（`[f2]` 红区） | 3 | `build/asan_stack.out` |
| UBSan 漏报指针退化后的 `a[i]` 越界（本次沙箱栈残渣输出 `sum=73828`） | 3 | `build/ubsan_stack.out` |
| GDB 断点、栈帧与内存检查规范 | 1, 4 | `docs/sources/gdb/gdb.pdf` Ch.5, Ch.8, Ch.10 |
