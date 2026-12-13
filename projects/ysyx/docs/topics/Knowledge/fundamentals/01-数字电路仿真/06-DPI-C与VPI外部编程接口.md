# 06 DPI-C 与 VPI 外部编程接口

    实验    labs/fundamentals/01-数字电路仿真/06-DPI-C与VPI外部编程接口/
    环境    WSL2 沙箱：Ubuntu 26.04 LTS，Verilator 5.052 2026-09-05 rev 5.052-983a06a，
            g++ 15.2.0
            本篇生成头文件与运行输出均于 2026-12-13 在上述沙箱实测取得
    依据    IEEE Std 1800-2017（Clause 35 DPI、Clause 36–38 VPI）；
            Verilator User's Guide 5.054（Ch.6.5 Direct Programming Interface、Ch.6.6 VPI）

---

**读前须知**：先阅读 [02-Verilator模型与eval](02-Verilator模型与eval.md) 与 [04-Verilator编译管线、内部优化与语言边界](04-Verilator编译管线、内部优化与语言边界.md)，掌握 Verilator 的三层模型对象、端口访问方式与 `public_flat_rd` 可见性标注。当仿真对象从简单组合电路成长为处理器核（如 NPC）或 SoC 时，单靠顶层端口驱动已经不够：RTL 内部需要在访存、停机指令（`ebreak`）或 DiffTest 同步点直接与 C/C++ 侧的内存模型、设备模型、调试器交互。本篇解答三个核心问题：

1. DPI-C 如何通过编译期静态绑定实现 RTL 与 C/C++ 的零胶水双向调用，调用开销为什么能低到普通 C 函数级别（第 1 节）。
2. C++ 调用 SystemVerilog `export "DPI-C"` 函数时，为什么要先通过 `svGetScopeFromName` 与 `svSetScope` 设定当前实例作用域（第 2 节）。
3. VPI 怎样在运行期按层次名动态查找并读取信号值，为什么在 Verilator 里它必须配合 `--vpi` 与 `public_flat_rd` 标注，与 DPI-C 的适用边界如何划分（第 3 节）。

**实验入口**：

```bash
cd /workspace/docs/topics/Knowledge/labs/fundamentals/01-数字电路仿真/06-DPI-C与VPI外部编程接口
bash check.sh
```

---

## 1 两条跨语言通道的架构差异：DPI-C 与 VPI

IEEE 1800 定义了两套截然不同的 RTL 与宿主机 C/C++ 交互标准：Direct Programming Interface（DPI-C，Clause 35）与 Verification Procedural Interface（VPI，Clause 36–38）。

![DPI-C 静态调用与 VPI 动态反射架构对比](fig/03-DPI-C静态调用与VPI动态反射架构对比.svg)

两套接口在绑定时机、运行时成本与优化影响上的对比如下：

| 对比维度 | DPI-C（静态调用） | VPI（动态反射） |
| --- | --- | --- |
| 绑定时机 | 编译期生成 C 链接原型（`V<top>__Dpi.h`），链接期直接解析符号 | 运行期调用 `vpi_handle_by_name` 等 C API 查字符串符号表 |
| 数据交换 | 直接按 ABI 寄存器或栈传参，值传递与普通 C 函数等价 | 通过 `vpiHandle` 句柄与 `s_vpi_value` 结构体间接读写 |
| 对 Verilator 优化的影响 | 只在调用点形成副作用边界，其余 RTL 照常展开优化 | 需开启 `--vpi` 并为目标信号标注 `public_flat_*`，被标注信号无法被死代码删除或内联消除 |
| 典型工程场景 | NPC 访存模型（`pmem_read` / `pmem_write`）、`ebreak` 停机通知、串口/磁盘外设模型、DiffTest 同步 | 通用外部波形探针、Python cocotb 框架、通用测试平台按路径动态遍历任意子模块信号 |

---

## 2 DPI-C：编译期双向绑定与作用域契约

### 2.1 SystemVerilog 侧的 `import` 与 `export` 声明

以最小双向交互模块 `dpi_top.sv` 为例：在每个 `posedge clk` 上调用 C 函数 `c_mem_op` 并将返回值写入寄存器 `dout`，同时向 C++ 侧导出一个读取 `dout` 的函数 `sv_read_dout`：

```systemverilog
module dpi_top(
  input             clk,
  input      [31:0] din,
  output reg [31:0] dout
);
  import "DPI-C" function int c_mem_op(input int addr, input int delta);
  export "DPI-C" function sv_read_dout;

  function int sv_read_dout();
    return dout;
  endfunction

  always @(posedge clk) begin
    dout <= c_mem_op(din, 32'd10);
  end
endmodule
```

