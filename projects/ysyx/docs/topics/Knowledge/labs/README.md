# labs：实验源码与判据

每个实验目录服务一篇教程或一篇 fundamentals，路径一一对应：

```text
tutorials/E/04-仿真与验证/01-电路怎样在计算机中运行.md
labs/E/04-仿真与验证/01-电路怎样在计算机中运行/

fundamentals/01-数字电路仿真/02-Verilator模型与eval.md
labs/fundamentals/01-数字电路仿真/02-Verilator模型与eval/
```

## 实验目录里有什么

1. **实验源码**（`.v` `.sv` `.c` `.cpp` `.h` `Makefile`）：为讲解写的演示代码，正文贴出的版本与这里逐字一致。它们不是讲义作业的答案，不进 ysyx-workbench。
2. **check.sh** 从本篇目录构建示例并核对关键观察。每篇的通过项按本地脚本计数，某些条目还包含一整组向量。
3. **mutate.sh** 在隔离副本里引入改动，确认原本通过的实验能报错。部分脚本比对具体失败项，另一些只查非零退出。原样对照有的计入 OK，有的单列。参见[逐篇记录](验证记录.md)。
4. **build/**：check.sh 与 mutate.sh 的产物，重新运行可能清空或覆盖本篇产物，被 .gitignore 挡住。两个脚本共用它，不要同时跑。

学员在 ysyx-workbench 里做的实验，代码留在主工程，这里只放一份 `.md` 记录，例如 [E/04-仿真与验证/00-环境四查.md](E/04-仿真与验证/00-环境四查.md)。记录写清输入、命令、预期、实际结果与限制。

## 怎么跑

从 Workspace 根目录执行，以第 01 章为例：

```powershell
& .\Tools\wsl-sandbox\sandbox.ps1 -Action Run -Project ysyx -Command @('bash', '-lc', "cd '/workspace/docs/topics/Knowledge/labs/E/04-仿真与验证/01-电路怎样在计算机中运行' && bash check.sh && bash mutate.sh")
```

沙箱 Run 任务里 `/workspace` 就是 `projects/ysyx`，每次运行的完整标准输出与错误日志会自动写入 `StudyLab/logs/ysyx/*.stdout.log`。请先切换到选中实验的目录。两个脚本共用本篇 build，依次运行。各篇定稿状态与实验基线统一登记在 [tutorials README](../tutorials/README.md)、[fundamentals README](../fundamentals/README.md) 与[项目 README](../../../../README.md) 当前进度节，本页不重复维护第二份基线表。

## 规则

1. 判据要能注错见红：故意改坏一处，判据必须失败。
2. 讲义判据含糊的地方（如"观察输出"）落成机器可查的具体条件，转化过程写在 check.sh 的注释或记录开头。
3. 失败与否定结论照记，不删除，它们是回归网的一部分。
4. 原始日志在 StudyLab/logs/ysyx/ 或项目 cache/，记录里引用位置，不整段粘贴。
5. 判据有变化的提交，同步更新[项目 README](../../../../README.md) 当前进度节及对应目录 README 的状态栏。
