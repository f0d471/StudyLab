# D3 到 D8 参考工程验收记录

[专题索引](README.md) · [逐文件变更](reference-changes.md) · [任务总纲](../Todo/D3-D8-参考工程执行总纲.md)

本次对象为 StudyLab 主仓中的 `projects/ysyx-ref/ysyx-workbench-ref`。正式工程独立保留在 `5bbb463`。这里的通过只表示参考实现及所列自动化已经实测。学习者亲手运行、正式仓定稿、板上运行及物理签核分别计。

## 1. 从哪里复查

| 问题 | 机制和实测 | 证据目录或日志 |
| --- | --- | --- |
| D3 两个旧挂起项是否真实执行 | [AM 与 klib](02-isa-and-runtime/02-am-runtime-and-klib/design.md) | `pa2.log`、`restored.log`、`cov.log`、`d3mut.log` |
| D4 目标偏移如何变为 PC，D5 怎样证明链接到自己的库 | [运行库复盘](02-isa-and-runtime/02-am-runtime-and-klib/devlog.md) | `tests/d4-abi/build`、`evidence/d4`、`evidence/d5` |
| D7 如何区分异常返回、尾调用与 Store 写错 | [追踪与差分](01-sim-infra/02-trace-and-difftest/design.md) | `evidence/d7`、`evidence/return` |
| E5/E6 为什么一拍只能消费一次外部输入 | [宿主与外设](01-sim-infra/03-npc-sim-harness-and-devices/design.md) | `evidence/e5`、`evidence/e6`、`evidence/d8-phase-a` |
| D6、D8 T16 的库、路径和实测边界 | [综合和时序](03-core-pipeline/01-rv32e-single-cycle-npc/modules/synthesis-and-ppa.md) | `evidence/d6`、`grid.log` |
| D8 一条指令从译码到停机 | [单周期核与实际波形](03-core-pipeline/01-rv32e-single-cycle-npc/design.md) · [逐编码命中](03-core-pipeline/01-rv32e-single-cycle-npc/modules/decode-hits.md) | `evidence/d8`、`evidence/lanes`、`timing.log` |

## 2. 版本与独立性

- `1824702` 调整调试器职责、指令追踪、MMIO 校验和停止优先级。`bfd08b6` 隔离输入输出并加严失败条件。`35c4533` 加入固定种子、边界、ISA 清单和 GLS 路径修复。
- 在新目录 `/workspace/cache/t17-clean` 展开 `35c4533` 的 Git 归档。重新生成三套 NPC、NEMU 可执行文件、差分构建与共享库、交叉程序、网表和报告。外部六个仓库从各自 HEAD 导出。另行构建的 Capstone、Spike 库按 `libs.sha256` 核对，编译器、PDK、依赖下载缓存随环境提供。没有使用正式工程的源码、镜像或构建目录。
- `3d5a1d3` 和 `7c7ffd4` 更新了 10 个验收相关文件，产品源码没有变化。变异整组与 finish 按更新后的脚本复跑。另取 `7c7ffd4` 的完整归档逐字节比对 446 个文件，变异脚本对应 `checked-mutations.sh`、调度器对应沙箱入口，全部一致。历史 `082441-c760705c` 是旧轮次，不与本次数据合并。
- Verilator 5.052，Yosys 0.52，riscv64-unknown-elf-gcc 14.2.0。构建日志见 Spike 的 `log_file.h:34` 模板参数属性警告，不能宣称全依赖零告警。
- 原始日志按本机缓存保留。`evidence/audit.json` 汇总分项，`audit.sha256` 记录 799 个文件，摘要 `b5396b693681a387637f6255d132d248a32cddc27f13618e43de7d421eabbfec`。新目录、编译时间或工具改变时不要求跨运行摘要相同。

```text
am-kernels 9c433f7cf4b4e05d09543bf7e269b23502d1b2b6
archbench 52034e3c65e973cab0af7d2e6e614e6d4470cf86
fceux-am d5524ba624300869d6c793f01e6632e4dc3066ef
riscv-arch-test 7553ed696e6be51bbd689ca697d22dfd0a89979f
riscv-tests 676cbc7a4e520fca1c3d4dd1b586b2550769e02e
nvboard b5f49b68a85f4a1a185086cbd6532fff3ecda454
```

