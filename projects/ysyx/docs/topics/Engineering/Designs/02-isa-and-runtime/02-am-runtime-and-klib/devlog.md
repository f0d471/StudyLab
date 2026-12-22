# D5 研发纪实 • 追回工作分支，验证运行库

[设计与运行地址图](design.md) · [D5 任务单](../../../Todo/D5-AM与klib.md) · [参考工程历史验收](../../reference-validation.md)

## 一、仓库与交付边界

2026-12-23 本地定稿。正式工作台从 `5bbb463` 到 `10018bf`，独立 am-kernels 从 `9c433f7` 到 `a8612c9`。前者变更 12 个文件，+493/−31，含恢复测试仓的邮件补丁；后者 2 个文件，+77/−1，不能重复计作两份实现。StudyLab `218ca5c` 保留本专题原有的 D4、D5 和后续 freestanding 垫片参考初稿。D4 样例和 NPC 工程的参考结果没有转为正式成果。

验收目标由三个可独立失败的问题组成。镜像是否从正确入口运行到预期出口？最终 ELF 究竟调用了谁？当一次运行没有按合同结束，汇总能否拒绝它？课程测试、定向反例和故障注入分别回答不同部分。

## 二、从初始框架追到两个暂缓项

1. `am-kernels/tests/cpu-tests/Makefile:10–28` 扫描 tests 下的 C 文件。原来有 36 份，新增 memtest 后应有 37 份。每个目标内部用 if 捕获子 make 返回值，写入 .result，最后才判断全局结果。这个结构允许收集全部失败，也让末尾一条坏管道足以掩盖所有错误。
2. `abstract-machine/scripts/isa/riscv.mk:1–7` 决定交叉前缀和 freestanding 条件，`scripts/riscv32-nemu.mk:1–6` 追加 RV32 参数。只改编译器前缀无法保证库归档已更新。验收直接从空目录构建 AM、klib 和客户程序。
3. `am/src/riscv/nemu/start.S` 设栈并调用 `_trm_init`。`am/src/platform/nemu/trm.c` 把 main 的结果交给 halt。观察 `dummy` 时应先查 ELF 入口和首字，再对照 PC，不能先假定运行的是刚才修改过的程序。
4. `string` 需要字符串和内存契约，`hello-str` 先格式化再调用 strcmp。若两者都用自写 strcmp 判断输出，错误实现可能互相掩盖。正式宿主夹具用单独的字节循环核对结果，并将完全相同的输入分别编译到 libc 和自写实现。

## 三、设计决策

**ADR-01　保留一套格式解析。** 六个输出入口共享 format，差别在参数表和 emit 目的地。有界输出即使停止写入也要继续解析剩余参数，提前 return 会把应写长度误报为实际写入长度。暂不为后续负载引入 64 位除法和字段宽度状态机。

**ADR-02　分离日常构建与严格判定。** 日常仍用课程 Makefile。外部工具核对固定清单、ELF 与 bin、宿主返回码、停机类型以及 wrong 的 PC。若把所有逻辑都塞进 Makefile，编译失败和预期 BAD 仍容易混在同一个 shell 状态里。

**ADR-03　保留课程追踪器。** 根 Makefile 标注不修改。NEMU 在 compile、run、gdb 三个调用点共享返回检查。发现异常就停止，不能猜测使用者原先在哪个分支，也不能用 hard reset 清掉暂存区。该检查防止误继续，不能保证外部终止或锁冲突绝不发生。

**ADR-04　保留 am-kernels 独立历史。** 本地提交还没有出现在上游。工作台保存 `tools/am-kernels-d5.patch`，可在固定上游基线上重放。验收用另一个空目录恢复，逐文件比较（排除 .git），内容一致。Git am 重建的提交时间可能不同，判据是文件内容。

## 四、时间线与可重放证据

| 时间（本地） | 动作 | 可查证结果 |
| --- | --- | --- |
| 12 月 20 日 | D3 收尾 | 33 个正常，wrong 预期 BAD，两个字符串程序暂缓 |
| 12 月 21 日 | 学员推进字符串及 AM 构建 | 21:15:25 起工作分支未恢复，见下节 |
| 12 月 22 日 | 学员完成格式化和全量运行 | `cache/d5-lesson6/out-full2.txt` 有 36 PASS 和 wrong FAIL，原始日志保持原样 |
| 12 月 23 日 | 恢复工作区与分阶段提交 | `fdcc240` 追踪保护，`fee7d53` AM/klib，`a8612c9` 独立测试仓 |
| 同日 | 第二套 ISA 输入触发 FENCE | `5c54018` 加基础编码，`10018bf` 固定测试与恢复材料 |

