# NPC Verilator C++17 仿真驱动、DPI-C 桥接、MMIO 外设与双 REF 设计

| 属性 | 内容 |
| --- | --- |
| 状态 | **参考工程初稿**，整改基线 `35c4533`。原始实现于 2026-12-20，`ysyx-workbench-ref` 提交 `9356c3d`（E5），`b1c0c48`（E6），`d1bd74c`（D8 Phase A / V01-V12 / T17） |
| 所属子系统域 | `01-sim-infra`（模拟器、调试器、Trace 与 DiffTest 协同基建） |
| 适用配置 | `e5-minirv`（复位 PC `0x0`）、`minirv-npc`（`0x80000000`）、`riscv32e-npc`（`0x80000000`） |
| 关联立项单 | [E5-minirv与NPC.md](../../../Todo/E5-minirv与NPC.md)、[E6-NPC运行时环境.md](../../../Todo/E6-NPC运行时环境.md)、[NPC-微架构与接口规范.md](../../../Todo/NPC-微架构与接口规范.md)、[NPC-代码与验证规范.md](../../../Todo/NPC-代码与验证规范.md) |
| 姊妹研发纪实 | [devlog.md](devlog.md) |

---

## 1. 问题背景与需求边界

### 1.1 把纯 RTL 核心接入软件生态必须解决的四类边界问题

`NpcCore` 本身是一个不包含文件系统、串口、定时器与动态库调用的纯可综合处理器核。一旦通过 Verilator 将它编译成 C++ 仿真模型并接上真实 AM 程序（`hello`、`cpu-tests`、基准测试与交互调试），仿真宿主必须解决四个底层工程问题：

1. **组合重求值导致的 MMIO 双重副作用**：Verilator 在时钟上升沿（`clock = 1`）后若再次触发组合逻辑块 `always @(...)`，指向串口状态寄存器或定时器的 DPI 读回调可能在同一拍被多次调用，提前消耗 `--uart-seq` 就绪位或重复递增 `uart_polls`。
2. **多写者竞争与故障态污染内存**：若写检查与实际写内存耦合在一起，越界 Store 或忙状态 UART 写入会先破坏内存再报错；同时，调试器 `x`/`p`/`w` 或波形采样若复用架构访存函数，也会篡改设备状态。
3. **跨语言 ABI 布局与观察不变性**：NPC `riscv32e-npc` 仅实现 16 个通用寄存器，而 NEMU REF 动态库的 `CPU_state` 包含 32 个通用寄存器加 PC（共 132 字节）。若方向标志传反或越界写入，将静默损坏状态或覆盖相邻宿主变量。同时，开启 `itrace`/`mtrace`/`ftrace`/FST/SDB 前后必须保证处理器提交序列与 UART 输出字节哈希严格一致。
4. **单周期终止与死锁仲裁**：需要准确区分客户 `GOOD TRAP`、`BAD TRAP`、硬件 `FAULT (cause=1..6)`、`DIFFTEST_FAIL`、`WATCHPOINT`、`TIMEOUT`、`USER_QUIT` 与 `DEADLOCK`，任何非正常结束都必须以非零码退出。

### 1.2 交付能力清单与裁剪边界

| 维度 | 本专题交付内容（Goals） | 刻意裁剪与延期边界（Non-Goals & Deferred） |
| --- | --- | --- |
| DPI-C 仿真桥 | `SimMemBridge.sv` 组合读/写前检 + 仅上升沿写；`MemAndDevices` 以 `set_side_effect_eval(bool)` 门控与 `cycle_id` 锁存消除边沿后毛刺 | 无多周期总线握手、无缓存等待周期、无 AXI4/AXI4-Lite 协议（留待 E7 总线与 SoC 阶段） |
| 行为级 MMIO 外设 | UART TX `0x10000000`、UART 状态 `0x10000004`（支持 `--uart-seq` 与确定性 PRNG）、64 位微秒定时器 `0x20000000`/`0x20000004`（`host`/`cycle` 双模式） | 无中断控制器、无键盘/VGA/声卡等完整外设；`fceux-am` 已用自制 NROM 探针验证 ELF 链接，画面和音频未验 |
| NPC SDB 与 Trace | `c`/`si`/`info r`/`info w`/`x`/`p`/`w`/`d`/`q`、短路求值、32 槽静态池监视点、`itrace`、16 槽 `iringbuf`、`mtrace`、`ftrace`（复用 `elf_sym.c`）、FST 输出 | 无源码级 DWARF 行号映射与函数调用栈展开（暂不接 GDB stub） |
| 双 REF DiffTest | 独立 C11 `minirvEMU` 模式与 `dlopen` `riscv32-nemu-interpreter-so` 模式；支持 `committed_mmio` 事务校验与每次 Store 逐字 RAM 校验 | 无硬件乘除与特权异常同步；平台 `ebreak` 不送入通用 REF 执行 |

