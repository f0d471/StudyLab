# 从复位向量到进程退出 • AM 运行时与 klib

正式工程 D5 定稿 · 2026-12-23 · 工作台 `10018bf` · am-kernels `a8612c9`

[任务与验收](../../../Todo/D5-AM与klib.md) · [研发记录、反例与双仓差异](devlog.md) · [上游 RV32IM 执行模型](../01-rv32im-execution/design.md) · [后续 D7](../../../Todo/D7-追踪与差分验证.md)

## 一、从两个同地址的停机点看运行环境

`dummy` 与 `wrong` 都执行 13 条指令，最后落在 `0x80000030`，机器码也都是 `0x00100073`。前者让 NEMU 成功退出，后者让它返回 1。只记录“程序跑到了 ebreak”，会漏掉这两个测试唯一重要的差别。

两份 ELF 在 `0x80000010` 分别执行 `li a0,0` 与 `li a0,1`。后面的 ret、保存结果和 ebreak 走同一条路径。D5 要保证这个差别能够从 C 返回值一直传到宿主，还要让 C 程序在没有宿主 libc 的情况下可靠地复制、比较和格式化数据。D3 暂缓的 `string` 和 `hello-str` 分别覆盖了这两类调用。

当前目标是 `riscv32-nemu`，ABI 为 ILP32，编译选项为 `rv32im_zicsr`。编译器可用的扩展并不都已在解释器中实现。CSR、ECALL、FENCE.I、完整 IOE、异常上下文和 NPC 串口不在本次验收范围。下文源码均相对正式工作台，行号锁定上述版本。

## 二、同一程序在磁盘、内存和处理器中的位置

![dummy 地址空间、执行次序与两种退出结果](fig/01-am-layered-runtime-and-abi.svg)

图左按地址递增，右边按实际执行顺序。蓝色区有镜像字节，紫色区由链接脚本划定。绿色和橙色分别代表正常和预期失败退出。

### 构建与执行入口

```text
am-kernels/tests/cpu-tests/Makefile
  └─ 每个测试生成 NAME、SRCS，引入 abstract-machine/Makefile
     ├─ scripts/riscv32-nemu.mk → isa/riscv.mk + platform/nemu.mk
     ├─ gcc → 测试对象、am-riscv32-nemu.a、klib-riscv32-nemu.a
     ├─ ld + scripts/linker.ld → ELF → objdump / objcopy → txt / bin
     └─ run → insert-arg → make -C nemu run → -b -l ... IMAGE
        └─ init_monitor → load_img → cpu_exec
           └─ _start → _trm_init → main(mainargs) → halt → ebreak
              └─ NEMUTRAP → NEMU_END → is_exit_status_bad → 宿主退出码
```

严格回归另走 `tools/cpu-images.sh --all` 和 `tools/d5.py`，直接运行 image 阶段的镜像。普通 run 会先替换 mainargs 占位串。有参数的镜像已经过二次加工，不能用未加工 ELF 的逐字节摘要判错。这两条路径分别验证构建入口和镜像来源。

| 边界 | NEMU 本轮实测 | 后续 NPC 对接条件 |
| --- | --- | --- |
| 装载 | 从复位向量起复制裸字节 | 存储模型按同一地址放入相同字节，不能把 ELF 文件头当首条指令 |
| 取指 | 小端 32 位指令，首字节 `13 04 00 00` | 核对复位 PC、四条 byte lane 和第一次有效提交 |
| 调用 | RV32IM、ILP32、32 个 GPR | 若换 RV32E，重新编译库和程序并审计寄存器与 ISA |
| 结束 | ebreak 取 a0，NEMU 记录 halt_pc 和 halt_ret | 在真实提交点采样 PC 和返回值，单独处理超时 |
| 输出 | 缓冲区路径在客户机实测，putch 用宿主捕获 | 设备地址、写使能与串口时序归具体平台 |

## 三、启动时谁负责哪一段内存

`abstract-machine/Makefile:153` 用链接组解析测试对象和两个归档的符号依赖。`scripts/linker.ld` 以 `_pmem_start + _entry_offset` 定位首段。`scripts/platform/nemu.mk:12–15,21–30` 选择入口 `_start`，由 objcopy 将 BSS 作为有内容的区域导出。`nemu/src/monitor/monitor.c:47–62` 用 fread 把 bin 装进 RESET_VECTOR，运行时不解析 ELF 节表。

