# Changes in Game Mechanics 兼容性说明

本文件是 SWAT Autopilot 的独立兼容性分析，不包含或复制第三方 Mod 的 `.uasset`、`.uexp`、`.pak`、蓝图源码或安装器。

## 已检查的来源

- Nexus Mods：[Changes in Game Mechanics #9238](https://www.nexusmods.com/readyornot/mods/9238)。该页面的发布权限禁止未经授权将原文件上传至其他网站，并要求使用或修改资产前取得许可。
- 用户提供的解包档案 `GameMechanics_Unpacked(1).zip`，SHA-256：`041c5e5d8e1a47e018676a88cfd743d6c494536cf51a3b2cf47a1c21dde43ad9`；20 个 Unreal 资产文件，9 个 ZIP 目录条目。仅保存文件摘要用于核对，不收录该 ZIP 或任何内部资产。
- 主要独立资源：`ZZH_GameMechanics_CMF/Blueprints/RON_GameMechanics`、`BP_NoTurnTraitor_Controller`、`RON_GameMechanicsDiagnostics`、`RON_LocalHitRender`，以及独立计分 DataTable 和 `ZZH_GodMode_MASD/API/V1` 接口资源（均为 `.uasset` + `.uexp`）。
- 名称表可见 `DisableTurnTraitor`、`SetTeam`、`Server_SetTeamType`、`KnownEnemies`、`DisableEvidenceSecured`、`GetScoreCountFromGroup`、`ZeroRequiredArrests`、`RemoveTraps`、`AutoDefuseBombs` 等标识。名称出现不能证明具体分支一定执行；本分析不等同于蓝图完整逆向或双 Mod 实机合测。

## 冲突面与应对

| 交叉点 | 风险 | Autopilot 兼容边界 |
| --- | --- | --- |
| 文件路径 | Game Mechanics 为独立 Blueprint/DataTable 资产，Autopilot 为 UE4SS Lua | 未发现两者覆盖相同文件；不保证运行时无交互 |
| 报告、证物、计分 | Game Mechanics 可调整分数组、所需证物及上报计数 | **v1.5.15**：安全 Actor 已报告/已收集等实体状态优先于全局分数为 0 的判定；全局分数仅辅助重规划 |
| SWAT 阵营、叛变与敌友识别 | `BP_NoTurnTraitor_Controller` 包含 Team/Controller/Targeting 相关符号 | 只能读 `GetTeam()`；不写 `SquadLeader`、`bSquadLeader`、Team、KnownEnemies 或报复标志，不以猜测阵营强行破门 |
| 逮捕和任务目标 | `ZeroRequiredArrests`、`AllowLethalArrestTargets` 改变目标判定 | 不伪造任务完成，不直接攻击已投降者，不自行修改 Objective 或 Score |
| 门、陷阱和炸弹 | `RemoveTraps`、`AutoDefuseBombs` 改变世界对象 | 每次原生命令前校验真实门状态，不凭缓存假定目标始终存在或可交互 |
| 伤害和晕眩 | 可能影响玩家/队友伤害、晕眩和报复行为 | 保持危险原生 DamageTracker Hook 与 `KilledBy` / `IncapacitatedBy` 轮询关闭 |

## 后续修改强制遵守

1. 不提交、不转载、不修改、不打包第三方 Blueprint、DataTable、二进制或安装器。使用者自行从原 Nexus 页面安装合法获取的 Mod。
2. 不直接写队伍敌我识别、Controller 追踪集合、队长字段、计分组、任务完成标志。当前模组仅负责自主队友任务调度。
3. 由具体 Actor 的已报告、已逮捕、已收集或可收集状态判断是否存在任务。全局得分为 0 不可屏蔽真实安全候选；未知目标的无差别 SearchAndSecure 仍需正的剩余分数条件。
4. 保留双人真实就位、原生破门安全判断、有界等待和任务超时；不得将原生命令调用成功当作已清房或得分。
5. 改动评分、阵营、AI 活动、任务搜索或队长相关逻辑后，运行 `python -m unittest discover -s tests -p 'test_*.py'`，并在真正双 Mod 合用时检查日志。

## 双 Mod 同时启用时的测试矩阵

- F8 四模式、人工队长命令、蓝队护航以及约 30 秒的持续命令自动恢复。
- `DisableTurnTraitor` 开与关时的队员识别、交战与玩家受伤；不得猜测其他 Mod 的 Controller 内部流程。
- `DisableEvidenceSecured` 开与关，特别是分数为 `0/0` 但仍存在实际可报告人员、可收集物品的场景。
- `ZeroRequiredArrests`、`AllowLethalArrestTargets` 的任务状态变动，不误判任务成功或忽略安全可报告人员。
- `RemoveTraps`、`AutoDefuseBombs` 的世界对象变化，以及远距离选门、双人堆叠、敞开门穿越和超时恢复。

**验证边界**：完成资产结构和可读标识静态审查、Lua 5.4 语法加载、5 项本地兼容性单测；没有同一游戏进程中同时启用两个 Mod 的复测记录，不能宣称彻底无冲突。
