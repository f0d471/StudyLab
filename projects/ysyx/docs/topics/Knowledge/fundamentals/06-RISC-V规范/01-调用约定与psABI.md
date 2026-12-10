# 01 调用约定与 psABI

    实验    labs/fundamentals/06-RISC-V规范/01-调用约定与psABI/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，riscv64-linux-gnu-gcc 15.2.0（-march=rv32i -mabi=ilp32）、
            GNU Binutils 2.46、qemu-riscv32 用户模式模拟器
            本章命令输出均于 2026-12-10 在上述沙箱环境实测取得
    手册    RISC-V ABIs Specification v1.0（docs/sources/riscv/riscv-abi.pdf，文本抽取
            cache/asset-scratch/riscv-abi.txt，行号按该文本；registry 已登记 riscv-psabi-source.json）

---

**读前须知**：

- 读过本主题章 `00-RV32编程模型与指令编码`：32 个通用寄存器、ABI 名与六种指令格式在那里。
- 读过 `D/02` 的 `01-状态机视角与模拟器骨架`：`sp` 在 NEMU 里映射到哪个内存区间在那里；本章讲的是 `sp` 在**调用链**上的纪律。
- 正式工程里 SDB 与后续 PA2 的函数调用约定使用，按学术诚信边界不在本章给出实现，本章给的是契约与实测。

**这一篇在知识体系里的位置**：上一章回答"寄存器和指令长什么样"，这一章回答"寄存器在函数之间怎么分"：谁能在调用里踩、谁必须保全、参数走哪里、栈对齐到多少。这些规则合起来叫**调用约定**（calling convention），写进了 RISC-V 的应用二进制接口规范（psABI）。核心规则配 RV32 汇编探针实测，聚合体条款仅引用未实测。

## 0 起点：三个现象

现象一。主调方把 `t0` 设成 `0x1111`，call 一个函数再回来，`t0` 变成了 `0x2222`。主调方自己没动它，是被调方踩的。t 系寄存器**跨调用不可靠**，这是写进 ABI 表的契约（第 1 节实测）。

现象二。同样是改 `s0`：一个函数改完不恢复，主调方的数据静默损坏；另一个函数改前保存、返回前恢复，主调方的数据完好无损。同一条 `li s0, ...`，两种结果，差别只在 callee 有没有尽"保存恢复"的义务（第 1 节对照实测）。

现象三。一个函数收**十个**参数，参数寄存器只有 a0 到 a7 八个。第九、第十个参数根本不在寄存器里，函数照样读到了它们：它们在**栈上**（第 2 节实测）。

本章按顺序回答五个问题：

1. 32 个寄存器的保存责任怎么分：谁"跨调用不保证"、谁"跨调用必须保持"（第 1 节）？
2. 参数怎么传：寄存器用完了走哪里，2×XLEN 的参数怎么走寄存器对（第 2 节）？
3. 栈的对齐纪律是什么，callee 在入口能断言什么（第 3 节）？
4. 返回值走哪里（第 4 节）？
5. 手写汇编或读 C 编译产物时，最容易踩哪些约定上的坑（第 5 节）？

**实验进入方式**：在 Workspace 根目录启动沙箱，进入本章实验目录运行 `check.sh`，即可把三个 RV32 探针编译、运行并反汇编归档到 `build/` 下：

```powershell
& .\Tools\wsl-sandbox\sandbox.ps1 -Action Shell -Project ysyx
cd /workspace/docs/topics/Knowledge/labs/fundamentals/06-RISC-V规范/01-调用约定与psABI
./check.sh
```

## 1 寄存器保存责任：Table 1 的四列

psABI 第 1 章 Table 1 把 32 个整数寄存器的调用约定列成四列：寄存器号、ABI 名、含义、**跨调用是否保持**（Preserved across calls?）。摘录关键行：

