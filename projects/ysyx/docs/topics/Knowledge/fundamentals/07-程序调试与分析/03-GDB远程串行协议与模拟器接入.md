# 03 GDB 远程串行协议与模拟器接入

[实验目录](../../labs/fundamentals/07-程序调试与分析/03-GDB远程串行协议与模拟器接入/) · [沙箱与工具版本](../../labs/验证记录.md) · Linux x86-64、GCC 与 GDB

    实验    labs/fundamentals/07-程序调试与分析/03-GDB远程串行协议与模拟器接入/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，内核 6.6.114.1-microsoft-standard-WSL2
            riscv64-linux-gnu-gcc 15.2.0、qemu-riscv32 10.2.1、gdb-multiarch 17.1、gcc 15.2.0
            本章命令输出均于 2026-12-13 在上述沙箱环境实测取得
    资料    Debugging with GDB 10th Ed. (Ch.20 Debugging Remote Programs, Appendix E Remote Serial Protocol,
            Appendix G Target Descriptions, docs/sources/gdb/gdb.pdf)、
            RISC-V Debug Specification (Debug Module & JTAG Transport)

---

**导读**：在宿主机上调试原生程序时，GDB 依赖操作系统提供的 `ptrace`。但如果目标程序运行在另一块开发板、一个裸机操作系统内核、一台自研 RISC-V 模拟器，或者一颗刚流片的芯片上，宿主机既没有对方的地址空间，对方甚至可能没有操作系统。GDB 解决这个问题的标准方案是远程串行协议（Remote Serial Protocol，简称 RSP）：把重量级的符号解析、DWARF 处理和命令行交互留在宿主机 GDB，目标侧只需实现极简的代理（gdbstub），双方用协议帧交换请求与状态，某些包还可以携带转义过的二进制数据。

## 0 起点：用 `set debug remote 1` 抓一次真实的 RV32 远程调试

将依赖 Linux 用户态退出调用的无 libc 程序 `rv_rsp.c` 交叉编译为 RV32I 静态 ELF（`volatile int g_val = 0x1234;`，执行 `g_val = g_val + 1;` 后经 `ecall` 93 退出），用 `qemu-riscv32 -g 23461` 挂起监听，再让宿主机 `gdb-multiarch` 开启协议抓包 `set debug remote 1` 连上去执行读寄存器、查内存、单步、设断点和断开：

```text
Sending packet: $qSupported:multiprocess+;swbreak+;hwbreak+;...#14
Packet received: PacketSize=20020;qXfer:features:read+;...;vContSupported+;multiprocess+
Sending packet: $qXfer:features:read:target.xml:0,1000#0c
Packet received: l<?xml version="1.0"?>...<architecture>riscv:rv32</architecture>...
Sending packet: $?#3f
Packet received: T05thread:p1b.1b;
Sending packet: $g#67
Sending packet: $m11000,4#bf
Packet received: 34120000
0x00001234
Sending packet: $Z0,100fc,4#70
Packet received: OK
Sending packet: $vCont;c:p1b.-1#71
Packet received: T05thread:p1b.1b;
Sending packet: $g#67
Sending packet: $z0,100fc,4#90
Packet received: OK
...
Sending packet: $D;1b#12
```

先圈出握手、查询停止原因、读取寄存器、读取内存、恢复执行和摘除断点这几个位置。每一步都要配对请求与响应。日志展示的是协议的一条实际路径，其中未出现的扩展能力需要另查。

![GDB 远程串行协议帧结构与交互时序](fig/03-GDB远程串行协议帧结构与交互时序.svg)

## 1 RSP 帧结构、校验和与字节序

RSP 最初设计用于在不可靠的物理串口上传输调试命令，后来直接沿用到 TCP 套接字上。每一帧采用固定四段结构：

```text
$<payload>#<xx>
```

