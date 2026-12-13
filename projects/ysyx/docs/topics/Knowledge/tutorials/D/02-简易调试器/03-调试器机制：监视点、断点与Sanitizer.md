# 03 调试器机制：监视点、断点与 Sanitizer

    实验    labs/D/02-简易调试器/03-调试器机制：监视点、断点与Sanitizer/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，内核 6.6.114.1-microsoft-standard-WSL2
            gcc 15.2.0 (x86_64-linux-gnu-gcc, 默认 -std=gnu23)，GNU Binutils 2.46
            gdb 17.1，glibc 2.43
            本章命令输出均于 2026-12-10 在上述沙箱环境实测取得
    讲义    2607 版 PA1 对应中文实验讲义 ics-pa 1.4 全节、1.6 后半（监视点之后的调试工具与原理、断点）、1.7（如何阅读手册与必答题）

---

**读前须知**：

- 读过 `D/02` 01 章 `01-状态机视角与模拟器骨架` 第 5.3 节：那里见到 `ebreak` 在宿主内核手里触发 SIGTRAP、退出码 128 加信号编号 5 等于 133；本章第 1 节的软件断点用的正是同一个信号。
- 读过 `D/01` 的 `01-预处理编译与优化边界` 第 2.2 节：`-Wall` 的过程内视野；`-Werror` 的用法由本章第 2 节自立。
- 读过 `D/01` 的 `03-C标准四类不确定行为与ABI` 第 6.3 节：ASan 的红区与影子内存结构在那里已经拆过；本章直接使用它的报告，不再复述内部布局。
- 读过 `D/01` 的 `02-汇编链接与程序真起点` 第 4.6 节：死于信号的进程退出码为 128 加信号编号；本章各处退出码都按这条换算。

**这一章在整条链里的位置**：前两章立起模拟器骨架与表达式求值器，monitor 里的简易调试器（SDB）还要两样东西才有血肉：监视点与断点这两个核心机制，以及围绕它们的调试方法学。本章把这两样放在原生调试器 GDB 的对照下讲透：软件断点是"偷龙转凤"的字节替换，硬件断点走处理器的调试寄存器；软件监视点每条指令重新求值表达式，代价实测可量。Sanitizer 是编译器替你插进程序里的"底层 assert"（讲义的定位）；它把默认构建看不见的内存错误当场点名。Fault、Error、Failure 三个词把调试本身变成有模型的工程活动。讲义要求在正式工程亲手实现的 SDB 命令（单步、扫描内存、监视点池）按学术诚信边界不给出实现，本章给的是它们背后的机制与可复现的对照实验。伴读手册为 [fundamentals/07-程序调试与分析/00-GDB全景](../../../fundamentals/07-程序调试与分析/00-GDB全景.md)，GDB 命令的全景对照归它。

## 0 起点：三个现象

现象一。同一个程序 `bp_target`，裸跑时函数 `compute` 的前四个字节是 `f3 0f 1e fa`；在 gdb 里给 `compute` 设了断点再运行，程序自己读这四个字节，读出来的是 `cc 0f 1e fa`。字节被谁改了？改了为什么程序还能正常返回？

现象二。同一个 use-after-free 程序，默认构建静默通过，还打印出一个看似正常的数；换成 ASan 构建，进程当场被点名，报告精确到源文件行号。

现象三。给一个求和循环加上"每条指令检查一次表达式"的钩子，钩子体只做一次读加比较，本机实测几乎不变慢；把钩子体换成"重新求值一个最小的表达式"，立刻慢到 5 倍以上。NEMU 的监视点每执行一条指令就要重新求值一次你写的表达式，它该怕的是什么？

本章按顺序回答五个问题：

1. 断点怎样做到"执行到某条指令就停"，谁改了谁的字节，gdb 为什么要瞒着（第 1 节）？
2. 一个实现错误（fault）离能观测的失败（failure）有多远，`assert` 与 `-Wall -Werror` 各在哪个时刻把它拦下（第 2 节）？
3. 默认构建看不见的段错误、use-after-free、内存泄漏，Sanitizer 怎么点名（第 3 节）？
4. 软件监视点的开销在哪一级，硬件监视点为什么近乎免费（第 4 节）？
5. 讲义的调试建议、SDB 命令表与必答题，在本篇的落点在哪里（第 2、3、5、6 节）？