---

## 2. 系统全局架构与运行全链路

### 2.1 Verilator 仿真宿主、DPI-C 桥与只读消费者架构

![NPC Verilator C++17 仿真驱动、DPI-C 桥接、MMIO 设备与双 REF 架构图](fig/01-npc-harness-and-mmio-arch.svg)

`SimTop`（`npc/chisel/src/main/scala/npc/SimTop.scala`）将纯可综合的 `NpcCore` 与仅用于仿真的 `SimMemBridge.sv` 连接。C++17 宿主驱动器 `sim_main.cpp` 持有单一 `VerilatedContext`、`VSimTop`、`MemAndDevices`、`Trace`、`Sdb` 与 `DiffTestHost`，通过 `g_mem` 暴露 DPI-C 回调，确保每个有效时钟上升沿仅派发一次 `CommitSnap` 与 `committed_mmio` 给所有只读消费者。

### 2.2 单周期 Commit v1 边沿采样时序

![NPC Commit v1 单周期边沿采样与事务时序图](fig/02-commit-v1-timing.svg)

依据 D8 Phase A 实测微程序（`t0_commit.log`），同步高有效复位覆盖 `T0-T1` 两拍，期间 `commit_valid`、`commit_trap`、`dmem_valid` 全为零；`T2` 至 `T4` 顺序执行 `lui t0, 0x80001`、`addi t1, zero, 7`、`mv a0, zero`；`T5` 执行 `sw t1, 0(t0)` 并在上升沿通过 `npc_dmem_write` 写入 PMEM 一次；`T6` 执行 `ebreak`，拉高 `commit_trap` 并冻结 PC 停钟。

### 2.3 宿主驱动单拍调用树

```text
main()                                               [npc/csrc/npc/sim_main.cpp]
 ├── parse_args() -> NpcOptions                      解析 --profile/--img/--elf/--ref-mode/--uart-seq/--fst 等
 ├── MemAndDevices::init() / load_image()            [npc/csrc/npc/mem_device.cpp]
 ├── Trace::init()                                   [npc/csrc/npc/trace_sdb.cpp] (加载 Capstone 与 elf_sym)
 ├── DiffTestHost::init()                            [npc/csrc/npc/difftest_host.cpp] (minirvEMU / dlopen NEMU .so)
 ├── 同步复位 (>= 2 上升沿，断言零写存零提交)
 └── 单拍主循环 (until stop != StopState::RUNNING):
      ├── mem.begin_cycle(cycle_id, non_reset_cycles)
      ├── mem.set_side_effect_eval(true)             <-- 仅沿前低电平允许锁存 MMIO 读副作用
      ├── top.clock = 0; top.eval()                  <-- 组合取指、译码、读口、ALU、LSU 稳定
      ├── snap = read_commit(&top)                   <-- 锁存不可变沿前 CommitSnap
      ├── committed_mmio = mem.last_mmio()           <-- 锁存本拍真实 MMIO 事件
      ├── mem.set_side_effect_eval(false)            <-- 关闭副作用，阻止沿后毛刺重求值
      ├── top.clock = 1; top.eval()                  <-- 唯一允许写 PC / RegFile / PMEM / UART 的时刻
      ├── read_gpr(&top, post_gpr); post_pc = ...
      ├── tracer.record_commit(retired, snap)        <-- itrace / iringbuf / mtrace / ftrace
      ├── difftest.step_and_check(snap, committed_mmio, post_gpr, post_pc, mem, diag)
      └── sdb.check_watchpoints(post_gpr, post_pc, mem, hit_msg)  <-- 走 peek_word 零副作用
```