| dummy 的位置 | 实测大小或计算 | 归属 |
| --- | --- | --- |
| `0x80000000` | .text 共 0x38 字节，ELF 文件偏移 0x1000 | 启动和程序机器码 |
| `0x80000038` | .rodata 共 0x40 字节 | mainargs，结束地址 0x80000078 不含在内 |
| `0x80000078` | _bss_start，无有效 BSS 负载 | dummy 不能单独证明有全局数组时的初始化 |
| `0x80001000` | 0x80000078 向上对齐到 4 KiB | 链接符号 _stack_top，按地址实际处于栈的低端 |
| `0x80009000` | 再加 0x8000，初始 sp 和堆的起点 | 启动汇编用 la 设 sp，栈向低地址增长 |

`am/src/riscv/nemu/start.S:6–8` 清 s0、设置 sp、调用 C 入口。`auipc sp,0x9` 在 PC 0x80000004 得到 0x80009004，再加 -4 才得到初始 sp。`_trm_init` 分配 16 字节，sp 降到 0x80008ff0。`jal main` 位于 0x80000028，故 ra 为 0x8000002c。返回后可见 `mv a0,a0` 和 ebreak，源码中的 halt 已内联，不能要求反汇编一定出现 `jal halt`。

`am/src/platform/nemu/trm.c` 保存 mainargs、导出 heap、提供 putch 和 halt。若迁移到只搬运文件有效负载的装载器，需要按新启动协议补齐零填充责任。当前 start.S 没有清零循环。0x80009000 取决于程序大小，不能写死到其他程序的测试里。

## 四、klib 的接口和状态

### 字符串与内存

声明在 `abstract-machine/klib/include/klib.h`。下表行号指 `klib/src/string.c`，所有目标缓冲区都由调用者提供足够空间。

| 函数与行号 | 输入和返回 | 关键约束与观察 |
| --- | --- | --- |
| `strlen` 5 | const char * → size_t | 数到首个零，结果不计 NUL |
| `strcpy` 13、`strcat` 37 | char *, const char * → 原目标地址 | 从头或原末尾写入，额外写一个 NUL |
| `strncpy` 24 | 再接 size_t n | 写满 n 字节，短串补零，源长达到 n 时无追加 NUL |
| `strcmp` 50、`strncmp` 58 | 两串，后者再接 n → int | 比较首个不同的 unsigned char，外部只依赖符号 |
| `memset` 72 | void *, int, size_t → 原地址 | 0x158 截为 0x58，前后字节保持不变 |
| `memmove` 81、`memcpy` 100 | void *, const void *, size_t → 原地址 | 前者处理重叠，后者调用方保证不重叠 |
| `memcmp` 109 | const void *, const void *, size_t → int | 遇到零仍继续，到长度或首个差异为止 |
| `strchr` 120、`strrchr` 130 | const char *, int → char * 或 NULL | 首次或末次，目标转 char，允许查找终止符 |

以 `memmove(buf+3,buf,10)` 为例，正向复制在第 0 轮写坏第 3 轮还需要的源字节。倒序从 `src[9]` 写到 `dst[9]`，逐轮缩小尚需读取的前缀。相反方向保持正序。不同数组之间的关系比较采用 AM 平坦地址空间下的 uintptr_t 数值顺序。这个选择依赖本平台地址表示；带分段或能力指针的目标需要重新审查。相同地址和零长度都直接返回。

### 格式化与输出

`klib/src/stdio.c:5–27` 定义输出接口 `void (*emit_fn)(char, void *)` 与缓冲区上下文。`format:29–86` 每识别一个普通字符、%%、%s 或 %d 就向选定目的地发出字符。`printf/vprintf` 走 emit_putch，另两组走 emit_buf。省略号入口建立并结束 va_list，v 系列消费传入的参数表。`%s` 的空指针输出 `(null)` 是本工程扩展。未知格式包括尾部孤立的 % 走 panic，最终 halt(1)。

| 字段 | 类型 | 不变量 |
| --- | --- | --- |
| buf | char * | 指向调用者的存储，容量为零时不解引用 |
| limit | size_t | 有界模式下包含终止符的总容量 |
| written | size_t | 已经产生的字符数，截断后仍增长 |
| bounded | int | 0 对应 vsprintf，1 对应 vsnprintf |
| total | int，format 局部量 | 两种输出目的地共同的返回计数，结果须能用 int 表示 |