使用 `verilator --cc --exe --build dpi_top.sv tb_dpi.cpp` 编译时，Verilator 自动在输出目录生成 `Vdpi_top__Dpi.h`：

```cpp
#ifdef __cplusplus
extern "C" {
#endif
    // DPI EXPORTS
    // DPI export at dpi_top.sv:9:16
    extern int sv_read_dout();

    // DPI IMPORTS
    // DPI import at dpi_top.sv:6:31
    extern int c_mem_op(int addr, int delta);
#ifdef __cplusplus
}
#endif
```

工程中在实现 `c_mem_op` 的 `.cpp` 文件里务必 `#include "Vdpi_top__Dpi.h"`：一旦 SV 声明和 C++ 实现的参数类型、返回值或 `extern "C"` 修饰出现丝毫偏差，C++ 编译器在编译阶段就会报原型冲突，避免把 ABI 错位带进运行期崩溃。

### 2.2 为什么 `export` 函数必须先设置 `svScope`

同一个 SystemVerilog 模块在大型芯片里可能被实例化多次（例如双核 CPU 中的 `u_core0` 与 `u_core1`）。C 语言函数原型 `extern int sv_read_dout();` 并没有隐式 `this` 指针参数；那么当 C++ 侧调用 `sv_read_dout()` 时，它怎样知道应该读取哪一个实例里的 `dout`？

IEEE 1800 Clause 35.5.3 通过线程上下文变量 `svScope` 解决这个问题。C++ 侧在调用任何 `export "DPI-C"` 函数之前，必须先获取目标实例的作用域句柄并激活它（见 `tb_dpi.cpp`）：

```cpp
#include "Vdpi_top.h"
#include "Vdpi_top__Dpi.h"
#include "svdpi.h"

static int g_call_count = 0;

extern "C" int c_mem_op(int addr, int delta) {
  g_call_count++;
  return addr + delta;
}

int main() {
  Vdpi_top top;
  svScope scope = svGetScopeFromName("TOP.dpi_top");
  svSetScope(scope);
  ...
```

实测驱动两个时钟周期（`din = 32` 与 `din = 90`），每次上升沿后同时通过顶层端口 `top.dout` 与导出函数 `sv_read_dout()` 读取结果，输出为：

```text
cycle1 dout=42 export=42 calls=1
cycle2 dout=100 export=100 calls=2
```

注意三处极易踩坑的契约细节：

1. **未设作用域直接调导出函数会触发致命错误**：如果漏掉 `svSetScope(scope)` 或传入的层次名拼写错误（例如少了 `TOP.` 前缀），`svGetScopeFromName` 返回空指针，随后的 `sv_read_dout()` 调用会直接中止。
2. **上下文声明（`context`）**：若 C 侧被 `import` 的函数内部需要反过来调用 `export` 函数或查询当前实例名（`svGetNameFromScope(svGetScope())`），SV 声明必须写成 `import "DPI-C" context function ...`，否则 Verilator 不会在调用前保存当前作用域。
3. **纯函数（`pure`）修饰的副作用风险**：如果函数修改了 C 侧全局状态（如内存数组、计数器 `g_call_count` 或终端输出），绝不能加 `pure` 修饰；标注为 `pure` 的函数可能被编译器重排、公共子表达式合并甚至在结果未用时直接删掉调用。

### 2.3 DPI-C 常用类型映射速查

| SystemVerilog 类型 | C / C++ 对应类型（`svdpi.h`） | 传递方式与注意事项 |
| --- | --- | --- |
| `byte` / `shortint` / `int` / `longint` | `char` / `short` / `int` / `long long` | 直接值传递（`input`）或指针传递（`output` / `inout`） |
| `bit` / `bit [31:0]` | `svBit`（`uint8_t`） / `svBitVecVal*`（`uint32_t*`） | 宽于 1 位的打包二值向量以 32 位字数组传递 |
| `logic` / `logic [31:0]` | `svLogic` / `svLogicVecVal*`（含 `aval` 与 `bval`） | 兼容四值表示；在 Verilator 二值模型中 `bval` 恒为 0 |
| `string` | `const char*` | 仅作只读字符串指针传入，不要在 C 侧跨调用缓存该指针 |
| `chandle` | `void*` | 适合在 RTL 中保存 C++ 对象指针（如 DRAM 模型或设备句柄） |

---

## 3 VPI：运行期动态反射与可见性代价