### 2.4 NPC 宿主与 NEMU 软件模拟器对偶关系表

| 能力 | NEMU（`ysyx-workbench-ref/nemu`） | NPC 仿真宿主（`ysyx-workbench-ref/npc`） |
| --- | --- | --- |
| 物理内存基址 | `0x80000000`（128 MiB） | `e5-minirv`: `0x0`；`minirv-npc` / `riscv32e-npc`: `0x80000000`（128 MiB） |
| UART 串口地址 | `0xa00003f8`（简化单字节写） | 数据 `0x10000000`（仅 `mask=0x1`），状态 `0x10000004`（`mask=0x1` 或 `0xf`） |
| 定时器地址 | 后续 IOE 阶段接入 | 低 32 位 `0x20000000`，高 32 位 `0x20000004`（只读 `mask=0xf`） |
| 副作用隔离 | `paddr_ifetch()` / `paddr_peek()` | `set_side_effect_eval(bool)` + `cycle_id` 锁存 + `peek_word()` |
| SDB 与监视点 | 32 槽静态池、短路求值 | 同语义 32 槽静态池、支持槽位回收与 EOF 安全退出 |
| 差分测试方向 | NEMU-DUT 对接 Spike-REF | NPC-DUT 对接 `minirvEMU` 或 `NEMU .so` REF |

---

## 3. 核心子模块原理解析

### 3.1 `SimMemBridge.sv` 与 `set_side_effect_eval()` 门控

`SimMemBridge.sv` 第 25-47 行的组合敏感块负责在低电平期间调用 `npc_imem_read`、`npc_dmem_read` 和 `npc_dmem_check_write`，而第 50-54 行的 `always @(posedge clock)` 块是整个系统中对 PMEM 与 UART TX 的唯一写入口，且写入条件严格受 `!reset && dmem_valid && dmem_write && !dmem_fault` 保护。

在时钟上升沿 `top.clock = 1; top.eval()` 期间，因为 PC 和 RegFile 在同一拍更新，若下一条指令恰好是读 `0x10000004` 或 `0x20000000` 的 `lbu`/`lw`，组合块会在上升沿结束后立刻被再次求值。通过在 `sim_main.cpp` 进入上升沿前调用 `mem.set_side_effect_eval(false)`，`dmem_read()`（`mem_device.cpp:212-214, 225-227`）在此期间仅返回 `fault = 0, data = 0` 而不触碰 `next_uart_ready()` 或 `read_timer_latched()`，彻底消除幽灵轮询。

### 3.2 UART 轮询状态机与双时钟模式定时器

- **UART TX（`0x10000000`）与状态（`0x10000004`）**：`dmem_check_write()` 强制检查 `mask == 0x1u`，且在非 `--uart-always-ready` 模式下若 `latched_uart_status_ == 0`，拒绝写入并返回 `fault = 1`（防止程序跳过轮询直接连续写串口）。一旦某拍 TX 成功，`dmem_write()` 将 `latched_uart_status_` 复位为 `0`，迫使下一次发送重新轮询。就绪信号支持三种来源：常就绪、可重复 `--uart-seq=0,0,1,0,1` 确定性序列、以及首拍就绪后按 `xorshift32`（`1/8` 概率）返回的伪随机序列。
- **64 位微秒定时器（`0x20000000` / `0x20000004`）**：`compute_time_us()` 支持 `ClockMode::HOST`（宿主 `gettimeofday` 墙钟微秒）与 `ClockMode::CYCLE`（使用 128 位整数避免乘法溢出：`non_reset_cycles_ * 1000000 / freq_hz_ + timer_offset_us_`）。同一 `cycle_id` 内锁存同一时间戳，且写定时器直接返回 `fault = 1`。

