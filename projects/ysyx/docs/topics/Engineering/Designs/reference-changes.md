# 参考工程变更索引

[返回专题](README.md) · [验证记录](reference-validation.md)

以 `8424c8b` 为 D4 起点，截止 `7c7ffd4`，仅统计 `projects/ysyx-ref/ysyx-workbench-ref`，127 个路径，+12,986 / −158。下表的增删为两端净差。末列单独列出从初稿 `76818c8` 到整改版的零上下文差异行号，纯删除用相邻锚点。空白表示沿用阶段实现。点开源码可按行号对读，`git diff 76818c8 7c7ffd4 -- <路径>` 可看改前实现。

D3 基线见[执行专题](02-isa-and-runtime/01-rv32im-execution/design.md)，本轮参考端补上反汇编降级、表达式范围检查和覆盖补验。正式工程的行号与提交不能套用到下表。

## .gitignore

|路径|增 / 删|设计理由和故障判据|整改位置|
|---|---:|---|---|
|[.gitignore](../../../../../ysyx-ref/ysyx-workbench-ref/.gitignore)|+12 / −0|区分本地输出和需入库的源文件，防止汇编夹具被漏掉||

## abstract-machine

|路径|增 / 删|设计理由和故障判据|整改位置|
|---|---:|---|---|
|[abstract-machine/am/src/riscv/npc/timer.c](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/am/src/riscv/npc/timer.c)|+11 / −1|拆分高低字读取时间，单次按 32 位读会在回绕时倒退||
|[abstract-machine/am/src/riscv/npc/trm.c](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/am/src/riscv/npc/trm.c)|+11 / −1|把 main 返回值送入停机路径，保留非零失败||
|[abstract-machine/klib/include/freestanding/assert.h](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/klib/include/freestanding/assert.h)|+6 / −0|让裸机断言有失败出口，不能依赖宿主运行时||
|[abstract-machine/klib/include/freestanding/ctype.h](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/klib/include/freestanding/ctype.h)|+6 / −0|提供字符分类接口，避免引入宿主 locale||
|[abstract-machine/klib/include/freestanding/inttypes.h](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/klib/include/freestanding/inttypes.h)|+15 / −0|按目标整数宽度声明格式，避免把 LP64 当作 ILP32||
|[abstract-machine/klib/include/freestanding/stdio.h](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/klib/include/freestanding/stdio.h)|+50 / −0|约束文件句柄和读操作，避免链接宿主 FILE||
|[abstract-machine/klib/include/freestanding/stdlib.h](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/klib/include/freestanding/stdlib.h)|+6 / −0|声明分配与转换入口，避免隐式返回 int 截断指针||
|[abstract-machine/klib/include/freestanding/string.h](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/klib/include/freestanding/string.h)|+6 / −0|声明字节与字符串接口，避免隐式参数提升||
|[abstract-machine/klib/src/ramdisk_stdio.c](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/klib/src/ramdisk_stdio.c)|+85 / −0|余量先除元素大小，先乘会溢出。偏移验证后才提交|23,43,82–83|
|[abstract-machine/klib/src/stdio.c](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/klib/src/stdio.c)|+352 / −23|把字符生成和容量分离，截断仍需返回完整长度||
|[abstract-machine/klib/src/stdlib.c](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/klib/src/stdlib.c)|+26 / −3|八字节对齐前检查上溢，分配失败不得推进堆顶||
|[abstract-machine/klib/src/string.c](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/klib/src/string.c)|+83 / −14|区分有无重叠的搬移，目的在源后方时反向复制||
|[abstract-machine/scripts/isa/riscv.mk](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/scripts/isa/riscv.mk)|+8 / −2|限制交叉目标的头文件和工具选择，防止宿主 ABI 混入|8|
|[abstract-machine/scripts/minirv-npc.mk](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/scripts/minirv-npc.mk)|+2 / −2|选用 minirv 翻译链，直接使用 RV32IM 会留下不支持操作||
|[abstract-machine/scripts/native.mk](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/scripts/native.mk)|+3 / −0|切换系统库与自举实现，避免测试悄悄绕过 klib||
|[abstract-machine/scripts/platform/nemu.mk](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/scripts/platform/nemu.mk)|+1 / −1|向 NEMU 传递本轮映像，避免错误程序掩盖失败||
|[abstract-machine/scripts/platform/npc.mk](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/scripts/platform/npc.mk)|+3 / −1|传递 NPC 的配置和镜像，保证错误退出能回到 make|1–2|
|[abstract-machine/scripts/riscv32e-npc.mk](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/scripts/riscv32e-npc.mk)|+2 / −2|限定 E 寄存器和 ILP32E，防止高编号寄存器流入||
|[abstract-machine/tools/gen-ramdisk.py](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/tools/gen-ramdisk.py)|+1 / −1|从清单生成静态文件表，缺输入不能解释为成功读取||
|[abstract-machine/tools/minirv/minirv-common.sh](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/tools/minirv/minirv-common.sh)|+13 / −4|先求重定位地址再展开半字访存，避免低位表达式误拼|26–32|
|[abstract-machine/tools/minirv/minirv-g++](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/tools/minirv/minirv-g++)|+2 / −1|C++ 驱动进入同一翻译路径，避免链接两种 ISA||
|[abstract-machine/tools/minirv/minirv-gcc](../../../../../ysyx-ref/ysyx-workbench-ref/abstract-machine/tools/minirv/minirv-gcc)|+2 / −1|C 驱动保留目标编译选项，避免绕开指令展开||

