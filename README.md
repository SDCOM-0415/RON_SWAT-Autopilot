# RON SWAT Autopilot

基于《严阵以待》（Ready or Not）**SWAT Autopilot** 原始 Mod 持续修改的 UE4SS Lua 队友自动调度项目，当前主线为 **v1.5.21**。

> **原始项目与署名**：本项目的原始 v1.0 来自 Nexus Mods 的 [SWAT Autopilot（Mod #8900）](https://www.nexusmods.com/readyornot/mods/8900)，原始页面上传者为 **CostMillion**，原始发布于 **2026-10-06**。本 GitHub 仓库为后续修改和历史归档，**并非从零创作原始 Mod**。请保留原作者署名。

> **实验性项目**：目前主要依据 Ready or Not UE 5.3.2 与 UE4SS 4.0.0 用户环境的日志和脚本迭代；模拟/语法检查不代表已彻底解决游戏原生崩溃、NavMesh 寻路与 AI 清图问题。与游戏开发商 VOID Interactive 无关。

## F8 四模式

| 模式 | 行为 |
| --- | --- |
| ① 默认分工 | **红队**独立全图推进、上报与搜证，忽略队长对金队/红队的命令；**蓝队**动态保护/跟随队长，处理附近人员与证物，并接受队长指令 |
| ② 全队自动 | 两队自动任务，但队长手动指令优先，按活动完成或超时解除锁定 |
| ③ 完全自主 | 两队自主推进、报告人员、搜索证物 |
| ④ 完全关闭 | 停止自动派单；UE4SS Hook 不一定已卸载 |

默认模式中，已验证可重定向的金队/红队命令尽量转给蓝队；蓝队的原地待命、持续掩护最多约 30 秒后恢复护航。队员交战遵循游戏原生规则，不主动攻击正在投降或受控制的人员。

任务逻辑遵循**先清房排除威胁，再报告安全人员、上铐／救助（包括已报告的死亡与失能人员），最后收集证物**的善后顺序；无已知安全善后任务时通过前沿选门、分阶段移动和破门探索。红队独立监测成员移动、避免门之间的循环失败；蓝队在队长受伤时保护优先、保持动态跟随。

## 与 Changes in Game Mechanics 的兼容性

本项目可与 [Changes in Game Mechanics（Nexus #9238）](https://www.nexusmods.com/readyornot/mods/9238) 分开安装。v1.5.15 将安全可报告/可收集 Actor 的派单与可变全局评分解耦，不修改第三方 Blueprint、阵营、叛变或评分表。**尚未完成双 Mod 在同一局的共同实机测试，不能保证所有配置无冲突。**

详见 [Game Mechanics 兼容性分析与回归要求](docs/CHANGES_IN_GAME_MECHANICS_COMPAT.md)。依据第三方 Mod 的 Nexus 再分发权限，仓库和 Vortex 包不提供该 Mod 的解包文件。

## 队友 AI 规划与实际行动反馈

红队在选择安全候选门时，会参考**本局真实发生过的门平面跨越记录**来稍微提高附近新前沿门的优先级；这些记录不是完整房间拓扑图，也不保证 NavMesh 可通行。派发原生命令后，脚本观察实际 AI 活动与队员位移，在有界窗口内保护仍在进行的原生移动请求，按不同停滞原因退避并重新规划。蓝队护航、F8 四模式和原版交战规则不变。

技术说明、诊断标记及回归方案详见 [v1.5.16 AI 路线记忆与反馈](docs/AI_ROUTING_1516.md)，详细历史修改仍以 [CHANGELOG.md](CHANGELOG.md) 为准。

## 队友善后分流与任务结束判断

v1.5.17 默认模式中，队长附近经确认安全的报告和证物可让蓝队优先处理一段有界时间，红队继续规划前沿；若蓝队迟迟没有承接，红队会重新考虑目标。对疑似两人拥挤的情况只做有限退避和重新选门，不盲目写导航目标。仅在原生任务目标**全部完成且无失败**、连续确认并不存在已知安全善后目标时，才停止红队发出新的房门任务；**报告、证物计数全部完成不等于清图完成**。

实现条件及尚未采用的 NavMesh、碰撞改动说明见 [v1.5.17 技术记录](docs/AI_OBJECTIVE_COORDINATION_1517.md)，版本细节详见 [CHANGELOG.md](CHANGELOG.md)。

## 清房后的区域善后

观察到有嫌疑人被击毙或失去行动能力后，队友会优先检查附近仍未处理的人员与证物，**不区分是谁击毙了嫌疑人**。只有在附近没有已观察到的活跃威胁时，才按“报告 → 上铐／救助 → 收集证物”的顺序优先派单；报告状态未确认之前不会由脚本主动发出上铐任务，上一级任务暂时冷却时不抢先捡物证。依赖游戏原生 SWAT 指令执行，不能将派单等同于已完成，也不能凭距离推断整个房间已经安全。

技术边界和检查项目见 [区域善后与优先级说明](docs/AI_AFTERMATH_1518.md)，版本修改细节见 [CHANGELOG.md](CHANGELOG.md)。

## 模块化源码与配置

v1.5.21 开始采用 **UE4SS `require` 模块加载**：`Scripts/main.lua` 负责初始化，`Scripts/modules/config.lua` 集中管理 F8、DEBUG、门口距离、任务超时和寻路恢复参数，其他模块分别负责队伍命令、世界扫描、路线记忆、善后、任务状态机、蓝队护航、HUD 与伤害监测。模块通过仅属于本 Mod 的共享状态表通信，不向 `_G` 直接暴露内部函数。

**升级必须同时安装 `main.lua` 和完整的 `modules/` 子目录**；只替换旧版单文件脚本会导致 `require` 加载失败。结构和离线测试说明见 [v1.5.21 模块化架构](docs/MODULAR_ARCHITECTURE_1521.md)。

## 安装

需要游戏的 UE4SS Lua Mod 加载环境。可使用 Vortex 包或手动把主线文件放入：

~~~text
ReadyOrNot/Binaries/Win64/ue4ss/Mods/
└── CostMillion - SWAT Autopilot/
    ├── enabled.txt
    └── Scripts/
        ├── main.lua  ← 入口脚本
        └── modules/  ← 必须完整安装全部 14 个模块
            ├── config.lua
            ├── task_runner.lua
            └── ...（其他职责模块）
~~~

只保留一个 SWAT Autopilot 版本，避免旧版本同时启用。需要诊断时优先暂时关闭 SubtitleProbe 等实验性原生 Hook Mod。启动任务后使用 F8 切换模式，查看游戏原生 Toast/HUD 与 `UE4SS.log`。

**注意**：原作者 Nexus v1.0 的安装包结构与本仓库后期仅 Lua 的 Vortex 安装包可能不同；请勿不加核查地把旧版附带的 UE4SS DLL 覆盖到已有环境。

## 版本、历史与验证

- `Scripts/main.lua` 是 UE4SS 入口脚本（v1.5.21）；实际业务代码位于 `Scripts/modules/`，所有模块一同维护。
- **历史源码仍只通过 Git commit 保存**：v1.5.20 及之前的单文件版本可在 `Scripts/main.lua` 历史中回看；自 v1.5.21 起维护入口与 `Scripts/modules/` 的多个文件。不会重新建立 `history/v*/` 之类的冗余副本。两个 v1.0 调试变体仍可查阅。
- 可以在 GitHub 查看 [该脚本的提交历史](https://github.com/SDCOM-0415/RON_SWAT-Autopilot/commits/main/Scripts/main.lua)，选择任意提交查看当时的源码；无需在仓库里建立版本副本。
- [CHANGELOG.md](CHANGELOG.md) 记录各版本修复细节、实机日志与验证状态；提交按版本顺序导入，**导入的提交时间不是当年的开发日期**。
- `AGENTS.md` 是 AI 协作、原生接口安全、版本发布和回归检查规则。

通过 Git 读取旧版源码（只查看，不改变工作区）：

~~~bash
git log --oneline -- Scripts/main.lua
git show <commit-sha>:Scripts/main.lua
~~~

Lua 5.4 静态语法检查（有安装 `luac` 时）：

~~~bash
luac -p Scripts/main.lua
~~~

排查红队停工请保存所涉任务的 `UE4SS.log`，观察 `[SMART]`、`[STAGE]`、`[SCHED]`、`[RECOVERY]` 等标记。原生崩溃还应单独分析 `CrashContext.runtime-xml` 和 `UEMinidump.dmp`，但**不要将含私人数据的原始转储和完整日志公开上传**。

## 来源、署名与授权说明

原始作品：[SWAT Autopilot — Nexus Mods #8900](https://www.nexusmods.com/readyornot/mods/8900)，上传者 **CostMillion**，公开 v1.0（2026-10-06）。本仓库记录后续的修改与维护，不移除原作者署名。

原始页面的可访问性及其版本信息**不等于**已经获得开源、任意复制、再发布或商业使用授权。本仓库目前未加入 `LICENSE`；在确定原作者/权利持有者授权条款之前，请勿据此推断允许任意再分发。