## 3. 空目录复跑

在 StudyLab 根目录的 PowerShell 执行下列命令。使用已有参考沙箱及六个本地依赖，事先确认平台卷有容纳完整构建和测试数据的空间。新批次换一个目录名。不能复制旧 build 或 evidence 作为种子。调度器按组运行以适应沙箱时限，失败后保留目录供排查。

```powershell
$tag = 't17-recheck'
$out = "projects/ysyx-ref/cache/$tag"
if (Test-Path -LiteralPath $out) { throw "目录已存在 $out" }
New-Item -ItemType Directory -Path $out | Out-Null
$rev = git rev-parse HEAD
if ($LASTEXITCODE) { throw '读取版本失败' }
git archive -o "$out/source.tar" "$($rev):projects/ysyx-ref/ysyx-workbench-ref"
if ($LASTEXITCODE) { throw '源码导出失败' }
Set-Content -Encoding ascii -Path "$out/revision" -Value $rev
foreach ($group in 'bootstrap','software','isa','hardware','e6','bench','circuit','d8','mutations','finish') {
  $cmd = "cd /workspace/ysyx-workbench-ref && bash npc/tests/final-audit-d8.sh /workspace/cache/$tag $group"
  $r = & ../Tools/wsl-sandbox/sandbox.ps1 -Action Run -Project ysyx-ref -Command @('bash','-ec',$cmd) | ConvertFrom-Json
  $r.runId
  if ($null -eq $r.exitCode -or $r.exitCode -ne 0) { $r.stderrTail; throw $group }
  $r.stdoutTail
}
```

`software` 包含会修改临时副本、随后复原的变异，不能与共享同一 klib 目录的构建并行。`bench` 只为 104.malloc 和 202.llama2 打包所需的 test 输入，原始数据集不变。`finish` 交替执行 minirv、RV32E、minirv，然后触碰副本中公共头文件，要求重建并重新锁步。最终执行 `sha256sum -c audit.sha256` 可核对单批内容。清单字段按任务、profile、用例名和状态排序再求摘要；修改测试范围时先审查用例差异，不能用一轮输出自动更新期望。

## 4. 分组结果

PA1 29 通过。D3 原始 PA2 与变异恢复后均为 42 通过、0 失败、0 遗留，其中 35 个正例和 wrong 的预期失败共同占 36 个程序。静态 42/46，实际运行 41/46，补边界程序后 46/46。lb 被编译出来却没走到，slti、ori、slt、mulhsu 在这批程序未生成。E4 T5–T9 兼容回归包含三个预期失败，没有重做交互验收。

| 文件，相对 evidence | 通过 | 预期失败 | 跳过 | 失败 |
| --- | ---: | ---: | ---: | ---: |
| `d4/results.jsonl` | 5 | 3 | 0 | 0 |
| `d5/isa-suites.jsonl` | 94 | 0 | 2107 | 0 |
| `d5/results.jsonl` | 42 | 1 | 0 | 0 |
| `d6/results.jsonl` | 6 | 0 | 0 | 0 |
| `d7/results.jsonl` | 47 | 4 | 0 | 0 |
| `d8/isa-suites-rv32e.jsonl` | 75 | 0 | 2126 | 0 |
| `d8/results.jsonl` | 51 | 16 | 0 | 0 |
| `d8-phase-a/results.jsonl` | 8 | 5 | 0 | 0 |
| `e5/results.jsonl` | 8 | 13 | 0 | 0 |
| `e6/bench-results.jsonl` | 8 | 0 | 0 | 0 |
| `e6/results.jsonl` | 44 | 6 | 0 | 0 |
| `e6/riscv-tests-minirv.jsonl` | 38 | 0 | 2163 | 0 |
| `d8/mutations/results.jsonl` | 1 | 20 | 0 | 0 |