| 寄存器 | ABI 名 | 跨调用保持 | 谁的义务 |
| --- | --- | --- | --- |
| x1 | ra | 否（会被调用覆盖） | 返回地址，caller 侧不得指望 |
| x2 | sp | **是** | 栈指针 |
| x5-x7 | t0-t2 | 否 | 临时（caller-saved） |
| x8-x9 | s0-s1 | **是** | callee 保存 |
| x10-x17 | a0-a7 | 否 | 参数/返回值 |
| x18-x27 | s2-s11 | **是** | callee 保存 |
| x28-x31 | t3-t6 | 否 | 临时 |
| x3, x4 | gp, tp | 不可分配 | 系统保留（signal handler 依赖） |

两类行为，一个原则：**谁想保住数据，谁自己负责**。t 系与 a 系是 caller-saved：调用方如果还想用，就得在 call 之前自己存；s 系是 callee-saved：被调方想用就必须先保存、返回前恢复，主调方可以永远信赖它。`preserve_probe.S` 三段实测：

```text
t0 段：主调方设 t0=0x1111，call destroy_t0（内部 t0=0x2222），
      回来 t0==0x2222，被踩，符合 caller-saved 口径。
坏callee 段：主调方设 s0=0x3333，call bad_touch_s0（内部 s0=0x4444，不保存恢复），
      回来 s0==0x4444，被踩，数据静默损坏（对照）。
好callee 段：主调方设 s0=0x5555，call good_save_s0（改 s0 前保存、返回前恢复），
      回来 s0==0x5555，完好，callee 尽了义务。
```

反汇编里好 callee 的保存恢复对清晰可见：`sw s0,12(sp)` 入栈、`lw s0,12(sp)` 出栈，中间随便用。坏 callee 则是源码里一条 `li`（反汇编展开为 lui 与 addi 两条）直接踩。两段都是真实的汇编行为，没有模拟。框架上还有一条附带契约：`gp` 与 `tp` 不可分配（signal handler 可能依赖它们的值）；帧指针可选：它记录当前函数的帧基址，供栈回溯使用；若使用必须落在 x8（s0），且 s0 仍是 callee-saved。

## 2 参数传递：a0-a7 用满后走栈

psABI 的整数传参规则（2.1 节）：标准 ABI 提供八个参数寄存器 a0-a7（其中前两个 a0、a1 兼作返回值寄存器）；不超过 XLEN（机器字长，RV32 为 32 位）的标量占一个寄存器；2×XLEN 宽的标量（如 64 位整数）占**一对寄存器，低位在编号小的那个**；聚合体不超过 XLEN 走单寄存器、不超过 2×XLEN 走寄存器对；寄存器用完之后，参数按值压栈。

`args_probe.S` 实测两件事。其一，`sum10` 收十个参数：前八个恰好占满 a0-a7，第九、十个由调用方压栈（`sw` 到 sp 指向的 16 字节帧内，压栈后调用，返回前弹出），callee 直接 `lw` 栈上两个。十参数求和 = 55，退出码验证全数收到。其二，`take_pair` 收一个 2×XLEN 参数：低位 100 走 a2、高位 0 走 a3（寄存器对低位在编号小的寄存器），函数取 a0 返回，退出码验证低位正确送达。

调用方压栈的姿势也有纪律：`addi sp,sp,-16` 开帧，两个参数写在 `0(sp)` 与 `4(sp)`，`call` 之后 `addi sp,sp,16` 弹回，开与关都是 16 的倍数，这把第 3 节的对齐纪律接上了。

## 3 栈对齐：sp 按 16 字节

psABI 规定 sp 按 16 字节对齐。这不是"建议"：编译器生成的所有函数都假设入口处 `sp & 15 == 0`，数据访存与压栈序列都以它为前提。`align_probe.S` 在两处断言：进程入口处、按 ABI 压栈 16 字节之后，`andi t0, sp, 15` 都得 0。实测退出码 0，两处断言全过。反汇编里 `andi t0,sp,15` 的断言指令清晰可见，任何把 sp 弄歪的代码都会被这类断言当场抓住。

## 4 返回值：a0 出