### 3.3 双 REF 差分验证与 RV32E 高 16 寄存器哨兵保护

`DiffTestHost`（`npc/csrc/npc/difftest_host.hpp:60-66`）定义 `GuardedNemuCtx`：在 32 个 GPR + PC（`static_assert(sizeof(uint32_t) * 33 == 132)`）前后各填充 64 字节 `0xa5` 金丝雀保护区；初始化时向 `gpr[16..31]` 写入 `0xdead0010..0xdead001f` 哨兵值。调用 `ref_regcpy_(&nemu_ctx_.gpr[0], kDiffToRef)` 后立即执行 `kDiffToDut` 回环读回，确认：
1. `rb.pc == init_pc`；
2. 全部 16 个高寄存器哨兵未被篡改（验证方向标志与 RV32E 边界）；
3. `RESET_VECTOR` 首字 `dut_w0 == ref_w0`。

访问 UART 或定时器时，`NEMU .so` 不实际执行这条指令。先从 REF 旧状态独立解码，检查地址、方向、宽度、数据与其余寄存器，只推进 PC 并在 Load 有有效目的时同步读值（`skipped_mmio_++`）；对于普通指令，推进 REF 一拍后比对 `x0..x15` 与 `next_pc`，若本拍为 PMEM Store，额外回读 REF 对应字地址比对字节掩码写后结果（`store_checks_++`）。

### 3.4 NPC `minirvEMU` 独立 C11 参考核

`npc/emu/minirv_emu.{h,c}` 实现零 Verilator 依赖的纯 C11 `minirv` 参考模拟器（支持 `lui`、`jalr`、`lw`、`lbu`、`sb`、`sw`、`addi`、`add` 与 `ebreak`），通过回调 `mmio_read` / `mmio_write` 与 `DiffTestHost` 校验每笔 MMIO 事务的地址、掩码和数据。

---

## 4. 数据结构与接口契约总表

| 结构体 / 类 / 常量 | 文件与位置 | 关键定义与约束 |
| --- | --- | --- |
| `kUartDataAddr` / `kUartStatusAddr` | `npc/csrc/npc/mem_device.hpp:10-11` | `0x10000000u`（写 `mask=0x1`）/ `0x10000004u`（读 `mask=0x1` 或 `0xf`） |
| `kTimerLoAddr` / `kTimerHiAddr` | `mem_device.hpp:12-13` | `0x20000000u` / `0x20000004u`（只读 `mask=0xf`） |
| `MmioEvent` | `mem_device.hpp:15-22` | `valid, is_write, word_addr, mask, data, cycle_id` |
| `CommitSnap` | `npc/csrc/npc/sim_state.hpp:9-29` | 19 字段镜像 RTL `Commit v1` 端口，仅在沿前低电平采集 |
| `StopState` | `sim_state.hpp:31-42` | `RUNNING=0, GOOD_TRAP=1, BAD_TRAP=2, FAULT=3, DIFFTEST_FAIL=4, TIMEOUT=5, USER_QUIT=6, WATCHPOINT=7, HOST_ERROR=8, DEADLOCK=9` |
| `GuardedNemuCtx` | `difftest_host.hpp:60-66` | 64B `head_guard` + 32 `gpr` + `pc`（132B）+ 64B `tail_guard` |
| `IringEntry` / `Watchpoint` | `trace_sdb.hpp` 与 `sdb.hpp` | `kIringCap = 16`，`kWpCap = 32` |

---

## 5. 仓库全量代码改动总账与逐文件深度解析

### 5.1 锚定提交增删总账