**实验进入方式**：在 Workspace 根目录启动沙箱，进入本章实验目录运行 `check.sh`，即可把全文用到的产物全部生成到 `build/` 下：

```powershell
& .\Tools\wsl-sandbox\sandbox.ps1 -Action Shell -Project ysyx
```

```bash
cd /workspace/docs/topics/Knowledge/labs/D/02-简易调试器/03-调试器机制：监视点、断点与Sanitizer
bash check.sh
```

---

## 1 断点：偷龙转凤

### 1.1 字节替换与自证

x86 处理器为调试留了一条单字节指令：操作码 `0xCC`，助记符 `int3`。执行到它，处理器触发断点陷阱（SIGTRAP，信号 5）。软件断点的全部魔法就是四个字：偷龙转凤，调试器把你想停的那条指令的第一个字节临时换成 `0xCC`，CPU 跑到那里自然踩中；调试器收到陷阱后把原始字节写回去、把 PC 回退一条指令，程序看起来什么都没发生过。

`bp_target.c` 让程序自己读自己的代码字节，为这个过程作证：

```c
__attribute__((noinline)) int compute(int x) {
  return x * 3 + 1;
}

static void dump_bytes(const char *name, const unsigned char *p, int n) {
  printf("%s: ", name);
  for (int i = 0; i < n; i++) {
    printf("%02x ", p[i]);
  }
  printf("\n");
}

__attribute__((noinline)) void helper(void) {
  dump_bytes("compute-bytes", (const unsigned char *)(const void *)compute, 4);
  printf("helper done\n");
}
```

裸跑：

```text
compute(1) = 4
compute-bytes: f3 0f 1e fa
helper done
compute(2) = 7
```

`f3 0f 1e fa` 是 `endbr64`（`D/01` 02 章第 4.5 节见过的"合法跳转目标"标记）。在 gdb 里设地址形式断点 `break *compute`（插在函数第一个字节）再跑：

```text
Breakpoint 1, compute (x=0) at bp_target.c:11
gdb-view: 0x555555555189 <compute>:	0xf3
Breakpoint 1, compute (x=21845) at bp_target.c:11
compute-bytes: cc 0f 1e fa
[Inferior 1 (process <pid>) exited normally]
```

inferior 的 stdout 在管道下是全缓冲，工件里它的输出行整体沉到停机行之后；真实的事件顺序是：命中一、helper 自读、命中二、退出。

三行对照讲完整个机制，画成时间线：

![软件断点的字节替换与还原](fig/04-断点的字节替换.svg)

1. 第一次命中停机时，gdb 自己的 `x/1bx compute` 显示 `0xf3`。gdb 的默认策略是程序停机期间把全部断点从内存摘下、继续运行时再插回，这一刻补丁已经摘下，内存里就是原始字节，gdb 与被调试程序谁读都一样。
2. `helper` 在两次 `compute` 调用之间执行，它读自己的代码内存，读到的是真实字节：`cc 0f 1e fa`。第一个字节确实被换成了 `int3`。
3. `compute(2)` 照常返回 2*3+1=7，程序 `exited normally`，`0xCC` 命中后 gdb 把原始字节还原，PC 回退，指令原样重执行，程序毫无察觉。

把两条命令的形式分清：`break *compute` 是地址形式，补丁打在函数第一个字节，这就是第 1.2 节字节演示需要的；`break compute` 是符号形式，gdb 会跳过函数序言（本机落在序言之后的 return 语句处，`build/sym_bp.out` 记录了断点地址与行号）再设断点，为的是命中时参数已经安放好、`print x` 有意义。地址形式断点命中在入口第一字节，序言还没执行，`x` 按调试信息所在的栈槽尚未被写入，gdb 读到的是残渣，本机两次命中的显示分别是 `x=0` 与 `x=21845`（后者即 0x5555，恰是 PIE 基址的高位）。要看字节用 `*`，要看状态用符号。

### 1.2 两个思考题：长度与位置

讲义留了两道断点思考题，机制的答案都在第 1.1 节的字节视图里。