下表为 ysyx 沙箱批次。完整 ID 用 `studylab-ysyx-` 加表中编号，时间部分为 UTC。原始记录在 StudyLab/logs/ysyx，详细分项在本机 `projects/ysyx/cache/d5-close/`。本机缓存不随克隆分发，持久化的常规验收入口见工作台 `tools/README.md`。

| 批次 | 用途 | 结果 |
| --- | --- | --- |
| 20261222T160650-1c59dabb | 独立卷上构建试跑 | 全部镜像可生成 |
| 20261222T161040-87ddc872 | 首轮严格检查 | 重复日志触发拒绝，修正输出通道 |
| 20261222T161224-c53dd462 | 初次 ISA 扫描 | fence-01 在 0x800001a8 ABORT，保留 first-fence.log |
| 20261222T161228-25f088fb | 试跑分支恢复 | 37 项判定通过，试验仓有未跟踪文件，普通 switch 拒绝覆盖，改为只恢复隔离仓引用和索引 |
| 20261222T161400-967faac4 | 新目录重建 ISA 输入 | 47 + 47 项通过，isa.log 含各镜像摘要 |
| 20261222T161534-d9ac2a27 | 邮件补丁试还原 | Windows 归档 CRLF 与 Git blob LF 不同，统一用 git -c core.autocrlf=false archive |
| 20261222T161606-cec56cca | 首次变异检查 | 等价写入未被检出，保留 first-mut.log |
| 20261222T161733-f4c09326 | 最终归档，从空目录重放补丁、编译、执行、变异、恢复 | report.log 末行 ALL PASS，trace-test.log 末行 guard PASS |
| 20261222T161928-1f1a18b8 | 再建空目录跑课程 make run | daily.log、score.log、negative.log，验证追踪与汇总 |

最终运行从两个仓的 Git 归档展开，独立初始化临时 Git 仓，生成 Kconfig 与 NEMU，再建库和镜像。复用输入为正式配置和 Capstone 头文件、libcapstone.so.5，未复用旧 NEMU 或 AM 目标文件。GCC 15.2.0，riscv64-unknown-elf-gcc 14.2.0，配置与共享库摘要见 report.log。ISA 批次使用同一生产代码，随后工作台提交只增加验收工具、补丁和说明。

## 五、排障记录

### 追踪分支为何会留下来

现场是 `master=5bbb463`、`tracer-ysyx=0664fa3`，HEAD 指向后者。相对 tracer 看到两项 MM，相对 master 却有四个工作文件。以 stdio.c 为例，HEAD 的 blob 为 `f5a84e3`，索引为 `72eca2e`，工作文件为 `9b515e3`。中间一份正好与早期追踪提交 `14441b7` 的内容一致。只取暂存区会丢失后面的格式化实现，只看相对 tracer 的 diff 又会漏掉两个 mk。

| 12 月 21 日 reflog | 现场含义 |
| --- | --- |
| 21:15:13 → 21:15:16 | cc532a4 完成 run 追踪，成功回到 master |
| 21:15:22 → 21:15:25 | 从 master 分离，转向 tracer，写入编译追踪 14441b7 |
| 21:15:27 → 21:15:31 | 下一次从 tracer 分离，又回到 14441b7 的 tracer，继续产生 4cbb32e。中间没有回到 5bbb463 或 master 的记录 |

根 Makefile 用 flock 串行进入 .git_commit，保存 index，临时切换到 tracer，git add 和 commit 后软切回 WORK_REF，最后恢复 index。返回命令有忽略错误的前缀。只要某次返回没成功，下一次 make 就可能读取 tracer 作为 WORK_BRANCH，后续每次“正常返回”仍然是 tracer。恢复索引并不改变 HEAD，故可同时出现已暂存和未暂存差异。

在一次性仓库只让返回阶段的 `git checkout --detach` 失败。旧入口第二次调用后仍停在 tracer；新入口在已处于 tracer 时拒绝新增提交，正常进入后再注入同一失败，Makefile:37 显示 Error 1 (ignored)，随后 NEMU 外层返回非零。正常对照通过。历史记录没有保存首次失败命令的 stderr，锁竞争、进程中止等具体诱因无法唯一反推。不能把其他时刻的 index.lock 直接算作本次原因。

恢复前备份两个仓的引用、reflog、索引、补丁和改动文件。核对 master 与 tracer 两个提交号，保留工作文件，仅把 HEAD 接回 master 并重建四个路径的索引，逐字节比对相对 master 的差异后才编辑和提交。正式 tracer 仍为 `0664fa3`。日常回归额外预置一项暂存内容，经 75 次追踪，HEAD、分支和 `git write-tree` 均不变，树为 `476d22d39b78a614121635ea6a57936daa439393`。