当外部工具（例如通用脚本化测试平台、Python cocotb 或动态信号检查器）无法在编译期预知要读取哪些子模块内部信号，而必须在运行期按字符串路径查询时，就需要启用 VPI。

### 3.1 开启 `--vpi` 与 `public_flat_rd` 实测

以最简组合模块 `vpi_top.sv` 为例，在输出信号 `y` 上添加只读公开标注 `/* verilator public_flat_rd */`：

```systemverilog
module vpi_top(
  input  [7:0] a,
  output [7:0] y /* verilator public_flat_rd */
);
  assign y = a + 8'd5;
endmodule
```

C++ 侧包含 `verilated_vpi.h`，在 `eval()` 之后按层次名 `"TOP.vpi_top.y"` 动态查找句柄并按整数格式取出当前值（`tb_vpi.cpp`）：

```cpp
vpiHandle h = vpi_handle_by_name((PLI_BYTE8 *)"TOP.vpi_top.y", nullptr);
s_vpi_value v;
v.format = vpiIntVal;
v.value.integer = -1;
if (h) vpi_get_value(h, &v);
printf("vpi_found=%d vpi_y=%d\n", h != nullptr, v.value.integer);
```

编译参数加入 `--vpi` 后运行（输入 `a = 12`），输出：

```text
vpi_found=1 vpi_y=17
```

### 3.2 去掉 `public_flat_rd` 后的对照实验

为了验证 Verilator 默认隐藏内部符号的机制，实验脚本从 `vpi_top.sv` 中剥离 `/* verilator public_flat_rd */` 注释，保留 `--vpi` 重新编译运行完全相同的 `tb_vpi.cpp`：

```text
vpi_found=0 vpi_y=-1
```

即使开启了 `--vpi`，Verilator 也**不会**自动把全芯片所有端口与内部信号都注册进运行期 VPI 符号表（即便像 `vpi_top.sv` 的顶层输出端口 `y` 本身并未被优化删除，未显式标注时同样查不到句柄），否则海量符号表和防优化栅栏会严重拖慢编译和运行速度。只有被显式标注（内联 `public_flat_rd` / `public_flat_rw`、`.vlt` 控制文件 `public_flat_rd` 规则，或全局 `--public-flat-rw`）的信号才会进入 VPI 可见域。

在处理器与 SoC 研发中的接口选型原则非常清晰：

- **高频周期内数据面**（指令取指、内存读写、外设 MMIO、DiffTest 提交事件）：一律使用 **DPI-C**，把调用开销压到普通 C 函数级别。
- **低频动态观测面**（外部脚本按名称探索内部节点、通用验证框架按路径注入或采样）：仅对所需观测节点局部开启 `public_flat_rd`（或在 `.vlt` 中限定模块路径）并配合 `--vpi`，避免在全芯片范围无差别打开 `--public-flat-rw`。

---

## 4 实测证据索引

| 验证项 | 关键命令与文件 | 实测观测结果 |
| --- | --- | --- |
| DPI-C 头文件自动生成 | `verilator --cc --exe --build dpi_top.sv tb_dpi.cpp` | 生成 `Vdpi_top__Dpi.h`，包含 `extern int c_mem_op(int addr, int delta);` 与 `extern int sv_read_dout();` |
| DPI-C 双向调用与作用域绑定 | `./build/obj_dpi/Vdpi_top` | 经 `svSetScope(svGetScopeFromName("TOP.dpi_top"))` 后输出 `cycle1 dout=42 export=42 calls=1` 与 `cycle2 dout=100 export=100 calls=2` |
| VPI 动态查找（带 `public_flat_rd`） | `verilator --cc --exe --build --vpi vpi_top.sv tb_vpi.cpp` | `vpi_handle_by_name("TOP.vpi_top.y", nullptr)` 成功解析并返回 `vpi_found=1 vpi_y=17` |
| VPI 可见性边界（剥离 `public_flat_rd`） | 同上，源码移除 `/* verilator public_flat_rd */` | 查找返回空指针，输出 `vpi_found=0 vpi_y=-1` |

---

## 5 依据

1. IEEE Std 1800-2017（`docs/sources/systemverilog/sv-1800-2017.pdf`）：Clause 35 Direct programming interface (DPI)、Clause 36–38 VPI object model and routines。
2. Verilator User's Guide（Release 5.054，`docs/sources/verilator/verilator-guide.pdf`）：Ch.6.5 Direct Programming Interface (DPI)、Ch.6.6 Verification Procedural Interface (VPI)。
3. 本机 Verilator 5.052 头文件：`svdpi.h`、`verilated_vpi.h`。