## nemu

|路径|增 / 删|设计理由和故障判据|整改位置|
|---|---:|---|---|
|[nemu/.gitignore](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/.gitignore)|+5 / −0|排除独立构建目录，防止提交宿主二进制||
|[nemu/include/cpu/difftest.h](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/include/cpu/difftest.h)|+4 / −0|声明逐步比较和终态检查，不能让 ebreak 逃过核对||
|[nemu/include/memory/paddr.h](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/include/memory/paddr.h)|+2 / −0|区分取指、数据和观察读取，防止调试污染访存轨迹||
|[nemu/src/cpu/cpu-exec.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/cpu/cpu-exec.c)|+78 / −20|以一条已执行指令为追踪单位，保存更新前的 pc||
|[nemu/src/cpu/difftest/dut.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/cpu/difftest/dut.c)|+107 / −31|加载独立模型并验证复制方向，写后检查整字||
|[nemu/src/cpu/difftest/ref.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/cpu/difftest/ref.c)|+28 / −4|导出内存、状态和步进入口，布局错误会覆盖 PC||
|[nemu/src/filelist.mk](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/filelist.mk)|+2 / −0|将独立、差分和共享库源码分开，避免重复入口||
|[nemu/src/isa/riscv32/difftest/dut.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/isa/riscv32/difftest/dut.c)|+16 / −1|逐寄存器报告首个分歧，最终 a0 一致仍可能有中间错误||
|[nemu/src/isa/riscv32/inst.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/isa/riscv32/inst.c)|+3 / −0|补基础 FENCE，在顺序内存模型中无需排空队列||
|[nemu/src/memory/paddr.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/memory/paddr.c)|+40 / −4|分出不会触发数据追踪的读取路径，取指不能算 Load||
|[nemu/src/memory/vaddr.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/memory/vaddr.c)|+1 / −1|把客户虚拟访问导向对应物理入口，保证访问类型不丢失||
|[nemu/src/monitor/monitor.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/monitor/monitor.c)|+87 / −9|解析跟踪和参考模型选项，缺少依赖时早停||
|[nemu/src/monitor/sdb/expr.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/monitor/sdb/expr.c)|+9 / −3|拒收溢出字面量，不能截断后命中错误地址|223,233|
|[nemu/src/monitor/sdb/sdb.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/monitor/sdb/sdb.c)|+6 / −1|检查调试读和命令边界，非法参数不应终止客户||
|[nemu/src/utils/disasm.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/utils/disasm.c)|+8 / −7|反汇编失败退回占位文本，保留客户停止原因|71–77,79|
|[nemu/src/utils/elf_sym.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/utils/elf_sym.c)|+276 / −0|解析 ELF 前先核对节和字符串边界，截断文件不能越界||
|[nemu/src/utils/elf_sym.h](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/utils/elf_sym.h)|+43 / −0|共享符号表数据结构，避免双端按不同宽度取地址||
|[nemu/src/utils/trace.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/utils/trace.c)|+274 / −0|尾调用继承返回地址，返回时比目标和函数名|48–51,182–183,196–197,212–213,217,219–220,232–233|
|[nemu/src/utils/trace.h](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/src/utils/trace.h)|+34 / −0|声明追踪入口与配置，关闭追踪时保持调用约定||
|[nemu/tests/pa2/check-d7.sh](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/tests/pa2/check-d7.sh)|+327 / −0|核对开启和关闭追踪、独立 Spike 与异常输入|20,188,201,253|
|[nemu/tests/pa2/check-isa-suites.py](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/tests/pa2/check-isa-suites.py)|+321 / −0|预先区分目标外测试和真实失败，不按失败结果倒推跳过|48–49,117,139,152–153,204,212–213,235–250|
|[nemu/tests/pa2/check-pa2.sh](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/tests/pa2/check-pa2.sh)|+26 / −6|锁定客户清单和 wrong 语义，缺一个程序也须发现||
|[nemu/tests/pa2/coverage-audit.py](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/tests/pa2/coverage-audit.py)|+11 / −10|分开静态出现和动态执行，防止把死代码当覆盖|6–7,76,81,84,91,124,138,142,162,165,168|
|[nemu/tests/pa2/mutate-d7.sh](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/tests/pa2/mutate-d7.sh)|+219 / −0|故意破坏追踪和差分，只有预期症状才算检出|15|
|[nemu/tests/pa2/test-elf-sym-asan.c](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/tests/pa2/test-elf-sym-asan.c)|+80 / −0|在检测器下送入畸形 ELF，避免只测正常映像||
|[nemu/tools/build-nemu-diff.sh](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/tools/build-nemu-diff.sh)|+67 / −0|单独生成带独立模型的解释器，隔离配置污染||
|[nemu/tools/build-nemu-so.sh](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/tools/build-nemu-so.sh)|+55 / −0|单独生成供 NPC 调用的库，防止误用可执行文件||
|[nemu/tools/spike-diff/Makefile](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/tools/spike-diff/Makefile)|+3 / −3|选择正确的 Spike 库和链接顺序，缺符号应构建失败||
|[nemu/tools/spike-diff/difftest.cc](../../../../../ysyx-ref/ysyx-workbench-ref/nemu/tools/spike-diff/difftest.cc)|+8 / −1|把 Spike 的寄存器、PC 和内存映射到约定接口||