三个 2,201 项的外部清单按目标分开。RV32E 的 75 项由 rv32ui 的 38 项与 rv32e_m/E 的 37 项构成。fence_i 和 ma_data 分别涉及额外的指令同步语义和跨对齐访问，不把目标外输入算成通过。minirv 的 38 项经翻译后运行，不能推导为原生 38 种硬件指令。D7 中 35 个正常 cpu-tests 另对 Spike 运行。以上分母有交集，禁止相加包装成独立测试数。

### 4.1 附加检查

`contracts` 共 40 项，覆盖输入边界、错误配置、调试观察不变性及空结果、缺项、重复、缺日志、伪造成功与恢复。整核随机指令流使用以下固定输入。每行比较数等于退休数，MMIO 跳过为零。这些直线流不能替代定向分支和设备测试。

| 种子 | 比较 | Store 检查 |
| ---: | ---: | ---: |
| 7 | 2355 | 307 |
| 42 | 2371 | 273 |
| 2607 | 2365 | 295 |
| 12648430 | 2351 | 285 |

D3、D5、D7、E5 分别检出 8、6、5、9 项。D8 在修正 V03a 后完整复跑得到下表。rc 是各检查脚本登记的结果，V07、V09、V11 的 1 为组合判据，不能当成每个客户的原始退出码。V12 一行内部另有三种结构破坏。

| 编号与场景 | rc | 实际观察 |
| --- | ---: | --- |
| `v01a_allow_x0_write` | 4 | NPC: DIFFTEST FAIL at pc = 0x80000038 (illegal register write (x0 or high register)) |
| `v01b_write_during_reset` | 3 | NPC ERROR: memory write occurred during reset! |
| `v02a_drop_x16_bit4_check` | 3 | mutant let x16 slip past pc=0x80000000 (clean caught cause=2) |
| `v02b_overreject_imm_bit4` | 3 | NPC: FAULT cause=2 (illegal_or_ecall) at pc = 0x80000014 (illegal_or_ecall addr=0x80000014 inst=0xabe30313) |
| `v03a_addi_plus1` | 4 | NPC: DIFFTEST FAIL at pc = 0x80000008 |
| `v03b_slt_sltu_swap` | 4 | NPC: DIFFTEST FAIL at pc = 0x80000068 (GPR x5 mismatch at pc=0x80000068 inst=0x32293 DUT=0x0 REF=0x1) |
| `v03c_sra_to_srl` | 4 | NPC: DIFFTEST FAIL at pc = 0x80000104 |
| `v04a_jalr_no_clear_bit0` | 3 | NPC: FAULT cause=3 (target_misalign) at pc = 0x80000268 (target_misalign addr=0x80000275 inst=0x282e7) |
| `v04b_branch_pc_plus4_base` | 4 | NPC: DIFFTEST FAIL at pc = 0x800001e4 |
| `v05a_lb_zero_extend` | 4 | NPC: DIFFTEST FAIL at pc = 0x800002a4 |
| `v05b_flip_store_wmask` | 4 | NPC: DIFFTEST FAIL at pc = 0x8000030c |
| `v06a_swallow_oob_load_x0` | 3 | mutant swallowed OOB load to x0 (clean caught cause=5) |
| `v06b_fault_writes_rd` | 4 | clean POST_FAULT_T1=0x00000055 preserved; mutant triggered terminal invariant |
| `v07_dup_mmio_uart_write` | 1 | caught by tx count & byte hash: clean=uart_writes=96 mut=uart_writes=192 |
| `v08a_dropped_store_ram` | 4 | NPC: DIFFTEST FAIL at pc = 0x8000000c |
| `v08b_off_by_one_pc_sample` | 4 | NPC: DIFFTEST FAIL at pc = 0x80000000 |
| `v09_master_verdict_red_and_restore` | 1 | red_rc=1 green_rc=0 wrong_rc=1 |
| `v10a_wrong_regcpy_dir` | 2 | NPC ERROR: REF regcpy round-trip corrupted RV32E high-register sentinel |
| `v10b_missing_ref_so_rejected` | 2 | missing .so rejected rc=2 |
| `v11_invariance_and_side_eff_mut` | 1 | clean 5-way OK; mutated itrace polluted polls (uart_polls=240 vs uart_polls=28, rc_on=3, digest commit=0xb6120a77ab6eb76e vs commit=0x9040565539de57fd) |
| `v12_synth_boundary_3_muts` | 0 | clean 512 FFs + 3 mutations caught |

