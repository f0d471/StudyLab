# topics：YSYX 知识体系与工程研发文档

围绕 YSYX 课题构建完整学科知识体系与专业工程文档的记录区。每进入新阶段先在 [Engineering/Todo/](Engineering/Todo/) 立项，协调资产线、学习线与任务线三方工作；整体推进规则见[总路线](Engineering/Todo/学习与项目路线.md)。

## 两棵树

| 目录 | 回答的问题 | 读者 |
| --- | --- | --- |
| [Knowledge/](Knowledge/) | 通用完备知识体系：主线教程（`tutorials/`）、基础与完备手册库（`fundamentals/`，汲取官方规范与工具手册重组）、演示实验（`labs/`） | 系统学习该领域原理与规范的读者；支撑学习线带学并接受实战审视反补 |
| [Engineering/](Engineering/) | 本项目工程架构与研发档案：全局活架构（`Architecture.md`）、跨线阶段立项（`Todo/`）、核心技术设计与完整研发纪实（`Designs/` 下的 `design.md` + `devlog.md`）、未决缺陷（`Bugs/`） | 外部技术读者 / 面试官（看懂系统设计与软硬对偶实现）及深度工程溯源 |

两棵树的边界：`Knowledge/` 沉淀不绑定某次代码改动的客观学科知识与原资料全景；`Engineering/` 直接锚定真实工程代码，既讲透本系统的技术设计与工业对标取舍，又完整留存立项、调研、方案博弈、实施排障与量化基线。

## 与其他位置的关系

- 实际课程进度只维护在[项目 README](../../README.md) 的当前进度节；本目录不另建进度表。
- 主工程 ysyx-workbench 是独立 Git 仓，只放代码与其自身 docs；学习记录一律在本目录，不进工程仓。
- raw/ 两份旧工程仅供历史查阅，其验收不计入本工程；其中沉淀的写作规范与缺陷档案规范已由本目录继承（见 Engineering/Bugs/README）。
- 资料来源、离线镜像与维护规则见[资料目录 README](../README.md)。