- **Commit `9356c3d`（E5 全量）**：29 文件，净增 `+4405`（含 `npc/emu/*`、`npc/vsrc/dpi/SimMemBridge.sv`、`npc/csrc/npc/*`、`npc/npc.mk` 及 Chisel RTL）。
- **Commit `b1c0c48`（E6）**：19 文件，净增 `+855 / -22`（新增 `set_side_effect_eval`、`committed_mmio`、`check-e6*.sh`、`run-archbench.py`、`audit-minirv-elf.py` 与 AM `trm.c`/`timer.c`）。
- **Commit `d1bd74c`（D8）**：14 文件，净增 `+2080 / -5`（新增 `check-d8-phase-a.sh`、`check-d8.sh`、`mutate-npc.sh`、`final-audit-d8.sh`、`gen-commit-wavedrom.py`、`audit-rv32e-elf.py`、`coverage-rv32e.py`、`edge_rv32e.S`、`soft_muldiv.c`，更新 `riscv32e-npc.mk`、`nemu/src/isa/riscv32/inst.c`、`nemu/tests/pa2/check-isa-suites.py`、`npc/npc.mk`，并修复 `npc/.gitignore` 增加 `!*.S`）。

### 5.2 核心宿主文件解析

1. **`npc/vsrc/dpi/SimMemBridge.sv`**
   - 用 `` `ifndef SYNTHESIS `` 保护全部 DPI 声明；组合块与 `posedge clock` 写块严格分离。
   - 反事实检验：若删去 `always @(posedge clock)` 写前 `!dmem_fault` 条件，越界或忙状态 UART 写会先污染状态。
2. **`npc/csrc/npc/mem_device.{hpp,cpp}`**
   - 管理 PMEM 边界防回绕检查 `in_pmem()`、UART 轮询与定时器双模式锁存、FNV-1a `uart_bytes_hash()`。
   - 反事实检验：在 `V07` 变异中令 UART TX 写入两次后，`uart_writes` 由 `96` 翻倍至 `192` 且输出字节流失配被立即捕获。
3. **`npc/csrc/npc/sim_main.cpp`**
   - 实现完整命令行解析、复位断言、沿前/沿后门控、FNV-1a `commit_digest` 计算、死锁与停机状态仲裁。
   - 反事实检验：在 `V08b` 变异中将 `post_pc` 错替换为 `snap.pc`，首条指令即报 `PC mismatch`。
4. **`npc/csrc/npc/difftest_host.{hpp,cpp}`**
   - 统一封装 `minirvEMU` 与 `NEMU .so` 双后端、`GuardedNemuCtx` 金丝雀、回环校验与每次 Store RAM 校验。
   - 反事实检验：在 `V10a` 变异中将 `kDiffToRef` 误改为 `kDiffToDut`，启动阶段即触发哨兵损坏拒收；在 `V10b` 中缺失 `.so` 返回退出码 `2`。
5. **`npc/csrc/npc/trace_sdb.{hpp,cpp}`、`sdb.{hpp,cpp}`、`expr.cpp`**
   - 动态加载 `libcapstone.so.5` 实现 `itrace`、直接链接 `nemu/src/utils/elf_sym.c` 实现 `ftrace`，并提供短路求值 SDB 与 32 槽监视点池。
   - 反事实检验：在 `V11` 变异中，`mutate-npc.sh` 在 `sim_main.cpp` 的 `tracer.record_commit(retired, snap)` 之前人为插入 `mem.dmem_read(kUartStatusAddr, ...)`，`uart_polls` 由 `240` 污染至 `28`、程序触发 `FAULT`（rc=3）、`commit_digest` 偏移。
6. **`npc/emu/minirv_emu.{h,c}` 与 `minirv_emu_main.c`**
   - 独立 C11 `minirv` 参考模拟器，`-Wall -Wextra -Werror` 零警告编包。
7. **`npc/npc.mk`**
   - 按 `PROFILE` 与 `BUILD_ROOT` 彻底隔离构建产物，依赖列表包含 `NPC_CPP_HDRS`，头文件改动可触发自动增量重编。

---

### 5.3 一次 UART 轮询何时才算发生

假设小程序在 `0x10000004` 连续读状态，设备返回序列为 0、0、1。第一条 Load 在低电平求值两次，若每次 DPI 调用都取下一个值，客户第二条 Load 就会看到 1。此时串口可能仍能打印出正确字符串，轮询次数和提交轨迹却已变化。因此要数客户真正发出的事务，同时检查最终输出。

1. `mem_device.cpp` 把一次读请求及其返回值和当前周期关联。同一拍再次求值应得到同一结果。调试器读取 RAM 经 peek，不能推进设备序列。
2. `sim_main.cpp` 在上升沿前复制提交信息与 MMIO 记录。关掉有副作用的组合求值，驱动上升沿，再从模型读出新的 PC 与寄存器。若把沿后的指令当成本拍指令，第一条就可能把 `0x80000004` 错报成 `0x80000000`。
3. `difftest_host.cpp` 在 NEMU 模式先取参考机旧 PC 和指令，再从参考寄存器计算目标。以 `sb a0,0(t0)` 为例，rs1 必须指向 UART TX，funct3 必须是字节，S 型偏移由 [31:25] 和 [11:7] 合成。比较低八位、掩码 1、写方向、顺序后继和所有低寄存器。Store 不给任何 GPR 写许可。
4. 若是定时器字读，要求字宽、正确端口和正确目的寄存器。若目的为 x0，仍检查请求，但不能写回。其它 GPR 和高位哨兵必须不变。最后只同步 PC 和有资格写回的目的值。

这个分工能发现 DUT 偷改寄存器、访错地址、掩码错误或重复输出。两边共享的外部值若本身错了，单靠锁步无法识别。定时器低位跨界和串口忙序列必须另用已知输入做断言。实测 RV32E hello 的 1,454 条退休指令中，1,118 条由参考模型执行，336 次走设备分支，另外核对了 5 次 RAM 写。不能把 336 次描述为在 NEMU 内部重做外设访问。

### 5.4 怎样扩展一个命令而不改变模拟器

`options.cpp` 处理启动时的配置，`sdb.cpp` 持有暂停期间可变的监视点和命令状态，`expr.cpp` 只解释表达式，`trace_sdb.cpp` 中的 Trace 负责历史记录与追踪输出。文件名沿用旧路径，Trace 不再管理命令。执行循环保留在 `sim_main.cpp`，以免调试器手动走另一套时钟。

以 `si 1` 为例。暂停时接收步数，返回主循环，走一次与连续运行相同的沿前快照、沿后检查与监视点比较。若本拍遇到故障，保留原停止点。若只是步数用完，回到提示符。`p` 和 `x` 没有执行预算。类似 GDB 的用户命令可用来定位首错，当前未实现远程串口协议、源码断点或 DWARF 展开。

排障时从最小开关组合开始。相同输入依次开 itrace、波形、交互或监视点，核对提交摘要、RAM 与 UART。若只在打开追踪时失败，先查调试读取是否误走设备入口。V11 注入后轮询从 240 变为 28，退出码变为 3，提交摘要同时变化。V07 则让 TX 从 96 增到 192，进程仍可返回 0。两项的失败条件不能互换。

详见[逐文件改动与源码位置](../../reference-changes.md)及[同批次验收记录](../../reference-validation.md)。

## 6. 实战使用与调试指南

```bash
# 构建指定配置的 Verilator 模拟器与 minirvEMU
make -C /workspace/ysyx-workbench-ref/npc npc-lint npc-build PROFILE=riscv32e-npc

