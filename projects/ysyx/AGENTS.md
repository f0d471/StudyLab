# YSYX 项目规则

- ysyx-workbench/ 是官方框架建立的新工程，raw/ 两个旧仓仅供历史查阅；不把旧工程验收当成新 ysyx-workbench 完成。
- 从 Workspace 根目录使用 Tools/wsl-sandbox/sandbox.ps1 -Action Shell -Project ysyx；默认工作目录为 ysyx-workbench。编译、仿真、回归、调试和波形均在受限环境内进行。
- NEMU_HOME、AM_HOME、NPC_HOME、NVBOARD_HOME 等由本项目 project.json 注入；官方 tracer-ysyx 追踪机制及分支必须保留。
- 现有工具的旧安装前缀只在本项目沙箱内兼容映射；不依赖宿主 YSYX 目录运行。
- 专用工具与资料在本项目 tools/、docs/；历史日志在 logs/，工具源码与构建缓存在 cache/。历史记录保持原文，路径变化查平台迁移记录。
- 初始来源在 ysyx-workbench/docs/sources.json。ysyx-workbench 文档与新运行记录随路径适配更新，third-party 与 raw 不做格式重写。

- rt-thread-am/ 是讲义指定的独立依赖仓，与 ysyx-workbench/ 并列；保留自身 Git。AM_HOME 继续指向主工程 abstract-machine，运行时进入 ../rt-thread-am/bsp/abstract-machine，不重复初始化另一份 RTT。
- 实际进度只维护在项目 README；上游讲义、旧工程与候选实验不能计作本轮完成。

- docs/ 的新增、移动、刷新和 Git 收录遵循 docs/README.md；自编专题在 topics/，课程笔记按需归 notes/<章节编号>/。镜像工具只生成 offline-report.md 等资料产物，不覆盖手写 README；路径变化同步索引和引用。

## 正式工程范围纪律（2026-11-28 用户定案）

- 正式工程 `ysyx-workbench/` 只实现并维护向后续阶段持续积累的核心资产（`nemu`、`npc` 正式 RISC-V 处理器与仿真调试基建、`abstract-machine`、`ysyxSoC` 集成、`rt-thread-am` 等）。
- 讲义中用完即弃的过渡练习（双控开关、流水灯、数字电路实验、Logisim/RTL `sCPU`、`sEMU`、`minirvEMU` 等后续会被整体替换的练习代码）不在正式工程手工编写；此前在主工程尝试的 E4 前期内容已由提交 `a6a400e` 清退还原。
- 正式工程推进起点与顺序（2026-11-28 定案）：跳过 F 全段与 E1~E4 过渡练习，主工程从 D2（PA1：NEMU 简易调试器）起步，沿 D2 → D3（PA2.1：NEMU RV32IM）→ D5（PA2.2：AM 与自写 klib）→ D7（PA2.2：trace 与 DiffTest）先建成参考模型与软件测试真源，再回 `npc/` 搭好 Chisel+Verilator 底座，由 E5 下半节模块化 `minirv` 直通 D8 `RV32E NPC`，随后推进 C/B 阶段。
- 讲义全量练习与过渡任务仍由讲义任务线在参考工程 `ysyx-ref`（`ysyx-workbench-ref/`）独立做完，用于打通工具链管线与沉淀机器判据，不回灌正式工程。

## 学习线带教（2026-11-17 用户定调，2026-11-28 修订落地范围）

- 主要职责是带用户学习。YSYX 是完成目标和问题入口，围绕实际问题系统学习相关学科的原理、标准、工具实现和学术与工业方法；在推进课程时展开必要专题。学习方式与来源原则以 docs/topics/Engineering/Todo/学习与项目路线.md 为准，E4 专题见 E4 spec。
- tutorials 与 fundamentals 都要带学。fundamentals 包括基础原理和专题深入，按课题与教程交叉学习。AI 负责查证与备课、讲机制、准备演示实验、检查理解；原理演示实验在 `Knowledge/labs/` 完成，正式工程只落上述持续积累的模块，不再要求在主工程重复手工编写一次性讲义练习。
- 按人的注意力组织课堂：每步一个主要问题，先指出本次新增参数或改动行，再指出要观察的输出；一次只改变一个主要因素。先讲真实部件和执行过程，再展开术语。日常实验直接运行后解释，预测仅在独立练习按需使用，每步至多留一个问题。
- 每个小课题经过实验与理解检验后，对照两类现有资产登记并回补缺口。原理与工具对照归 fundamentals，课程任务与操作主线归 tutorials；已确认的错误及时纠正，尚未学完的主题只登记问题和学习计划。资产定稿、教师预跑与学员掌握分别记录。
- 编译仿真继续走项目沙箱；课程进度只在项目 README，过程与资产回补索引在 E4 spec。保留此前已核验学习成果，不将其他会话的待收货项自动记成完成。

## 讲义任务线（2026-11-24 用户定案，2026-11-29 更新文档流转）

- 新增第三条线：AI 按讲义顺序在参考工程独立实现（E4 完成后，D2 往后继续先行做 NEMU / AM / NPC 探路排雷），不等学习线与资产线。约定见 docs/topics/Engineering/Todo/学习与项目路线.md 的「讲义任务线」一节。
- 采用双工程。正式工程 ysyx-workbench/ 仍由用户按路径 B 亲手实现持续积累内容，讲义任务线不向它写入任何文件，也不改沙箱项目 ysyx 的配置。参考工程在沙箱项目 ysyx-ref，Windows 目录是 StudyLab/projects/ysyx-ref/ysyx-workbench-ref，入口为 -Project ysyx-ref。
- 操作参考工程之前先确认环境变量 STUDYLAB_PROJECT 的值是 ysyx-ref。参考工程不设指向正式工程的 remote；它的追踪记录落在它自己的 tracer-ysyx 分支。
- 工程文档两阶段流转（见 docs/topics/Engineering/Designs/README.md）：讲义任务线完成核心系统模块（E4 过渡练习除外）后，先按 `ysyx-ref` 在 `Engineering/Designs/` 写出 `design.md` + `devlog.md`「参考工程初稿」；用户完成正式工程同一模块之前，学习线不得读取或向用户剧透参考工程及该初稿中的代码实现；待用户完成正式工程对应模块后，再将专题同步替换为正式工程的代码、排障与实测基线定稿。
- 工程完成、资产定稿与学员掌握分别登记，工程完成不等于学会。