## 5. 负载和对照

下列 9 组 RV32E 样本在原性能运行后，重新插入参数并核对 bin 哈希，重新审计 ELF，再用同一参数对 NEMU 运行。比较列加设备列应等于 RV32E 退休数。最后一列是比较中额外做写后检查的次数。周期模式假设 100 MHz。

| 程序 | 数据 | minirv 退休 | RV32E 退休 | 比较 | 设备 | Store |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 000.hello | test | 285,076 | 14,103 | 13683 | 420 | 1493 |
| 102.queen | test | 1,733,078 | 101,040 | 100550 | 490 | 13989 |
| 104.malloc | test | 2,824,067 | 139,735 | 139219 | 516 | 38205 |
| 105.bf | test | 4,930,600 | 259,759 | 259309 | 450 | 67994 |
| 106.qsort | test | 2,622,432 | 112,220 | 111788 | 432 | 3907 |
| 202.llama2 | test | 60,815,495 | 2,846,816 | 2846369 | 447 | 101192 |
| 000.hello | train | 380,766 | 19,948 | 19386 | 562 | 1901 |
| 102.queen | train | 89,252,821 | 6,357,680 | 6357030 | 650 | 1001099 |
| 106.qsort | train | 216,783,031 | 9,818,334 | 9817744 | 590 | 309191 |

上游共 21 个目录。另 15 项未纳入本次选定工作负载，未作兼容性判决，包括 100.blockchain、101.igemm、103.dinic、107.stream、108.ntt、200.genann、201.jpeg、203.rsa、204.hypergraph、300.bzip3、301.gsim、302.lua、303.cproc、304.mp3、305.h264。三个 train 样本的倒数模型时间几何均值分别为 minirv host 4.61、周期 100 MHz 5.14、周期 1 GHz 56.65，RV32E 周期 100 MHz 92.95。host 表示程序看到的计时源，分数仍使用模型时间。test 只查功能。缩减轮次与仿真计时结果不能充当正式跑分。

## 6. 沙箱记录

以下标识统一加前缀 `studylab-ysyx-ref-20261220T`。分组从同一临时源码树构建和执行。日志与哈希分开保留，不提交第三方库、测试数据、编译物和大波形。

| 批次 | 标识 |
| --- | --- |
| 软件、E4/E5、E6/Phase A、D6/双配置扫描 | `104621-72e9aab9`、`105223-f635c452`、`105245-d4948e3b`、`105426-2f144eb5` |
| D5 外部测试、D8 Phase B 与 E6 基准所在批次 | `133753-e67c3a13`、`133753-13b62947`、`133753-2d0e61d7`，其中 minirv 清单在 E6 主组完成 |
| 变异首轮 / 复跑 | `133830-aa8d1628` / `134916-342e419d` |
| 补验 | 返回地址 `134220-dac7877d`、站点 `134432-ded892d0`、锁步 `134701-85db3452`、真实波形和随机 `134706-ff67c3ca`、通道 `134929-d6fb0a45` |
| 终验 | `135119-dd300751` 发现导出的重放脚本漏设 BENCH_HOME，`7c7ffd4` 补齐后 `135325-3ccbb66a` 整组通过 |
| 归档与工具 | `135830-8e03fe46` 逐字节比对及清单复查，`135907-3a819c03` 检查 Bash、Python 语法与外部版本 |

## 7. 独立补验 · 原生对照和计时窗口

这是单独的补验，不计入前述 799 个文件。`140011-e787701b` 的完整 am-tests 在 3,004 条编码中检出 6 条 CSR 和一条 mret。多功能入口同时引用中断和虚存分支，即便传 t 也不能让这些编码从 ELF 消失。保留 `evidence/supplement/amtest.audit`。`140301-b6ca04c9` 在临时副本中保留原 `CASE('t', rtc_test, IOE)`，排除其余 CASE，重新链接并执行原有 ELF 审计。没有放宽白名单或修改上游源码。