### 四个容易误过的判据

- 原汇总 `grep -q` 会吞掉管道左侧输出。去掉 -q 后把 wrong 的程序体放进 add，内层 BAD、外层 make 非零。wrong 单独仍需外部工具，不能靠过滤名字判定。
- 未指定日志路径时，NEMU 的 log_fp 与控制台同为 stdout，一次 GOOD 出现两次。严格入口改用 `-l /dev/null`，另一次覆盖采样单独保留 ITRACE。没有放宽单一终态要求。
- 直接写 `-2147483648` 先确定正整数字面量的类型，再一元取负，传给 %d 可能与 va_arg(int) 不匹配。改用 limits.h 中的 INT_MIN，缓存原始夹具保留，复验副本同步修正。查找字符用同一数组作期望，避免依赖相同字符串常量被合并。
- 将 `written+1 < limit` 改成 `written+1 <= limit` 时，临时写入最后一格随后被 NUL 覆盖，最终字节不变。该项不计检出。改为 `written <= limit` 破坏尾哨兵，固定输入才稳定失败。

## 六、双仓差异与正式验收

| 方面 | 正式工程 | 参考工程与判断 |
| --- | --- | --- |
| 工具链 | 显式裸机前缀，命令行可覆盖 | 参考优先裸机再探测 Linux 前缀。当前固定环境优先复现 |
| 复制方向 | uintptr_t 比较平坦地址 | 参考直接比较两个指针，跨对象时不能给出通用 C 保证。未改参考仓 |
| 格式输出 | emit_fn 与上下文，支持文本、%%、%s、%d | 参考还有宽度、标志、精度、长度修饰和 64 位除法。当前没有对应负载，不提前合入 |
| 基础 FENCE | fm=0、标准零寄存器字段 | 与参考覆盖范围一致。单核顺序模型不证明多核排序 |
| 运行环境 | RV32IM NEMU 与宿主夹具 | 参考还支持 minirv、RV32E 和 ramdisk，留给相应里程碑 |

| 任务 | 正证据 | 反例或边界 |
| --- | --- | --- |
| T0 | dummy.elf.txt、反汇编、裸镜像逐字节重建 | 替换 add.bin、保留原 ELF 被拒绝 |
| T1 | dummy GOOD/0、wrong BAD/1，同一 PC 0x80000030 | 七个判据负例，另有真实自跳超时 124、三种非法指令 |
| T2 | riscv-tests-am `676cbc7` 47 项，riscv-arch-test-am `7553ed6` 47 项 | 256 + 1945 个源条目。只取 rv32ui、rv32um 与 rv32i_m/I、M，排除 fence_i 的自修改代码，另测 0x0000100f 拒绝执行 |
| T3 | 宿主与自写实现逐字节核对，string 1476 条 | 漏 NUL、错误补零分别检出 |
| T4 | 长度 0…8，源和目标在八字节窗口内枚举，前后哨兵，memmove 与 memcpy 各 285 组 | 颠倒方向被检出，独立数组另由 memtest 覆盖 |
| T5 | hello-str 1329 条，修订 klibreal GOOD，容量 0…8，INT_MIN 和返回值 | 破坏 NUL、返回长度、尾界共 3 项检出，宿主未知格式 halt(1) |
| T6 | libc 与 klib 分开编译，memtest.map 与 jal 指向真实实现 | 六个 klib 故障逐一命中特定检查行，恢复后两套均过 |
| T7 | 原始 35 GOOD + wrong BAD，新增 memtest GOOD（4281 条），37 项共 86625 条动态指令 | 无 DEFERRED。替换 add 的 ELF 和 bin 后，运行 BAD 也令严格汇总失败 |
| T8 | SDB 17 正例、10 非法表达式、100 个固定随机输入、监视点池与单步。edge 原 78 项检查、420 条动态指令 | x0、LB、SRA、DIV、MULHSU 分别在末三位 024、3d4、2cc、7b0、68c 报 BAD。JALR 第 262 步后 PC 由 0x80000570 错为 0x80000571，恢复后复验 |

37 份 ELF 和对应轨迹各观察到 42 个有效模式，轨迹缺 lb、slti、ori、mulhsu 和 fence。edge 覆盖原 46，单独 FENCE 程序补齐第 47 个。模式命中只说明至少执行一次，不能替代全输入语义证明。ISA 套件通过按客户程序自身判据与 GOOD TRAP 计，没有宣称官方架构认证。

D5 的工程结论限于上述输入、构建和运行环境。学员的知识检验独立登记，D7 的 trace、独立 REF 与首次分歧诊断仍按其任务单推进。