## npc

|路径|增 / 删|设计理由和故障判据|整改位置|
|---|---:|---|---|
|[npc/.gitignore](../../../../../ysyx-ref/ysyx-workbench-ref/npc/.gitignore)|+15 / −0|保留测试汇编并隔离生成 RTL，防止导出件漏源码||
|[npc/Makefile](../../../../../ysyx-ref/ysyx-workbench-ref/npc/Makefile)|+1 / −0|把旧实验与新核的构建入口分开，避免顶层串用||
|[npc/chisel/build.sbt](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/build.sbt)|+3 / −0|固定 Chisel 及插件，编译器与插件必须配套||
|[npc/chisel/project/build.properties](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/project/build.properties)|+1 / −0|固定 sbt 版本，减少生成差异||
|[npc/chisel/repositories](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/repositories)|+3 / −0|给沙箱指定依赖仓库，避免错误下载路径||
|[npc/chisel/src/main/scala/npc/Alu.scala](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/src/main/scala/npc/Alu.scala)|+57 / −0|让加减与比较共享候选能和直接算符同输入对拍||
|[npc/chisel/src/main/scala/npc/Bundles.scala](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/src/main/scala/npc/Bundles.scala)|+127 / −0|规定请求和提交位宽，禁止方向或掩码截断||
|[npc/chisel/src/main/scala/npc/Config.scala](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/src/main/scala/npc/Config.scala)|+28 / −0|集中复位向量和配置选择，避免各模块默认值分叉||
|[npc/chisel/src/main/scala/npc/Decode.scala](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/src/main/scala/npc/Decode.scala)|+177 / −0|匹配模式与操作数资格分开，防止立即数被当作 x16||
|[npc/chisel/src/main/scala/npc/Generate.scala](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/src/main/scala/npc/Generate.scala)|+46 / −0|按 profile 生成对应顶层，避免把 DPI 带进综合||
|[npc/chisel/src/main/scala/npc/NpcCore.scala](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/src/main/scala/npc/NpcCore.scala)|+204 / −0|决定下一 PC、访存和三态提交，故障必须阻断写回||
|[npc/chisel/src/main/scala/npc/RegFile.scala](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/src/main/scala/npc/RegFile.scala)|+32 / −0|低四位索引且硬连 x0，非法高位须在外部先拒绝||
|[npc/chisel/src/main/scala/npc/SimTop.scala](../../../../../ysyx-ref/ysyx-workbench-ref/npc/chisel/src/main/scala/npc/SimTop.scala)|+54 / −0|暴露模型身份给宿主，错误参数不能覆盖硬件配置|26–28|
|[npc/csrc/npc/difftest_host.cpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/difftest_host.cpp)|+390 / −0|按 REF 旧状态复算 MMIO，有选择地同步目标寄存器|245–275,294,296|
|[npc/csrc/npc/difftest_host.hpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/difftest_host.hpp)|+73 / −0|132 字节状态两侧设保护区，检测 ABI 错写||
|[npc/csrc/npc/expr.cpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/expr.cpp)|+202 / −0|把表达式从命令循环拆出，短路右侧仍要检查语法|1–202|
|[npc/csrc/npc/mem_device.cpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/mem_device.cpp)|+294 / −0|将可重复求值与一次真实设备访问分开，防止重复 TX||
|[npc/csrc/npc/mem_device.hpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/mem_device.hpp)|+98 / −0|规定设备地址、掩码和周期记录，避免上下拍混淆||
|[npc/csrc/npc/options.cpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/options.cpp)|+155 / −0|独立处理启动参数和默认地址，未知配置应拒绝|1–155|
|[npc/csrc/npc/sdb.cpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/sdb.cpp)|+182 / −0|暂停时处理命令并跟踪监视点，执行仍经主循环|1–182|
|[npc/csrc/npc/sdb.hpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/sdb.hpp)|+41 / −0|让监视点状态只属于调试器，关闭追踪不丢监视点|1–41|
|[npc/csrc/npc/sim_main.cpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/sim_main.cpp)|+571 / −0|分开沿前事件与沿后状态，禁止终止拍改变架构状态|22,54,104,126–127,196–201,246–247,296–316,356–363,396,432,559–563|
|[npc/csrc/npc/sim_state.hpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/sim_state.hpp)|+107 / −0|用固定字段保存提交快照，避免保留可变模型引用|105–106|
|[npc/csrc/npc/trace_sdb.cpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/trace_sdb.cpp)|+220 / −0|只维护追踪与历史，尾跳后仍能找回原调用者|11,26,32,33,80,103,126,132,146,148,150–151,162,168,210,220|
|[npc/csrc/npc/trace_sdb.hpp](../../../../../ysyx-ref/ysyx-workbench-ref/npc/csrc/npc/trace_sdb.hpp)|+75 / −0|缩小追踪对象接口，避免把读取命令暴露给跟踪器|23,25,29,45,65–66,73,74|
|[npc/emu/minirv_emu.c](../../../../../ysyx-ref/ysyx-workbench-ref/npc/emu/minirv_emu.c)|+318 / −0|独立执行 minirv 指令，不能直接复制 DUT 的结果||
|[npc/emu/minirv_emu.h](../../../../../ysyx-ref/ysyx-workbench-ref/npc/emu/minirv_emu.h)|+85 / −0|声明模型和设备回调契约，隔离模型内存||
|[npc/emu/minirv_emu_main.c](../../../../../ysyx-ref/ysyx-workbench-ref/npc/emu/minirv_emu_main.c)|+112 / −0|提供独立模型入口，区分步数上限和客户停机||
|[npc/npc.mk](../../../../../ysyx-ref/ysyx-workbench-ref/npc/npc.mk)|+150 / −0|按配置隔离生成物，头文件变化必须重建|35–36,44|
|[npc/synth/audit-pdk.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/synth/audit-pdk.py)|+117 / −0|按宏边界读取 LEF，避免在第一个引脚结束时截断|5,12,43|
|[npc/synth/check-d6.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/synth/check-d6.sh)|+64 / −0|收集本批次六组电路检查，不能混入旧目录文件|7–8,11–13|
|[npc/synth/check-synth-boundary.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/synth/check-synth-boundary.sh)|+104 / −0|拒绝锁存、环路和仿真接口，检查综合网表边界|8–10,98|
|[npc/synth/event_experiments/run-event-experiments.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/synth/event_experiments/run-event-experiments.sh)|+161 / −0|分别取 ACTIVE 和 STROBE，避免读错 NBA 后状态|8|
|[npc/synth/npc_core.sdc](../../../../../ysyx-ref/ysyx-workbench-ref/npc/synth/npc_core.sdc)|+35 / −0|建模时钟、输入输出预算和负载，裸路径没有系统意义||
|[npc/synth/run-alu-study.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/synth/run-alu-study.sh)|+101 / −0|在等价输入下比较面积，缺测延迟不能用来排名|7,10|
|[npc/synth/run-stage-trace-and-gls.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/synth/run-stage-trace-and-gls.sh)|+157 / −0|保存各阶段网表，用本次 E5 微程序驱动 GLS|8,10,47–48,96,155|
|[npc/synth/run-synth.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/synth/run-synth.sh)|+122 / −0|扫描正常和违例频率，外部命令非零不得静默通过|10,12,48,110–114|
|[npc/synth/site-grid.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/synth/site-grid.py)|+31 / −0|从实际站点尺寸向上取整，禁止跨工艺套用面积|1–31|
|[npc/tests/check-contracts.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/check-contracts.py)|+135 / −0|固定随机种子和反例，故意破坏汇总再恢复|1–135|
|[npc/tests/check-d8-phase-a.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/check-d8-phase-a.sh)|+257 / −0|在小核上检查提交协议、双参考和观察不变性|11–12,14,20,157–159,220,226|
|[npc/tests/check-d8.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/check-d8.sh)|+382 / −0|对 E 配置核对 ELF、故障位置、程序与执行覆盖|10–11,13,22,219,315–316,318|
|[npc/tests/check-e5.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/check-e5.sh)|+210 / −0|以零复位地址执行小程序，区分正常和错误停止|18|
|[npc/tests/check-e6-bench.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/check-e6-bench.sh)|+164 / −0|保留超时、输入哈希和链接证据，限定样本规模|16,24,107–119,121–123,125–137,139–161,162|
|[npc/tests/check-e6.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/check-e6.sh)|+364 / −0|在 AM 复位地址验证设备、模型和程序退出|18,314–316,318,322,348|
|[npc/tests/check-lanes.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/check-lanes.sh)|+41 / −0|逐个字节和半字覆盖，检查两个邻字未改变|1–41|
|[npc/tests/check-rebuild.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/check-rebuild.sh)|+20 / −0|交替改变配置再触碰头文件，防止静默复用旧模型|1–20|
|[npc/tests/check-return.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/check-return.sh)|+35 / −0|保持终态相同只改 ra，返回诊断仍应报警|1–35|
|[npc/tests/edge_rv32e.S](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/edge_rv32e.S)|+312 / −0|安排高位、反向分支和邻字，补编译器难以触发的指令||
|[npc/tests/final-audit-d8.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/final-audit-d8.sh)|+122 / −0|从空输出区分组构建，用 SHA 和严格清单统一收口|2,4–30,32–50,52–122|
|[npc/tests/gen-e5-micro.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/gen-e5-micro.py)|+214 / −0|生成已知机器字，排除客户编译器干扰||
|[npc/tests/mutate-e5.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/mutate-e5.sh)|+245 / −0|破坏小核复位与停止路径，验证错误能向上传播|16,51,208,232|
|[npc/tests/mutate-npc.sh](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/mutate-npc.sh)|+510 / −0|对真实故障逐项规定首错，编译失败不算检出|13,15,19,36–44,55,79,102,131,143,167,193,196,210,221,232,243,254,266,290,354–355,493,510|
|[npc/tests/replay-archbench.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/replay-archbench.py)|+43 / −0|按原哈希重放基准，要求锁步与设备数之和等于退休数|1–43|
|[npc/tests/soft_muldiv.c](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tests/soft_muldiv.c)|+44 / −0|验证软件乘除例程，避免把硬件 M 混入 RV32E||
|[npc/tools/audit-minirv-elf.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tools/audit-minirv-elf.py)|+88 / −0|审核翻译后可执行段，源级指令不等于硬件覆盖||
|[npc/tools/audit-rv32e-elf.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tools/audit-rv32e-elf.py)|+115 / −0|核查 RVE 标志及禁用编码，避免只相信编译选项||
|[npc/tools/check-fst.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tools/check-fst.py)|+36 / −0|解析实际沿前值，避免把示意波形误作实测|1–36|
|[npc/tools/coverage-rv32e.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tools/coverage-rv32e.py)|+134 / −0|按执行轨迹统计助记符与分支两向，不能只查反汇编||
|[npc/tools/gen-commit-wavedrom.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tools/gen-commit-wavedrom.py)|+164 / −0|从实际提交核对示意图次序，终止事件单独呈现|131–140|
|[npc/tools/run-archbench.py](../../../../../ysyx-ref/ysyx-workbench-ref/npc/tools/run-archbench.py)|+179 / −0|显式选择样本与计时模式，漏程序或超时不能消失|55,80–83,86,112–113,132,142–143,160,174–175|
|[npc/vsrc/dpi/SimMemBridge.sv](../../../../../ysyx-ref/ysyx-workbench-ref/npc/vsrc/dpi/SimMemBridge.sv)|+61 / −0|组合检查和沿上写分离，避免一次请求写两次||