# 通过 AM 入口运行单个程序
make -C /workspace/ysyx-workbench-ref/am-kernels/tests/cpu-tests ARCH=riscv32e-npc ALL=dummy run

# 分别执行 E5、E6、D8 Phase A、V01-V12 变异与干净目录总审计
bash /workspace/ysyx-workbench-ref/npc/tests/check-e5.sh
bash /workspace/ysyx-workbench-ref/npc/tests/check-e6.sh
bash /workspace/ysyx-workbench-ref/npc/tests/check-d8-phase-a.sh
bash /workspace/ysyx-workbench-ref/npc/tests/mutate-npc.sh
bash /workspace/ysyx-workbench-ref/npc/tests/final-audit-d8.sh "$dst" finish  # 先按同批次验收记录完成前序组
```

常见误区说明：

1. 不要把 NEMU 的 UART 地址 `0xa00003f8` 与 NPC 参考工程的 `0x10000000`/`0x10000004` 混淆。
2. 启用 `--ref-mode=nemu` 时必须同时传递 `--ref-so=<path>`，缺省或无效路径将直接报错退出（退出码 `2`）。
3. SDB 在非交互管道中读到 `EOF` 时返回 `StopState::USER_QUIT`（非 `GOOD_TRAP`），避免脚本把中途退出误判为通过。

---

## 7. 工业界原型对标与架构取舍

| 子模块 | 工业界原型 | 本项目保留的核心机制 | 工程裁剪 |
| --- | --- | --- | --- |
| `SimMemBridge.sv` | IEEE 1800 DPI-C / OpenTitan Verilator TB | 写前检查与时钟沿单点写入分离、`` `ifndef SYNTHESIS `` 保护 | 组合读响应假设零等待，暂未实现 AXI 通道反压 |
| UART 行为模型 | 16550A / OpenTitan `uart_dpi` | 发送数据与就绪状态分离、轮询握手与未就绪写拒绝 | 无 RX FIFO、无波特率分频、无中断线 |
| `difftest_host` | XiangShan `difftest` 框架 | 132B ABI 守卫、双向回环检查、Store RAM 对账、MMIO 独立解码与局部同步 | 单发射单周期同步比对，无需多槽提交缓冲 |
| `V11` 不变性检验 | 确定性仿真（Deterministic Simulation） | 摘要与输出哈希在观察工具开关前后严格一致 | 使用 FNV-1a 64 位摘要而非加密级 SHA-256 |