`snprintf(out,4,"%s:%d","ab",-1)` 产生五个字符。前三个写入 a、b、冒号，后两个只计数，最后在 out[3] 写零，返回 5。容量 1 只写零，容量 0 不写任何字节。`vsprintf:101–106` 由调用者保证容量，`vsnprintf:116–124` 用较小的 written 与 n−1 定位 NUL，先检查 n 非零。

对 32 位 INT_MIN，取负若先在 int 中进行就会溢出。这里先转 unsigned int，再用 `0u - (unsigned int)d` 算出 2147483648。32 位无符号值最多十位十进制数，局部数组 12 字节够用。数字逆序入栈式保存，再从末尾输出。do-while 使 0 至少发出一个字符。

## 五、代码核对与故障定位

在 `memtest` 的链接 map 中可以找到 `klib-riscv32-nemu.a(string.o)` 与 `klib-riscv32-nemu.a(stdio.o)`。反汇编给出另一半证据。

```text
8000009c  jal 8000080c <memset>
8000029c  jal 8000082c <memmove>
8000038c  jal 8000082c <memmove>
80000474  jal 80000b40 <sprintf>
```

0x8000029c 和 0x8000038c 是不同调用点，目标相同。前者覆盖重叠，后者覆盖独立数组。只查符号是否存在不能证明实际调用，单看 jal 也不能区分库来源。宿主 `tools/klib-check.c` 使用独立逐字节循环，`-fno-builtin` 防止编译器替换被测调用。

`nemu/src/isa/riscv32/inst.c:201` 补入基础 FENCE，限制 fm=0、rs1=rd=0、funct3=000，保留 pred/succ。当前单核解释器逐条完成内存访问，故该模式无需改变寄存器或内存。`0x0000100f` 的 funct3 为 001，仍走非法指令。带写缓冲、乱序或多核的实现不能直接继承这里的处理。

## 六、复验与调试

在 ysyx 沙箱内，按工作台 `tools/README.md` 恢复独立 am-kernels。以已配置的 RV32、TRACE、WATCHPOINT 和 Capstone 为前提，在干净工作台副本运行。

```bash
make -C nemu
bash tools/check-klib.sh
bash tools/cpu-images.sh --all
python3 tools/d5.py
make -s -C am-kernels/tests/cpu-tests ARCH=riscv32-nemu run
```

若要查单例，先对 ELF 用 `riscv64-unknown-elf-readelf -lS` 和 `objdump -d`，再进入 nemu 运行 `build/riscv32-nemu-interpreter -l /tmp/d5.log ../am-kernels/tests/cpu-tests/build/dummy-riscv32-nemu.bin`。用 `si 3` 和 `info r` 查 sp，继续到 main 的 ret 后查 a0。省略 -b 才能进入 SDB。AM 的 -b 同样会传到 gdb 目标，调试 NEMU 宿主和调试客户程序应分开。

## 七、实现取舍

GNU ld 的归档解析和 section 回收使只调用字符串函数的程序不必带入全部格式化代码。与宿主 libc 相比，这里只复核共同支持的接口子集。当前没有区域设置、浮点转换、宽度和精度解析，继续加格式符前要先列出调用点。参考工程为后续负载实现了更多长度修饰和 64 位转换，本工程保持 32 位整数路径。输入扫描沿用框架旧实现，不据本次输出测试推断 sscanf 的兼容性。

## 八、验收与演进

| 版本 | 可以复核的结论 |
| --- | --- |
| D3 `5bbb463` | 33 GOOD，wrong BAD，两个字符串程序暂缓，46 个有效模式 |
| D5 `fee7d53` 与 `a8612c9` | 在原清单基础上新增 memtest，字符串和格式化路径可用 |
| D5 `5c54018` | 基础 FENCE 使两个 ISA 套件的 94 项适用程序均能正常停机 |
| D5 `10018bf` | 固定 37 项清单与镜像归属，正式记录见[验收账本](devlog.md) |

D7 可以沿用退出协议和字节夹具。CPU 测试看最终结果，指令差分要从首次架构状态分歧定位，二者的证据应分开保存。