**int3 为什么必须是 1 字节？** 假设某种 `my-x86` 的断点指令长 2 字节。补丁多占的那个字节必然落在相邻的下一条指令上，补丁驻留期间，任何从那里穿过的执行流都会执行到一条残缺指令，这类破坏不是事后还原能补救的；多个断点的补丁相互毗邻时，摘除与重插的记账也随之复杂化。1 字节让"补丁恰好覆盖一条完整指令、零波及"成为可能。

**断点打在指令中间会怎样？** 只有恰好落在取指位置的 `0xCC` 才是 `int3`；插进指令中间的字节通常呆在操作数或位移的位置上，但像 `f3 cc …` 这样紧跟前缀的情形，硬件按规范不理会前缀、照样按断点陷阱触发（Intel SDM 卷 3A 的 INT3 语义）。实测看 gdb 的行为：`break *(compute+1)` 这样的请求它照单全收，把 `0xCC` 插到入口第二字节（`build/target_mid.out` 记下补丁地址），而后续的命中仍是入口断点的第二次触发，实参显示是残渣，中字节的补丁从未以断点命中的形式生效，程序也没有被搅乱。结论与前半题合流：断点必须打在指令边界才有效。

---

## 2 Fault、Error、Failure：把调试变成模型

### 2.1 讲义的三词模型与它的经典例子

讲义用三个词拆开"程序出了错"：

- **Fault**：实现错误的代码，例如把比较写成了赋值的 `if (p = NULL)`；
- **Error**：执行时不符合预期的状态，例如 `p` 在此处被悄悄改成空指针；
- **Failure**：能直接观测到的错误，例如程序段错误。

调试就是从 failure 回溯到 fault 的过程。它难的三个原因讲义也点了：fault 不一定马上触发 error；error 不一定马上变成可观测的 failure；error 像滚雪球一样积累，等你看到 failure 时往往离 fault 很远了。

`fef_chain.c` 把讲义自己的例子做成四个可复现的变体。关键三行：

```c
  int *p = find_slot(pool, 8, 7); /* 7 不在池里，p 为 NULL 是正常结果 */
#ifdef FIXED
  if (p == NULL) {
#else
  if (p = NULL) { /* fault：赋值顶替了比较 */
#endif
    printf("key not found, nothing to write\n");
    return 0;
  }
  *p = 42; /* failure 在这里才观测到 */
```

四种构建的实测：

| 构建 | 时刻 | 实测 |
| --- | --- | --- |
| `gcc -O0 -Wall fef_chain.c` 后运行 | 运行期 | 一路执行到解引用才段错误，退出码 139 |
| `gcc -O0 -Wall` | 编译期 | 编译通过，但警告 `-Wparentheses`（suggest parentheses around assignment used as truth value）把可疑处摆上台面 |
| `gcc -O0 -Wall -Werror` | 编译期 | 编译直接失败：`error: suggest parentheses around assignment used as truth value [-Werror=parentheses]`，failure 被提前到编译时刻 |
| `gcc -O0 -Wall -DUSE_ASSERT` | 运行期 | `assert` 在解引用之前拦截：`p` 为 NULL 即中止，`assert: p is NULL, stop before the deref`，退出码 134（128+6，SIGABRT） |
| `gcc -O0 -Wall -DFIXED -Werror` | 全程 | 干净编译，运行输出 `key not found, nothing to write`，退出码 0 |

四个变体覆盖讲义调试建议中的两条半：`-Wall -Werror`（编译期拦截）与 `assert`（运行期把 error 变成 failure）各有变体，`printf` 那一行观测（`printf("find_slot returned: %p\n", (void *)p)`）也在场；讲义次序里的"调试时先启用 sanitizer"归第 3 节，GDB 观测一切本例用不上（复杂指针问题见 `D/01` 01 章第 2.2 节）。本例还有一层值得点破：`p` 为 NULL 本是未命中的正常结果，断言表达的特征是"解引用之前必须非空"，特征要按程序语义写准，才不会把合法状态当错误。

