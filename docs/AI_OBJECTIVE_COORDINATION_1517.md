# v1.5.17 队友 AI 善后分流、疑似卡位与任务完成停止条件

## 参考材料及可移植性

- [SWAT Unleashed — Nexus #8753](https://www.nexusmods.com/readyornot/mods/8753)：公开说明包含限制无请求逮捕/搜证、保护移动任务、穿门移动和堆叠位置改进。这些是设计参考，不是已验证可互换的原生 API。
- [RoN Black / RoN Black Plus — Nexus #9651](https://www.nexusmods.com/readyornot/mods/9651)：公开说明包含无威胁时空闲队员善后和可选缩小 SWAT 碰撞的 `.pak`。本项目不复制其源码和改过的游戏资源，也不强制依赖该模组；不修改伤害、敌我规则。
- [ReadyOrNot-MissionObjectiveCounter](https://github.com/Nokama0/ReadyOrNot-MissionObjectiveCounter)（MIT）：明确验证 `ScoringManager:GetObjectiveCompletionStatus(int32& ObjectivesComplete, int32& ObjectivesFailed, int32& TotalObjectives)`，使用按名的 Lua out-param 表。只借鉴游戏原生只读状态接口；接口针对其测试构建已验证，并非本游戏版本绝对保证。
- 社区的全自动清房描述和双人进门碰撞修复思路不能替代当前游戏 SDK 实测；没有找到可安全无条件引用的 NavigationSystemV1 反射签名。

## 实施范围

1. **默认模式的 BLUE 善后优先**：红队评估已确认安全的人物报告和证物候选时，仅对队长 780 UE、同层且蓝队队员已在队长 700 UE 范围内的候选，给予蓝队最长 15 秒的处理窗口。蓝队正在人工受控、执行护航/保护或已有任务、不可解析成员时，不分流。15 秒后 RED 重新具备候选资格，避免蓝队未能开始任务造成永久遗漏。模式②/③不作这个角色调整。
2. **保守卡位恢复**：发现两名所属队员距离不超过 130 UE，且均在门口 950 UE 的就位范围外、持续至少 6 秒未移动，并且未在交战等战术活动中时，只记 `[NAV][CROWDING_POSSIBLE]`，释放当前门任务后重新选择候选。当前门最多使用 26 秒的失败退避。**这仅是拥挤疑似，不是碰撞实证；不会尝试盲目侧移至墙内或写角色坐标。** 保持 `native_inflight_grace_s` 等已有有界等待。
3. **客观目标已完成时停止新门任务**：借用原生 `GetObjectiveCompletionStatus` 三个按名 out-param 表，必须满足有效总目标数 > 0、全部已完成、失败数 0、没有当前扫描出的可报告/搜证 Actor，且至少两次读取相隔 8 秒，才停止 RED 新的房门派单。已有脚本任务槽可以释放以避免继续重选，但不会撤销或强行覆盖正在执行的原生指令，也不会标记房间已清理。
4. **未知值不等于完成**：原生函数不可用、返回参数形状不符、字段缺失、数字越界或总目标数 0，全部视为不具备停止条件。报告或证物 `24/24`、`31/31` 本身**绝不能触发整图停止**，因为嫌疑人、平民和额外任务可能仍存在；尤其不能受 Game Mechanics 修改全局得分的行为误导。

## 未实施项目及理由

- 未引入 `NavigationSystemV1.ProjectPointToNavigation` 或 `FindPathToLocationSynchronously`：尚无当前 UE4SS 与游戏 SDK 对这些静态函数、返回值及 NavData 类型的可靠签名，`pcall` 不保证能兜住 C++ 崩溃。
- 未写双人 150 UE 横向偏移的 `GiveMoveCommand`：无 NavMesh 路径证明时，侧方位置可能在墙、家具或地图外；改用有界退避/重规划，不覆盖原生小队战术动作。
- 未修改任何 SWAT 碰撞 `pak`、嫌疑人 AI、陷阱拆除、作弊/敌我状态或 Changes in Game Mechanics Blueprint 资产。
- 未添加自动识别投降嫌疑人即直接强制逮捕的行为。Game Mechanics 可能改动投降/叛变判定，应继续保守使用已确认安全的原生指令和队员行动结果。

## 实机回归建议

- 用相同任务和 F8 模式对比 `NAV][HEALTH]`、`[CMD]`、`[NAV][CROWDING_POSSIBLE]`、`[OBJECTIVE][COMPLETE]`、报告/证物变化及真实门平面跨越数量。
- 在 Game Mechanics 的 `DisableEvidenceSecured` 和 `DisableTurnTraitor` 开关各状态下分别测试；不得因为评分被重置或未获取总目标数而停止探索。
- 特别检查蓝队正在人工 Hold/CoverArea、队长突然受伤、红队在楼梯附近接近以及所有目标完成后是否还有原生未结束移动。
- 当前通过 Lua 5.4 语法加载、动态函数模拟和静态兼容检查；**v1.5.17 尚未经 Ready or Not 游戏内回归验证**。