整数返回值走 a0（2×XLEN 的走 a0 与 a1 对，低位在 a0）；`ret` 是伪指令，真身 `jalr x0, 0(ra)`：跳回 ra 存的地址，不做别的。`take_pair` 与 `sum10` 的返回都经 a0 验证。函数要返回结构体等大值时的寄存器与栈的混合规则在 psABI 2.1 的聚合体条款里，本章探针只验标量与寄存器对。

## 5 已知的坑

- **t 系与 a 系跨调用不可靠**。call 一圈回来它们可能被任何人改过；要跨调用保值，要么放 s 系（callee 会保全），要么 caller 自己压栈。
- **callee 忘了恢复 s 系就是静默损坏**。主调方读到的 s0 是一个"看似正常"的错值（本章坏 callee 对照实测），这类 bug 不崩、不报错，只在很远的地方表现为数据不对。
- **栈传参在 callee 的视角**：callee 没压自己的帧时，`0(sp)` 就是调用方压的第一个栈参数；一旦 callee 自己压了帧，偏移要按帧大小重算，混着数必然错位。
- **寄存器对的低位在编号小的寄存器**（a2:a3 对里低位在 a2）。手写汇编传 64 位值时写反高低，值就错一个 2^32。
- **sp 对齐是前提不是习惯**。任何手工压栈都要保持 16 字节倍数；对齐一破，callee 里所有以 sp 为基的访存都歪。
- **gp 与 tp 不可分配**。它们不属于任何保存责任列，是被系统（signal handler 等）圈用的。

## 6 依据

psABI 原文（PDF 在 `docs/sources/riscv/riscv-abi.pdf`，文本抽取 `cache/asset-scratch/riscv-abi.txt`，registry 已登记 `riscv-psabi-source.json`；行号按该文本）：

| 结论 / 现象 | 对应小节 | 依据出处与沙箱实测命令 |
| --- | --- | --- |
| 寄存器约定 Table 1（Preserved 四列，正文摘录三列关键信息） | 1 | Chapter 1 Register Convention，Table 1（riscv-abi.txt 207–235 行）；`./build/preserve_probe` 三段实测 |
| t0 被调用覆盖（caller-saved 口径） | 1 | Table 1 `ra`/`t0-t2` 行 Preserved=No；实测退出码 0 |
| 坏 callee 不保存恢复的对照 | 1 | Table 1 s 系 Preserved=Yes；`bad_touch_s0` 对照实测 |
| 好callee 保存恢复对 | 1 | `build/preserve_dump.txt`（sw s0,12(sp) 与 lw s0,12(sp)） |
| gp/tp 不可分配、帧指针可选 s0 | 1 | 231–235 行（signal handlers 与 frame pointer 条款） |
| 八个参数寄存器 a0-a7、第九个起走栈 | 2 | 2.1 节 315–319 行与 389–390 行（栈参布局）；`./build/args_probe` 退出码 55 |
| 2×XLEN 走寄存器对、低位在小号寄存器 | 2 | 2.1 节 324–327 行；`take_pair` 实测 |
| 聚合体单寄存器/寄存器对 | 2 | 2.1 节 333–335 行（本章未实测，仅引用条款） |
| sp 按 16 字节对齐 | 3 | 388–393 行（入口对齐与全程保持）；`./build/align_probe` 退出码 0 |
| 返回值走 a0、ret 的真身 | 4 | psABI 2.1 节 315–316 行（a0/a1 兼返回值）与 378–379 行；ret = jalr x0,0(ra) 归本主题章 `00` 第 5 节；`take_pair`/`sum10` 返回实测 |

实测环境与工具版本：riscv64-linux-gnu-gcc 15.2.0（`-march=rv32i -mabi=ilp32`）、GNU Binutils 2.46、qemu-riscv32 用户模式。全部工件在实验目录 `build/` 下，完整运行日志归档于 `cache/asset-scratch/`（`f0601-*.log`）。

伴读篇目：`fundamentals/07-调试工具/00-GDB全景`（待写）；正式工程的调用点实现归学术诚信边界内的亲手部分。