fault 版一路运行到解引用才段错误（退出码 139），是"error 离 failure 有多远"最直接的实证：fault 与 failure 之间的距离在这个例子里是三行代码，真实项目里可能是三天。讲义的两条调试公理，机器永远是对的、未测试的代码永远是错的，正是这套模型的公理形式：前者禁止把 failure 归咎于环境，后者要求用测试把 fault 提前翻出来。讲义的真实故事（测试机器从 4 核换到 112 核、投稿截止前才追悔）说的就是同一件事的另一面：把"发现错误的时间"压短，是基础设施的全部意义。

---

## 3 Sanitizer：编译器替你插的底层 assert

### 3.1 默认构建的三种静默

`segv_asan.c` 有四个模式，默认构建（不带任何检查）的实测：

```text
$ ./build/segv_plain ro     # 向只读页写
Segmentation fault（退出码 139）
$ ./build/segv_plain wild   # 向未映射地址 0x12345678 写
Segmentation fault（退出码 139）
$ ./build/segv_plain uaf    # free 之后继续读
stale read: <垃圾值，每次运行不同>
survived（退出码 0）
```

前两个至少崩了；第三个最危险，释放后的内存被分配器复用，读出来的是分配器复用后的残留数据（每次运行不同），程序带着错误状态继续跑。默认构建对这三类问题要么只给一句话，要么完全沉默。

### 3.2 ASan 与 LSan 的点名

加 `-fsanitize=address` 重新构建（`-g` 带上调试信息，报告能指到源文件行号）：

```text
$ ./build/segv_asan ro
==<pid>==ERROR: AddressSanitizer: SEGV on unknown address 0x…（pc、bp、sp 每次运行不同，从略）
The signal is caused by a WRITE memory access.
    #0 ... in write_ro .../segv_asan.c:12
    #1 ... in main .../segv_asan.c:40
```

```text
$ ./build/segv_asan uaf
==<pid>==ERROR: AddressSanitizer: heap-use-after-free on address 0x…
READ of size 4 at ... thread T0
    #0 ... in use_after_free .../segv_asan.c:24
```

```text
$ ./build/segv_asan leak
==<pid>==ERROR: LeakSanitizer: detected memory leaks

Direct leak of 64 byte(s) in 1 object(s) allocated from:
```

三份报告各自精确：段错误报告给出访问类型（WRITE）与完整调用栈；use-after-free 报告给出读写宽度（READ of size 4）与释放/分配的完整历史（节选未列）；LeakSanitizer 在进程退出时盘点堆，报出未释放块的尺寸（64 字节）与分配点，进程以非零码退出。红区与影子内存的内部结构在 `D/01` 03 章第 6.3 节已经拆过，本章不重复。

三点工程提示，讲义各有交代：其一，ASan 插桩带来真实的性能开销，调试时开、平时关，正式工程里对应的开关是 menuconfig 的 Enable address sanitizer 一项（讲义 1.6），第 3.2 节报告能指到行号靠的是另一个开关 Enable debug information（讲义 1.3），讲义提醒"作为一个可以帮助你诊断 bug 的工具，付出这一点代价还是很值得的"。其二，报错要分清归属：讲义举的 readline 8.2 内存泄漏案例里，回溯的第 1 帧落在 `/lib/x86_64-linux-gnu/libreadline.so.8`，问题在系统库不在你的代码，可以忽略。其三，ASan 抓不到的不是没有：`D/01` 03 章第 6.5 节实测过前端已折叠的溢出 UBSan 查不到，第 3.3 节实测过序列点问题 UBSan 与编译警告也无能为力；ASan 只管访存层。三层拦截各管一段，要一起用。

### 3.3 ASan 与 assert 的关系

讲义给 ASan 的定位是"一种底层的 assert"：assert 需要人写出"程序此刻该满足什么"，而 ASan 把"每一次访存地址必须有效"这条普适特征自动插到每一次访存之前。第 2 节的 assert 拦的是语义层的 error（指针为空），ASan 拦的是访存层的 error（地址无效）；前者靠人写特征，后者靠编译器掌握每一次访存的位置。两层叠起来，failure 离 fault 的距离被压到最短。

---

## 4 监视点：软件的代价与硬件的对照

### 4.1 两级检查体的实测