---

## 8. 验证体系、量化基线与演进账本（Changelog）

### 8.1 量化验收基线

| 套件 | 实测结果 | 关键证据与指标 |
| --- | --- | --- |
| `check-e5.sh` | `21/21 PASS` | `e5-minirv` 双核锁步摘要 `commit=0x92f9068c1e65ddba` |
| `mutate-e5.sh` | `9/9 OK` | E5 阶段全部负向变异拦截 |
| `check-e6.sh` | `TOTAL=50, PASS=44, EXPECTED_FAIL=6, FAIL=0` | `minirv-npc` 含 `rv32ui` `38 PASS / 2 SKIP / 0 FAIL` 与 MMIO 忙拒写、定时器回绕 |
| `check-d8-phase-a.sh` | `TOTAL=13, PASS=8, EXPECTED_FAIL=5, FAIL=0` | `V11` 五态不变性 `commit_digest=0x63df413a39e6dede`, `uart_hash=0x5cb5eae7c187ce67`；4 项 T7 故障注入全部捕获 |
| `mutate-npc.sh`（`V01-V12`） | `21 OK, 0 BAD`（`EXPECTED_FAIL=20, PASS=1`） | `runId: studylab-ysyx-ref-20261220T081900-4fc427a4` |
| 旧版 `final-audit-d8.sh`（`T17` 历史） | `D8_T17_FINAL_AUDIT PASS`（`exit 0`） | `runId: studylab-ysyx-ref-20261220T082441-c760705c`；`incremental_rebuild_ok=true`, `profile_isolation_ok=true` |

### 8.2 演进账本（Changelog）

| 日期 | 提交 | 变更内容 |
| --- | --- | --- |
| 2026-12-20 | `9356c3d` | 完成 E5 `minirvEMU`、`SimMemBridge.sv` 与 Verilator C++17 宿主驱动 |
| 2026-12-20 | `b1c0c48` | 完成 E6 MMIO 副作用门控 `set_side_effect_eval()`、`committed_mmio` 与基准测试套件 |
| 2026-12-20 | `d1bd74c` | 完成 D8 Phase A WaveDrom/SDB/双 REF/`V11`、`V01-V12` 21/21 变异矩阵、修复 `npc/.gitignore` `!*.S` 并通过 `T17` 干净目录总审计 |
| 2026-12-20 | `7e5b3ab` | 盲审加固：`difftest_host.cpp` 回环检查补金丝雀与 MMIO 跳过高寄存器哨兵验证，`mutate-npc.sh` 与 `final-audit-d8.sh` 补 SHA256 清单核验与严格断言（`check-d8-phase-a.sh` 复跑 `13/13` 通过） |
