# RON SWAT Autopilot

基于 [SWAT Autopilot（Nexus Mods #8900）](https://www.nexusmods.com/readyornot/mods/8900) 持续维护的《严阵以待》（Ready or Not）**UE4SS Lua 队友自动调度 Mod**。**当前二次开发维护者：SDCOM；最初原作者：CostMillion**。本仓库基于原作继续开发，并非原始 Mod 的首次发布。

**仓库镜像**：[GitHub](https://github.com/SDCOM-0415/RON_SWAT-Autopilot) 与 [CNB](https://cnb.cool/SDCOM/RON_SWAT-Autopilot) 双向同步，内容一致，任选其一访问即可。

> **实验性项目**：队友的移动、破门、交战、报告、上铐和收集动作仍由游戏原生 AI 执行。脚本负责选择和安排任务，并观察执行结果；派单成功不代表任务已经完成。

## 主要功能

- **红蓝队独立调度**：红队自主推进、探索房门并执行清房任务；蓝队可护航队长、接收队长指令并协助处理附近任务。
- **自动任务处理**：依据可观察的人员、证物和任务状态安排报告、约束、收集与后续搜索，不依据击杀者身份遗漏现场物证。
- **寻路与行动恢复**：分阶段接近房门，观察队员实际移动、原生活动及穿门结果；对无进展的任务进行有界重试和重新规划。
- **前沿路线记忆**：参考本局真实观察到的房门跨越记录调整探索优先级，不把直线距离当作 NavMesh 可达性证明。
- **队长优先与安全边界**：保留原版交战、投降和敌我判定；不直接写入人员生命值、报告、上铐或计分状态。

## F8 四模式

| 模式 | 行为 |
| --- | --- |
| ① 默认分工 | 红队独立探索；蓝队跟随并保护队长，执行队长指令及附近善后任务 |
| ② 全队自动 | 红蓝队自动执行任务，但队长手动指令优先 |
| ③ 完全自主 | 红蓝队均自主推进、处理任务 |
| ④ 关闭 | 停止自动派发任务；已注册的原生 Hook 不保证立即卸载 |

## 安装与使用

需要为游戏安装可用的 **UE4SS Lua Mod 加载环境**。推荐通过 Vortex 部署完整安装包；手动安装时，应保留以下目录结构：

~~~text
ReadyOrNot/Binaries/Win64/ue4ss/Mods/
└── SDCOM - SWAT Autopilot/
    ├── enabled.txt
    └── Scripts/
        ├── main.lua
        └── modules/
            ├── config.lua
            └── ...（其他模块）
~~~

**必须完整安装 `Scripts/modules/` 目录**，不能只复制 `main.lua`。从旧包迁移时，先禁用并移除 `CostMillion - SWAT Autopilot` 旧目录，再启用 `SDCOM - SWAT Autopilot`；同一时间只允许一份 Autopilot 运行，避免重复 Hook 和调度。进入任务后按 **F8** 切换模式。

常用参数位于 `Scripts/modules/config.lua`。需要排查问题时，保存对应任务的 `UE4SS.log`，重点查看 `[SMART]`、`[STAGE]`、`[NAV]`、`[SCHED]` 和 `[RECOVERY]` 日志。请勿公开上传未经脱敏的日志或崩溃转储。

## 与其他 Mod 共存

本项目不直接修改 [Changes in Game Mechanics（Nexus Mods #9238）](https://www.nexusmods.com/readyornot/mods/9238) 的私有 Blueprint、阵营或计分；实际共存效果仍需依照具体游戏版本和同局日志验证。与其他自主队友 AI Mod 同时启用可能造成互相覆盖命令，请逐项测试。

## 更新日志

[查看 CHANGELOG.md](CHANGELOG.md)

## 感谢与致敬

首先感谢 **CostMillion** 创作 [SWAT Autopilot 原始 Mod（Nexus #8900）](https://www.nexusmods.com/readyornot/mods/8900)。本项目由 **SDCOM** 后续维护与扩展，原作归属不会因显示作者调整而改变。

感谢下列作者与项目在战术 AI、导航、任务诊断及 Mod 生态方面公开分享实践经验。所列项目仅用于学习、设计参考或兼容性评估；**列入致谢不代表已整合其源码，也不代表这些作者认可本项目**。

- [SWAT Unleashed — AI 与原生命令增强（Nexus #8753）](https://www.nexusmods.com/readyornot/mods/8753)
- [SWAT Auto Clear / MapSweep — 自主搜索（Nexus #8950）](https://www.nexusmods.com/readyornot/mods/8950)
- [Tactical Command Tablet — 路线与任务规划（Nexus #9242）](https://www.nexusmods.com/readyornot/mods/9242)
- [RoN Black — AI 行为调整（Nexus #9651）](https://www.nexusmods.com/readyornot/mods/9651) · [源码项目](https://github.com/AXC000001/RoN-Black)
- [SwatPathAround — 队友避让（Nexus #8250）](https://www.nexusmods.com/readyornot/mods/8250)
- [More SWAT Teammates Reworked — 扩编（Nexus #8844）](https://www.nexusmods.com/readyornot/mods/8844)
- [Optimized SWAT Entry Spacing — 进门协同（Nexus #9641）](https://www.nexusmods.com/readyornot/mods/9641)
- [MissionObjectiveCounter — 只读任务目标面板（Nexus #8384）](https://www.nexusmods.com/readyornot/mods/8384) · [GitHub 源码](https://github.com/Nokama0/ReadyOrNot-MissionObjectiveCounter)

另外感谢与安装、测试生态相关的 [Ready or Not MO2 Plugin](https://github.com/AXC000001/Ready-or-Not-MO2-Plugin)，以及同批审阅但与 AI 调度无关的 [Ability to Read（shirt，Nexus #4885）](https://www.nexusmods.com/readyornot/mods/4885)。

**署名与授权**：本项目未获得所有上游作品的统一再分发授权，且未将上述第三方 DLL、PAK、SDK 或受保护资源纳入安装包；原始 SWAT Autopilot 的权利与各参考项目的许可互不替代。