监视点的功能是"表达式的值变了就停下"。NEMU 的实现形态是：每执行一条指令，把监视点表达式重新求值一遍，与旧值比较。这个"重新求值"到底贵在哪，`watch_cost.c` 分两级实测，检查体分别是"读变量加比较"与"重新求值一个最小表达式"（一次 `strtoul`，代表求值的实际工作），各跑三次取最小：

```text
plain=4999999950000000 cheap=4999999950000000 reeval=4999999950000000
plain_ms=166.2 cheap_ms=172.2 reeval_ms=942.0
cheap_ratio=1.04 reeval_ratio=5.67（2026-12-10 一次实跑；每次运行略有不同，取三次最小，判据阈值兜波动）
```

两级检查体的代价相差数倍。只做一次读加比较的检查体，ratio 1.04，这点工作被处理器的超标量执行完全藏起来了，与裸循环几乎无异。检查体一旦要"重新求值"哪怕一个最小的表达式，ratio 立刻 5.67。NEMU 的 `expr()` 每次调用要重新过词法（正则匹配）、语法（主运算符搜索）、求值三层，比一次 `strtoul` 重得多，且是在每条指令之后。"会对 NEMU 的性能带来较为明显的开销"，讲义的这句判断与实测方向完全一致，倍数只会更大。这就是 Kconfig 开关 `CONFIG_WATCHPOINT` 存在的理由：不用监视点时关掉它，把检查整段从热循环里拿掉。

### 4.2 硬件监视点：把比较交给处理器

gdb 的 `watch` 命令默认走硬件监视点：x86 提供一组调试寄存器（DR0 到 DR3 存地址，DR7 存使能与长度），处理器在每次访存时由硬件比较地址，命中触发 #DB 陷阱。软件层的每指令重算完全消失。用第 4.1 节同一个程序演示单次触发（`fire` 模式在第 10 次迭代把 `g_watch` 从 1 改成 2）：

```text
$ gdb -q -batch -nx -iex 'set debuginfod enabled off' \
    -ex 'watch g_watch' -ex 'run' -ex 'continue' \
    --args ./build/watch 200 fire
Hardware watchpoint 1: g_watch
...
Old value = 1
New value = 2
[Inferior 1 (process <pid>) exited normally]
```

一次变化一次触发，程序照常跑完，硬件比较的成本摊在每次访存的流水线里，观测者几乎免费。讲义二周目问题"如何提高断点的效率"（监视点模拟的断点每条指令都要重新求值 `$pc == ADDR`）的答案在这里已经现形：把比较下沉到硬件，断点用 `int3` 补丁（第 1 节，一次性替换零轮询），数据监视点用调试寄存器。剩下的软件路线（单步陷阱用 EFLAGS 的 TF 位、页保护）属于 GDB 全景的细节，归 fundamentals/07-程序调试与分析/00。

讲义还留了一道"你会如何测试你的监视点实现？"，没有现成测试时，`D/02` 02 章第 5 节的差分思想照搬可用：让"带监视点的执行轨迹"与"不带监视点的执行轨迹"对同一输入逐状态比对，监视点只许观察不许干预。

---

## 5 SDB 命令表：机制有了，作业是你的

讲义 1.4 给出 SDB 的命令表，并标注哪些已由框架实现、哪些留白。按学术诚信边界，本章只把命令与机制的对应关系立起来，实现归正式工程：

| 命令 | 机制落点 | 归属 |
| --- | --- | --- |
| `h`、`c`、`q` | 框架已实现（讲义 1.3「优美地退出」：直接键入 `q` 时的报错分析是讲义的第一个练习） | 正式工程 PA1-T1 |
| `si [N]` | 单步 = 把"执行一条指令"的循环体暴露成命令 | 正式工程 PA1-T2 |
| `info r` / `info w` | 寄存器结构体遍历打印；监视点链表遍历打印 | PA1-T2 / PA1-T6 |
| `x N EXPR` | 表达式求值（`D/02` 02 章）+ 客户内存读取（`D/02` 01 章第 4 节的映射与越界检查） | PA1-T2 |
| `p EXPR` | 表达式求值器本体 | PA1-T3~T5 |
| `w EXPR` / `d N` | 监视点池与链表管理，检查挂在每条指令之后 | PA1-T6 |