三项原生程序按上游默认迭代、MicroBench 使用 test 输入，均给出 PASS。RV32E 为缩减轮次，只比较自检结果。下表为额外锁步结果。

| RV32E 程序 | 参考执行 | 设备同步 | Store 检查 | 终点 |
| --- | ---: | ---: | ---: | --- |
| Dhrystone 1,000 轮 | 496686 | 482 | 74578 | PASS、GOOD |
| CoreMark 2 轮 | 1601452 | 918 | 53918 | PASS、GOOD |
| MicroBench test | 529453 | 1092 | 51482 | PASS、GOOD |
| rtc_test | 1974806 | 25194 | 116272 | 10 kHz 模型，200 万周期主动停止，rc=124，最后输出 199 秒 |

在参考沙箱内进入本批次的导出根目录，设置本地变量后执行。该脚本不会更新 T17 的 progress 或基线，输出另存 `evidence/supplement-timer`。

```bash
export YSYX_HOME="$PWD" AM_HOME="$PWD/abstract-machine" NEMU_HOME="$PWD/nemu"
export NPC_HOME="$PWD/npc" EVIDENCE_ROOT="$PWD/evidence"
set -euo pipefail
out="$EVIDENCE_ROOT/supplement-timer"
mkdir -p "$out"
export SDL_AUDIODRIVER=dummy SDL_VIDEODRIVER=dummy
tmp=$(mktemp -d)
tar -cf - --exclude=build -C am-kernels benchmarks tests/am-tests | tar xf - -C "$tmp"
cd "$tmp"
for app in dhrystone coremark microbench;do
  make -s -C benchmarks/$app ARCH=native image >"$out/$app.build" 2>&1
  mainargs=test timeout 90 "benchmarks/$app/build/$app-native.elf" >"$out/$app.native" 2>&1
  grep PASS "$out/$app.native"
done
sed -i -E 's/#define NUMBER_OF_RUNS[[:space:]]+500000/#define NUMBER_OF_RUNS 1000/' benchmarks/dhrystone/dry.c
sed -i 's/#define ITERATIONS 1000/#define ITERATIONS 2/' benchmarks/coremark/include/core_portme.h
for app in dhrystone coremark microbench amtest;do
  dir="benchmarks/$app"
  arg=test
  limit=50000000
  hz=100000000
  want=0
  if [[ $app == amtest ]];then
    dir=tests/am-tests
    sed -i "/^[[:space:]]*CASE(/ { /CASE('t', rtc_test, IOE)/!d; }" "$dir/src/main.c"
    grep -q "CASE('t', rtc_test, IOE)" "$dir/src/main.c"
    arg=t
    limit=2000000
    hz=10000
    want=124
  fi
  make -s -C "$dir" ARCH=riscv32e-npc mainargs="$arg" insert-arg >"$out/$app.build-rve" 2>&1
  base="$dir/build/$app-riscv32e-npc"
  python3 "$NPC_HOME/tools/audit-rv32e-elf.py" "$base.elf" >"$out/$app.audit"
  sha256sum "$base.bin"
  rc=0
  "$NPC_HOME/build/riscv32e-npc/bin/npc-sim" --profile=riscv32e-npc --img="$base.bin" \
    --uart-always-ready --clock-mode=cycle --freq-hz="$hz" --max-cycles="$limit" \
    --uart-out="$out/$app.uart" --ref-mode=nemu --ref-so="$NEMU_HOME/build-so/riscv32-nemu-interpreter-so" \
    >"$out/$app.log" 2>&1 || rc=$?
  test "$rc" = "$want"
  grep DIFFTEST: "$out/$app.log"
  if [[ $app == amtest ]];then
    grep -q '(1 second)' "$out/$app.uart"
    grep -q '(2 seconds)' "$out/$app.uart"
    tail -1 "$out/$app.uart"
  else
    grep PASS "$out/$app.uart"
    grep 'HIT GOOD TRAP' "$out/$app.log"
  fi
done
```