- `$` 表示帧起始；`#` 表示载荷结束。
- `xx` 是两位小写十六进制校验和，计算方式为 `payload` 中所有字节的无符号累加和对 256 取模（`sum & 0xff`）。例如载荷仅含单字符 `g`（ASCII `0x67`）时，整帧为 `$g#67`；载荷为 `?`（ASCII `0x3f`）时，整帧为 `$?#3f`；载荷为 `D`（ASCII `0x44`）时，整帧为 `$D#44`。
- 收到一帧后，接收方验证校验和，正确回复单字节 `+`（ACK），错误回复 `-`（NAK）请求重发。在可靠的 TCP 连接上，双方可在握手后发送 `QStartNoAckMode` 协商关闭逐包应答以降低延迟。
- **二进制转义规则**：当某些扩展命令需要传输原始二进制数据时，凡遇到帧定界符或控制字符 `$`（`0x24`）、`#`（`0x23`）、`*`（`0x2a`）和转义符 `}`（`0x7d`），发送方先写 `0x7d`，再写原字节异或 `0x20` 后的值。本实验 `rsp_codec.c` 实测 `#`（`0x23`）转义为 `0x7d, 0x03`，解码异或 `0x20` 还原为 `0x23`。
- **目标端字节序**：`$m` 返回的内存字节流与 `$g` 返回的寄存器字节流均按目标机字节序逐字节展开成两位十六进制字符。上文实测读 `&g_val`（`0x11000`）4 字节，stub 返回 `34120000`，按 RV32 小端字节序组装恰好是 `0x00001234`；同理 `rsp_codec.c` 将 RV32 PC 值 `0x00010074` 编码为小端十六进制串 `74000100`。

## 2 核心命令族逐包拆解

从 `build/rsp_trace.log` 的实测对话出发，可以将一个可用 gdbstub 需要处理的报文归为五类：

| 类别 | 典型请求报文 | 典型回复 | 语义与作用 |
| --- | --- | --- | --- |
| 握手与描述 | `$qSupported:...`、`$qXfer:features:read:target.xml:...` | 能力列表、XML 寄存器布局 | 协商包长、是否支持 `vCont`，告知 GDB 目标架构与寄存器顺序 |
| 停机原因 | `$?#3f` | `T05thread:p1b.1b;` | 查询目标为何暂停；`05` 为 POSIX `SIGTRAP` 编号 |
| 寄存器读写 | `$g#67` / `$G<hex>` / `$p<n>` / `$P<n>=<hex>` | 全部或单个寄存器十六进制串 / `OK` | 对应 `info registers`、`print $pc` 与改写寄存器 |
| 内存读写 | `$m<addr>,<len>` / `$M<addr>,<len>:<hex>` | 十六进制字节流 / `OK` / `E<nn>` | 对应 `x/Nxw`、反汇编读取指令字节与改写内存 |
| 执行与断点 | `$vCont;c`、`$vCont;s`、`$Z0,<addr>,<kind>`、`$z0,...`、`$D` | `OK` 或下次停机的 `T<sig>` | 继续、单步、插删软件断点、断开连接 |

### 2.1 目标描述 XML（Target Description）为何关键

早期 RSP 的 `$g` 报文把所有寄存器硬编码排成一长串，一旦架构新增浮点（F/D）、向量（V）或自定义 CSR，GDB 与 stub 的偏移对不上就会解析错乱。现代 stub 在握手时声明 `qXfer:features:read+`，GDB 随即发送 `$qXfer:features:read:target.xml:0,1000#0c`。实测 `qemu-riscv32` 返回的 `target.xml` 声明了 `<architecture>riscv:rv32</architecture>`，并依次引用 `riscv-32bit-cpu.xml`、`riscv-64bit-fpu.xml`、`riscv-vector.xml`、`riscv-32bit-virtual.xml` 与 `riscv-csr.xml`，把每个寄存器的名称、位宽、编号和类型显式交给 GDB。

### 2.2 实测发现：RISC-V 上的 `stepi` 为何发送 `$Z0` 而不是 `$vCont;s`

在本次实测里，虽然 `qemu-riscv32` 在 `$vCont?` 中宣告支持 `vCont;c;C;s;S`，但当 GDB 执行 `stepi` 时，抓包记录显示的并不是 `$vCont;s`，而是以下序列：

```text
Sending packet: $m100f8,2#fa        # 读取当前 PC 处指令低 16 位判断指令宽度
Sending packet: $m100fa,2#23        # 读取高 16 位完成 32 位指令译码
Sending packet: $Z0,100fc,4#70      # 在算出的下一条 PC (0x100fc) 插入临时 4 字节软件断点
Sending packet: $vCont;c:p1b.-1#71  # 继续执行
Packet received: T05thread:p1b.1b;  # 命中临时断点停下
Sending packet: $g#67               # 刷新全部寄存器
Sending packet: $z0,100fc,4#90      # 摘除临时断点
```