## tests

|路径|增 / 删|设计理由和故障判据|整改位置|
|---|---:|---|---|
|[tests/d4-abi/abi_probe.S](../../../../../ysyx-ref/ysyx-workbench-ref/tests/d4-abi/abi_probe.S)|+41 / −0|用汇编观察调用约定，避免编译器折叠掉实验||
|[tests/d4-abi/callee.c](../../../../../ysyx-ref/ysyx-workbench-ref/tests/d4-abi/callee.c)|+58 / −0|提供递归与尾跳，观察调用链怎样变化||
|[tests/d4-abi/callee.h](../../../../../ysyx-ref/ysyx-workbench-ref/tests/d4-abi/callee.h)|+16 / −0|跨编译单元约定参数，避免声明与定义不匹配||
|[tests/d4-abi/caller.c](../../../../../ysyx-ref/ysyx-workbench-ref/tests/d4-abi/caller.c)|+88 / −0|制造直接和间接调用，独立检查返回结果||
|[tests/d4-abi/check-d4.sh](../../../../../ysyx-ref/ysyx-workbench-ref/tests/d4-abi/check-d4.sh)|+150 / −0|比较目标文件和 ELF 地址，再运行两种优化级别|16|
|[tests/d4-abi/gen-expected-ftrace.py](../../../../../ysyx-ref/ysyx-workbench-ref/tests/d4-abi/gen-expected-ftrace.py)|+177 / −0|提供期望调用关系，避免仅凭返回码判断 ftrace||
|[tests/d4-abi/link.ld](../../../../../ysyx-ref/ysyx-workbench-ref/tests/d4-abi/link.ld)|+27 / −0|固定装载地址和入口，防止符号与镜像脱节||
|[tests/klib-tests/Makefile](../../../../../ysyx-ref/ysyx-workbench-ref/tests/klib-tests/Makefile)|+6 / −0|将同一测试源码交给宿主及客户目标||
|[tests/klib-tests/check-d5.sh](../../../../../ysyx-ref/ysyx-workbench-ref/tests/klib-tests/check-d5.sh)|+150 / −0|核对链接对象并覆盖所有客户程序，禁止遗漏旧挂起项|16|
|[tests/klib-tests/mutate-d5.sh](../../../../../ysyx-ref/ysyx-workbench-ref/tests/klib-tests/mutate-d5.sh)|+158 / −0|逐个注入库错误，确认断言确实执行||
|[tests/klib-tests/src/main.c](../../../../../ysyx-ref/ysyx-workbench-ref/tests/klib-tests/src/main.c)|+266 / −0|测试缓冲区和数值边界，覆盖截断与重叠||

## tools

|路径|增 / 删|设计理由和故障判据|整改位置|
|---|---:|---|---|
|[tools/close-audit.py](../../../../../ysyx-ref/ysyx-workbench-ref/tools/close-audit.py)|+155 / −0|复查归档、脚本结果、产物和日志，阻止陈旧记录通过|1–155|
|[tools/release-cases.json](../../../../../ysyx-ref/ysyx-workbench-ref/tools/release-cases.json)|+91 / −0|冻结任务、配置、用例名和期望状态，等量替换也应失败|1–91|
|[tools/verdict.py](../../../../../ysyx-ref/ysyx-workbench-ref/tools/verdict.py)|+169 / −0|严格拒绝漏项、重复记录、缺日志与伪造的负例|8,53,64,77,97–113,119–123,160|