讲义点名的支撑件：`readline` 提供行编辑与历史，`strtok`/`sscanf` 承担命令解析，这些库函数的契约与边界（返回值、首次调用的副作用、分隔符语义）集中在 [fundamentals/04-C语言与程序语义/01-C库函数解析](../../../fundamentals/04-C语言与程序语义/01-C库函数解析.md)，SDB 解析代码直接消费那份契约。监视点的静态池与链表管理是 PA1-T6 的作业主体（讲义的结构体只挂 `next` 单链指针，正式工程实现采用双链表，见阶段立项单第四节），链表操作本身不属本章机制范围。

模拟器与调试器的关系，讲义借"NEMU 的前世今生"一框提出。机制的答案本章已经齐了：GDB 调试 NEMU，走的是操作系统的进程调试通道（第 1 节的 `int3` 补丁与第 4 节的调试寄存器，全部经 ptrace 施加）；NEMU 调试客户程序，走的是模拟器内部状态的直接读取（客户寄存器就是一个结构体、客户内存就是一个数组，`D/02` 01 章第 2 节）。前者隔着一层内核，后者是同一进程内的内存访问，这就是"解释器自带的调试器可以直读一切"的全部含义。

---

## 6 必答题与手册阅读法

讲义 1.7 的必答题在本篇的落点：

1. **画出 1+2+...+100 程序的状态机**：完整轨迹已在 `D/02` 01 章第 1.2 节给出（前两圈与末两圈逐状态列表加实测印证）。
2. **理解基础设施的时间账**：按讲义假设算，500 次编译中 90% 用于调试即 450 个 bug；GDB 每条信息 30 秒、每 bug 20 条，一个 bug 花费 $20 \times 30 = 600$ 秒 = 10 分钟，总计 $450 \times 10 = 4500$ 分钟 = 75 小时；SDB 每条信息 10 秒，一个 bug 花费 $20 \times 10 = 200$ 秒，总计 $450 \times 200 = 90000$ 秒 = 25 小时。一套自建调试器省下 50 小时，这就是"基础设施是 Multiplier"的量化。
3. **RTFM 三问（riscv32）**：指令格式、LUI 行为、mstatus 结构的答案位置在 RISC-V 手册的哪里，见 [fundamentals/06-指令集与计算机体系结构/00-RV32编程模型与指令编码](../../../fundamentals/06-指令集与计算机体系结构/00-RV32编程模型与指令编码.md) 与 [coverage.md](../../../fundamentals/06-指令集与计算机体系结构/coverage.md)。
4. **代码行数统计与 make count**：方法本身是通用 shell 功课，列文件用 `find nemu -name '*.c' -o -name '*.h'`，数总行把文件列表交给 `xargs wc -l` 取末行 total，数非空行把文件列表交给 `xargs grep -ve '[[:space:]]*$'` 再接 `wc -l`（`grep -c` 输出的是计数，不能当中间过滤用）；把它挂进 Makefile 的 `count` 目标属于正式工程 PA1-T7。
5. **-Wall 与 -Werror 的作用**：第 2 节的四变体表格就是答案，前者把可疑处变成警告，后者把警告升级为编译失败，合起来让 fault 在编译时刻死掉。

手册阅读法（1.7 的方法论）讲义用 selector 与 CR0 两个例子演示了路线：先目录后正文、先粗筛后精读、关键字换位重搜。这套方法在本库的实践就是 `D/01` 03 章第 6.6 节的查标准四步，同一件事在标准文本与硬件手册上的两次落地。

---

## 7 已知的坑