原因与[01-调试控制机制：ptrace、断点与监视点](01-调试控制机制：ptrace、断点与监视点.md)第 3 节完全呼应：RISC-V 用户态和监管态没有像 x86 `RFLAGS.TF` 那样的硬件单步标志位。在这次 GDB 与 QEMU 的组合里，抓包显示的是**软件单步**：自行读出当前指令译码、算出下一条指令地址（分支要结合指令和当前寄存器值判断后继地址）、用 `$Z0` 插临时断点并用 `$vCont;c` 跑到断点，再发 `$z0` 清理。而当随后执行 `break rv_rsp.c:5` 与 `continue` 时，GDB 同样发 `$Z0,10124,4#0e`、`$vCont;c`、`$z0,10124,4#2e`，随后重读 `$m11000,4#bf` 得到更新后的 `0x00001235`。

注意 `$Z0,<addr>,<kind>` 的第三个字段 `<kind>` 在 RISC-V 上代表断点指令字节数：`4` 表示 4 字节 `ebreak`（`00100073`），启用压缩指令扩展的目标则是 `2`（2 字节 `c.ebreak`，`9002`）。如果目标 stub 不支持 `$Z0`（回复空包 `""`），GDB 会自动退回用 `$m` 读原指令、再用 `$M` 自己写回 `ebreak` 字节。

## 3 自研模拟器与硬件芯片如何接入 GDB

理解了 RSP 的最小命令集之后，把自研模拟器（如 NEMU、NPC）或真实 RISC-V 芯片接入 GDB 的工程架构就非常清晰：

1. **给自研模拟器增加 gdbstub**：模拟器本身就掌握着 `cpu.pc`、`cpu.gpr[]`、`pmem[]` 和单步执行函数 `cpu_exec(1)`。可先实现停止原因、寄存器、内存、恢复执行和断点等请求。还要与前端约定寄存器布局、字节序、未知请求的空响应、停止时机和断开后的行为，逐项核对能力协商。此时宿主机 GDB 负责加载带 `-g` 的客户机 ELF 并解析 DWARF 符号表、函数调用栈与 C 表达式，模拟器端完全不需要重写任何符号解析器。
2. **给真实 RISC-V 处理器接入硬件调试（OpenOCD + JTAG + Debug Module）**：流片或 FPGA 上的真实芯片无法在芯片内部跑 TCP 协议栈。业界标准链路是三段式：
   - 宿主机 `gdb-multiarch` 通过本地 TCP 发送 RSP 报文给 **OpenOCD**；
   - OpenOCD 把 RSP 报文翻译成 **JTAG** 移位操作，通过调试探针访问芯片内部的 **RISC-V Debug Module（DM）**；
   - Debug Module 通过 Abstract Command 或 Program Buffer 暂停 CPU 核、读写寄存器与总线内存、设置硬件单步位 `dcsr.step` 或 Trigger Module 硬件断点，再把结果逐层封装回 RSP 报文返回给 GDB。

从软件模拟器到 FPGA 原型再到量产 SoC，宿主机前端工具与 RSP 协议始终保持不变，变化的只有底层传输与状态读取的执行体。

要从连接日志中分出两次特定地址的读取，接着做[远程调试中的地址、字节与证据](09-远程调试中的地址、字节与证据.md)。

## 4 依据

本章实验工件位于 `labs/fundamentals/07-程序调试与分析/03-GDB远程串行协议与模拟器接入/`，主要实测与资料依据如下：

| 结论或现象 | 对应小节 | 实测工件或资料依据 |
| --- | --- | --- |
| RSP 帧校验和（`?`→`3f`、`g`→`67`、`vCont?`→`49`、`D`→`44`）与错包拒绝 | 1 | `build/codec.out`（`rsp_codec.c`） |
| 小端十六进制编码（`0x00010074`→`74000100`）与 `#` 异或 `0x20` 转义 | 1 | `build/codec.out` |
| `qSupported`、`qXfer:features:read:target.xml` 返回 `riscv:rv32` | 0, 2 | `build/rsp_trace.log`, `build/rsp_clean.log` |
| `$?#3f` 返回 `T05`，`$m11000,4#bf` 返回 `34120000`（`0x00001234`） | 0, 1, 2 | `build/rsp_trace.log` |
| RV32 `stepi` 通过 `$Z0,100fc,4` + `$vCont;c` + `$z0` 实现软件单步 | 2 | `build/rsp_trace.log` |
| 断点 `rv_rsp.c:5` 后 `g_val` 更新为 `0x00001235`，最终 `$D` 断开 | 0, 2 | `build/rsp_trace.log` |
| RSP 协议规范、帧格式、转义与 Target Description XML | 1–3 | `docs/sources/gdb/gdb.pdf` Ch.20, Appendix E, Appendix G |
