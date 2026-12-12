# RON SWAT Autopilot

基于《严阵以待》（Ready or Not）**SWAT Autopilot** 原始 Mod 持续修改的 UE4SS Lua 队友自动调度项目，当前主线为 **v1.5.12**。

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

任务逻辑优先处理**安全可上报人员与证物**；无已知任务时通过前沿选门、分阶段移动和破门探索。红队独立监测成员移动、避免门之间的循环失败；蓝队在队长受伤时保护优先、保持动态跟随。

## v1.5.12 红队导航修复（实验性）

根据 v1.5.11 的实机日志，任务二出现 47 次房门失败隔离，其中 31 次是已开门远侧移动停滞，14 次为队员静止判定，未见成功提交的破门清房命令。本版作出针对性修复：

- **未打开的安全前沿房门优先**，不再用已开门额外减 300 分的方法反复优先选择同一批旧门。
- 对全部已加载的未开门候选，在派单前缓存检查 `IsStackUpDisabled`；远门不再先走过去才确认禁用。此原生查询仍未经过所有地图实机验证。
- 已开门尝试到门后约 275 UE 单位的延伸点；如果确实无位移，只尝试一次原生 `GiveSearchAndSecureCommand` 替代，不重复覆盖命令。
- 同一已开门**实际穿越失败两次**，本局不再自动重复选取，但**不标记为已访问、已清理或完成任务**。
- 逐队员观察穿门进度；执行未结束的交战、掩护、逮捕任务时给予有限静止宽限，避免第 12 秒直接中断。活动识别不能证明 AI 已成功寻路。

已通过 Lua 5.4 语法和模拟测试，**尚未实机验证**。地图 NavMesh 不通、原生战术 AI 不接受命令、UE4SS 原生崩溃仍可能发生。

## 安装

需要游戏的 UE4SS Lua Mod 加载环境。可使用 Vortex 包或手动把主线文件放入：

~~~text
ReadyOrNot/Binaries/Win64/ue4ss/Mods/
└── CostMillion - SWAT Autopilot/
    ├── enabled.txt
    └── Scripts/
        └── main.lua  ← 仓库 Scripts/main.lua
~~~

只保留一个 SWAT Autopilot 版本，避免旧版本同时启用。需要诊断时优先暂时关闭 SubtitleProbe 等实验性原生 Hook Mod。启动任务后使用 F8 切换模式，查看游戏原生 Toast/HUD 与 `UE4SS.log`。

**注意**：原作者 Nexus v1.0 的安装包结构与本仓库后期仅 Lua 的 Vortex 安装包可能不同；请勿不加核查地把旧版附带的 UE4SS DLL 覆盖到已有环境。

## 版本、历史与验证

- `Scripts/main.lua` 是最新维护源码（v1.5.12）。
- **所有历史源码只通过 Git commit 保存**：自 v1.0 起，每次迭代都在同一个 `Scripts/main.lua` 路径提交修改；原先重复存储的 `history/` 目录已从当前分支删除。两个 v1.0 调试变体也有各自的提交。
- 可以在 GitHub 查看 [该脚本的提交历史](https://github.com/SDCOM-0415/RON_SWAT-Autopilot/commits/main/Scripts/main.lua)，选择任意提交查看当时的源码；无需在仓库里建立版本副本。
- `CHANGELOG.md` 列出每次迭代的核心变动；提交按版本顺序导入，**导入的提交时间不是当年的开发日期**。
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
