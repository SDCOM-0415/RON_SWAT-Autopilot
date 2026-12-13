# RON SWAT Autopilot

基于 [SWAT Autopilot（Nexus Mods #8900）](https://www.nexusmods.com/readyornot/mods/8900) 持续维护的《严阵以待》（Ready or Not）**UE4SS Lua 队友自动调度 Mod**，原作者为 **CostMillion**。本仓库是非官方修改项目，并非原始 Mod 的首次发布。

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
└── CostMillion - SWAT Autopilot/
    ├── enabled.txt
    └── Scripts/
        ├── main.lua
        └── modules/
            ├── config.lua
            └── ...（其他模块）
~~~

**必须完整安装 `Scripts/modules/` 目录**，不能只复制 `main.lua`。同一时间只启用一份 SWAT Autopilot，避免不同版本重复调度。进入任务后按 **F8** 切换模式。

常用参数位于 `Scripts/modules/config.lua`。需要排查问题时，保存对应任务的 `UE4SS.log`，重点查看 `[SMART]`、`[STAGE]`、`[NAV]`、`[SCHED]` 和 `[RECOVERY]` 日志。请勿公开上传未经脱敏的日志或崩溃转储。

## 与其他 Mod 共存

本项目可与 [Changes in Game Mechanics（Nexus Mods #9238）](https://www.nexusmods.com/readyornot/mods/9238) 分开安装。脚本不主动改写该 Mod 的私有 Blueprint、阵营、叛变及计分表，但不同游戏版本、地图和配置下仍可能出现运行时差异。

## 更新日志

[查看 CHANGELOG.md：版本更新、修复记录和验证情况](CHANGELOG.md)

## 来源与授权

原始项目：[SWAT Autopilot — Nexus Mods #8900](https://www.nexusmods.com/readyornot/mods/8900)，原作者 **CostMillion**。本仓库保留原作者署名及后续修改历史。

本仓库未自行附加开源许可证。GitHub 公开可读不代表原作者允许任意复制、再分发或商业使用；公开发布安装包及第三方资源前应核实相应授权。