1. **在 gdb 里用 `x` 查断点字节（第 1.1 节）**：gdb 在程序停机期间已把补丁摘下，`x` 与被调试程序此刻谁读都是原始字节；要看补丁本身，让程序在断点插回后运行时自读内存（本节的自证写法）。
2. **`break func` 与 `break *func` 混用（第 1.1 节）**：符号形式跳过序言，适合看参数；地址形式插在第一个字节，适合字节级演示。地址形式命中时实参显示不可信（本机为 0 与寄存器残影 21845）。
3. **断点必须打在指令边界（第 1.2 节）**：插进指令中间的字节通常呆在操作数位置，但紧跟前缀时硬件照样按断点陷阱触发（Intel SDM 的 INT3 语义）；补丁驻留期间，任何从相邻指令穿过的执行流都会踩到残缺指令。1 字节让补丁恰好覆盖一条完整指令、零波及。
4. **默认构建对 use-after-free 完全沉默（第 3.1 节）**：不崩、不报、还打印出看似正常的数。静默腐坏比段错误更危险，调试构建永远带上 `-fsanitize=address`。
5. **ASan 报错先看回溯归属（第 3.2 节）**：回溯里落在 `libreadline` 这类系统库的帧时，问题多半不在你的代码（讲义的 readline 8.2 案例），先确认归属再动手。
6. **把"读加比较"当成监视点的全部开销（第 4.1 节）**：实测它被超标量隐藏（ratio 1.04）；真正的大头是每条指令重新求值表达式（ratio 5.67 起，表达式越复杂越贵）。补偿手段是检查间隔与 `CONFIG_WATCHPOINT` 开关。
7. **把软件断点与客户停机混为一谈（第 1 节）**：`int3` 补丁是调试器对宿主进程的手法，`nemu_trap`（借 `ebreak`）是模拟器对客户程序的约定；同一个 `ebreak` 字节在宿主内核与 NEMU 眼里是两种行为（`D/02` 01 章第 5.3 节），谁在解释指令，谁定义行为。

---

## 8 依据

| 结论 / 现象 | 对应小节 | 依据出处与沙箱实测命令 |
| --- | --- | --- |
| 裸跑自读 `f3 0f 1e fa`；断点下自读 `cc 0f 1e fa`；gdb 视图显示原始字节（停机期补丁已摘下）；两次入口命中的实参显示；正常退出 | 1.1 | `./build/target`（`build/target_plain.out`）；`gdb -batch ... break *compute`（`build/target_gdb.out`） |
| int3 长度与指令边界两题的机制论证 | 1.2 | 本节字节视图推演；x86 int3 单字节操作码（`D/01` 02 章第 1.2 节编码拆法同源）；讲义 1.6 两道思考题原文 |
| fault 版一路运行到解引用段错误（退出码 139）：error 与 failure 相距三行的实证 | 2.1 | 各次运行退出码（`./build/fef_fault`） |
| 四变体的编译行为与退出码 134/0 | 2.1 | `build/fef_fault.cc`、`build/fef_werr.cc`、`build/fef_assert.out`、`build/fef_fixed.out`；各次运行退出码 |
| Fault/Error/Failure 定义与三个"难" | 2.1 | ics-pa 1.6 节（离线页 `docs/site/ysyx.oscc.cc/docs/ics-pa/1.6.html`） |
| 三种默认静默与退出码 | 3.1 | `./build/segv_plain ro/wild/uaf`（ro/wild 退出码 139；`build/uaf_plain.out`） |
| ASan SEGV/WRITE/回溯、UAF 报告、LSan 64 字节盘点 | 3.2 | `build/segv_ro_asan.out`、`build/uaf_asan.out`、`build/leak_asan.out`；红区与影子结构归 `D/01` 03 章第 6.3 节实测 |
| ASan 开销、readline 案例、精确位置需 -g；两个 menuconfig 开关的归属 | 3.2 | ics-pa 1.6 节（Enable address sanitizer）、1.3 节（Enable debug information）；`D/01` 01 章第 2.2 节同款 `-Wall` 内过程拦截 |
| 符号形式断点的落点；中字节补丁的地址与后续命中 | 1.1, 1.2 | `build/sym_bp.out`、`build/target_mid.out` |
| 两级检查体计时（2026-12-10 一次实跑：166.2/172.2/942.0 ms，1.04 与 5.67；工件随每次运行刷新，量级由判据阈值兜住） | 4.1 | `./build/watch 100000000`（`build/watch_timing.out`，各取三次最小）；归档复跑输出 `cache/asset-scratch/d0203-check.log`（最近一次归档实得 `1.01/5.68`） |
| 硬件监视点单次触发（Old 1 → New 2）与正常退出 | 4.2 | `build/hw_watch.out`；x86 调试寄存器 DR0-DR3/DR7 语义见 `fundamentals/07-程序调试与分析/coverage.md` 索引规划，gdb `watch` 默认硬件监视点为 gdb 文档行为、本机实测一致 |
| SDB 命令表与归属划分 | 5 | ics-pa 1.4 节命令表；机制落点为本章各节；实现归属为阶段立项单第四节 PA1-T1~T7 |
| ptrace 通道与内部直读的对比 | 5 | 第 1、4 节机制；`D/02` 01 章第 2 节数据对象模拟 |
| 时间账 75 小时对 25 小时 | 6 | 讲义 1.7 必答题假设；按 $450 \times 20 \times (30-10)$ 秒直算 |
| 状态机必答与 -Wall/-Werror 答案 | 6 | `D/02` 01 章第 1.2 节；本章第 2 节 |
| 手册阅读法两例与查标准四步 | 6 | ics-pa 1.7 节；`D/01` 03 章第 6.6 节 |

### 8.1 ics-pa 1.4、1.6 后半与 1.7 讲义任务对照

| 讲义位置与框 | 本章对应小节 | 说明 |
| --- | --- | --- |
| 1.4 基础设施哲学（Adder/Multiplier、yzh 故事、一键编译） | 2.1（末段点出） | 哲学论证在讲义；本章落的是机制 |
| 1.4「总有一天会找上门来的bug」 | 2.1（末段） | "同一个 bug 发现越晚代价越大"与"把发现错误的时间压短"同线 |
| 1.4 温馨提示（PA1 阶段 1 到此结束） | 不覆盖 | 阶段边界提示 |
| 1.4 SDB 命令表 | 5 | 命令与机制对应表；实现全部归正式工程 |
| 1.4 解析命令（readline、strtok、sscanf、如何测试字符串函数） | 5（登记指针） | 库函数契约见 [fundamentals/04-C语言与程序语义/01](../../../fundamentals/04-C语言与程序语义/01-C库函数解析.md)；"如何测试"的差分思想已在上章第 5 节 |
| 1.4「实现单步执行, 打印寄存器, 扫描内存」 | 5（归属） | 三个功能的机制落点见第 5 节表，实现归正式工程 PA1-T2 |
| 1.4「我怕代码写错了啊, 怎么办?」 | 2.1（末段） | 讲义引 Stonebraker 的 90% 时间说明"代码出错很正常"，本章接"把发现错误的时间压短"这条线 |
| 1.5 调试公理、如何调试、KISS 法则 | 2.1、7 | 调试公理是第 2 节 FEF 模型的公理形式；KISS 的 token 溢出例子落进 02 章第 7 节坑 7 |
| 1.5「为什么printf()的输出要换行?」 | 不覆盖 | stdout 缓冲已在 `D/01` 02 章第 5.3 节实测 |
| 1.6 监视点实现（扩展 BNF、isa_reg_str2val、wp_pool、new_wp/free_wp、温故而知新 static） | 4（机制）、5（归属） | 池与链表属 PA1-T6 作业；static 的存储期与链接期语义已登记在 `fundamentals/04-C语言与程序语义/coverage.md` |
| 1.6 调试工具与原理（Fault/Error/Failure、你会如何测试监视点） | 2、4 | 模型实证 + 差分思想引用 |
| 1.6 强大的 GDB、sanitizer 底层 assert、readline 泄漏、更精确位置、更多 sanitizer | 3 | 全部落为可复现实验 |
| 1.6 断点（监视点模拟、如何提高断点效率、一点也不能长?、随心所欲的断点、NEMU的前世今生） | 1、4、5 | 偷龙转凤实证；两道思考题的机制答案；模拟器与调试器通道对比 |
| 1.7 学会使用目录、尝试通过目录定位、逐步细化搜索范围 | 6（末段） | 方法论与查标准四步同构 |
| 1.7 必答题（状态机画图、时间账、RTFM 三问、shell 命令、-Wall/-Werror） | 6 | 五问逐条给落点 |
| 1.7 温馨提示（PA1 结束、实验报告与提交） | 不覆盖 | 属正式工程流程 |
